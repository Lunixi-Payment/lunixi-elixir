defmodule Lunixi.PhysicalPos.OutcomeUnknownError do
  @moduledoc """
  The outcome of a payment write (start, reversal, cancel) is unknown: the
  payment may or may not exist.

  Returned when an attempt got no HTTP answer (also while the answer was
  read), a 2xx without a readable payment, or a 5xx that does not say "not
  started" (`Lunixi.PhysicalPos.Values.not_started_codes/0`), and then for
  the whole call, whatever a later attempt answered (a 429 or 409 included).

  Call again with the same `idempotency_key` (safe: an existing payment comes
  back with `replayed: true`), or look it up with
  `Lunixi.PhysicalPos.list_payments(client, merchantReference: ...)`. A new key
  can start a second payment. `status` / `code` / `request_id` are the last
  HTTP answer's (0 / nil when there was none), `cause` is the last error and
  `attempts` the number of attempts made.
  """
  defexception kind: :outcome_unknown,
               code: nil,
               status: 0,
               request_id: nil,
               idempotency_key: nil,
               attempts: nil,
               retry_after: nil,
               cause: nil

  @type t :: %__MODULE__{}

  @impl true
  def message(%__MODULE__{attempts: attempts}),
    do:
      "lunixi: physical POS payment outcome unknown after #{attempts || 1} attempt(s); " <>
        "call again with the same Idempotency-Key"
end

defmodule Lunixi.PhysicalPos.CardDataRejectedError do
  @moduledoc """
  The request carried card data (`physical_pos.payment.card_data_rejected`).

  The card is read on the device; card numbers, expiry dates, security codes
  and track data are never sent. The SDK returns this error before anything
  is sent (`kind: :invalid`, `status: 0`) for a field that looks like card
  data (`pan`, `cardNumber`, `cvv`, `expiry` …) or a card number in
  `merchantReference`, an item name / tax group or a free-text filter; the
  gateway returns it too (`kind: :api`). `field` is the path of the field
  (`items[1].cvv`), never its value.
  """
  defexception kind: :invalid,
               code: "physical_pos.payment.card_data_rejected",
               status: 0,
               request_id: nil,
               idempotency_key: nil,
               field: nil

  @type t :: %__MODULE__{}

  @doc false
  def code, do: "physical_pos.payment.card_data_rejected"

  @impl true
  def message(%__MODULE__{field: field}),
    do: "lunixi: physical POS request must not contain card data (field #{field || "unknown"})"
end

defmodule Lunixi.PhysicalPos.RateLimitError do
  @moduledoc """
  HTTP 429 on a physical POS call (payment writes are limited per API key).
  `retry_after` is the `Retry-After` header in seconds, or
  `details.retryAfterSeconds` when the header is missing.
  """
  defexception kind: :api,
               code: nil,
               status: 429,
               request_id: nil,
               idempotency_key: nil,
               retry_after: nil

  @type t :: %__MODULE__{}

  @impl true
  def message(%__MODULE__{code: code, retry_after: retry_after}),
    do:
      "lunixi: physical POS rate limited (#{code || "RATE_LIMITED"}, retry after #{retry_after || "?"}s)"
end

defmodule Lunixi.PhysicalPos.VoidAfterSettlementError do
  @moduledoc """
  HTTP 409 `physical_pos.payment.void_after_settlement`: the payment is already
  in a device end-of-day, so it can no longer be voided. Return the amount
  with a `REFUND` reversal on the same payment (with a new idempotency key).
  `allowed_operation` is `details.allowedOperation` (`"REFUND"`).
  """
  defexception kind: :api,
               code: "physical_pos.payment.void_after_settlement",
               status: 409,
               request_id: nil,
               idempotency_key: nil,
               allowed_operation: nil

  @type t :: %__MODULE__{}

  @doc false
  def code, do: "physical_pos.payment.void_after_settlement"

  @impl true
  def message(%__MODULE__{allowed_operation: operation}),
    do: "lunixi: physical POS payment is in an end-of-day; use #{operation || "REFUND"}"
end
