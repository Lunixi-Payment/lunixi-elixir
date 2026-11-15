defmodule Lunixi.PhysicalPos do
  @moduledoc """
  Physical POS: payments on your card terminals, transactions, reports,
  end-of-day runs and results (`/api/v1/physical-pos`, product PHYSICAL_POS).

  Every call is signed with your API key; the key decides the environment (a
  TEST key can read, but every payment write is 403
  `physical_pos.environment.test_key_read_only`). Payment writes need the
  `physical_pos:payments` scope; reads need `physical_pos:view` or
  `physical_pos:payments`.

  Bodies and filters are maps or keyword lists with the gateway's camelCase
  field names (`"amountMinor"` or `:amountMinor`). Money is a minor-unit
  string (`"4500"`); counts and rates are integers. The field and filter lists
  are closed (`Lunixi.PhysicalPos.Values`): an unknown field, a missing
  required field or a wrong type returns `{:error, %Lunixi.Error{kind: :invalid}}`
  (`PHYSICAL_POS_FIELD`, `PHYSICAL_POS_REQUIRED`, `PHYSICAL_POS_VALUE`,
  `PHYSICAL_POS_FILTER`, `MONEY_STRING`, `RESOURCE_ID`) before anything is
  sent. A field left out is not sent; `nil` is sent as null only where the
  gateway accepts a clear, and `""` is left out of an optional field.

  Card data is never sent: the card is read on the device. A field that looks
  like card data (`pan`, `cardNumber`, `cvv`, `expiry` …), or a card number in
  `merchantReference`, an item name / tax group or a free-text filter, returns
  `{:error, %Lunixi.PhysicalPos.CardDataRejectedError{field: path}}` before
  anything is sent.

  A payment write is asynchronous: the answer means "accepted", not "paid".
  Follow the outcome with the `physical_pos.payment.*` webhooks
  (`parse_webhook_event/3`) or `get_payment/2`. Resolving a payment under
  manual review is done in the panel only.

  ## Idempotency

  Store the key first, then call:

      key = Lunixi.PhysicalPos.new_idempotency_key()
      :ok = Orders.save_pos_key(order, key)

      case Lunixi.PhysicalPos.create_payment(MyApp.Lunixi, request, key) do
        {:ok, %Lunixi.PhysicalPos.PaymentWriteResult{payment: payment}} -> {:accepted, payment}
        {:error, %Lunixi.PhysicalPos.OutcomeUnknownError{}} -> :call_again_later_with_the_same_key
        {:error, error} -> {:refused, error}
      end

  The key is 8–200 printable ASCII characters without spaces and is sent
  exactly as given. A new key for the same payment can charge the card twice.
  For a `SALE`, also send `merchantReference` with
  `allowDuplicateReference: false`: the gateway then refuses a second sale
  while one with that reference is unresolved
  (`physical_pos.payment.previous_outcome_unknown`).

  Payment writes are not retried by the client's transient retry; they make
  their own `1 + max_retries` attempts with the same key and body. Errors of
  answered requests: `Lunixi.PhysicalPos.RateLimitError` (429, with
  `retry_after`), `Lunixi.PhysicalPos.VoidAfterSettlementError` (409, use a
  `REFUND`), `Lunixi.PhysicalPos.CardDataRejectedError`, otherwise
  `%Lunixi.Error{kind: :api}`.
  """

  alias Lunixi.PhysicalPos.{Page, PaymentWriteResult, Request, Webhook, WriteResult}

  @typedoc "A body or filter map (string or atom keys) or keyword list."
  @type fields :: map() | keyword()
  @type error ::
          Lunixi.Error.t()
          | Lunixi.PhysicalPos.OutcomeUnknownError.t()
          | Lunixi.PhysicalPos.CardDataRejectedError.t()
          | Lunixi.PhysicalPos.RateLimitError.t()
          | Lunixi.PhysicalPos.VoidAfterSettlementError.t()

  @doc "A new `Idempotency-Key` (UUID v4). Store it with your order before you call."
  @spec new_idempotency_key() :: String.t()
  def new_idempotency_key, do: Request.new_idempotency_key()

  @doc """
  Starts a payment on a device (`POST /payments`): `operation` `SALE`,
  `PREAUTH_OPEN` or `REFUND_UNMATCHED`; `target` is exactly one of
  `%{"deviceId" => ...}`, `%{"vendorCode" => ..., "serialNumber" => ...}` or
  `%{"externalRef" => ...}`; `amountMinor` and `currency` are required. Sale
  items (`items`) carry `lineNo`, `name`, `quantityMilli`, `unitCode`,
  `unitPriceMinor`, `taxGroupCode`, `lineTotalMinor` and an optional
  `barcode`.

  `instrument` is `CARD` (default) or a provider-collected card such as
  `MEAL_CARD`; for those send `interaction` (`INSTRUMENT_READ`: the device
  reads the card, `CODE_DISPLAY`: the device shows the provider's QR / short
  code) and, when the terminal has several provider rows,
  `terminalProviderId` (a `Lunixi.PhysicalPosManagement.list_terminal_providers/3`
  row id). Leave both out for `CARD`.

  `key` is required. Returns `{:ok, %Lunixi.PhysicalPos.PaymentWriteResult{}}`:
  `status_code` 202 with `paymentStatus: NOT_STARTED` for a new payment, 200
  with `replayed: true` when the same key and body were sent before.
  `{:error, %Lunixi.PhysicalPos.OutcomeUnknownError{}}` when the outcome is
  unknown: call again with the same key.
  """
  @spec create_payment(GenServer.server(), fields(), String.t()) ::
          {:ok, PaymentWriteResult.t()} | {:error, error()}
  def create_payment(client, request, key) do
    with {:ok, key} <- Request.required_idempotency_key(key),
         {:ok, body} <- Request.body(request, :create_payment),
         do: Request.payment_write(client, "/payments", body, key)
  end

  @doc """
  Reverses an approved payment (`POST /payments/{paymentId}/reversals`):
  `operation` `VOID`, `REFUND` (by `amountMinor` or by
  `items: [%{"lineNo" => 1, "quantityMilli" => 1000}]`), `PREAUTH_CLOSE` or
  `PREAUTH_CANCEL`; `currency` is required. The reversal is a new child
  payment (`originalPaymentId` = `payment_id`) followed like any payment.
  `key` is required; same result and errors as `create_payment/3`.
  """
  @spec create_reversal(GenServer.server(), String.t(), fields(), String.t()) ::
          {:ok, PaymentWriteResult.t()} | {:error, error()}
  def create_reversal(client, payment_id, request, key) do
    with {:ok, id} <- Request.path_id(payment_id),
         {:ok, key} <- Request.required_idempotency_key(key),
         {:ok, body} <- Request.body(request, :create_reversal),
         do: Request.payment_write(client, "/payments/#{id}/reversals", body, key)
  end

  @doc """
  Cancels a payment before its start command reaches the device
  (`POST /payments/{paymentId}/cancel`, 200). Read `payment["paymentStatus"]`:
  only `EXPIRED` with `statusReason: MERCHANT_CANCELLED_BEFORE_DISPATCH` means
  it was cancelled; a payment already in a final state comes back unchanged
  with `replayed: true`. To undo an approved sale use a reversal. Cancelling
  is idempotent, so the key is optional (a new UUID when nil).
  """
  @spec cancel_payment(GenServer.server(), String.t(), String.t() | nil) ::
          {:ok, PaymentWriteResult.t()} | {:error, error()}
  def cancel_payment(client, payment_id, key \\ nil) do
    with {:ok, id} <- Request.path_id(payment_id),
         {:ok, key} <- Request.idempotency_key(key),
         do: Request.payment_write(client, "/payments/#{id}/cancel", %{}, key)
  end

  @doc "One payment with its items and refund items (`GET /payments/{paymentId}`)."
  @spec get_payment(GenServer.server(), String.t()) :: {:ok, map()} | {:error, error()}
  def get_payment(client, payment_id),
    do: get_record(client, "/payments/", payment_id, "payment")

  @doc """
  Payments, newest first (`GET /payments`). Filters: `limit` (1–100),
  `cursor`, `deviceId`, `paymentStatus`, `createdFrom`, `createdTo`
  (`DateTime` or ISO 8601), `merchantReference` (finds a payment after an
  unknown outcome). Roots and reversals are in one list; `items` and
  `refundItems` are empty here (read one payment for them).
  """
  @spec list_payments(GenServer.server(), fields()) :: {:ok, Page.t()} | {:error, error()}
  def list_payments(client, filters \\ []), do: list(client, "/payments", filters, :list_payments)

  @doc "Every payment of `list_payments/2`, page by page (a lazy `Stream`; a failed page raises its error)."
  @spec iterate_payments(GenServer.server(), fields()) :: Enumerable.t()
  def iterate_payments(client, filters \\ []),
    do: Request.stream(&list_payments(client, &1), filters)

  @doc """
  Transaction trees (root payment + its reversals), newest first
  (`GET /transactions`). Filters: `limit`, `cursor`, `deviceId`, `storeId`,
  `registerId`, `paymentStatus`, `createdFrom`, `createdTo`,
  `merchantReference`, `amountFromMinor`, `amountToMinor`, `origin`,
  `operation`.
  """
  @spec list_transactions(GenServer.server(), fields()) :: {:ok, Page.t()} | {:error, error()}
  def list_transactions(client, filters \\ []),
    do: list(client, "/transactions", filters, :list_transactions)

  @doc "Every transaction tree of `list_transactions/2` (a lazy `Stream`)."
  @spec iterate_transactions(GenServer.server(), fields()) :: Enumerable.t()
  def iterate_transactions(client, filters \\ []),
    do: Request.stream(&list_transactions(client, &1), filters)

  @doc "The tree of a root or child payment with its timeline (`GET /transactions/{paymentId}`)."
  @spec get_transaction(GenServer.server(), String.t()) :: {:ok, map()} | {:error, error()}
  def get_transaction(client, payment_id),
    do: get_record(client, "/transactions/", payment_id, "transaction")

  @doc """
  Payments with an unknown outcome or under manual review
  (`GET /transactions/ambiguous`). Filters: `limit`, `cursor`, `deviceId`,
  `paymentStatus`.
  """
  @spec list_ambiguous_payments(GenServer.server(), fields()) ::
          {:ok, Page.t()} | {:error, error()}
  def list_ambiguous_payments(client, filters \\ []),
    do: list(client, "/transactions/ambiguous", filters, :list_ambiguous_payments)

  @doc "Every payment of `list_ambiguous_payments/2` (a lazy `Stream`)."
  @spec iterate_ambiguous_payments(GenServer.server(), fields()) :: Enumerable.t()
  def iterate_ambiguous_payments(client, filters \\ []),
    do: Request.stream(&list_ambiguous_payments(client, &1), filters)

  @doc """
  Sale / refund / void counts and amounts with net per currency
  (`GET /reports/sales-summary`). `dateFrom` / `dateTo` are business days
  (`YYYY-MM-DD` or a `Date`, Europe/Istanbul); `deviceId`, `storeId`;
  `groupBy` `DAY`, `STORE`, `DEVICE` or `INSTRUMENT`.
  """
  @spec get_sales_summary(GenServer.server(), fields()) :: {:ok, map()} | {:error, error()}
  def get_sales_summary(client, filters \\ []),
    do: report(client, "/reports/sales-summary", filters, :get_sales_summary)

  @doc "Tax breakdown with refunds and voids deducted (`GET /reports/tax-summary`); filters as in `get_sales_summary/2` without `groupBy`."
  @spec get_tax_summary(GenServer.server(), fields()) :: {:ok, map()} | {:error, error()}
  def get_tax_summary(client, filters \\ []),
    do: report(client, "/reports/tax-summary", filters, :get_tax_summary)

  @doc """
  End-of-day results per bank line, with the reported / system / difference
  totals (`GET /settlements`). Filters: `limit`, `cursor`, `deviceId`,
  `lineStatus`, `createdFrom`, `createdTo`.
  """
  @spec list_settlements(GenServer.server(), fields()) :: {:ok, Page.t()} | {:error, error()}
  def list_settlements(client, filters \\ []),
    do: list(client, "/settlements", filters, :list_settlements)

  @doc "Every end-of-day result of `list_settlements/2` (a lazy `Stream`)."
  @spec iterate_settlements(GenServer.server(), fields()) :: Enumerable.t()
  def iterate_settlements(client, filters \\ []),
    do: Request.stream(&list_settlements(client, &1), filters)

  @doc """
  Starts end-of-day (batch close) on a device
  (`POST /devices/{deviceId}/settlement`, `physical_pos:payments`). End-of-day
  cannot be undone. The answer means "accepted": the device reports the
  result later; follow it with `get_settlement_run/2` or `list_settlements/2`.

  Returns `{:ok, %Lunixi.PhysicalPos.WriteResult{data: %{"run" => ...}}}` with
  `status_code` 202 (new) or 200 (replay). The gateway requires an
  `Idempotency-Key`: pass the one you stored, or nil for a new UUID (returned
  as `idempotency_key`; after an unknown outcome call again with it).
  """
  @spec start_settlement(GenServer.server(), String.t(), String.t() | nil) ::
          {:ok, WriteResult.t()} | {:error, error()}
  def start_settlement(client, device_id, key \\ nil) do
    with {:ok, id} <- Request.path_id(device_id),
         {:ok, key} <- Request.idempotency_key(key) do
      client
      |> Request.call(:post, "/devices/#{id}/settlement", body: %{}, idempotency_key: key)
      |> Request.write_result(key)
    end
  end

  @doc """
  End-of-day runs started by Lunixi (manual and scheduled), newest first
  (`GET /settlement-runs`). Filters: `limit`, `cursor`, `includeTotal`,
  `deviceId`, `source` (`MANUAL_API`, `MANUAL_PANEL`, `SCHEDULED`),
  `runStatus` (`PENDING`, `STARTED`, `SKIPPED`, `FAILED`), `createdFrom`,
  `createdTo`.
  """
  @spec list_settlement_runs(GenServer.server(), fields()) ::
          {:ok, Page.t()} | {:error, error()}
  def list_settlement_runs(client, filters \\ []),
    do: list(client, "/settlement-runs", filters, :list_settlement_runs)

  @doc "Every end-of-day run of `list_settlement_runs/2` (a lazy `Stream`)."
  @spec iterate_settlement_runs(GenServer.server(), fields()) :: Enumerable.t()
  def iterate_settlement_runs(client, filters \\ []),
    do: Request.stream(&list_settlement_runs(client, &1), filters)

  @doc "One end-of-day run with its command status and result state (`GET /settlement-runs/{runId}`)."
  @spec get_settlement_run(GenServer.server(), String.t()) :: {:ok, map()} | {:error, error()}
  def get_settlement_run(client, run_id),
    do: get_record(client, "/settlement-runs/", run_id, "run")

  @doc """
  Verifies (signature, event id, timestamp) and reads a `physical_pos.*`
  webhook from the exact raw body, the headers and the verifier options
  (`secrets: [...]`, as in `Lunixi.Webhook.verify/3`). See
  `Lunixi.PhysicalPos.Webhook.parse/3`.
  """
  @spec parse_webhook_event(binary(), list(), keyword()) ::
          {:ok, Lunixi.PhysicalPos.WebhookEvent.t()} | {:error, Lunixi.Error.t()}
  def parse_webhook_event(raw, headers, opts), do: Webhook.parse(raw, headers, opts)

  defp get_record(client, prefix, id, name) do
    with {:ok, id} <- Request.path_id(id),
         do: client |> Request.call(:get, prefix <> id) |> Request.record(name)
  end

  defp list(client, path, filters, route) do
    with {:ok, query} <- Request.query(filters, route),
         do: client |> Request.call(:get, path, query: query) |> Request.page()
  end

  defp report(client, path, filters, route) do
    with {:ok, query} <- Request.query(filters, route),
         do: client |> Request.call(:get, path, query: query) |> Request.data()
  end
end
