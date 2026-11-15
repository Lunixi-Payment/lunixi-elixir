defmodule Lunixi.Payment.Events do
  @moduledoc """
  Webhook event types of payment methods, promissory notes and split payments.

  Bank transfer events (`payment.bank_transfer.*`) do not change the payment
  status; the outcome still arrives as `payment.captured` / `payment.failed`.
  They are separate from the Bank Connect `bank_transfer.*` events.

  `split_leg_events_subscription/0` is not an event type: add it to a webhook
  endpoint's event types to also receive the events of each split payment leg.
  """

  @bank_transfer %{
    partially_received: "payment.bank_transfer.partially_received",
    underpaid: "payment.bank_transfer.underpaid",
    overpaid: "payment.bank_transfer.overpaid",
    late_arrival: "payment.bank_transfer.late_arrival"
  }
  @promissory_note %{
    paid: "payment.promissory_note.paid",
    protested: "payment.promissory_note.protested",
    cancelled: "payment.promissory_note.cancelled"
  }
  @split %{
    completed: "payment.split.completed",
    voided: "payment.split.voided",
    compensating: "payment.split.compensating",
    outcome_pending: "payment.split.outcome_pending",
    reconciliation_required: "payment.split.reconciliation_required",
    leg_refund_pending: "payment.split.leg_refund_pending"
  }

  for {group, events} <- [
        bank_transfer: @bank_transfer,
        promissory_note: @promissory_note,
        split: @split
      ],
      {name, type} <- events do
    @doc "`#{type}`."
    @spec unquote(:"#{group}_#{name}")() :: String.t()
    def unquote(:"#{group}_#{name}")(), do: unquote(type)
  end

  @doc "Bank transfer events by name (`:partially_received`, `:underpaid`, `:overpaid`, `:late_arrival`)."
  @spec bank_transfer() :: %{atom() => String.t()}
  def bank_transfer, do: @bank_transfer

  @doc "Promissory-note events by name (`:paid`, `:protested`, `:cancelled`)."
  @spec promissory_note() :: %{atom() => String.t()}
  def promissory_note, do: @promissory_note

  @doc "Split payment events by name."
  @spec split() :: %{atom() => String.t()}
  def split, do: @split

  @doc "`payment.split.leg_events`: subscription key for the events of each split payment leg."
  @spec split_leg_events_subscription() :: String.t()
  def split_leg_events_subscription, do: "payment.split.leg_events"
end
