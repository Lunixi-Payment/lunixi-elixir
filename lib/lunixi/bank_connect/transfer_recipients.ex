defmodule Lunixi.BankConnect.TransferRecipients do
  @moduledoc """
  Saved transfer recipients (`/api/v1/bank-connect/transfer-recipients`,
  product BANK_CONNECT).

  Same scope and IP allowlist rule as `Lunixi.BankConnect.Transfers`. The full
  IBAN is never returned (only `ibanMasked`); send money to a saved recipient
  with `Lunixi.BankConnect.Transfers.create/3` and `recipientId`. One
  recipient per IBAN and environment: creating an existing IBAN is 409
  `bank_connect.transfer.recipient_exists` (`details.recipientId`).

  Bodies are checked before sending: an unknown field is
  `BANK_TRANSFER_FIELD`, a missing one `BANK_TRANSFER_REQUIRED`, a `name`
  outside 2–140 characters or a `nickname` over 64 characters
  `BANK_TRANSFER_VALUE`.
  """
  alias Lunixi.BankConnect
  alias Lunixi.BankConnect.{TransferRequest, Values}
  alias Lunixi.Routes

  @doc "Saved recipients, newest first. Filters: `q` (1–64 characters; name, nickname or bank name), `limit` 1–100, `cursor`."
  @spec list(BankConnect.client(), BankConnect.fields()) :: BankConnect.page()
  def list(client, filters \\ %{}),
    do: TransferRequest.list(client, "listTransferRecipients", filters)

  @doc "Every recipient of `list/2` (a lazy `Stream`; a failed page raises its error)."
  @spec iterate(BankConnect.client(), BankConnect.fields()) :: Enumerable.t()
  def iterate(client, filters \\ %{}),
    do: Routes.stream(&list(client, &1), filters, "BANK_CONNECT_FILTER")

  @doc """
  Adds a recipient (HTTP 201). `request`: `iban` (TR IBAN), `name` (2–140
  characters), optional `nickname` (at most 64 characters).
  """
  @spec create(BankConnect.client(), BankConnect.fields()) :: BankConnect.result()
  def create(client, request),
    do: TransferRequest.write(client, "createTransferRecipient", request, nil, &check_create/1)

  @doc """
  Changes `name` and/or `nickname`; the IBAN cannot change. `nickname: ""`
  removes the nickname (sent as is). Neither is `BANK_TRANSFER_REQUIRED`.
  """
  @spec update(BankConnect.client(), String.t(), BankConnect.fields()) :: BankConnect.result()
  def update(client, recipient_id, changes) do
    name = "updateTransferRecipient"

    with {:ok, body} <- Routes.checked(fn -> update_body(changes) end) do
      client
      |> Routes.call(keep_blank(), name, Values.transfer_route(name),
        params: %{"recipientId" => recipient_id},
        body: body
      )
      |> Routes.data()
    end
  end

  @doc "Removes a recipient: `%{\"deleted\" => true}`. Past transfers are not affected and the IBAN can be added again."
  @spec delete(BankConnect.client(), String.t()) :: BankConnect.result()
  def delete(client, recipient_id),
    do: TransferRequest.get(client, "deleteTransferRecipient", "recipientId", recipient_id)

  defp check_create(body) do
    body = Map.put(body, "name", TransferRequest.name(body["name"]))

    case Map.fetch(body, "nickname") do
      {:ok, value} -> Map.put(body, "nickname", TransferRequest.nickname(value))
      :error -> body
    end
  end

  defp update_body(changes) do
    changes =
      changes
      |> Routes.fields("BANK_TRANSFER_REQUEST")
      |> Enum.reject(fn {_, value} -> is_nil(value) end)
      |> Map.new()

    if Enum.any?(Map.keys(changes), &(&1 not in ~w(name nickname))),
      do: Routes.fail!("BANK_TRANSFER_FIELD")

    body =
      Enum.reduce(changes, %{}, fn
        {"name", value}, body -> Map.put(body, "name", TransferRequest.name(value))
        {"nickname", value}, body -> Map.put(body, "nickname", TransferRequest.nickname(value))
      end)

    if body == %{}, do: Routes.fail!("BANK_TRANSFER_REQUIRED"), else: body
  end

  # "" is a value here: `nickname: ""` removes the nickname.
  defp keep_blank, do: %{TransferRequest.product() | drop_blank: false}
end
