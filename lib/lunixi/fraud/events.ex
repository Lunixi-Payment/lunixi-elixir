defmodule Lunixi.Fraud.Events do
  @moduledoc """
  Fraud webhook events, delivered in the same signed envelope as every
  Lunixi webhook.
  """

  @events [
    flow_async_completed: "fraud.flow.async_completed",
    flow_action_triggered: "fraud.flow.action_triggered",
    quota_threshold_reached: "fraud.quota.threshold_reached",
    alert_triggered: "fraud.alert.triggered",
    service_degraded: "fraud.service.degraded",
    service_recovered: "fraud.service.recovered",
    report_ready: "fraud.report.ready",
    # A UK APP claim obligation (receiving-firm notice, reimbursement, hard
    # close) is due soon or overdue; `kind` is one of
    # `Lunixi.Fraud.UkClaimValues.deadline_kinds/0`.
    uk_claim_deadline: "fraud.uk_claim.deadline"
  ]

  for {name, type} <- @events do
    @doc "`#{type}`."
    @spec unquote(name)() :: String.t()
    def unquote(name)(), do: unquote(type)
  end

  @doc "Every fraud event type, in catalog order."
  @spec all() :: [String.t()]
  def all, do: Keyword.values(@events)
end
