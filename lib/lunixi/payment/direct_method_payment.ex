defmodule Lunixi.Payment.DirectMethodPayment do
  @moduledoc """
  Body of `POST /api/v1/payments/direct/payment`: a payment with any method
  started from the merchant server. Send it with
  `Lunixi.Payments.direct_method_payment/3`.

  The builder functions return the request and can be piped; the first invalid
  value is kept and returned by `to_map/1` (and by `direct_method_payment/3`)
  as `{:error, %Lunixi.Error{kind: :invalid}}` before any request.

      alias Lunixi.Payment.{DirectMethodPayment, Method}

      DirectMethodPayment.new("10000", "TRY", "order-1001")
      |> DirectMethodPayment.with_method_fields(Method.bank_transfer(), nil, %{"bankCode" => "0062"})

  `with_method_fields/4` takes the method code, the provider code from
  `Lunixi.Payments.list_payment_methods/2` (`nil` when the method does not
  require one; always `nil` for `BANK_TRANSFER`) and the provider's
  `inputFields` values. Pay by card with `with_card/2`. A raw string-keyed map
  is checked with the same rules by `validate/1`.

  The order details are required (`Lunixi.Payment.OrderDetails`):
  `with_buyer/2` (with `ip`, the buyer's browser IP), `with_billing_address/2`,
  `with_basket_items/2` (at least one item) and `with_shipping_address/2` when
  an item is `PHYSICAL`; a missing field returns code `ORDER_DETAILS_REQUIRED`
  with the paths in `fields`.
  """
  alias Lunixi.{Error, Guards}

  alias Lunixi.Payment.{
    BasketItem,
    Method,
    MethodFields,
    OrderDetails,
    PromissoryNote,
    RoutingPin
  }

  @derive {Inspect, only: [:payment_method]}
  defstruct payload: %{}, payment_method: nil, block: nil, plan: nil, error: nil

  @type t :: %__MODULE__{}

  @removed_fields ["price", :price, "paidPrice", :paidPrice, "autoCapture", :autoCapture]

  @doc "Starts a request with the payment amount (canonical minor-unit string), currency and order ID."
  @spec new(String.t(), String.t(), String.t()) :: t()
  def new(amount, currency, order_id) do
    request = %__MODULE__{
      payload: %{"amount" => amount, "currency" => currency, "orderId" => order_id}
    }

    cond do
      not Guards.money?(amount) -> fail(request, "INTEGER_MINOR_AMOUNT")
      not Guards.currency?(currency) -> fail(request, "CURRENCY")
      not text?(order_id) -> fail(request, "ORDER_ID")
      true -> request
    end
  end

  @doc """
  Pays with a method other than card. `fields` is a string-keyed map of the
  provider's `inputFields` values (`%{}` when the provider asks for nothing);
  it must not contain `providerCode`. A promissory-note schedule is given with
  `with_promissory_note_schedule/2`, not in the fields.
  """
  @spec with_method_fields(t(), String.t(), String.t() | nil, map()) :: t()
  def with_method_fields(request, method, provider_code, fields \\ %{}) do
    update(request, fn request ->
      with {:ok, code} <- Method.normalize(method),
           {:ok, name} <- Method.block_name(code),
           :ok <- method_block_allowed(code, name),
           :ok <- MethodFields.validate(fields),
           {:ok, fields} <- plan_fields(code, fields),
           {:ok, block} <- with_provider(code, provider_code, fields) do
        %{request | payment_method: code, block: block}
      else
        {:error, error} -> %{request | error: error}
      end
    end)
  end

  @doc "Pays by card: a non-empty string-keyed card map (new card fields, or a stored card's `cardUserKey` and `cardToken`)."
  @spec with_card(t(), map()) :: t()
  def with_card(request, card) do
    update(request, fn request ->
      if plain_map?(card) and map_size(card) > 0,
        do: %{request | payment_method: Method.card(), block: card},
        else: fail(request, "CARD")
    end)
  end

  @doc """
  Promissory-note plan, one note per row: `%{"amount" => "5000", "dueDate" => "2027-01-15"}`
  (atom keys `:amount` and `:due_date` are accepted). Replaces a note count.
  """
  @spec with_promissory_note_schedule(t(), [map()]) :: t()
  def with_promissory_note_schedule(request, rows) do
    update(request, fn request ->
      rows = if is_list(rows), do: Enum.map(rows, &schedule_row/1), else: rows

      case PromissoryNote.schedule(rows, Map.get(request.payload, "amount")) do
        :ok -> %{request | plan: %{"schedule" => rows}}
        {:error, error} -> %{request | error: error}
      end
    end)
  end

  @doc "Promissory-note plan as a number of notes, 1–24 (sent as text). Replaces a schedule."
  @spec with_promissory_note_count(t(), pos_integer() | String.t()) :: t()
  def with_promissory_note_count(request, count) do
    update(request, fn request ->
      case PromissoryNote.note_count(count) do
        {:ok, text} -> %{request | plan: %{"noteCount" => text}}
        {:error, error} -> %{request | error: error}
      end
    end)
  end

  @doc "Card only: installment count, optionally bound to a quote token from the installment options."
  @spec with_installment(t(), pos_integer(), String.t() | nil) :: t()
  def with_installment(request, count, quote_token \\ nil) do
    update(request, fn request ->
      if is_integer(count) and count >= 1 and (is_nil(quote_token) or text?(quote_token)),
        do:
          request
          |> put("installment", count)
          |> put("installmentQuoteToken", quote_token),
        else: fail(request, "INSTALLMENT")
    end)
  end

  @doc "Attach the buyer-approved reward amount."
  def with_card_reward_selection(request, selection_id, amount_minor) do
    if Guards.money?(amount_minor) and is_binary(selection_id) and byte_size(selection_id) == 36 do
      %{
        request
        | payload:
            Map.put(request.payload, "cardRewardSelection", %{
              "selectionId" => selection_id,
              "amountMinor" => amount_minor
            })
      }
    else
      fail(request, "INVALID_REWARD_SELECTION")
    end
  end

  @doc """
  Any method other than card: the method's `pricing.quoteToken` from
  `Lunixi.Payments.list_payment_methods/3` with this amount and currency;
  required when the method has `pricing`. `amount` stays the sale amount and the
  buyer pays `pricing.chargeAmount`. A missing, expired or outdated quote is a
  409 `payment.method_fee.*` with the current price in `details.pricing`.
  """
  @spec with_method_fee_quote_token(t(), String.t()) :: t()
  def with_method_fee_quote_token(request, value) do
    update(request, fn request ->
      if Method.fee_quote_token?(value),
        do: put(request, "methodFeeQuoteToken", value),
        else: fail(request, "METHOD_FEE_QUOTE_TOKEN")
    end)
  end

  @doc "Card only: `true` charges with 3D Secure."
  @spec with_force_3d(t(), boolean()) :: t()
  def with_force_3d(request, value), do: boolean(request, "force3D", value)

  @doc "Pre-authorization: `true` holds the amount; capture or void it later."
  @spec with_preauth(t(), boolean()) :: t()
  def with_preauth(request, value), do: boolean(request, "preauth", value)

  @doc "Where the buyer's browser returns after a `REDIRECT` action."
  @spec with_callback_url(t(), String.t()) :: t()
  def with_callback_url(request, value), do: text(request, "callbackUrl", value)

  @doc "Language of the buyer-facing pages, e.g. `tr`."
  @spec with_locale(t(), String.t()) :: t()
  def with_locale(request, value), do: text(request, "locale", value)

  @doc "Payment description."
  @spec with_description(t(), String.t()) :: t()
  def with_description(request, value), do: text(request, "description", value)

  @doc "Your customer ID."
  @spec with_customer_id(t(), String.t()) :: t()
  def with_customer_id(request, value), do: text(request, "customerId", value)

  @doc "Payment channel."
  @spec with_payment_channel(t(), String.t()) :: t()
  def with_payment_channel(request, value), do: text(request, "paymentChannel", value)

  @doc "Payment group."
  @spec with_payment_group(t(), String.t()) :: t()
  def with_payment_group(request, value), do: text(request, "paymentGroup", value)

  @doc "Buyer as the gateway's string-keyed schema (required; `Lunixi.Payment.OrderDetails`)."
  @spec with_buyer(t(), map()) :: t()
  def with_buyer(request, value), do: object(request, "buyer", value)

  @doc "Billing address as the gateway's string-keyed schema (required)."
  @spec with_billing_address(t(), map()) :: t()
  def with_billing_address(request, value), do: object(request, "billingAddress", value)

  @doc "Shipping address as the gateway's string-keyed schema; required when a basket item is `PHYSICAL`."
  @spec with_shipping_address(t(), map()) :: t()
  def with_shipping_address(request, value), do: object(request, "shippingAddress", value)

  @doc "Basket items (at least one; 1–100 for `SHOPPING_LOAN`): `%Lunixi.Payment.BasketItem{}` structs or string-keyed maps."
  @spec with_basket_items(t(), [BasketItem.t() | map()]) :: t()
  def with_basket_items(request, items) do
    update(request, fn request ->
      if is_list(items) and Enum.all?(items, &is_map/1),
        do: put(request, "basketItems", Enum.map(items, &basket_item/1)),
        else: fail(request, "BASKET_ITEMS")
    end)
  end

  @doc "Merchant metadata (string-keyed map)."
  @spec with_metadata(t(), map()) :: t()
  def with_metadata(request, value), do: object(request, "metadata", value)

  @doc """
  Pins the payment to a provider and/or one of your connections
  (`Lunixi.Payment.RoutingPin`). Card: `STRICT` uses only the target (422
  `payment.routing.pin_not_eligible` when it cannot take the payment, nothing
  is charged); `PREFER` (default) falls back to normal routing. Other methods:
  the block's `providerCode` stays strict and must equal `routing.providerCode`
  when both are given; `mode` applies to the connection choice. Not for
  `BANK_TRANSFER`.
  """
  @spec with_routing(t(), map()) :: t()
  def with_routing(request, value) do
    update(request, fn request ->
      case RoutingPin.validate(value) do
        {:ok, pin} -> put(request, "routing", pin)
        {:error, error} -> %{request | error: error}
      end
    end)
  end

  @doc "Builds and checks the body; `{:ok, map}` or the first invalid value."
  @spec to_map(t()) :: {:ok, map()} | {:error, Error.t()}
  def to_map(%__MODULE__{error: %Error{} = error}), do: {:error, error}
  def to_map(%__MODULE__{payment_method: nil}), do: Error.invalid("PAYMENT_METHOD_REQUIRED")

  def to_map(%__MODULE__{} = request) do
    with {:ok, block} <- with_plan(request) do
      {:ok, name} = Method.block_name(request.payment_method)

      request.payload
      |> Map.put("paymentMethod", request.payment_method)
      |> Map.put(name, block)
      |> validate()
    end
  end

  @doc """
  Checks a raw string-keyed body with the rules of the gateway and returns it
  with the canonical method code and a `noteCount` as text.

  Known fields only; no `price` / `paidPrice`; `paymentMethod`, `amount`,
  `currency` and `orderId` required; card fields (`card`, `installment`,
  `installmentQuoteToken`, `force3D`) only with `CARD`; exactly the chosen
  method's block (`card` for a card) and no other; the block shape of
  `Lunixi.Payment.MethodFields`; a valid promissory-note plan; 1–100 basket
  items for `SHOPPING_LOAN`; no `providerCode` in `bankTransfer`; boolean
  `preauth` and `force3D`; the order details (`Lunixi.Payment.OrderDetails`,
  code `ORDER_DETAILS_REQUIRED`).
  """
  @spec validate(term()) :: {:ok, map()} | {:error, Error.t()}
  def validate(body) when is_map(body) and not is_struct(body) do
    with :ok <- reward_selection(body),
         :ok <- removed_fields(body),
         :ok <- known_fields(body),
         :ok <- required_fields(body),
         {:ok, method} <- Method.normalize(body["paymentMethod"]),
         {:ok, name} <- Method.block_name(method),
         :ok <- card_only_fields(method, body),
         :ok <- fee_quote(method, body["methodFeeQuoteToken"]),
         :ok <- other_blocks(name, body),
         {:ok, block} <- own_block(method, name, body),
         {:ok, block} <- plan(method, block, body["amount"]),
         :ok <- shopping_loan_basket(method, body["basketItems"]),
         :ok <- flags(body),
         {:ok, body} <- routing(method, block, body),
         :ok <- OrderDetails.validate(body) do
      {:ok, body |> Map.put("paymentMethod", method) |> Map.put(name, block)}
    end
  end

  def validate(_), do: Error.invalid("PAYMENT_OBJECT")

  defp reward_selection(%{
         "cardRewardSelection" => %{"selectionId" => id, "amountMinor" => amount}
       }) do
    if is_binary(id) and byte_size(id) == 36 and Guards.money?(amount),
      do: :ok,
      else: Error.invalid("INVALID_REWARD_SELECTION")
  end

  defp reward_selection(%{"cardRewardSelection" => _}),
    do: Error.invalid("INVALID_REWARD_SELECTION")

  defp reward_selection(_), do: :ok

  defp routing("CARD", _block, body), do: RoutingPin.field(body, payment_method: "CARD")

  defp routing(method, block, body),
    do: RoutingPin.field(body, payment_method: method, block_provider_code: block["providerCode"])

  defp removed_fields(body) do
    if Enum.any?(@removed_fields, &Map.has_key?(body, &1)),
      do: Error.invalid("REMOVED_PAYMENT_FIELD"),
      else: :ok
  end

  defp known_fields(body) do
    fields = Method.direct_payment_fields()

    if Enum.all?(Map.keys(body), &(&1 in fields)),
      do: :ok,
      else: Error.invalid("DIRECT_PAYMENT_FIELD")
  end

  defp required_fields(body) do
    cond do
      Enum.any?(~w(paymentMethod amount currency orderId), &(body[&1] in [nil, ""])) ->
        Error.invalid("DIRECT_PAYMENT_REQUIRED")

      not Guards.money?(body["amount"]) ->
        Error.invalid("INTEGER_MINOR_AMOUNT")

      not Guards.currency?(body["currency"]) ->
        Error.invalid("CURRENCY")

      not text?(body["orderId"]) ->
        Error.invalid("ORDER_ID")

      true ->
        :ok
    end
  end

  defp card_only_fields("CARD", _), do: :ok

  defp card_only_fields(_, body) do
    if Enum.any?(Method.card_only_fields(), &(not is_nil(body[&1]))),
      do: Error.invalid("CARD_ONLY_FIELD"),
      else: :ok
  end

  defp fee_quote(_, nil), do: :ok

  defp fee_quote(method, token) do
    if method != "CARD" and Method.fee_quote_token?(token),
      do: :ok,
      else: Error.invalid("METHOD_FEE_QUOTE_TOKEN")
  end

  defp other_blocks(name, body) do
    if Enum.any?(Method.block_fields(), &(&1 != name and not is_nil(body[&1]))),
      do: Error.invalid("METHOD_BLOCK"),
      else: :ok
  end

  defp own_block("CARD", _, body) do
    card = body["card"]

    if plain_map?(card) and map_size(card) > 0,
      do: {:ok, card},
      else: Error.invalid("METHOD_BLOCK_REQUIRED")
  end

  defp own_block(method, name, body) do
    block = body[name]

    cond do
      name not in Method.block_fields() -> Error.invalid("METHOD_NOT_PAYABLE")
      is_nil(block) -> Error.invalid("METHOD_BLOCK_REQUIRED")
      not plain_map?(block) -> Error.invalid("METHOD_FIELDS")
      true -> block_shape(method, block)
    end
  end

  defp block_shape(method, block) do
    provider = Map.has_key?(block, "providerCode")

    cond do
      provider and method == Method.bank_transfer() ->
        Error.invalid("BANK_TRANSFER_PROVIDER_CODE")

      provider and not MethodFields.provider_code?(block["providerCode"]) ->
        Error.invalid("PROVIDER_CODE")

      true ->
        fields = Map.drop(block, ["providerCode" | plan_keys(method)])
        with :ok <- MethodFields.validate(fields), do: {:ok, block}
    end
  end

  defp plan_keys("PROMISSORY_NOTE"), do: ["schedule"]
  defp plan_keys(_), do: []

  defp plan("PROMISSORY_NOTE", block, amount), do: PromissoryNote.validate_plan(block, amount)
  defp plan(_, block, _), do: {:ok, block}

  defp shopping_loan_basket("SHOPPING_LOAN", items) do
    if is_list(items) and length(items) in 1..Method.shopping_loan_max_basket_items(),
      do: :ok,
      else: Error.invalid("SHOPPING_LOAN_BASKET")
  end

  defp shopping_loan_basket(_, _), do: :ok

  defp flags(body) do
    if Enum.all?(["preauth", "force3D"], &(not Map.has_key?(body, &1) or is_boolean(body[&1]))),
      do: :ok,
      else: Error.invalid("DIRECT_PAYMENT_FLAG")
  end

  defp method_block_allowed("CARD", _), do: Error.invalid("USE_WITH_CARD")

  defp method_block_allowed(_, name) do
    if name in Method.block_fields(), do: :ok, else: Error.invalid("METHOD_NOT_PAYABLE")
  end

  defp plan_fields("PROMISSORY_NOTE", fields) do
    cond do
      Map.has_key?(fields, "schedule") ->
        Error.invalid("PROMISSORY_NOTE_PLAN")

      Map.has_key?(fields, "noteCount") ->
        with {:ok, text} <- PromissoryNote.note_count(fields["noteCount"]),
             do: {:ok, Map.put(fields, "noteCount", text)}

      true ->
        {:ok, fields}
    end
  end

  defp plan_fields(_, fields), do: {:ok, fields}

  defp with_provider(_, nil, fields), do: {:ok, fields}

  defp with_provider("BANK_TRANSFER", _, _), do: Error.invalid("BANK_TRANSFER_PROVIDER_CODE")

  defp with_provider(_, code, fields) do
    if MethodFields.provider_code?(code),
      do: {:ok, Map.put(fields, "providerCode", code)},
      else: Error.invalid("PROVIDER_CODE")
  end

  defp with_plan(%{payment_method: "PROMISSORY_NOTE", plan: nil, block: block}), do: {:ok, block}

  defp with_plan(%{payment_method: "PROMISSORY_NOTE", plan: plan, block: block}) do
    if Map.has_key?(block, "noteCount"),
      do: Error.invalid("PROMISSORY_NOTE_PLAN"),
      else: {:ok, Map.merge(block, plan)}
  end

  defp with_plan(%{plan: nil, block: block}), do: {:ok, block}
  defp with_plan(_), do: Error.invalid("PROMISSORY_NOTE_PLAN")

  defp schedule_row(row) when is_map(row) and not is_struct(row) do
    Map.new(row, fn
      {:amount, value} -> {"amount", value}
      {:due_date, value} -> {"dueDate", value}
      {key, value} -> {key, value}
    end)
  end

  defp schedule_row(row), do: row

  defp basket_item(%BasketItem{} = item), do: BasketItem.to_map(item)
  defp basket_item(item), do: item

  defp boolean(request, key, value) do
    update(request, fn request ->
      if is_boolean(value),
        do: put(request, key, value),
        else: fail(request, "DIRECT_PAYMENT_FLAG")
    end)
  end

  defp text(request, key, value) do
    update(request, fn request ->
      if text?(value), do: put(request, key, value), else: fail(request, "DIRECT_PAYMENT_TEXT")
    end)
  end

  defp object(request, key, value) do
    update(request, fn request ->
      if plain_map?(value),
        do: put(request, key, value),
        else: fail(request, "DIRECT_PAYMENT_OBJECT")
    end)
  end

  defp update(%__MODULE__{error: nil} = request, fun), do: fun.(request)
  defp update(%__MODULE__{} = request, _fun), do: request

  defp put(request, _key, nil), do: request
  defp put(request, key, value), do: %{request | payload: Map.put(request.payload, key, value)}

  defp fail(request, code) do
    {:error, error} = Error.invalid(code)
    %{request | error: error}
  end

  defp text?(value), do: is_binary(value) and String.trim(value) != ""
  defp plain_map?(value), do: is_map(value) and not is_struct(value)
end
