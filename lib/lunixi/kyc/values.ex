defmodule Lunixi.Kyc.Values do
  @moduledoc """
  KYC route table and value sets (`/api/v1/kyc`).

  `routes/0` describes every route `Lunixi.Kyc` calls (method, path,
  `step_up`, the `Idempotency-Key` rule, body and query fields), the same
  table as the other Lunixi SDKs and the shared catalog. The browser
  bootstraps its own SDK token with the publishable key (`/kyc/sdk/init`);
  that route is not reachable from a server key and is not here.
  """

  kyc = "/api/v1/kyc"

  session_fields =
    ~w(externalCustomerId customerMode customer jurisdiction requiredDocumentTypes primaryDocumentType evidencePurpose ttlMinutes idempotencyKey evidenceContextJson)

  route = fn method, path, extra ->
    Map.merge(%{method: method, path: path, step_up: false, idempotency_key: "none"}, extra)
  end

  @routes %{
    "createSession" =>
      route.("POST", "#{kyc}/sessions", %{
        idempotency_key: "optional",
        required: ~w(subjectId sessionType),
        optional: session_fields
      }),
    "getSession" => route.("GET", "#{kyc}/sessions/:sessionId", %{}),
    "listSessions" => route.("GET", "#{kyc}/sessions", %{query: ~w(limit cursor)}),
    "setJurisdiction" =>
      route.("POST", "#{kyc}/sessions/:sessionId/jurisdiction", %{required: ~w(jurisdiction)}),
    "setPrimaryDocument" =>
      route.("POST", "#{kyc}/sessions/:sessionId/primary-document", %{
        required: ~w(documentType)
      }),
    "uploadDocument" =>
      route.("POST", "#{kyc}/sessions/:sessionId/documents", %{
        required: ~w(documentType fileBase64 mimeType),
        optional: ~w(side jurisdiction metadataJson idempotencyKey)
      }),
    "timeline" => route.("GET", "#{kyc}/sessions/:sessionId/timeline", %{}),
    "submit" => route.("POST", "#{kyc}/sessions/:sessionId/submit", %{}),
    "manualReview" =>
      route.("POST", "#{kyc}/sessions/:sessionId/manual-review", %{
        optional: ~w(reasonCode reasonDetail),
        optional_body: true
      }),
    "evidenceRequest" =>
      route.("POST", "#{kyc}/evidence-requests", %{
        idempotency_key: "optional",
        required: ~w(subjectId sessionType),
        optional: session_fields
      }),
    "merchantPolicy" => route.("GET", "#{kyc}/admin/merchant-policy", %{}),
    "updateMerchantPolicy" => route.("POST", "#{kyc}/admin/merchant-policy", %{free: true}),
    "rotateWebhookSecret" =>
      route.("POST", "#{kyc}/admin/merchant-policy/webhook-secret/rotate", %{}),
    "webhookOutbox" => route.("GET", "#{kyc}/admin/webhook-outbox", %{query: ~w(limit status)}),
    "retryWebhookEvent" => route.("POST", "#{kyc}/admin/webhook-outbox/:eventId/retry", %{}),
    "erasureRequests" =>
      route.("GET", "#{kyc}/admin/erasure-requests", %{query: ~w(limit status)})
  }

  @doc "Every KYC route, keyed by operation name."
  @spec routes() :: %{String.t() => map()}
  def routes, do: @routes

  @doc "One route of `routes/0`."
  @spec route(String.t()) :: map()
  def route(name), do: Map.fetch!(@routes, name)

  @doc "Session types: `KYC` (a person), `KYB` (a company and its beneficial owners), `EVIDENCE` (proof of address, funds, card ownership …)."
  @spec session_types() :: [String.t()]
  def session_types, do: ~w(KYC KYB EVIDENCE)

  @doc "Session status."
  @spec session_statuses() :: [String.t()]
  def session_statuses,
    do:
      ~w(CREATED INITIATED DOCUMENT_SUBMITTED PROCESSING AWAITING_PROVIDER_CALLBACK AWAITING_ADDITIONAL_DOCUMENT AWAITING_USER_ACTION UNDER_REVIEW PENDING_ADDITIONAL_INFO RESCREEN_REQUIRED REOPENED APPROVED REJECTED MANUAL_REVIEW EXPIRED ABANDONED CANCELLED)

  @doc "Terminal session states: `APPROVED`, `REJECTED`, `MANUAL_REVIEW`, `EXPIRED`, `ABANDONED`, `CANCELLED`."
  @spec session_terminal_states() :: [String.t()]
  def session_terminal_states, do: ~w(APPROVED REJECTED MANUAL_REVIEW EXPIRED ABANDONED CANCELLED)

  @doc "`evidencePurpose` of an `EVIDENCE` session."
  @spec evidence_purposes() :: [String.t()]
  def evidence_purposes,
    do:
      ~w(IDENTITY_VERIFICATION BUSINESS_VERIFICATION PROOF_OF_FUNDS PROOF_OF_ADDRESS SOURCE_OF_FUNDS SOURCE_OF_WEALTH TRANSACTION_EVIDENCE CARD_OWNERSHIP PAYMENT_METHOD_OWNERSHIP PAYOUT_EVIDENCE MERCHANT_ONBOARDING)

  @doc "The assurance ladder (`HIGH` > `SUBSTANTIAL` > `LOW`; `NONE` and `NOT_PERFORMED` rank lowest)."
  @spec assurance_levels() :: [String.t()]
  def assurance_levels, do: ~w(NONE NOT_PERFORMED LOW SUBSTANTIAL HIGH)

  @doc """
  The domains of the achieved assurance snapshot
  (`session.decision.assuranceSnapshot.achieved`), each an assurance level.
  """
  @spec assurance_domains() :: keyword(String.t())
  def assurance_domains,
    do: [
      identity: "identity_evidence_strength",
      document: "document_authenticity_level",
      biometric: "possession_biometric_binding",
      authoritative: "authoritative_source_level",
      address: "address_assurance",
      aml: "aml_freshness",
      human_review: "human_review_level"
    ]

  @doc "The longest session lifetime `ttlMinutes` accepts (one day)."
  @spec session_ttl_max_minutes() :: pos_integer()
  def session_ttl_max_minutes, do: 1440
end
