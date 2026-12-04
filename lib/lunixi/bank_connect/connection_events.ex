defmodule Lunixi.BankConnect.ConnectionEvents do
  @moduledoc """
  Bank connection webhook events (`bank_connection.*`, product BANK_CONNECT),
  delivered in the same signed envelope as every Lunixi webhook.

  `bank_connection.provider_changed`: a connection was moved to another
  provider (chosen in the Lunixi dashboard), once per move. The previous
  connection (`previousConnectionId`) is `DISCONNECTED` with
  `statusReasonCode` `provider_migrated`; `connectionId` is the new
  connection. `accountLinks` maps each matched account of the previous
  connection to the new one (`fromAccountId`, `toAccountId`, `matchedBy`
  `IBAN` | `ACCOUNT_NUMBER`) — move stored account ids with it.

      with {:ok, event} <- Lunixi.Webhook.verify(raw, headers, secrets: [secret]),
           {:ok, data} <- Lunixi.BankConnect.ConnectionEvents.data(event) do
        for link <- data["accountLinks"], do: move(link["fromAccountId"], link["toAccountId"])
      end
  """

  @fields ~w(previousConnectionId connectionId bankEftCode bankName previousProviderCode providerCode providerDisplayName status accountLinks changedAt)
  @link_fields ~w(fromAccountId toAccountId matchedBy)

  @doc "`bank_connection.provider_changed`."
  @spec provider_changed() :: String.t()
  def provider_changed, do: "bank_connection.provider_changed"

  @doc "Every bank connection event type."
  @spec all() :: [String.t()]
  def all, do: [provider_changed()]

  @doc "`bank_connection.*`: the subscription pattern for every bank connection event."
  @spec pattern() :: String.t()
  def pattern, do: "bank_connection.*"

  @doc "The `data` fields of `bank_connection.provider_changed`, in delivery order."
  @spec fields() :: [String.t()]
  def fields, do: @fields

  @doc "The fields of one `accountLinks` entry."
  @spec link_fields() :: [String.t()]
  def link_fields, do: @link_fields

  @doc """
  The `data` of a verified `bank_connection.provider_changed` event
  (`%Lunixi.Webhook.Event{}` from `Lunixi.Webhook.verify/3`) with exactly the
  delivered fields (fields without a value are nil). `accountLinks` is a
  list of maps with `link_fields/0` (empty when absent; entries that are not
  objects are skipped). Another event type is `BANK_CONNECTION_EVENT` and a
  non-map `data` `BANK_CONNECTION_EVENT_DATA`.
  """
  @spec data(Lunixi.Webhook.Event.t()) :: {:ok, map()} | {:error, Lunixi.Error.t()}
  def data(event) do
    with {:ok, data} <- Lunixi.WebhookData.read(event, all(), @fields, [], "BANK_CONNECTION") do
      {:ok, Map.put(data, "accountLinks", links(data["accountLinks"]))}
    end
  end

  defp links(list) when is_list(list) do
    for link <- list, is_map(link), do: Map.new(@link_fields, &{&1, Map.get(link, &1)})
  end

  defp links(_other), do: []
end
