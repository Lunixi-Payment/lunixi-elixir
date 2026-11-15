defmodule Lunixi.Kyc.Events do
  @moduledoc """
  KYC, KYB and screening webhook events, delivered in the same signed
  envelope as every Lunixi webhook. `data` always carries `sessionId` and
  `externalCustomerId`; terminal events carry the decision. The webhook is
  the authority for the verification result. A rescreen or a screening hit
  on an approved session must revoke access.
  """

  @events [
    session_created: "kyc.session.created",
    session_initiated: "kyc.session.initiated",
    session_expired: "kyc.session.expired",
    session_abandoned: "kyc.session.abandoned",
    session_cancelled: "kyc.session.cancelled",
    document_received: "kyc.document.received",
    document_rejected: "kyc.document.rejected",
    liveness_completed: "kyc.liveness.completed",
    processing_started: "kyc.processing.started",
    manual_review_required: "kyc.manual_review.required",
    approved: "kyc.approved",
    rejected: "kyc.rejected",
    rescreen_required: "kyc.rescreen.required",
    kyb_session_created: "kyb.session.created",
    kyb_company_verified: "kyb.company.verified",
    kyb_company_not_found: "kyb.company.not_found",
    kyb_ubo_pending: "kyb.ubo.pending",
    kyb_related_kyc_required: "kyb.related_kyc.required",
    kyb_related_kyc_completed: "kyb.related_kyc.completed",
    kyb_manual_review_required: "kyb.manual_review.required",
    kyb_approved: "kyb.approved",
    kyb_rejected: "kyb.rejected",
    screening_match_detected: "screening.match.detected",
    screening_false_positive_cleared: "screening.false_positive.cleared",
    monitoring_alert_created: "ongoing_monitoring.alert.created"
  ]

  for {name, type} <- @events do
    @doc "`#{type}`."
    @spec unquote(name)() :: String.t()
    def unquote(name)(), do: unquote(type)
  end

  @doc "Every KYC event type, in catalog order."
  @spec all() :: [String.t()]
  def all, do: Keyword.values(@events)
end
