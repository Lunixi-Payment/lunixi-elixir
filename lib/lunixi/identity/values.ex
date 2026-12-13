defmodule Lunixi.Identity.Values do
  @moduledoc """
  Identity route table (`/api/v1/identity/live-sessions`,
  `/api/v1/identity/agents` (with the agent sessions), `/api/v1/identity/agent-mandates`,
  `/api/v1/identity/agent-confirmation-keys`) and the agent
  value sets: the same table as the other Lunixi SDKs and the shared catalog.
  The browser fingerprint SDK uses the publishable key (`/identity/sdk/init`),
  which is not here. The agent routes accept an API key only (a dashboard
  session gets 403).
  """

  live = "/api/v1/identity/live-sessions"
  agents = "/api/v1/identity/agents"
  mandates = "/api/v1/identity/agent-mandates"
  confirmation_keys = "/api/v1/identity/agent-confirmation-keys"
  mandate_required = ~w(subject agent validUntil)

  mandate_optional =
    ~w(limits scope validFrom actions tools audience velocity confirmationAbove integrity delegation)

  analyze_fields =
    ~w(subjectType subjectId productContext integrationMode customer device session source account metadata paymentId requestNonce telemetry)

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
      route.("POST", "#{agents}/verify", %{
        required: ~w(agentProof surface idempotencyKey),
        optional:
          ~w(mandateId amount currency subjectRef context consume reserve reserveTtlSeconds action argumentsDigest sessionToken include)
      }),
    "commitAgentReservation" =>
      route.("POST", "#{agents}/reservations/:reservationId/commit", %{
        required: ~w(idempotencyKey),
        optional: ~w(amount argumentsDigest confirmation currency action recipientRef agentKeyId)
      }),
    "confirmAgentReservation" =>
      route.("POST", "#{agents}/reservations/:reservationId/confirm", %{
        required: ~w(confirmation idempotencyKey)
      }),
    "createAgentReservationConfirmationChallenge" =>
      route.("POST", "#{agents}/reservations/:reservationId/confirmation-challenge", %{
        optional: ~w(recipientDisplay),
        optional_body: true
      }),
    "getAgentReservationReceipt" =>
      route.("GET", "#{agents}/reservations/:reservationId/receipt", %{}),
    "listAgentVerifications" =>
      route.("GET", "#{agents}/verifications", %{
        query:
          ~w(limit cursor classification mandateId action recommendation sessionId createdFrom createdTo)
      }),
    "getAgentVerification" => route.("GET", "#{agents}/verifications/:verificationId", %{}),
    "getAgentPolicy" => route.("GET", "#{agents}/policy", %{}),
    "getAgentEmergencyStop" => route.("GET", "#{agents}/policy/emergency-stop", %{}),
    "setAgentEmergencyStop" =>
      route.("PUT", "#{agents}/policy/emergency-stop", %{
        required: ~w(suspended),
        optional: ~w(reason)
      }),
    "getAgentIssuerHistory" =>
      route.("GET", "#{agents}/issuers/:issuerId/history", %{query: ~w(keyId)}),
    "listAgentEndpointDomains" => route.("GET", "#{agents}/endpoint-domains", %{}),
    "addAgentEndpointDomain" =>
      route.("POST", "#{agents}/endpoint-domains", %{required: ~w(domain)}),
    "removeAgentEndpointDomain" => route.("DELETE", "#{agents}/endpoint-domains/:domainId", %{}),
    "listAgentPublisherDirectory" => route.("GET", "#{agents}/publisher-directory", %{}),
    "enableAgentPublisherDirectoryEntry" =>
      route.("POST", "#{agents}/publisher-directory/:directoryId/enable", %{}),
    "disableAgentPublisherDirectoryEntry" =>
      route.("DELETE", "#{agents}/publisher-directory/:directoryId", %{}),
    "openAgentSession" =>
      route.("POST", "#{agents}/sessions", %{
        required: ~w(agentProof surface mandateId subjectRef idempotencyKey),
        optional: ~w(ttlSeconds idleTimeoutSeconds context)
      }),
    "introspectAgentSession" =>
      route.("POST", "#{agents}/sessions/introspect", %{
        required: ~w(sessionToken),
        optional: ~w(agentProof)
      }),
    "refreshAgentSession" =>
      route.("POST", "#{agents}/sessions/:sessionId/refresh", %{
        required: ~w(idempotencyKey),
        optional: ~w(ttlSeconds)
      }),
    "endAgentSession" =>
      route.("POST", "#{agents}/sessions/:sessionId/end", %{optional: ~w(endReason)}),
    "releaseAgentReservation" =>
      route.("POST", "#{agents}/reservations/:reservationId/release", %{
        required: ~w(idempotencyKey)
      }),
    "createAgentMandate" =>
      route.("POST", mandates, %{
        required: mandate_required,
        optional: mandate_optional ++ ~w(confirmation)
      }),
    "createAgentMandateConfirmationChallenge" =>
      route.("POST", "#{mandates}/confirmation-challenges", %{
        required: mandate_required,
        optional: mandate_optional
      }),
    "listAgentMandateReservations" =>
      route.("GET", "#{mandates}/:mandateId/reservations", %{query: ~w(limit cursor status)}),
    "listAgentMandateSessions" =>
      route.("GET", "#{mandates}/:mandateId/sessions", %{query: ~w(limit cursor status)}),
    "getAgentMandate" => route.("GET", "#{mandates}/:mandateId", %{}),
    "listAgentMandates" =>
      route.("GET", mandates, %{query: ~w(limit cursor status parentMandateId)}),
    "revokeAllAgentMandates" =>
      route.("POST", "#{mandates}/revoke-all", %{optional: ~w(subjectRef issuerId reason)}),
    "searchAgentMandates" =>
      route.("POST", "#{mandates}/search", %{
        required: ~w(subjectRef),
        optional: ~w(status issuerId limit cursor)
      }),
    "getAgentMandateChain" => route.("GET", "#{mandates}/:mandateId/chain", %{}),
    "createAgentMandateDelegation" =>
      route.("POST", "#{mandates}/:mandateId/delegations", %{
        required: ~w(subject agent validUntil agentProof idempotencyKey),
        optional: mandate_optional
      }),
    "revokeAgentMandate" =>
      route.("POST", "#{mandates}/:mandateId/revoke", %{optional: ~w(reason)}),
    "registerAgentConfirmationKey" =>
      route.("POST", confirmation_keys, %{
        required: ~w(subject credentialId publicKey algorithm rpId)
      }),
    "listAgentConfirmationKeys" =>
      route.("POST", "#{confirmation_keys}/query", %{
        required: ~w(subject),
        optional: ~w(status limit cursor)
      }),
    "revokeAgentConfirmationKey" => route.("POST", "#{confirmation_keys}/:keyId/revoke", %{})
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

  @doc "Longest `requestNonce` of the analysis the gateway accepts."
  @spec request_nonce_max_length() :: pos_integer()
  def request_nonce_max_length, do: 200

  @doc """
  Body fields of `Lunixi.Identity.Agents.verify/2`. The idempotency key
  travels in the body (`idempotencyKey`), not as an `Idempotency-Key` header.
  """
  @spec agent_verify_fields() :: [String.t()]
  def agent_verify_fields,
    do:
      ~w(agentProof surface idempotencyKey mandateId amount currency subjectRef context consume reserve reserveTtlSeconds action argumentsDigest sessionToken include)

  @doc "Body fields of `Lunixi.Identity.Agents.open_session/2`."
  @spec agent_session_open_fields() :: [String.t()]
  def agent_session_open_fields,
    do:
      ~w(agentProof surface mandateId subjectRef idempotencyKey ttlSeconds idleTimeoutSeconds context)

  @doc "Fields of the `context` of `Lunixi.Identity.Agents.open_session/2`."
  @spec agent_session_open_context_fields() :: [String.t()]
  def agent_session_open_context_fields, do: ~w(toolName)

  @doc """
  Body fields of `Lunixi.Identity.Agents.introspect_session/2`: the token
  travels in the body, never in the URL.
  """
  @spec agent_session_introspect_fields() :: [String.t()]
  def agent_session_introspect_fields, do: ~w(sessionToken agentProof)

  @doc "Body fields of `Lunixi.Identity.Agents.refresh_session/3` (the session id is in the path)."
  @spec agent_session_refresh_fields() :: [String.t()]
  def agent_session_refresh_fields, do: ~w(idempotencyKey ttlSeconds)

  @doc "Body fields of `Lunixi.Identity.Agents.end_session/3` (the session id is in the path)."
  @spec agent_session_end_fields() :: [String.t()]
  def agent_session_end_fields, do: ~w(endReason)

  @doc """
  Stored status of an agent session (`status` filter of
  `Lunixi.Identity.AgentMandates.list_sessions/3`). An active session past
  its expiry or idle timeout reads `expired`.
  """
  @spec agent_session_statuses() :: [String.t()]
  def agent_session_statuses, do: ~w(active ended expired)

  @doc """
  `session.status` of `Lunixi.Identity.Agents.introspect_session/2` and of
  `Lunixi.Identity.Agents.verify/2` with `sessionToken`: a stored status or
  `not_found` (an unknown token and another merchant's token get the same
  answer).
  """
  @spec agent_session_lookup_statuses() :: [String.t()]
  def agent_session_lookup_statuses, do: ~w(active ended expired not_found)

  @doc "`endReason` of a session."
  @spec agent_session_end_reasons() :: [String.t()]
  def agent_session_end_reasons,
    do: ~w(logout mandate_revoked subject_erased expired idle_timeout ended_by_merchant)

  @doc "`endReason` you can send to `Lunixi.Identity.Agents.end_session/3` (the others are written by Lunixi)."
  @spec agent_session_requested_end_reasons() :: [String.t()]
  def agent_session_requested_end_reasons, do: ~w(logout ended_by_merchant)

  @doc """
  `session.binding`: whether the agent that signed the call opened the
  session. Present only when the call carried an agent proof and the session
  was found.
  """
  @spec agent_session_bindings() :: [String.t()]
  def agent_session_bindings,
    do: ~w(matched issuer_mismatch key_mismatch proof_failed proof_missing)

  @doc "Fields of the `context` of `Lunixi.Identity.Agents.verify/2`."
  @spec agent_verify_context_fields() :: [String.t()]
  def agent_verify_context_fields,
    do:
      ~w(toolName productContext recipientRef accountRef lookbackDays instrumentRef institutionRef)

  @doc """
  Body fields of `Lunixi.Identity.Agents.commit_reservation/3` (the
  reservation id is in the path). `confirmation` is the user's passkey
  assertion when the hold needs the user's confirmation.
  """
  @spec agent_reservation_commit_fields() :: [String.t()]
  def agent_reservation_commit_fields,
    do:
      ~w(amount argumentsDigest idempotencyKey confirmation currency action recipientRef agentKeyId)

  @doc """
  Body fields of `Lunixi.Identity.Agents.create_reservation_confirmation_challenge/3`
  (the reservation id is in the path; the body is optional).
  """
  @spec agent_reservation_challenge_fields() :: [String.t()]
  def agent_reservation_challenge_fields, do: ~w(recipientDisplay)

  @doc "Fields of `integrity` of `Lunixi.Identity.AgentMandates.create/2`."
  @spec agent_mandate_integrity_fields() :: [String.t()]
  def agent_mandate_integrity_fields, do: ~w(requireBodyBound)

  @doc "Fields of one `actions[]` entry of `Lunixi.Identity.AgentMandates.create/2`."
  @spec agent_mandate_action_fields() :: [String.t()]
  def agent_mandate_action_fields,
    do: ~w(code attributes limits requiresConfirmation requireBodyBound)

  @doc """
  Members of `context` of a reservation challenge answer (`recipientHash` only
  when the hold has a recipient).
  """
  @spec agent_confirmation_context_fields() :: [String.t()]
  def agent_confirmation_context_fields,
    do:
      ~w(typ v mandateId reservationId action amount currency recipientHash argumentsDigest agentIssuerId agentKeyId expiresAt)

  @doc """
  Members of `statement` of a reservation challenge answer (`recipient` only
  when you sent `recipientDisplay`).
  """
  @spec agent_confirmation_statement_fields() :: [String.t()]
  def agent_confirmation_statement_fields, do: ~w(action amount currency recipient agentPublisher)

  @doc "Body fields of `Lunixi.Identity.Agents.release_reservation/3` (the reservation id is in the path)."
  @spec agent_reservation_release_fields() :: [String.t()]
  def agent_reservation_release_fields, do: ~w(idempotencyKey)

  @doc "Body fields of `Lunixi.Identity.Agents.confirm_reservation/3` (the reservation id is in the path)."
  @spec agent_reservation_confirm_fields() :: [String.t()]
  def agent_reservation_confirm_fields, do: ~w(confirmation idempotencyKey)

  @doc """
  Fields of `agentProof.httpSignature` of `Lunixi.Identity.Agents.verify/2`:
  the agent's signature headers and the request components they cover,
  forwarded exactly as they reached your server. `contentDigest` is the
  request's `Content-Digest` header; `bodyDigest` the digest you computed over
  the body you received (`Lunixi.Identity.Agents.content_digest/1`).
  """
  @spec agent_http_signature_fields() :: [String.t()]
  def agent_http_signature_fields,
    do:
      ~w(signature signatureInput signatureAgent method authority path query contentDigest bodyDigest)

  @doc """
  Fields of `confirmation` (the passkey assertion your page obtained from the
  user) of `Lunixi.Identity.AgentMandates.create/2` and
  `Lunixi.Identity.Agents.commit_reservation/3`. Every member except `type`
  and `challengeId` is base64url.
  """
  @spec agent_confirmation_fields() :: [String.t()]
  def agent_confirmation_fields,
    do: ~w(type challengeId credentialId clientDataJSON authenticatorData signature)

  @doc "Body fields of `Lunixi.Identity.AgentConfirmationKeys.register/2`."
  @spec agent_confirmation_key_register_fields() :: [String.t()]
  def agent_confirmation_key_register_fields,
    do: ~w(subject credentialId publicKey algorithm rpId)

  @doc "Members of `publicKey` (a public JWK) of `Lunixi.Identity.AgentConfirmationKeys.register/2`."
  @spec agent_confirmation_key_public_key_fields() :: [String.t()]
  def agent_confirmation_key_public_key_fields, do: ~w(kty crv x y n e alg use kid)

  @doc """
  Body fields of `Lunixi.Identity.AgentMandates.create/2`
  (`create_confirmation_challenge/2` takes the same body without
  `confirmation`).
  """
  @spec agent_mandate_create_fields() :: [String.t()]
  def agent_mandate_create_fields,
    do:
      ~w(subject agent limits scope validFrom validUntil actions tools audience velocity confirmationAbove integrity delegation confirmation)

  @doc "Fields of `delegation` of `Lunixi.Identity.AgentMandates.create/2`."
  @spec agent_mandate_delegation_fields() :: [String.t()]
  def agent_mandate_delegation_fields, do: ~w(allowed maxDepth)

  @doc """
  Body fields of `Lunixi.Identity.AgentMandates.create_delegation/3` (the
  parent mandate id is in the path): the create fields without
  `confirmation`, plus the delegating agent's proof and the idempotency key.
  """
  @spec agent_delegation_create_fields() :: [String.t()]
  def agent_delegation_create_fields,
    do:
      ~w(subject agent limits scope validFrom validUntil actions tools audience velocity confirmationAbove integrity delegation agentProof idempotencyKey)

  @doc """
  Body fields of `Lunixi.Identity.AgentMandates.revoke_all/2`: exactly one of
  `subjectRef` and `issuerId`.
  """
  @spec agent_revoke_all_fields() :: [String.t()]
  def agent_revoke_all_fields, do: ~w(subjectRef issuerId reason)

  @doc """
  Body fields of `Lunixi.Identity.AgentMandates.search/2`: `subjectRef`
  (required; your customer id, sent in the body and never in a URL),
  `status`, `issuerId`, `limit`, `cursor`.
  """
  @spec agent_mandate_search_fields() :: [String.t()]
  def agent_mandate_search_fields, do: ~w(subjectRef status issuerId limit cursor)

  @doc "Body fields of `Lunixi.Identity.Agents.set_emergency_stop/2`."
  @spec agent_emergency_stop_fields() :: [String.t()]
  def agent_emergency_stop_fields, do: ~w(suspended reason)

  @doc "Body fields of `Lunixi.Identity.Agents.add_endpoint_domain/2`."
  @spec agent_endpoint_domain_fields() :: [String.t()]
  def agent_endpoint_domain_fields, do: ~w(domain)

  @doc """
  `include` of `Lunixi.Identity.Agents.verify/2`: `trust` (the trust layers
  named separately) and `agentHistory` (facts about the publisher at your
  account).
  """
  @spec agent_verify_include_values() :: [String.t()]
  def agent_verify_include_values, do: ~w(trust agentHistory)

  @doc """
  `trust.publisher` of `Lunixi.Identity.Agents.verify/2`: `verified` means the
  publisher's signature checked out, not that the agent is trustworthy.
  """
  @spec agent_trust_publisher_states() :: [String.t()]
  def agent_trust_publisher_states, do: ~w(verified unverified failed)

  @doc "`selector` of the answer of `Lunixi.Identity.AgentMandates.revoke_all/2`."
  @spec agent_revoke_all_selectors() :: [String.t()]
  def agent_revoke_all_selectors, do: ~w(subject issuer)

  @doc """
  Known `details.reason` values of 400
  `identity.agent_mandate.delegation_refused` (`details.field` names the body
  field). A failed `agentProof` carries the verification reason instead, so
  the list is not closed.
  """
  @spec agent_delegation_refusal_reasons() :: [String.t()]
  def agent_delegation_refusal_reasons,
    do:
      ~w(not_subset exceeds_parent looser_than_parent currency_mismatch before_parent after_parent differs_from_parent) ++
        ~w(not_allowed exceeds_max_depth same_issuer subject_mismatch parent_not_active agent_operations_suspended) ++
        ~w(issuer_inactive issuer_not_registered issuer_mismatch not_supported)

  @doc """
  `details.reason` of 400 `identity.agent_endpoint_domain.invalid_input`; the
  SDK refuses the same domains before sending.
  """
  @spec agent_endpoint_domain_rejections() :: [String.t()]
  def agent_endpoint_domain_rejections,
    do:
      ~w(required too_long scheme_not_allowed path_not_allowed wildcard_not_allowed userinfo_not_allowed) ++
        ~w(whitespace_not_allowed ip_literal_not_allowed invalid_port invalid_hostname)

  @doc "`status` of a shared publisher directory entry."
  @spec agent_publisher_directory_statuses() :: [String.t()]
  def agent_publisher_directory_statuses, do: ~w(listed suspended)

  @doc """
  `releaseReason` of a released hold; `mandate_revoked`: the mandate (or an
  ancestor) was revoked.
  """
  @spec agent_reservation_release_reasons() :: [String.t()]
  def agent_reservation_release_reasons,
    do: ~w(requested expired subject_erased mandate_revoked)

  @doc "The most mandates one `Lunixi.Identity.AgentMandates.revoke_all/2` call handles; repeat while `hasMore`."
  @spec agent_revoke_all_batch_limit() :: pos_integer()
  def agent_revoke_all_batch_limit, do: 500

  @doc "The shallowest `delegation.maxDepth` (the root mandate is depth 0)."
  @spec agent_delegation_min_depth() :: pos_integer()
  def agent_delegation_min_depth, do: 1

  @doc """
  `trust.session.status` of `Lunixi.Identity.Agents.verify/2` (`not_presented`:
  no session token sent).
  """
  @spec agent_trust_session_statuses() :: [String.t()]
  def agent_trust_session_statuses,
    do: ~w(active ended expired not_found not_presented not_opened)

  @doc "Members of `trust` of a verify answer with `include: [\"trust\"]`."
  @spec agent_trust_fields() :: [String.t()]
  def agent_trust_fields, do: ~w(publisher session bodyBound userConfirmed history)

  @doc "Members of `agentHistory` of a verify answer with `include: [\"agentHistory\"]`."
  @spec agent_history_fields() :: [String.t()]
  def agent_history_fields,
    do: ~w(issuerId firstSeenAt lastSeenAt last24h last30d windowCapped)

  @doc "Members of the answer of `Lunixi.Identity.Agents.get_issuer_history/3`."
  @spec agent_issuer_history_fields() :: [String.t()]
  def agent_issuer_history_fields,
    do:
      ~w(issuerId firstSeenAt lastSeenAt last24h last30d windowCapped keyId mandateRefusals invalidConfirmations sessionsEnded computedAt)

  @doc "Fields of `limits` of `Lunixi.Identity.AgentMandates.create/2`."
  @spec agent_mandate_limits_fields() :: [String.t()]
  def agent_mandate_limits_fields, do: ~w(perTransactionMax totalMax currency maxCount)

  @doc "Members of one link (`ancestors`, `children`) of `Lunixi.Identity.AgentMandates.get_chain/2`."
  @spec agent_mandate_chain_link_fields() :: [String.t()]
  def agent_mandate_chain_link_fields,
    do: ~w(id depth status agentIssuerId delegatedByIssuerId validUntil)

  @doc "Members of the answer of `Lunixi.Identity.AgentMandates.revoke_all/2`."
  @spec agent_revoke_all_result_fields() :: [String.t()]
  def agent_revoke_all_result_fields,
    do:
      ~w(selector mandatesRevoked alreadyRevoked reservationsReleased sessionsEnded processed hasMore batchLimit)

  @doc "Members of one entry (`items`) of `Lunixi.Identity.Agents.list_publisher_directory/1`."
  @spec agent_publisher_directory_entry_fields() :: [String.t()]
  def agent_publisher_directory_entry_fields,
    do:
      ~w(directoryId displayName issuerId signatureAgent keyDirectoryUrl status enabled issuerStatus updatedAt)

  @doc "The deepest delegation chain (`delegation.maxDepth` 1-3; the root mandate is depth 0)."
  @spec agent_delegation_max_depth() :: pos_integer()
  def agent_delegation_max_depth, do: 3

  @doc "The most agent endpoint domains per account."
  @spec agent_endpoint_domain_max() :: pos_integer()
  def agent_endpoint_domain_max, do: 50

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

  @doc """
  `agent.mandate.reason`, `mandateConsumption.outcome` and
  `mandateReservation.outcome` (besides `allowed`).
  `agent_operations_suspended`: your emergency stop is on;
  `issuer_inactive`: the agent publisher of the mandate (or of an ancestor)
  is inactive for your account; `parent_not_active`: an ancestor of a
  delegated mandate is no longer active; `amount_not_allowed`: a mandate that
  moves no money was used with an amount.
  """
  @spec agent_mandate_reason_codes() :: [String.t()]
  def agent_mandate_reason_codes,
    do:
      ~w(subject_mismatch revoked expired not_yet_valid exhausted agent_mismatch context_not_allowed recipient_not_allowed currency_mismatch per_transaction_limit count_limit total_limit not_found) ++
        ~w(action_not_allowed tool_not_allowed audience_mismatch amount_missing data_scope_not_allowed instrument_not_allowed institution_not_allowed action_per_transaction_limit action_count_limit action_total_limit velocity_amount_limit velocity_count_limit) ++
        ~w(confirmation_required body_not_bound) ++
        ~w(agent_operations_suspended issuer_inactive parent_not_active amount_not_allowed)

  @doc """
  `mandateConsumption.skippedReason`: why the mandate was not debited.
  `session_not_active` / `session_binding_mismatch` come with a
  `sessionToken`; `session_limit` / `catalog_version_unsupported` are also the
  `reason` of a session that was not opened.
  """
  @spec agent_consumption_skip_reasons() :: [String.t()]
  def agent_consumption_skip_reasons,
    do:
      ~w(consume_not_requested mandate_not_provided agent_not_verified subject_ref_missing replay_unprotected) ++
        ~w(session_not_active session_binding_mismatch session_limit catalog_version_unsupported) ++
        ~w(agent_operations_suspended)

  @doc """
  `outcome` of `Lunixi.Identity.Agents.commit_reservation/3` and
  `release_reservation/3` and `confirm_reservation/3`.
  `confirmation_required` and `confirmation_invalid` leave the hold open
  (`confirmationReason` carries the reason of `confirmation_invalid`);
  `confirmed` records the user's confirmation and the hold stays reserved.
  """
  @spec agent_reservation_outcomes() :: [String.t()]
  def agent_reservation_outcomes,
    do:
      ~w(committed released reservation_expired reservation_committed reservation_released amount_mismatch arguments_mismatch) ++
        ~w(confirmation_required confirmation_invalid confirmed) ++
        ~w(currency_mismatch action_mismatch recipient_mismatch agent_key_mismatch) ++
        ~w(agent_operations_suspended issuer_inactive parent_not_active)

  @doc "`reservationStatus` (an open reservation past its expiry is `expired`)."
  @spec agent_reservation_statuses() :: [String.t()]
  def agent_reservation_statuses, do: ~w(reserved committed released expired rejected)

  @doc """
  `recommendation.decision` of `Lunixi.Identity.Agents.verify/2` (only when
  you chose an agent policy in the panel) and the `recommendation` filter of
  `Lunixi.Identity.Agents.list_verifications/2`. Advice about the agent's
  call, not a payment or fraud decision: your own rule decides.
  """
  @spec agent_recommendation_decisions() :: [String.t()]
  def agent_recommendation_decisions, do: ~w(allow deny require_confirmation)

  @doc "The agent policies you can choose in the panel (`recommendation.policy`, `Lunixi.Identity.Agents.get_policy/1`)."
  @spec agent_policy_presets() :: [String.t()]
  def agent_policy_presets, do: ~w(strict balanced observe)

  @doc """
  `recommendation.reasonCodes` (and `wouldDecideReasonCodes`).
  `mandate_refused` comes with the mandate's own reason
  (`agent_mandate_reason_codes/0`).
  """
  @spec agent_recommendation_reason_codes() :: [String.t()]
  def agent_recommendation_reason_codes,
    do:
      ~w(agent_proof_failed agent_proof_missing mandate_not_provided mandate_refused confirmation_required) ++
        ~w(session_not_active session_binding_mismatch body_not_bound) ++
        ~w(agent_operations_suspended)

  @doc """
  Why a passkey confirmation was not accepted: `details.reason` of the 400
  `identity.agent_mandate.confirmation_invalid`
  (`Lunixi.Identity.AgentMandates.create/2`) and `confirmationReason` of a
  commit with outcome `confirmation_invalid`.
  """
  @spec agent_confirmation_reason_codes() :: [String.t()]
  def agent_confirmation_reason_codes,
    do:
      ~w(challenge_not_found challenge_used challenge_expired challenge_purpose_mismatch challenge_binding_mismatch) ++
        ~w(key_not_found key_revoked client_data_malformed client_data_type_mismatch client_data_challenge_mismatch) ++
        ~w(origin_not_allowed authenticator_data_malformed rp_id_hash_mismatch user_not_present user_not_verified) ++
        ~w(signature_invalid sign_count_regressed)

  @doc "`algorithm` of `Lunixi.Identity.AgentConfirmationKeys.register/2` (WebAuthn COSE -7, -257, -8)."
  @spec agent_confirmation_algorithms() :: [String.t()]
  def agent_confirmation_algorithms, do: ~w(ES256 RS256 EdDSA)

  @doc "`status` of a confirmation key (`status` filter of `Lunixi.Identity.AgentConfirmationKeys.list/2`)."
  @spec agent_confirmation_key_statuses() :: [String.t()]
  def agent_confirmation_key_statuses, do: ~w(active revoked)

  @doc "Content-Digest algorithms accepted for `agentProof.httpSignature.bodyDigest` (`bodyDigestAlgorithm` of the answer)."
  @spec agent_content_digest_algorithms() :: [String.t()]
  def agent_content_digest_algorithms, do: ~w(sha-256 sha-512)

  @doc """
  `agent.reasonCodes` when the agent's signature covers `content-digest` and
  the body could not be bound to it (`bodyBound` false).
  """
  @spec agent_content_digest_reason_codes() :: [String.t()]
  def agent_content_digest_reason_codes,
    do:
      ~w(signature_content_digest_missing signature_content_digest_malformed signature_content_digest_algorithm_unsupported) ++
        ~w(signature_body_digest_missing signature_body_digest_malformed signature_content_digest_algorithm_mismatch) ++
        ~w(signature_content_digest_mismatch)

  @doc """
  Version of the agent action catalog these values describe. A mandate
  stores the catalog version it was created with (`actionCatalogVersion`).
  Version 2 added the `auth` family and the `access` nature; a mandate
  created before version 2 cannot open agent sessions
  (`catalog_version_unsupported`).
  """
  @spec agent_action_catalog_version() :: pos_integer()
  def agent_action_catalog_version, do: 2

  @doc "Action families of catalog version 2."
  @spec agent_action_families() :: [String.t()]
  def agent_action_families,
    do:
      ~w(account transfer payee card payment wallet loan investment insurance open_banking commercial profile support auth)

  @doc """
  Action codes of catalog version 2, each `<family>.<type>`. The list is not
  closed: an unknown `<family>.<type>` code and `custom:<name>` are accepted
  too (the server treats them with the most cautious attributes unless the
  mandate gives its own).
  """
  @spec agent_actions() :: [String.t()]
  def agent_actions,
    do:
      ~w(account.balance_read account.transactions_read account.statement_read account.details_read account.open account.close) ++
        ~w(transfer.internal transfer.havale transfer.eft transfer.fast transfer.swift transfer.easy_address transfer.bulk) ++
        ~w(payee.add payee.remove payee.standing_order_create payee.auto_payment_create payee.scheduled_transfer_create) ++
        ~w(card.virtual_create card.status_change card.limit_change card.usage_settings_change card.installment card.cash_advance card.debt_payment) ++
        ~w(payment.card payment.wallet payment.qr payment.bill payment.tax payment.institution payment.lottery payment.donation) ++
        ~w(wallet.transfer wallet.withdraw_iban wallet.top_up wallet.points_spend) ++
        ~w(loan.application loan.offer_read loan.drawdown loan.early_repayment loan.restructure loan.overdraft_limit_change) ++
        ~w(investment.time_deposit_open investment.time_deposit_break investment.fund_trade investment.equity_trade investment.bond_trade investment.fx_trade investment.gold_trade investment.order_cancel) ++
        ~w(insurance.quote_read insurance.policy_purchase insurance.policy_cancel insurance.pension_contribution_change) ++
        ~w(open_banking.account_consent_grant open_banking.payment_consent_grant open_banking.consent_revoke) ++
        ~w(commercial.cheque_book_request commercial.letter_of_guarantee commercial.collection commercial.supplier_payment commercial.payroll_payment) ++
        ~w(profile.contact_change profile.credential_change profile.limit_setting_change profile.notification_change) ++
        ~w(support.ticket_create support.dispute_create support.document_request) ++
        ~w(auth.login auth.token_refresh auth.logout auth.signup auth.password_reset auth.session_list)

  @doc "`attributes.nature` of an action outside the catalog."
  @spec agent_action_natures() :: [String.t()]
  def agent_action_natures, do: ~w(money_movement commitment setting_change data_read access)

  @doc "`attributes.limitForms` of an action outside the catalog."
  @spec agent_action_limit_forms() :: [String.t()]
  def agent_action_limit_forms, do: ~w(amount count data_scope allow_list)

  @doc "`attributes.risk` of an action outside the catalog."
  @spec agent_action_risks() :: [String.t()]
  def agent_action_risks, do: ~w(low medium high)

  @doc """
  Error codes of the agent routes (`%Lunixi.Error{kind: :api, code: ...}`),
  by name. A mandate, reservation, confirmation key or verification that is
  not found arrives as HTTP 404 with the matching `*_not_found` code.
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
      verify_reservation_uncertain: "identity.agent_verify.reservation_uncertain",
      verify_policy_unavailable: "identity.agent_verify.policy_unavailable",
      mandate_invalid_input: "identity.agent_mandate.invalid_input",
      mandate_not_found: "identity.agent_mandate.not_found",
      mandate_idempotency_conflict: "identity.agent_mandate.idempotency_conflict",
      mandate_confirmation_invalid: "identity.agent_mandate.confirmation_invalid",
      mandate_invalid_cursor: "identity.agent_mandate.invalid_cursor",
      mandate_invalid_status_filter: "identity.agent_mandate.invalid_status_filter",
      reservation_not_found: "identity.agent_mandate.reservation_not_found",
      reservation_not_open: "identity.agent_mandate.reservation_not_open",
      receipt_not_found: "identity.agent_mandate.receipt_not_found",
      confirmation_key_invalid_input: "identity.agent_confirmation_key.invalid_input",
      confirmation_key_already_registered: "identity.agent_confirmation_key.already_registered",
      confirmation_key_rp_id_not_registered:
        "identity.agent_confirmation_key.rp_id_not_registered",
      confirmation_key_not_found: "identity.agent_confirmation_key.not_found",
      confirmation_key_invalid_cursor: "identity.agent_confirmation_key.invalid_cursor",
      confirmation_key_invalid_status_filter:
        "identity.agent_confirmation_key.invalid_status_filter",
      verification_invalid_filter: "identity.agent_verification.invalid_filter",
      verification_invalid_cursor: "identity.agent_verification.invalid_cursor",
      verification_not_found: "identity.agent_verification.not_found",
      session_invalid_input: "identity.agent_session.invalid_input",
      session_invalid_payload: "identity.agent_session.invalid_payload",
      session_invalid_token: "identity.agent_session.invalid_token",
      session_not_found: "identity.agent_session.not_found",
      session_unavailable: "identity.agent_session.unavailable",
      session_invalid_cursor: "identity.agent_session.invalid_cursor",
      session_invalid_status_filter: "identity.agent_session.invalid_status_filter",
      mandate_delegation_refused: "identity.agent_mandate.delegation_refused",
      policy_invalid_input: "identity.agent_policy.invalid_input",
      history_invalid_input: "identity.agent_history.invalid_input",
      history_issuer_not_found: "identity.agent_history.issuer_not_found",
      registry_invalid_input: "identity.agent_registry.invalid_input",
      endpoint_domain_invalid_input: "identity.agent_endpoint_domain.invalid_input",
      endpoint_domain_limit_reached: "identity.agent_endpoint_domain.limit_reached",
      endpoint_domain_not_found: "identity.agent_endpoint_domain.not_found",
      publisher_directory_invalid_input: "identity.agent_publisher_directory.invalid_input",
      publisher_directory_not_found: "identity.agent_publisher_directory.not_found",
      publisher_directory_not_enabled: "identity.agent_publisher_directory.not_enabled",
      publisher_directory_entry_suspended: "identity.agent_publisher_directory.entry_suspended",
      publisher_directory_issuer_conflict: "identity.agent_publisher_directory.issuer_conflict"
    ]
end
