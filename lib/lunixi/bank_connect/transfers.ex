defmodule Lunixi.BankConnect.Transfers do
  @moduledoc """
  Outgoing bank transfers from a connected account
  (`/api/v1/bank-connect/transfers`, product BANK_CONNECT).

  Available on a connection whose `capabilities` include `OUTGOING_TRANSFER`.
  Every call is signed and needs the `bank-connect:transfer` scope; the key
  must have an IP allowlist and the request must come from a listed IP (403
  `bank_connect.auth.ip_allowlist_required` / `bank_connect.auth.ip_not_allowed`).
  With an API key there is no e-mail code: `create/3` answers `SUBMITTED`
  and the transfer is queued for the bank. Follow it with `get/2` or the
  `bank_transfer.*` webhooks (`Lunixi.BankConnect.TransferEvents`). Lunixi
  does not check the balance; the bank decides.

  A transfer whose outcome is unknown stays `SUBMITTED` with
  `outcomeUnknown: true` and Lunixi resolves it with the bank: do not send it
  again with a new key.
  """
  alias Lunixi.BankConnect
  alias Lunixi.BankConnect.{TransferRequest, Values}
  alias Lunixi.Routes

  @doc """
  Payment purpose codes the bank accepts on the connection
  (`GET /transfer-purposes`): `%{"items" => [%{"code", "name", "order"}]}`.
  Pass one as `paymentPurpose`; leave it out for the bank's default.
  """
  @spec list_purposes(BankConnect.client(), String.t()) :: BankConnect.result()
  def list_purposes(client, connection_id),
    do: TransferRequest.by_connection(client, "listTransferPurposes", connection_id)

  @doc """
  Creates an outgoing transfer (HTTP 201): `%{"transfer", "stepUp", "replayed"}`.

  `request`: `accountId` (source account), `receiverIban` (TR IBAN, at most
  42 characters), `receiverName` (2–140 characters), `amountMinor` (a
  positive minor-unit string: `"150075"` is 1,500.75 TRY) and optional
  `currency` (TRY), `paymentPurpose` (a code of `list_purposes/2`) and
  `description` (at most 140 characters).

  `key` (8–200 printable ASCII characters) is a new UUID v4 when nil; the
  client retries a network error, 429 or 5xx with the same key. Pass your own
  key (e.g. your payout id) to retry safely across processes: the same key
  with the same body answers the existing transfer with `replayed: true`,
  with another body 409 `bank_connect.transfer.idempotency_conflict`. The key
  used is in `transfer.idempotencyKey`.
  """
  @spec create(BankConnect.client(), BankConnect.fields(), String.t() | nil) ::
          BankConnect.result()
  def create(client, request, key \\ nil),
    do: TransferRequest.write(client, "createTransfer", request, key, &check_transfer/1)

  @doc """
  Transfers, newest first. Filters: `accountId`, `status` (one or a list of
  `Lunixi.BankConnect.Values.transfer_statuses/0`), `createdFrom`
  (inclusive) / `createdTo` (exclusive) as a `DateTime` or ISO 8601 text,
  `limit` 1–100, `cursor`.
  """
  @spec list(BankConnect.client(), BankConnect.fields()) :: BankConnect.page()
  def list(client, filters \\ %{}), do: TransferRequest.list(client, "listTransfers", filters)

  @doc "Every transfer of `list/2` (a lazy `Stream`; a failed page raises its error)."
  @spec iterate(BankConnect.client(), BankConnect.fields()) :: Enumerable.t()
  def iterate(client, filters \\ %{}),
    do: Routes.stream(&list(client, &1), filters, "BANK_CONNECT_FILTER")

  @doc "One transfer; 404 `bank_connect.transfer.not_found` for an unknown one."
  @spec get(BankConnect.client(), String.t()) :: BankConnect.result()
  def get(client, transfer_id),
    do: TransferRequest.get(client, "getTransfer", "transferId", transfer_id)

  defp check_transfer(body) do
    if String.length(body["receiverIban"]) > Values.iban_max(),
      do: Routes.fail!("BANK_TRANSFER_VALUE")

    if length(String.codepoints(body["receiverName"])) not in Values.receiver_name_length(),
      do: Routes.fail!("BANK_TRANSFER_VALUE")

    body
    |> currency()
    |> purpose()
    |> TransferRequest.description()
  end

  defp currency(%{"currency" => value} = body) do
    currency = if is_binary(value), do: value |> String.trim() |> String.upcase()

    if is_binary(currency) and Regex.match?(~r/\A[A-Z]{3}\z/, currency),
      do: Map.put(body, "currency", currency),
      else: Routes.fail!("BANK_TRANSFER_VALUE")
  end

  defp currency(body), do: body

  defp purpose(%{"paymentPurpose" => value} = body) do
    if is_binary(value) and Regex.match?(~r/\A[A-Za-z0-9_]{1,64}\z/, value),
      do: body,
      else: Routes.fail!("BANK_TRANSFER_VALUE")
  end

  defp purpose(body), do: body
end
