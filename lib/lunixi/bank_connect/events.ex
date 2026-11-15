defmodule Lunixi.BankConnect.Events do
  @moduledoc """
  Bank-account webhook events (`bank_account.*`, product BANK_CONNECT),
  delivered in the same signed envelope as every Lunixi webhook.

  `bank_account.transaction.received`: a new transaction (CREDIT or DEBIT)
  was read from one of your connected accounts by a regular read after the
  connection became active (the history loaded when an account is first
  connected sends none). The event id is the same on every redelivery:
  deduplicate on it.

      with {:ok, event} <- Lunixi.Webhook.verify(raw, headers, secrets: [secret]),
           {:ok, data} <- Lunixi.BankConnect.Events.transaction_received(event) do
        book(data["transactionId"], data["amountMinor"], data["direction"])
      end
  """

  @fields ~w(transactionId accountId connectionId bankEftCode bankName direction amountMinor currency bookedAt valueAt receivedAt canonicalType description counterpartyNameMasked counterpartyIbanMasked receiptNo)

  @doc "`bank_account.transaction.received`."
  @spec transaction_received_type() :: String.t()
  def transaction_received_type, do: "bank_account.transaction.received"

  @doc "Every bank-account event type."
  @spec all() :: [String.t()]
  def all, do: [transaction_received_type()]

  @doc "`bank_account.*`: the subscription pattern for every bank-account event."
  @spec pattern() :: String.t()
  def pattern, do: "bank_account.*"

  @doc "The `data` fields of `bank_account.transaction.received`, in delivery order."
  @spec transaction_received_fields() :: [String.t()]
  def transaction_received_fields, do: @fields

  @doc """
  The `data` of a verified `bank_account.transaction.received` event
  (`%Lunixi.Webhook.Event{}` from `Lunixi.Webhook.verify/3`) with exactly the
  delivered fields (`valueAt`, `description`, `counterpartyNameMasked`,
  `counterpartyIbanMasked`, `receiptNo` may be nil). Another event type is
  `BANK_CONNECT_EVENT`, a non-map `data` `BANK_CONNECT_EVENT_DATA` and a
  non-string amount `MONEY_STRING`.
  """
  @spec transaction_received(Lunixi.Webhook.Event.t()) ::
          {:ok, map()} | {:error, Lunixi.Error.t()}
  def transaction_received(event),
    do: Lunixi.WebhookData.read(event, all(), @fields, ~w(amountMinor), "BANK_CONNECT")
end
