defmodule Lunixi.Payments do
  @moduledoc "Typed checkout form and payment lifecycle methods sharing one supervised client."
  alias Lunixi.{Client, Error, Guards}

  alias Lunixi.Payment.{
    BankTransfer,
    DirectMethodPayment,
    InstallmentOptions,
    Intent,
    MarketplaceIntent,
    Method,
    MethodFields,
    OrderDetails,
    PromissoryNote,
    RefundToWallet,
    Split,
    StoreCard
  }

  @analytics_filter ~r/\A[A-Za-z][A-Za-z0-9_]{0,63}\z/

  @doc """
  Creates a checkout form intent with a persisted per-attempt idempotency key.

  The order details are required (`Lunixi.Payment.OrderDetails`): `buyer`
  (`ip` may be left out: the Lunixi form takes it from the buyer's browser),
  `billing_address` and at least one basket item; `shipping_address` when an
  item is `PHYSICAL`. A missing field returns code `ORDER_DETAILS_REQUIRED`
  with the paths in `fields` before any request.
  """
  def create_intent(client, %Intent{} = intent, key) do
    with :ok <- Intent.validate(intent),
         body = Intent.to_map(intent),
         :ok <- OrderDetails.validate(body, checkout_intent: true),
         do:
           Client.request(client, :post, "/api/v1/payments/intents",
             body: body,
             idempotency_key: key
           )
  end

  @doc """
  Creates a marketplace checkout intent (`POST /api/v1/payments/marketplace/intents`).
  `body` is a string-keyed map: the intent fields plus `sellers`
  (`[%{"subDealerId" => ..., "amountMinor" => "6000", "scenario" => ...}]`) and
  an optional `multiSellerPolicy`. The sellers' `amountMinor` values must add
  up to `amount` (`Lunixi.Payment.MarketplaceIntent.validate/1`); the
  idempotency key is required. The order details are required as on
  `create_intent/3` (`buyer.ip` may be left out; code `ORDER_DETAILS_REQUIRED`).
  """
  def create_marketplace_intent(client, body, key) do
    with {:ok, body} <- MarketplaceIntent.validate(body),
         {:ok, body} <- Lunixi.Payment.RoutingPin.field(body),
         :ok <- OrderDetails.validate(body, checkout_intent: true),
         true <- Guards.key?(key) || Error.invalid("IDEMPOTENCY_KEY_REQUIRED"),
         do:
           Client.request(client, :post, "/api/v1/payments/marketplace/intents",
             body: body,
             idempotency_key: key
           )
  end

  @doc """
  Card, bank and installment eligibility of a 6/8-digit BIN or a card number
  prefix (`POST /api/v1/bin/info`). `bin_or_pan` is 6–19 digits, otherwise code
  `BIN_OR_PAN` before any request; the value never appears in an error.
  """
  def bin_info(client, bin_or_pan) do
    if InstallmentOptions.bin_or_pan?(bin_or_pan),
      do: Client.request(client, :post, "/api/v1/bin/info", body: %{"binOrPan" => bin_or_pan}),
      else: Error.invalid("BIN_OR_PAN")
  end

  @doc """
  The installment table (`POST /api/v1/bin/installments`); with `installment`
  above 1 and a BIN the answer carries the `quoteToken` of a card payment.
  `request` is a `%Lunixi.Payment.InstallmentOptions{}` or a raw string-keyed
  body; `enabledInstallments` follows the intent rule and is sent in ascending order.
  """
  def installment_options(client, request) do
    built =
      case request do
        %InstallmentOptions{} -> InstallmentOptions.to_map(request)
        body -> InstallmentOptions.validate(body)
      end

    with {:ok, body} <- built,
         do: Client.request(client, :post, "/api/v1/bin/installments", body: body)
  end

  @doc "Card brand, family and bank reference lists (`GET /api/v1/bin/card-taxonomy`)."
  def card_taxonomy(client), do: Client.request(client, :get, "/api/v1/bin/card-taxonomy")

  @doc """
  Stores a card for a buyer (`POST /api/v1/payments/cards`). `request` is a
  `%Lunixi.Payment.StoreCard{}` or a raw body with only `card`, `cardUserKey`,
  `callbackUrl`, `currency`, `buyer` and `billingAddress`. The buyer and the
  billing address are required (no basket; code `ORDER_DETAILS_REQUIRED`).
  The idempotency key is required: reuse it when retrying. Card fields are
  never part of an error.
  """
  def store_card(client, request, key) do
    built =
      case request do
        %StoreCard{} -> StoreCard.to_map(request)
        body -> StoreCard.validate(body)
      end

    with {:ok, body} <- built,
         true <- Guards.key?(key) || Error.invalid("IDEMPOTENCY_KEY_REQUIRED"),
         do:
           Client.request(client, :post, "/api/v1/payments/cards",
             body: body,
             idempotency_key: key
           )
  end

  @doc "Stored cards of a buyer (`GET /api/v1/payments/cards?cardUserKey=`); otherwise code `CARD_USER_KEY`."
  def list_stored_cards(client, card_user_key) do
    if is_binary(card_user_key) and String.trim(card_user_key) != "" and
         byte_size(card_user_key) <= 256,
       do:
         Client.request(client, :get, "/api/v1/payments/cards",
           query: [{"cardUserKey", card_user_key}]
         ),
       else: Error.invalid("CARD_USER_KEY")
  end

  @doc "One stored card by its token (`GET /api/v1/payments/cards/{storedCardToken}`)."
  def get_stored_card(client, stored_card_token),
    do:
      with_id(stored_card_token, fn ->
        Client.request(client, :get, "/api/v1/payments/cards/" <> stored_card_token)
      end)

  @doc """
  Deactivates a stored card (`DELETE /api/v1/payments/cards/{storedCardToken}`).
  The idempotency key is required.
  """
  def deactivate_stored_card(client, stored_card_token, key) do
    if Guards.key?(key),
      do:
        with_id(stored_card_token, fn ->
          Client.request(client, :delete, "/api/v1/payments/cards/" <> stored_card_token,
            idempotency_key: key
          )
        end),
      else: Error.invalid("IDEMPOTENCY_KEY_REQUIRED")
  end

  @doc """
  Payments rescued by provider failover retries
  (`GET /api/v1/payments/analytics/failover-recovery`). Filters (keyword list
  or map, gateway names such as `from`, `to`, `range`) are sent as given;
  `nil` and empty values are left out, a non-scalar value returns code `ANALYTICS_FILTER`.
  """
  def failover_recovery_analytics(client, filters \\ []) do
    with {:ok, query} <- analytics_query(filters),
         do:
           Client.request(client, :get, "/api/v1/payments/analytics/failover-recovery",
             query: query
           )
  end

  @doc """
  Performance of one provider credential
  (`GET /api/v1/payments/analytics/provider-credentials/{credentialId}`);
  filters as in `failover_recovery_analytics/2`.
  """
  def provider_credential_analytics(client, credential_id, filters \\ []) do
    with {:ok, query} <- analytics_query(filters),
         do:
           with_id(credential_id, fn ->
             Client.request(
               client,
               :get,
               "/api/v1/payments/analytics/provider-credentials/" <> credential_id,
               query: query
             )
           end)
  end

  @doc "Reads authoritative gateway state for reconciliation."
  def get(client, id),
    do: with_id(id, fn -> Client.request(client, :get, "/api/v1/payments/" <> id) end)

  @doc "Lists payments without discarding envelope pagination metadata."
  def list(client, query \\ []),
    do: Client.request(client, :get, "/api/v1/payments", query: query)

  @doc """
  Lists the payment methods open for the account (`GET /api/v1/payments/methods`),
  optionally only `method`. `QR` is sent as `QR_CODE`; a value that is not an
  upper-case method code returns code `PAYMENT_METHOD` before any request.
  Each method carries its `blockName`, `providerSelection`,
  `providerSelectionMode` and providers with the `inputFields` of the block;
  always read the provider code from this list.
  """
  def methods(client, method \\ nil)
  def methods(client, nil), do: Client.request(client, :get, "/api/v1/payments/methods")

  def methods(client, method) do
    with {:ok, code} <- Method.normalize(method),
         do:
           Client.request(client, :get, "/api/v1/payments/methods",
             query: [{"paymentMethod", code}]
           )
  end

  @doc """
  Same as `methods/2` with the price of the sale: `amount:` (minor units) and
  `currency:` add `pricing` to a method whose fee you pass on to the buyer. Show
  `pricing.chargeAmount` and send `pricing.quoteToken` with
  `Lunixi.Payment.DirectMethodPayment.with_method_fee_quote_token/2`.
  """
  def methods(client, method, opts) do
    amount = opts[:amount]
    currency = opts[:currency]

    with {:ok, query} <- method_query(method),
         true <- Guards.money?(amount) || Error.invalid("INTEGER_MINOR_AMOUNT"),
         true <- Guards.currency?(currency) || Error.invalid("CURRENCY") do
      Client.request(client, :get, "/api/v1/payments/methods",
        query: query ++ [{"amount", amount}, {"currency", currency}]
      )
    end
  end

  defp method_query(nil), do: {:ok, []}

  defp method_query(method) do
    with {:ok, code} <- Method.normalize(method), do: {:ok, [{"paymentMethod", code}]}
  end

  @doc "Same as `methods/2`."
  def list_payment_methods(client, method \\ nil), do: methods(client, method)

  @doc "Same as `methods/3`."
  def list_payment_methods(client, method, opts), do: methods(client, method, opts)

  @doc "List reward programmes without creating a payment."
  def list_card_rewards(client, body) do
    with true <- Guards.money?(body["amount"]) || Error.invalid("INVALID_AMOUNT"),
         do: Client.request(client, :post, "/api/v1/payments/direct/rewards/options", body: body)
  end

  @doc "Query an expiring reward selection bound to this card and order."
  def query_card_rewards(client, body) do
    with true <- Guards.money?(body["amount"]) || Error.invalid("INVALID_AMOUNT"),
         do: Client.request(client, :post, "/api/v1/payments/direct/rewards/query", body: body)
  end

  @doc """
  Starts a payment with any method from the merchant server
  (`POST /api/v1/payments/direct/payment`). `request` is a
  `%Lunixi.Payment.DirectMethodPayment{}` or a raw string-keyed body; both are
  checked with `Lunixi.Payment.DirectMethodPayment.validate/1` before sending,
  the order details included (`Lunixi.Payment.OrderDetails`, code
  `ORDER_DETAILS_REQUIRED`). The idempotency key is required: reuse it when retrying the same payment.
  When the buyer must act, `data.action` says what to do (`Lunixi.Payment.ActionType`).
  """
  def direct_method_payment(client, request, key) do
    built =
      case request do
        %DirectMethodPayment{} -> DirectMethodPayment.to_map(request)
        body -> DirectMethodPayment.validate(body)
      end

    with {:ok, body} <- built,
         true <- Guards.key?(key) || Error.invalid("IDEMPOTENCY_KEY_REQUIRED"),
         do:
           Client.request(client, :post, "/api/v1/payments/direct/payment",
             body: body,
             idempotency_key: key
           )
  end

  @doc """
  Completes the open action of a payment
  (`POST /payments/{paymentId}/actions/{actionId}/confirm`). `input` is a
  string-keyed map with at least one of `"otp"` (digits, 1–16), `"consentAccepted"`
  (boolean) and `"fields"` (the values an `INPUT` action asks for). Checkout
  token fields are never sent. Repeating the same confirm returns the recorded result.
  """
  def confirm_payment_action(client, payment_id, action_id, input) do
    with {:ok, body} <- confirm_body(input),
         do:
           action(payment_id, action_id, "confirm", fn path ->
             Client.request(client, :post, path, body: body)
           end)
  end

  @doc "Sends a new one-time code (`POST /payments/{paymentId}/actions/{actionId}/resend`); confirm with the new `data.action.id`."
  def resend_payment_action(client, payment_id, action_id),
    do:
      action(payment_id, action_id, "resend", fn path ->
        Client.request(client, :post, path)
      end)

  @doc "Notes of a promissory-note payment (`GET /payments/{paymentId}/promissory-notes`)."
  def get_promissory_notes(client, payment_id),
    do:
      with_id(payment_id, fn ->
        Client.request(client, :get, "/api/v1/payments/#{payment_id}/promissory-notes")
      end)

  @doc """
  Cancels notes (`POST /payments/{paymentId}/promissory-notes/cancel`). Without
  `serial_numbers` every open note is cancelled; otherwise 1–24 serial numbers
  (`^[A-Za-z0-9-]{4,64}$`). The answer lists `cancelResults[]` per note
  (`Lunixi.Payment.PromissoryNote.cancel_results/0`).
  """
  def cancel_promissory_notes(client, payment_id, serial_numbers \\ nil, key \\ nil) do
    cond do
      is_nil(serial_numbers) ->
        cancel_notes(client, payment_id, nil, key)

      PromissoryNote.serial_numbers?(serial_numbers) ->
        cancel_notes(client, payment_id, %{"serialNumbers" => serial_numbers}, key)

      true ->
        Error.invalid("SERIAL_NUMBERS")
    end
  end

  @doc """
  The printable notes as a PDF (`GET /payments/{paymentId}/promissory-notes/document`).
  `locale` is `nil`, `"tr-TR"` or `"en-GB"`. Returns `{:ok, %Lunixi.Response{bytes: pdf}}`;
  errors are read from the JSON envelope.
  """
  def download_promissory_note_document(client, payment_id, locale \\ nil) do
    if is_nil(locale) or PromissoryNote.document_locale?(locale) do
      with_id(payment_id, fn ->
        client
        |> Client.request(:get, "/api/v1/payments/#{payment_id}/promissory-notes/document",
          query: if(locale, do: [{"locale", locale}], else: []),
          accept: "application/pdf, application/json"
        )
        |> document()
      end)
    else
      Error.invalid("DOCUMENT_LOCALE")
    end
  end

  @doc """
  Bank transfer exceptions (`GET /payments/bank-transfer/exceptions`): late,
  short and excess transfers. Filters (keyword list or map): `environment`
  (`"TEST"`/`"LIVE"`), `status` (`Lunixi.Payment.BankTransfer.exception_statuses/0`)
  and `limit` (integer 1–200). Empty filters are not sent.
  """
  def list_bank_transfer_exceptions(client, filters \\ []) do
    with {:ok, query} <- BankTransfer.exceptions_query(filters),
         do:
           Client.request(client, :get, "/api/v1/payments/bank-transfer/exceptions", query: query)
  end

  @doc "Accepts a bank transfer exception by its UUID (`POST …/exceptions/{id}/accept`); `data` is the exception or `nil`."
  def accept_bank_transfer_exception(client, exception_id),
    do: exception_decision(client, exception_id, "accept")

  @doc "Reports that the money of an exception was refunded from your own bank (`POST …/exceptions/{id}/refunded`)."
  def mark_bank_transfer_exception_refunded(client, exception_id),
    do: exception_decision(client, exception_id, "refunded")

  @doc "Captures the remaining authorization without an amount field."
  def capture_remaining(client, id, key), do: send_mutation(client, "capture", id, %{}, nil, key)
  @doc "Refunds the remaining balance without an amount field."
  def refund_remaining(client, id, reason, key),
    do: send_mutation(client, "refund", id, %{}, reason, key)

  @doc "Captures a positive minor-unit string amount; nil is invalid."
  def capture(client, id, amount, key), do: mutation(client, "capture", id, amount, nil, key)
  @doc "Refunds a positive minor-unit string amount; nil is invalid."
  def refund(client, id, amount, reason, key),
    do: mutation(client, "refund", id, amount, reason, key)

  @doc """
  Refunds a captured LIVE payment to the buyer's wallet in your wallet program
  instead of the card (`POST /api/v1/payments/{id}/refund-to-wallet`,
  permission `payment:refund-to-wallet`, signed; the idempotency key is
  required, as for `refund/5`).

  `request` (a map, or `nil`) takes only `Lunixi.Payment.RefundToWallet.fields/0`:
  `amount` (positive minor-unit string; leave it out to refund the remaining
  refundable amount), `reason`, `programId` (leave it out when you run a
  single program) and `customerId` (your own id of the buyer, a STRONG match;
  without it only the phone recorded on the order is tried, a WEAK match).
  When no wallet user is found the refund goes to the card. Marketplace /
  split payments are refused. Any other field returns
  `REFUND_TO_WALLET_FIELD` before sending; an empty request sends no body. A
  payment paid WITH the wallet is refunded with `refund/5` and only in full
  (`Lunixi.Payment.RefundToWallet.wallet_partial_refund_unsupported/0`). The
  answer is the payment, as `refund/5` returns it.
  """
  def refund_to_wallet(client, id, request, key) do
    with_id(id, fn ->
      with {:ok, body} <- RefundToWallet.body(request, RefundToWallet.fields()),
           true <- Guards.key?(key) || Error.invalid("IDEMPOTENCY_KEY_REQUIRED") do
        Client.request(client, :post, "/api/v1/payments/#{id}/refund-to-wallet",
          body: if(body == %{}, do: nil, else: body),
          idempotency_key: key
        )
      end
    end)
  end

  @doc """
  Read-only: can `refund_to_wallet/4` be offered for this payment, to whom
  (masked) and how strong is the match
  (`POST /api/v1/payments/{id}/refund-to-wallet/eligibility`, same
  permission, signed, no idempotency key; a POST keeps `customerId` out of
  URLs and logs). `request` takes only
  `Lunixi.Payment.RefundToWallet.eligibility_fields/0` (`customerId`,
  `programId`); an empty request sends `{}`. The answer's `data`:
  `eligible`, `matchedBy` (`Lunixi.Payment.RefundToWalletMatchedBy`),
  `matchStrength` (`Lunixi.Payment.RefundToWalletMatchStrength`),
  `maskedTarget`, `defaultDestination` (always `CARD`) and `reason`
  (`Lunixi.Payment.RefundToWalletEligibilityReason`). Nothing moves until
  `refund_to_wallet/4` is called.
  """
  def refund_to_wallet_eligibility(client, id, request \\ %{}) do
    with_id(id, fn ->
      with {:ok, body} <- RefundToWallet.body(request, RefundToWallet.eligibility_fields()) do
        Client.request(client, :post, "/api/v1/payments/#{id}/refund-to-wallet/eligibility",
          body: body
        )
      end
    end)
  end

  @doc """
  Releases an authorization; this is not a captured payment refund. On a
  `PROCESSING` payment with an open request waiting for the buyer (Request
  to Pay, bank transfer instruction, QR) the same call cancels the request;
  the answer's `code` is a `Lunixi.Payment.PendingActionCode` value.
  """
  def void(client, id, key),
    do:
      with_id(id, fn ->
        Client.request(client, :post, "/api/v1/payments/#{id}/void", idempotency_key: key)
      end)

  defp mutation(client, action, id, amount, reason, key) do
    if Guards.money?(amount) do
      send_mutation(client, action, id, %{"amount" => amount}, reason, key)
    else
      Error.invalid("MUTATION_AMOUNT_OR_REASON")
    end
  end

  defp send_mutation(client, action, id, amounts, reason, key) do
    if is_nil(reason) or (is_binary(reason) and byte_size(reason) <= 500) do
      body = Map.merge(%{"paymentIntentId" => id}, amounts) |> optional("reason", reason)

      with_id(id, fn ->
        Client.request(client, :post, "/api/v1/payments/#{id}/#{action}",
          body: body,
          idempotency_key: key
        )
      end)
    else
      Error.invalid("MUTATION_AMOUNT_OR_REASON")
    end
  end

  @doc """
  Starts/continues split payment; pending HTTP 400 remains an explicitly unpaid response.

  The body carries only `Lunixi.Payment.Split.fields/0` (code `SPLIT_FIELD`).
  A card leg carries no method block. A non-card leg carries only its own
  `mobileBilling`, `wallet` or `promissoryNote` block with a `providerCode`;
  other methods cannot be legs (code `SPLIT_LEG_BLOCK`). The order details
  are required: `buyer`, `billingAddress`, `basketItems` (maps or
  `%Lunixi.Payment.BasketItem{}` structs) and `shippingAddress` for a
  `PHYSICAL` item (code `ORDER_DETAILS_REQUIRED`).
  """
  def split(client, body, key) when is_map(body) and not is_struct(body) do
    legs = Map.get(body, "legs")

    valid =
      Guards.money?(body["totalAmount"]) and Guards.currency?(body["currency"]) and
        is_binary(body["ownerRef"]) and body["ownerRef"] != "" and is_list(legs) and
        length(legs) in 1..5

    cond do
      not Enum.all?(Map.keys(body), &(&1 in Split.fields())) ->
        Error.invalid("SPLIT_FIELD")

      valid and Enum.all?(legs, &(is_map(&1) and Guards.money?(&1["amount"]))) and
          Enum.sum(Enum.map(legs, &String.to_integer(&1["amount"]))) ==
            String.to_integer(body["totalAmount"]) ->
        body = Split.with_basket_maps(body)

        with :ok <- split_leg_blocks(legs),
             :ok <- OrderDetails.validate(body),
             do:
               Client.request(client, :post, "/api/v1/payments/split",
                 body: body,
                 idempotency_key: key
               )

      true ->
        Error.invalid("SPLIT_AMOUNT_OR_LEGS")
    end
  end

  def split(_, _, _), do: Error.invalid("SPLIT_OBJECT")
  @doc "Reads aggregate split/leg state; check final capture and balance before fulfillment."
  def get_split(client, id),
    do: with_id(id, fn -> Client.request(client, :get, "/api/v1/payments/split/" <> id) end)

  @doc """
  Lists split payments, newest first (`GET /payments/split`). Filters (keyword
  list or map, gateway names): `status` and `currency` (a value or a list),
  `createdFrom`, `createdTo` (ISO 8601), `orderId`, `ownerRef`, `limit` (1–100)
  and `after` (`pageInfo.endCursor`). Invalid filters return code `SPLIT_LIST_FILTER`.
  """
  def list_splits(client, filters \\ []) do
    with {:ok, query} <- Split.list_query(filters),
         do: Client.request(client, :get, "/api/v1/payments/split", query: query)
  end

  @doc "Requests allocation of a split refund; partial/uncertain outcomes require reconciliation."
  def refund_split(client, id, amount, reason, key) do
    if Guards.money?(amount) and
         (is_nil(reason) or (is_binary(reason) and byte_size(reason) <= 500)) do
      with_id(id, fn ->
        Client.request(client, :post, "/api/v1/payments/split/#{id}/refund",
          body: optional(%{"amount" => amount}, "reason", reason),
          idempotency_key: key
        )
      end)
    else
      Error.invalid("SPLIT_REFUND_AMOUNT")
    end
  end

  defp split_leg_blocks(legs) do
    Enum.reduce_while(legs, :ok, fn leg, :ok ->
      case Split.leg_blocks(leg) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp confirm_body(input) when is_map(input) and not is_struct(input) do
    body = input |> Enum.reject(fn {_, value} -> is_nil(value) end) |> Map.new()
    otp = body["otp"]

    cond do
      not Enum.all?(Map.keys(input), &(&1 in Method.confirm_fields())) ->
        Error.invalid("CONFIRM_FIELD")

      body == %{} ->
        Error.invalid("CONFIRM_EMPTY")

      not is_nil(otp) and not (is_binary(otp) and Regex.match?(~r/\A[0-9]{1,16}\z/, otp)) ->
        Error.invalid("OTP")

      Map.has_key?(body, "consentAccepted") and not is_boolean(body["consentAccepted"]) ->
        Error.invalid("CONSENT_ACCEPTED")

      Map.has_key?(body, "fields") ->
        with :ok <- MethodFields.validate(body["fields"]), do: {:ok, body}

      true ->
        {:ok, body}
    end
  end

  defp confirm_body(_), do: Error.invalid("CONFIRM_OBJECT")

  defp action(payment_id, action_id, operation, fun) do
    if Guards.id?(payment_id) and Guards.id?(action_id),
      do: fun.("/api/v1/payments/#{payment_id}/actions/#{action_id}/#{operation}"),
      else: Error.invalid("RESOURCE_ID")
  end

  defp cancel_notes(client, payment_id, body, key) do
    with_id(payment_id, fn ->
      Client.request(client, :post, "/api/v1/payments/#{payment_id}/promissory-notes/cancel",
        body: body,
        idempotency_key: key
      )
    end)
  end

  defp document({:ok, %Lunixi.Response{content_type: type, bytes: bytes}} = result)
       when is_binary(type) and byte_size(bytes) > 0 do
    if String.starts_with?(String.downcase(type), "application/pdf"),
      do: result,
      else: {:error, %Error{kind: :response, code: "DOCUMENT_CONTENT_TYPE"}}
  end

  defp document({:ok, _}), do: {:error, %Error{kind: :response, code: "DOCUMENT_CONTENT_TYPE"}}
  defp document(error), do: error

  defp exception_decision(client, exception_id, decision) do
    if BankTransfer.exception_id?(exception_id),
      do:
        Client.request(
          client,
          :post,
          "/api/v1/payments/bank-transfer/exceptions/#{exception_id}/#{decision}"
        ),
      else: Error.invalid("BANK_TRANSFER_EXCEPTION_ID")
  end

  defp analytics_query(filters) when is_list(filters) or is_map(filters) do
    filters
    |> Enum.map(fn {key, value} -> {to_string(key), value} end)
    |> Enum.reject(fn {_, value} -> value in [nil, ""] end)
    |> Enum.reduce_while({:ok, []}, fn {key, value}, {:ok, query} ->
      case analytics_value(value) do
        {:ok, text} when is_binary(text) ->
          if Regex.match?(@analytics_filter, key),
            do: {:cont, {:ok, query ++ [{key, text}]}},
            else: {:halt, Error.invalid("ANALYTICS_FILTER")}

        _ ->
          {:halt, Error.invalid("ANALYTICS_FILTER")}
      end
    end)
  rescue
    _ -> Error.invalid("ANALYTICS_FILTER")
  end

  defp analytics_query(_), do: Error.invalid("ANALYTICS_FILTER")

  defp analytics_value(value) when is_binary(value) and byte_size(value) <= 256, do: {:ok, value}
  defp analytics_value(value) when is_integer(value), do: {:ok, Integer.to_string(value)}
  defp analytics_value(value) when is_boolean(value), do: {:ok, to_string(value)}
  defp analytics_value(%DateTime{} = value), do: {:ok, DateTime.to_iso8601(value)}
  defp analytics_value(%Date{} = value), do: {:ok, Date.to_iso8601(value)}
  defp analytics_value(_), do: :error

  defp optional(map, _key, nil), do: map
  defp optional(map, key, value), do: Map.put(map, key, value)
  defp with_id(id, fun), do: if(Guards.id?(id), do: fun.(), else: Error.invalid("RESOURCE_ID"))
end
