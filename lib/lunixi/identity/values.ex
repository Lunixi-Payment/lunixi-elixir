defmodule Lunixi.Identity.Values do
  @moduledoc """
  Identity route table (`/api/v1/identity/live-sessions`,
  `/api/v1/identity/agents`, `/api/v1/identity/agent-mandates`) and the agent
  value sets: the same table as the other Lunixi SDKs and the shared catalog.
  The browser fingerprint SDK uses the publishable key (`/identity/sdk/init`),
  which is not here. The agent routes accept an API key only (a dashboard
  session gets 403).
  """

  live = "/api/v1/identity/live-sessions"
  mandates = "/api/v1/identity/agent-mandates"

  analyze_fields =
    ~w(subjectType subjectId productContext integrationMode customer device session source account metadata paymentId)

  route = fn method, path, extra ->
    Map.merge(%{method: method, path: path, step_up: false, idempotency_key: "none"}, extra)
  end

  @analyze_fields analyze_fields

  @routes %{
    "analyzeSync" => route.("POST", "#{live}/analyze-sync", %{optional: analyze_fields}),
    "analyze" => route.("POST", "#{live}/analyze", %{optional: analyze_fields}),
    "accountLinks" => route.("GET", "#{live}/:traceId/account-links", %{}),
    "getSession" => route.("GET", "#{live}/:traceId", %{}),
    "relatedSessions" => route.("GET", "#{live}/:traceId/related-sessions", %{query: ~w(limit)}),
    "timeline" => route.("GET", "#{live}/:traceId/timeline", %{}),
    "topSources" => route.("GET", "#{live}/top-sources", %{query: ~w(days limit)}),
    "listSessions" => route.("GET", live, %{query: ~w(fingerprintId deviceId paymentId limit)}),
    "verifyAgent" =>
      route.("POST", "/api/v1/identity/agents/verify", %{
        required: ~w(agentProof surface idempotencyKey),
        optional: ~w(mandateId amount currency subjectRef context consume)
      }),
    "createAgentMandate" =>
      route.("POST", mandates, %{
        required: ~w(subject agent limits validUntil),
        optional: ~w(scope validFrom)
      }),
    "getAgentMandate" => route.("GET", "#{mandates}/:mandateId", %{}),
    "listAgentMandates" => route.("GET", mandates, %{query: ~w(limit cursor status)}),
    "revokeAgentMandate" =>
      route.("POST", "#{mandates}/:mandateId/revoke", %{optional: ~w(reason)})
  }

  @doc "Every identity route, keyed by operation name."
  @spec routes() :: %{String.t() => map()}
  def routes, do: @routes

  @doc "One route of `routes/0`."
  @spec route(String.t()) :: map()
  def route(name), do: Map.fetch!(@routes, name)

  @doc "The body fields of `analyze` / `analyze_sync`; the nested maps are forwarded as given."
  @spec analyze_fields() :: [String.t()]
  def analyze_fields, do: @analyze_fields

  @doc """
  Body fields of `Lunixi.Identity.Agents.verify/2`. The idempotency key
  travels in the body (`idempotencyKey`), not as an `Idempotency-Key` header.
  """
  @spec agent_verify_fields() :: [String.t()]
  def agent_verify_fields,
    do: ~w(agentProof surface idempotencyKey mandateId amount currency subjectRef context consume)

  @doc "Body fields of `Lunixi.Identity.AgentMandates.create/2`."
  @spec agent_mandate_create_fields() :: [String.t()]
  def agent_mandate_create_fields, do: ~w(subject agent limits scope validFrom validUntil)

  @doc "Where the agent's request reached you (`surface`)."
  @spec agent_surfaces() :: [String.t()]
  def agent_surfaces, do: ~w(api mcp)

  @doc "`context.productContext` of a verification and `scope.productContexts` of a mandate."
  @spec agent_product_contexts() :: [String.t()]
  def agent_product_contexts,
    do: ~w(live_session payment_form hosted_payment_form kyc direct_api manual_review simulation)

  @doc """
  `agent.classification`. `none` means no agent proof (not "a human");
  `verification_failed` is an answer, not an error.
  """
  @spec agent_classifications() :: [String.t()]
  def agent_classifications,
    do: ~w(none suspected_agent declared_unverified verified_agent verification_failed)

  @doc "`agent.mandate.status` in the evidence."
  @spec agent_mandate_evidence_statuses() :: [String.t()]
  def agent_mandate_evidence_statuses,
    do: ~w(none valid exceeded expired revoked mismatch not_yet_valid)

  @doc "Stored status of a mandate (`status` filter of `Lunixi.Identity.AgentMandates.list/2`)."
  @spec agent_mandate_statuses() :: [String.t()]
  def agent_mandate_statuses, do: ~w(active revoked exhausted expired)

  @doc "`agent.mandate.reason` and `mandateConsumption.outcome` (besides `allowed`)."
  @spec agent_mandate_reason_codes() :: [String.t()]
  def agent_mandate_reason_codes,
    do:
      ~w(subject_mismatch revoked expired not_yet_valid exhausted agent_mismatch context_not_allowed recipient_not_allowed currency_mismatch per_transaction_limit count_limit total_limit not_found)

  @doc "`mandateConsumption.skippedReason`: why the mandate was not debited."
  @spec agent_consumption_skip_reasons() :: [String.t()]
  def agent_consumption_skip_reasons,
    do:
      ~w(consume_not_requested mandate_not_provided agent_not_verified subject_ref_missing replay_unprotected)

  @doc """
  Error codes of the agent routes (`%Lunixi.Error{kind: :api, code: ...}`),
  by name.
  """
  @spec agent_error_codes() :: keyword(String.t())
  def agent_error_codes,
    do: [
      verify_invalid_input: "identity.agent_verify.invalid_input",
      verify_proof_type_unsupported: "identity.agent_verify.proof_type_unsupported",
      verify_idempotency_conflict: "identity.agent_verify.idempotency_conflict",
      verify_in_progress: "identity.agent_verify.in_progress",
      verify_verification_unavailable: "identity.agent_verify.verification_unavailable",
      verify_signing_unavailable: "identity.agent_verify.signing_unavailable",
      verify_idempotency_unavailable: "identity.agent_verify.idempotency_unavailable",
      verify_consumption_uncertain: "identity.agent_verify.consumption_uncertain",
      verify_merchant_domains_unavailable: "identity.agent_verify.merchant_domains_unavailable",
      mandate_invalid_input: "identity.agent_mandate.invalid_input",
      mandate_not_found: "identity.agent_mandate.not_found"
    ]
end
