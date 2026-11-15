defmodule Lunixi.BankConnect.TransferEvents do
  @moduledoc """
  Outgoing transfer webhook events (`bank_transfer.*`, product BANK_CONNECT),
  delivered in the same signed envelope as every Lunixi webhook. One event
  per transfer and type; the event id is the same on every redelivery.

  These are the bank-connect transfers of `Lunixi.BankConnect.Transfers`, not
  the `payment.bank_transfer.*` events of the `BANK_TRANSFER` payment method.
  Exchange orders have no webhook.
  """

  @events [
    created: "bank_transfer.created",
    completed: "bank_transfer.completed",
    failed: "bank_transfer.failed",
    returned: "bank_transfer.returned"
  ]

  @fields ~w(transferId connectionId accountId bankEftCode bankName status rail amountMinor currency receiverIbanMasked receiverNameMasked paymentPurpose description failureCode idempotencyKey createdAt completedAt failedAt returnedAt)

  for {name, type} <- @events do
    @doc "`#{type}`."
    @spec unquote(name)() :: String.t()
    def unquote(name)(), do: unquote(type)
  end

  @doc "Every transfer event type: created (API: `SUBMITTED`; dashboard: `PENDING_OTP`), completed, failed (`failureCode` says why), returned."
  @spec all() :: [String.t()]
  def all, do: Keyword.values(@events)

  @doc "`bank_transfer.*`: the subscription pattern for every transfer event."
  @spec pattern() :: String.t()
  def pattern, do: "bank_transfer.*"

  @doc "The `data` fields of a transfer event, in delivery order."
  @spec fields() :: [String.t()]
  def fields, do: @fields

  @doc """
  The `data` of a verified `bank_transfer.*` event (`%Lunixi.Webhook.Event{}`
  from `Lunixi.Webhook.verify/3`) with exactly the delivered fields (fields
  without a value are nil). Another event type is `BANK_TRANSFER_EVENT`, a
  non-map `data` `BANK_TRANSFER_EVENT_DATA` and a non-string amount
  `MONEY_STRING`.
  """
  @spec data(Lunixi.Webhook.Event.t()) :: {:ok, map()} | {:error, Lunixi.Error.t()}
  def data(event),
    do: Lunixi.WebhookData.read(event, all(), @fields, ~w(amountMinor), "BANK_TRANSFER")
end
