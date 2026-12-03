defmodule Lunixi.Sanction.Events do
  @moduledoc """
  Sanction webhook events, delivered in the same signed envelope as every
  Lunixi webhook. The screening and monitoring events also fire from KYC's
  AML screening. The bulk screening events carry `batchId`; their event id
  is `<type>:<batchId>`. `batch_screening_completed` and
  `batch_screening_failed` (with `failureCode`) carry `status`, `counts`,
  `scopeHash`, `resultsSha256`, `startedAt`, `finishedAt`, `expiresAt`;
  `batch_screening_erased` carries `erasedAt` and `certificateSha256`.
  `monitoring_jurisdiction_risk_found`: a monitored subject's country was
  added to the FATF call-for-action list (`monitoredEntityId`,
  `externalCustomerId`, `subjectName`, `fields`, `country`, `listCode`,
  `listName`, `listDate`, `listVersionId`, `screeningRequestId`, `detectedAt`,
  `caseId`, `severity`).
  """

  @events [
    match_detected: "screening.match.detected",
    false_positive_cleared: "screening.false_positive.cleared",
    monitoring_alert_created: "ongoing_monitoring.alert.created",
    monitoring_clear: "ongoing_monitoring.clear",
    batch_screening_completed: "sanction.batch_screening.completed",
    batch_screening_failed: "sanction.batch_screening.failed",
    batch_screening_erased: "sanction.batch_screening.erased",
    monitoring_jurisdiction_risk_found: "sanction.monitoring.jurisdiction_risk_found"
  ]

  for {name, type} <- @events do
    @doc "`#{type}`."
    @spec unquote(name)() :: String.t()
    def unquote(name)(), do: unquote(type)
  end

  @doc "Every sanction event type, in catalog order."
  @spec all() :: [String.t()]
  def all, do: Keyword.values(@events)
end
