defmodule Lunixi.BankConnect.PosEvents do
  @moduledoc """
  POS account webhook events (`bank_pos.*`, product BANK_CONNECT), delivered
  in the same signed envelope as every Lunixi webhook.

  `bank_pos.day_closed`: a POS account's day closed — the bank's end of day
  was read for the first time (once per account and day, usually after
  01:30 the next day). `acquiringAccountId` is the POS account id of
  `Lunixi.BankConnect.PosAccounts`; amounts are minor-unit strings, counts
  integers.

      with {:ok, event} <- Lunixi.Webhook.verify(raw, headers, secrets: [secret]),
           {:ok, data} <- Lunixi.BankConnect.PosEvents.data(event) do
        reconcile(data["acquiringAccountId"], data["businessDate"], data["netAmountMinor"])
      end
  """

  @money ~w(saleAmountMinor refundAmountMinor)
  @fields ~w(acquiringAccountId connectionId bankEftCode bankName merchantNumber businessDate saleCount saleAmountMinor refundCount refundAmountMinor netAmountMinor commissionAmountMinor currency)

  @doc "`bank_pos.day_closed`."
  @spec day_closed() :: String.t()
  def day_closed, do: "bank_pos.day_closed"

  @doc "Every POS account event type."
  @spec all() :: [String.t()]
  def all, do: [day_closed()]

  @doc "`bank_pos.*`: the subscription pattern for every POS account event."
  @spec pattern() :: String.t()
  def pattern, do: "bank_pos.*"

  @doc "The `data` fields of `bank_pos.day_closed`, in delivery order."
  @spec fields() :: [String.t()]
  def fields, do: @fields

  @doc """
  The `data` of a verified `bank_pos.day_closed` event
  (`%Lunixi.Webhook.Event{}` from `Lunixi.Webhook.verify/3`) with exactly the
  delivered fields (fields without a value are nil). Another event type is
  `BANK_POS_EVENT`, a non-map `data` `BANK_POS_EVENT_DATA` and a sale or
  refund amount that is not a minor-unit string `MONEY_STRING`.
  """
  @spec data(Lunixi.Webhook.Event.t()) :: {:ok, map()} | {:error, Lunixi.Error.t()}
  def data(event), do: Lunixi.WebhookData.read(event, all(), @fields, @money, "BANK_POS")
end
