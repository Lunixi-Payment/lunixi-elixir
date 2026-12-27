defmodule Lunixi.Payment.Method do
  @moduledoc """
  Public payment method codes (`paymentMethod`) and the body fields of
  `POST /api/v1/payments/direct/payment`.

  Every code has a function returning it, e.g. `Lunixi.Payment.Method.bank_transfer/0`
  returns `"BANK_TRANSFER"`. `QR` is accepted as an alias of `QR_CODE`.

  The provider code of a method is always read from
  `Lunixi.Payments.list_payment_methods/2`; it is never a fixed value.
  """

  @codes ~w(CARD BNPL SHOPPING_LOAN PROMISSORY_NOTE MEAL_CARD GIFT_CARD CASH CASH_ON_DELIVERY WALLET BANK_TRANSFER OPEN_BANKING MOBILE_BILLING QR_CODE CRYPTO OTHER)
  @aliases %{"QR" => "QR_CODE"}
  @code_pattern ~r/\A[A-Z][A-Z0-9_]{0,31}\z/

  @fields_without_blocks ~w(paymentMethod amount currency orderId paymentChannel paymentGroup callbackUrl locale description customerId preauth buyer shippingAddress billingAddress basketItems card installment installmentQuoteToken force3D cardRewardSelection methodFeeQuoteToken routing metadata)
  @block_fields ~w(mobileBilling wallet promissoryNote mealCard openBanking shoppingLoan bankTransfer)
  @card_only_fields ~w(card installment installmentQuoteToken force3D cardRewardSelection)
  @confirm_fields ~w(otp consentAccepted fields)
  @split_leg_block_fields ~w(mobileBilling wallet promissoryNote)
  @shopping_loan_max_basket_items 100

  for code <- @codes do
    @doc "`#{code}`."
    @spec unquote(code |> String.downcase() |> String.to_atom())() :: String.t()
    def unquote(code |> String.downcase() |> String.to_atom())(), do: unquote(code)
  end

  @doc "All method codes known to this SDK version."
  @spec all() :: [String.t()]
  def all, do: @codes

  @doc """
  Method blocks accepted besides `card`. The block of the chosen method is
  required; a block for another method is rejected.
  """
  @spec block_fields() :: [String.t()]
  def block_fields, do: @block_fields

  @doc "Body fields of `POST /api/v1/payments/direct/payment` (order, card, option fields and method blocks)."
  @spec direct_payment_fields() :: [String.t()]
  def direct_payment_fields, do: @fields_without_blocks ++ @block_fields

  @doc "Fields that belong to a card payment only."
  @spec card_only_fields() :: [String.t()]
  def card_only_fields, do: @card_only_fields

  @doc "Body fields of `POST /payments/{paymentId}/actions/{actionId}/confirm` sent by a merchant server."
  @spec confirm_fields() :: [String.t()]
  def confirm_fields, do: @confirm_fields

  @doc "Method blocks a non-card split payment leg can carry."
  @spec split_leg_block_fields() :: [String.t()]
  def split_leg_block_fields, do: @split_leg_block_fields

  @doc "Most basket items a shopping-loan payment can carry (the basket is required)."
  @spec shopping_loan_max_basket_items() :: pos_integer()
  def shopping_loan_max_basket_items, do: @shopping_loan_max_basket_items

  @doc """
  Canonical method code: `{:ok, code}`, with `QR` returned as `QR_CODE`.
  A value that is not an upper-case method code returns code `PAYMENT_METHOD`.
  """
  @spec normalize(term()) :: {:ok, String.t()} | {:error, Lunixi.Error.t()}
  def normalize(value) do
    if is_binary(value) and Regex.match?(@code_pattern, value),
      do: {:ok, Map.get(@aliases, value, value)},
      else: Lunixi.Error.invalid("PAYMENT_METHOD")
  end

  @doc "Block name of a method in the request body: the camelCase code (`BANK_TRANSFER` → `bankTransfer`)."
  @spec block_name(String.t()) :: {:ok, String.t()} | {:error, Lunixi.Error.t()}
  def block_name(method) do
    with {:ok, code} <- normalize(method) do
      [first | rest] = code |> String.downcase() |> String.split("_")
      {:ok, first <> Enum.map_join(rest, &String.capitalize/1)}
    end
  end

  @doc false
  # A buyer fee quote token (`pricing.quoteToken`).
  def fee_quote_token?(value),
    do: is_binary(value) and String.trim(value) != "" and String.length(value) <= 2048
