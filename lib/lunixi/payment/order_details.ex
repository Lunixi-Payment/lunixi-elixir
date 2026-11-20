defmodule Lunixi.Payment.OrderDetails do
  @moduledoc """
  Order details every payment endpoint requires: the buyer, the billing
  address and at least one basket item; a basket with a `PHYSICAL` item also
  requires the shipping address. Payment providers do not start a payment
  without them.

  `buyer` takes `name`, `surname`, `identityNumber` (Turkish ID or passport
  number), `email` (ASCII), `gsmNumber`, `city`, `country`, `zipCode` and `ip`
  (the buyer's browser IP, IPv4 or IPv6). The checkout intents
  (`Lunixi.Payments.create_intent/3`, `Lunixi.Payments.create_marketplace_intent/3`,
  `Lunixi.Marketplace.create_checkout_intent/5`) may leave `ip` out: the
  Lunixi form takes it from the buyer's browser; a given `ip` is still sent.
  `billingAddress` and `shippingAddress` take `contactName`, `address`,
  `city`, `country` and `zipCode`; each `basketItems` entry `id`, `name`,
  `category1`, `itemType` and `price`.

  The SDK checks this before sending and returns
  `{:error, %Lunixi.Error{kind: :invalid, code: "ORDER_DETAILS_REQUIRED", fields: paths}}`
  with every missing path (`buyer`, `buyer.email`, `basketItems.0.category1`,
  `shippingAddress` …). The gateway refuses a missing field with
  `payment.order.field_required` and an invalid one with
  `payment.order.field_invalid` (`error_codes/0`); `details.field` is the
  dotted path of the first failing field, `details.reason` the reason
  (`reasons/0`) and `details.fields` every field failing for the same reason,
  available as `Lunixi.Error.fields`.

  Bodies are maps with the gateway's camelCase names; string and atom keys
  are accepted, basket items may be `%Lunixi.Payment.BasketItem{}` structs.
  """
  alias Lunixi.Payment.{BasketItem, Intent}

  @required_fields ~w(buyer billingAddress basketItems)
  @buyer_required_fields ~w(name surname identityNumber email gsmNumber city country zipCode ip)
  @checkout_intent_buyer_optional_fields ~w(ip)
  @address_required_fields ~w(contactName address city country zipCode)
  @basket_item_required_fields ~w(id name category1 itemType price)
  @error_codes %{
    field_required: "payment.order.field_required",
    field_invalid: "payment.order.field_invalid"
  }
  @reasons %{
    required: "required",
    required_when_physical: "required_when_physical",
    invalid_type: "invalid_type",
    invalid_format: "invalid_format",
    too_long: "too_long",
    too_few_items: "too_few_items"
  }

  @type option :: {:basket, boolean()} | {:checkout_intent, boolean()}

  @doc "Order objects required on every payment endpoint: `buyer`, `billingAddress`, `basketItems`."
  @spec required_fields() :: [String.t()]
  def required_fields, do: @required_fields

  @doc "`buyer` fields that must be non-empty strings."
  @spec buyer_required_fields() :: [String.t()]
  def buyer_required_fields, do: @buyer_required_fields

  @doc "`buyer` fields a checkout intent may leave out (`ip`): the Lunixi form takes it from the browser."
  @spec checkout_intent_buyer_optional_fields() :: [String.t()]
  def checkout_intent_buyer_optional_fields, do: @checkout_intent_buyer_optional_fields

  @doc "Fields of `billingAddress` and `shippingAddress` that must be non-empty strings."
  @spec address_required_fields() :: [String.t()]
  def address_required_fields, do: @address_required_fields

  @doc "Fields of each `basketItems` entry the gateway requires."
  @spec basket_item_required_fields() :: [String.t()]
  def basket_item_required_fields, do: @basket_item_required_fields

  @doc """
  Gateway error codes of a missing or invalid order field:
  `:field_required` (`payment.order.field_required`) and `:field_invalid`
  (`payment.order.field_invalid`).
  """
  @spec error_codes() :: %{atom() => String.t()}
  def error_codes, do: @error_codes

  @doc """
  `details.reason` values of an order field error: `:required`,
  `:required_when_physical`, `:invalid_type`, `:invalid_format`, `:too_long`,
  `:too_few_items`.
  """
  @spec reasons() :: %{atom() => String.t()}
  def reasons, do: @reasons

  @doc """
  Paths of the missing order fields of a payment body, in the gateway's
  format; `[]` means the order details are complete. `body` is a map (or a
  keyword list, or a `%Lunixi.Payment.Intent{}`).

  Options: `basket: false` checks the buyer and billing address only (card
  storage, wallet card top-up); `checkout_intent: true` does not require
  `checkout_intent_buyer_optional_fields/0`.
  """
  @spec missing(map() | keyword() | Intent.t(), [option()]) :: [String.t()]
  def missing(body, options \\ []) do
    body = plain(body)

    buyer_fields =
      if Keyword.get(options, :checkout_intent, false),
        do: @buyer_required_fields -- @checkout_intent_buyer_optional_fields,
        else: @buyer_required_fields

    parties =
      object_paths(field(body, "buyer"), buyer_fields, "buyer") ++
        object_paths(field(body, "billingAddress"), @address_required_fields, "billingAddress")

    if Keyword.get(options, :basket, true),
      do: parties ++ basket_paths(field(body, "basketItems"), field(body, "shippingAddress")),
      else: parties
  end

  @doc """
  `:ok` when the order details of `body` are complete, otherwise
  `{:error, %Lunixi.Error{kind: :invalid, code: "ORDER_DETAILS_REQUIRED", fields: paths}}`
  (options as in `missing/2`).
  """
  @spec validate(map() | keyword() | Intent.t(), [option()]) :: :ok | {:error, Lunixi.Error.t()}
  def validate(body, options \\ []) do
    case missing(body, options) do
      [] -> :ok
      paths -> Lunixi.Error.invalid("ORDER_DETAILS_REQUIRED", paths)
    end
  end

  defp basket_paths(items, shipping) do
    case items do
      [_ | _] ->
        indexed = items |> Enum.map(&item/1) |> Enum.with_index()
        physical = Enum.any?(indexed, fn {entry, _} -> physical?(entry) end)
        Enum.flat_map(indexed, &item_paths/1) ++ shipping_paths(shipping, physical)

      _ ->
        ["basketItems"]
    end
  end

  defp item_paths({entry, index}) when is_map(entry) do
    for name <- @basket_item_required_fields,
        blank?(field(entry, name)),
        do: "basketItems.#{index}.#{name}"
  end

  defp item_paths({_, index}), do: ["basketItems.#{index}"]

  defp shipping_paths(nil, true), do: ["shippingAddress"]
  defp shipping_paths(nil, false), do: []

  defp shipping_paths(shipping, _physical),
    do: object_paths(shipping, @address_required_fields, "shippingAddress")

  defp object_paths(value, names, path) when is_map(value) and not is_struct(value) do
    for name <- names, not filled?(field(value, name)), do: "#{path}.#{name}"
  end

  defp object_paths(_, _, path), do: [path]

  defp physical?(entry), do: is_map(entry) and field(entry, "itemType") == "PHYSICAL"

  defp plain(%Intent{} = intent), do: Intent.to_map(intent)
  defp plain(body) when is_map(body) and not is_struct(body), do: body

  defp plain(body) when is_list(body),
    do: if(Keyword.keyword?(body), do: Map.new(body), else: %{})

  defp plain(_), do: %{}

  defp item(%BasketItem{} = entry), do: BasketItem.to_map(entry)
  defp item(entry) when is_map(entry) and not is_struct(entry), do: entry
  defp item(_), do: nil

  # The gateway's camelCase name, given as a string or an atom key.
  defp field(map, name) do
    case Map.fetch(map, name) do
      {:ok, value} -> value
      :error -> Map.get(map, String.to_atom(name))
    end
  end

  defp filled?(value), do: is_binary(value) and String.trim(value) != ""
  defp blank?(value), do: is_nil(value) or (is_binary(value) and String.trim(value) == "")
end
