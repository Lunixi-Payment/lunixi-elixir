defmodule Lunixi.BankConnect.Transfers do
  @moduledoc """
  Outgoing bank transfers from a connected account
  (`/api/v1/bank-connect/transfers`, product BANK_CONNECT).

  Available on a connection whose `capabilities` include `OUTGOING_TRANSFER`.
  Every call is signed and needs the `bank-connect:transfer` scope; the key
  must have an IP allowlist and the request must come from a listed IP (403
  `bank_connect.auth.ip_allowlist_required` / `bank_connect.auth.ip_not_allowed`).
  When the feature is turned off on the connection (`capabilityStatus`), the
  call is 409 `bank_connect.capability.disabled` (`details.capability`).
  With an API key there is no e-mail code: `create/3` answers `SUBMITTED`
  and the transfer is queued for the bank. Follow it with `get/2` or the
  `bank_transfer.*` webhooks (`Lunixi.BankConnect.TransferEvents`). The rail
  (own account, same bank, FAST or EFT) is set when the transfer is created;
  `preview/2` shows it beforehand. Lunixi does not check the balance; the
  bank decides.

  The receiver is exactly one of `receiverIban` (typed IBAN), `recipientId`
  (a saved recipient, see `Lunixi.BankConnect.TransferRecipients`) or
  `receiverAccountId` (your own account on the same connection: internal
  transfer); none or more than one is `BANK_TRANSFER_RECEIVER`.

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
  Route preview (`POST /transfers/preview`): `%{"rail", "arrival",
  "receiverBank", "receiverIbanMasked", "ownAccount", "fastStatus", "notes"}`.
  Stores nothing and sends nothing to the bank.

  `request`: `accountId`, `amountMinor`, exactly one receiver field
  (`receiverIban` | `recipientId` | `receiverAccountId`) and optional
  `currency`. `rail` `UNKNOWN`: the bank offers no preview; the transfer can
  still be sent. Creating the transfer applies the same rule
  (`transfer.plannedRail`). `notes` are
  `Lunixi.BankConnect.Values.transfer_preview_notes/0` codes.
  """
  @spec preview(BankConnect.client(), BankConnect.fields()) :: BankConnect.result()
  def preview(client, request) do
    TransferRequest.write(client, "previewTransfer", request, nil, fn body ->
      body |> receiver() |> currency()
    end)
  end

  @doc """
  Creates an outgoing transfer (HTTP 201): `%{"transfer", "stepUp", "replayed"}`.

  `request`: `accountId` (source account), exactly one receiver field —
  `receiverIban` (TR IBAN, at most 42 characters), `recipientId` (saved
  recipient) or `receiverAccountId` (your own account, internal transfer) —,
  `receiverName` (2–140 characters; required with `receiverIban`
  (`BANK_TRANSFER_REQUIRED`), otherwise the saved / account name is used when
  left out), `amountMinor` (a positive minor-unit string: `"150075"` is
  1,500.75 TRY) and optional `currency` (TRY), `paymentPurpose` (a code of
  `list_purposes/2`), `description` (at most 140 characters) and
  `saveRecipient` (`%{"nickname" => ...}` or `%{}`: add or update the
  receiver in your saved recipients once the bank accepts the transfer;
  ignored with `receiverAccountId`). The transfer carries `plannedRail`,
  `railFallbackFrom`, `recipientId` and `receiverAccountId`.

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
    body = receiver(body)

    if Map.has_key?(body, "receiverIban") and not Map.has_key?(body, "receiverName"),
      do: Routes.fail!("BANK_TRANSFER_REQUIRED")

    body
    |> receiver_name()
    |> save_recipient()
    |> currency()
    |> purpose()
    |> TransferRequest.description()
  end

  # Exactly one receiver field, trimmed and non-empty; an IBAN of at most 42
  # characters.
  defp receiver(body) do
    case Enum.filter(Values.receiver_fields(), &Map.has_key?(body, &1)) do
      [field] ->
        value = TransferRequest.required_text(body[field])

        if field == "receiverIban" and String.length(value) > Values.iban_max(),
          do: Routes.fail!("BANK_TRANSFER_VALUE")

        Map.put(body, field, value)

      _ ->
        Routes.fail!("BANK_TRANSFER_RECEIVER")
    end
  end

  defp receiver_name(%{"receiverName" => value} = body),
    do: Map.put(body, "receiverName", TransferRequest.name(value))

  defp receiver_name(body), do: body

  defp save_recipient(%{"saveRecipient" => value} = body) do
    if not (is_map(value) and Enum.all?(Map.keys(value), &(&1 == "nickname"))),
      do: Routes.fail!("BANK_TRANSFER_VALUE")

    save =
      case value["nickname"] do
        nickname when nickname in [nil, ""] -> %{}
        nickname -> %{"nickname" => TransferRequest.nickname(nickname)}
      end

    Map.put(body, "saveRecipient", save)
  end

  defp save_recipient(body), do: body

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