end

defmodule Lunixi.Payment.ActionType do
  @moduledoc "What the buyer must do when a payment response carries `action` (`action.type`)."
  @values ~w(OTP REDIRECT DISPLAY APP_APPROVAL INPUT)

  for value <- @values do
    @doc "`#{value}`."
    @spec unquote(value |> String.downcase() |> String.to_atom())() :: String.t()
    def unquote(value |> String.downcase() |> String.to_atom())(), do: unquote(value)
  end

  @doc "All action types."
  @spec all() :: [String.t()]
  def all, do: @values
end

defmodule Lunixi.Payment.PendingActionCode do
  @moduledoc """
  The envelope `code` of `Lunixi.Payments.void/3` on a `PROCESSING` payment
  with an open request waiting for the buyer (Request to Pay approval, bank
  transfer instruction, QR): the request is cancelled through the shared
  cancellation. `cancelled` — closed, no money moved, the payment is
  `FAILED`; `already_completed` — the buyer paid during the cancellation, the
  payment is `CAPTURED`; `not_cancellable` — the provider does not withdraw
  the request now (the buyer can reject it); `cancel_unconfirmed` — the
  result is being verified, the payment is `NEEDS_RECONCILIATION`;
  `not_open` / `busy` — nothing open / being processed, try again in a few
  seconds. Follow the final result with `Lunixi.Payments.get/2` or the
  webhook.
  """
  @codes [
    cancelled: "payment.pending_action.cancelled",
    already_completed: "payment.pending_action.already_completed",
    not_cancellable: "payment.pending_action.not_cancellable",
    cancel_unconfirmed: "payment.pending_action.cancel_unconfirmed",
    not_open: "payment.pending_action.not_open",
    busy: "payment.pending_action.busy"
  ]

  for {name, code} <- @codes do
    @doc "`#{code}`."
    @spec unquote(name)() :: String.t()
    def unquote(name)(), do: unquote(code)
  end

  @doc "All codes."
  @spec all() :: [String.t()]
  def all, do: Keyword.values(@codes)
end

defmodule Lunixi.Payment.ProviderSelection do
  @moduledoc """
  `providerSelection` of a method in `Lunixi.Payments.list_payment_methods/2`:
  `ROUTED` (card routing picks the provider), `OPTIONAL` (`providerCode` may be
  omitted) or `REQUIRED` (`providerCode` must be sent).
  """
  @values ~w(ROUTED OPTIONAL REQUIRED)

  for value <- @values do
    @doc "`#{value}`."
    @spec unquote(value |> String.downcase() |> String.to_atom())() :: String.t()
    def unquote(value |> String.downcase() |> String.to_atom())(), do: unquote(value)
  end

  @doc "All provider selection values."
  @spec all() :: [String.t()]
  def all, do: @values
end

defmodule Lunixi.Payment.ProviderSelectionMode do
  @moduledoc """
  `providerSelectionMode` of a method in `Lunixi.Payments.list_payment_methods/2`:
  `BUYER` (the buyer picks the brand) or `PLATFORM` (the platform picks a
  connected provider when `providerCode` is omitted).
  """
  @values ~w(BUYER PLATFORM)

  for value <- @values do
    @doc "`#{value}`."
    @spec unquote(value |> String.downcase() |> String.to_atom())() :: String.t()
    def unquote(value |> String.downcase() |> String.to_atom())(), do: unquote(value)
  end

  @doc "All provider selection modes."
  @spec all() :: [String.t()]
  def all, do: @values
end
