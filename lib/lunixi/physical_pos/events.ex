defmodule Lunixi.PhysicalPos.Events do
  @moduledoc """
  Physical POS webhook event types (`physical_pos.*`).

  `physical_pos.payment.created` and `.in_progress` are internal and never
  delivered. Reversals (void, refund, pre-authorisation close / cancel) use the
  same payment events; tell them apart with `data.operation` and
  `data.rootPaymentId`, and the original payment's source with
  `data.original.origin`.

  `payment_device_sale/0` reports a sale made directly on the device
  (`origin: "DEVICE_DIRECT"`): it arrives approved, with `deviceOccurredAt`;
  no `approved` event is sent for it.

  End-of-day events (`physical_pos.settlement.*`) have their own payloads:
  `completed` (the device's result with its bank lines; any source), `failed`
  (a scheduled run could not finish in its window), `skipped` (a scheduled run
  was skipped for a reason you can fix) and `overdue` (no result within the
  policy's threshold). They carry no `historySeq`; deduplicate them by the
  event id.
  """

  @events [
    payment_approved: "physical_pos.payment.approved",
    payment_partially_approved: "physical_pos.payment.partially_approved",
    payment_declined: "physical_pos.payment.declined",
    payment_cancelled: "physical_pos.payment.cancelled",
    payment_expired: "physical_pos.payment.expired",
    payment_failed: "physical_pos.payment.failed",
    payment_unknown: "physical_pos.payment.unknown",
    payment_manual_review: "physical_pos.payment.manual_review",
    payment_device_sale: "physical_pos.payment.device_sale",
    fiscal_document_issued: "physical_pos.fiscal_document.issued",
    fiscal_document_failed: "physical_pos.fiscal_document.failed",
    fiscal_document_cancelled: "physical_pos.fiscal_document.cancelled",
    fiscal_document_action_required: "physical_pos.fiscal_document.action_required",
    settlement_completed: "physical_pos.settlement.completed",
    settlement_failed: "physical_pos.settlement.failed",
    settlement_overdue: "physical_pos.settlement.overdue",
    settlement_skipped: "physical_pos.settlement.skipped"
  ]

  for {name, type} <- @events do
    @doc "`#{type}`."
    @spec unquote(name)() :: String.t()
    def unquote(name)(), do: unquote(type)
  end

  @doc "Every delivered physical POS event type, in catalog order."
  @spec all() :: [String.t()]
  def all, do: Keyword.values(@events)

  @doc "`physical_pos.*`: the webhook subscription pattern for all physical POS events."
  @spec pattern() :: String.t()
  def pattern, do: "physical_pos.*"
end
