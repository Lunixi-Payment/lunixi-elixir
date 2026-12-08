defmodule Lunixi.Identity.AgentRequest do
  @moduledoc false
  # Request checks of the agent routes (Lunixi.Identity.Agents,
  # Lunixi.Identity.AgentMandates, Lunixi.Identity.AgentConfirmationKeys).
  #
  # The rules mirror the gateway and identity validation of
  # `/api/v1/identity/agents`, `/api/v1/identity/agent-mandates` and
  # `/api/v1/identity/agent-confirmation-keys`
  # so that a request the gateway would refuse fails before it leaves the
  # process. A failed check is {:error, %Lunixi.Error{kind: :invalid}} whose
  # `fields` name the field path, never its value: signature headers,
  # customer and recipient references stay out of errors.
  #
  # Amounts are canonical minor-unit strings ("12500"); they are never turned
  # into numbers on the wire.

  alias Lunixi.{Error, Response, Routes}
  alias Lunixi.Identity.Values

  @idempotency_key ~r/\A[A-Za-z0-9._:-]{8,128}\z/
  @tool_name ~r/\A[A-Za-z0-9._:\/-]{1,128}\z/
  @agent_id ~r/\A[A-Za-z0-9._:\/@-]{1,128}\z/
  @method ~r/\A[A-Za-z]{1,16}\z/
  @currency ~r/\A[A-Z]{3}\z/
  # No leading or trailing whitespace, no line breaks (identity reference rule).
  @reference ~r/\A\S(?:[^\n\r\x{2028}\x{2029}]{0,254}\S)?\z/u
  # An agent signing key id (keyid): 1-128 printable ASCII characters
  # without spaces.
  @agent_key_id ~r/\A[\x21-\x7e]{1,128}\z/
  @max_recipient_display 128
  @max_recipient_display_digits 6
  # JavaScript's String.prototype.trim set: WhiteSpace (with U+FEFF) and
  # LineTerminator.
  @js_whitespace ~r/\A[\t\n\x{0B}\f\r\p{Zs}\x{2028}\x{2029}\x{FEFF}]+|[\t\n\x{0B}\f\r\p{Zs}\x{2028}\x{2029}\x{FEFF}]+\z/u
  @display_control ~r/[\x{00}-\x{1F}\x{7F}-\x{9F}\x{2028}\x{2029}]/u
  @decimal_digit ~r/\p{Nd}/u
  @directory_id ~r/\A[a-z0-9][a-z0-9._-]{0,63}\z/
  @domain_label ~r/\A[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\z/
  @ipv4 ~r/\A(?:(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9][0-9]|[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9][0-9]|[0-9])\z/
  @uuid ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/i
  @max_signature_header 8192
  @max_authority 255
  @max_path 2048
  @max_cursor 512
  @max_reason 256
  @max_reference 256
  @max_recipients 50
  @max_count 1_000_000
  @max_page 100
  @max_lookback_days 3660
  @max_actions 50
  @max_tools 50
  @max_list_refs 50
  @max_velocity_rules 5
  @max_audience 260
  @reserve_ttl 10..900
  @velocity_window 60..2_678_400
  # An action code: `<family>.<type>` or `custom:<name>`.
  @action_code ~r/\A(?:[a-z][a-z0-9_]{0,31}\.[a-z][a-z0-9_]{0,63}|custom:[a-z0-9][a-z0-9._-]{0,63})\z/
  @arguments_digest ~r/\Asha256:[0-9a-f]{64}\z/
  # One Content-Digest member computed over the body you received.
  @body_digest ~r/\A(?:sha-256|sha-512)=:[A-Za-z0-9+\/]+={0,2}:\z/
  @max_body_digest 160
  @base64url ~r/\A[A-Za-z0-9_-]+\z/
  @verification_id ~r/\Aagv_[0-9a-f]{32}\z/
  # An agent session token: "ags_" and base64url of 32 bytes.
  @session_token ~r/\Aags_[A-Za-z0-9_-]{43}\z/
  @session_ttl 60..86_400
  @session_idle 60..3_600
  # The passkey assertion: field and the most base64url characters it may have.
  @confirmation_limits [
    {"credentialId", 1364},
    {"clientDataJSON", 4096},
    {"authenticatorData", 2048},
    {"signature", 1024}
  ]
  @max_credential_id 1364
  @max_jwk_member 700
  @max_rp_id 253
  @reservation_list_statuses ~w(reserved committed released expired)

  @context_references ~w(recipientRef accountRef instrumentRef institutionRef)

  # ── Bodies ────────────────────────────────────────────────────────────────

  @doc false
  # Body of POST /api/v1/identity/agents/verify. `surface` and
  # `idempotencyKey` are required; `mandateId` needs `amount` unless `action`
  # is given; `amount` and `currency` go together; `reserve` and `consume`
  # cannot both be true; `reserveTtlSeconds` (10-900) only with `reserve`.
  # Raises through Routes.fail!/2 (use Routes.checked/1).
  def verify_body(request) do
    body = closed(Routes.fields(request, "IDENTITY_REQUEST"), nil, Values.agent_verify_fields())

    out = %{
      "agentProof" => agent_proof(body["agentProof"]),
      "surface" => one_of(body["surface"], "surface", Values.agent_surfaces()),
      "idempotencyKey" =>
        text(body["idempotencyKey"], "idempotencyKey",
          pattern: @idempotency_key,
          required: true
        )
    }

    out =
      if given?(body["mandateId"]),
        do: Map.put(out, "mandateId", mandate_id!(body["mandateId"])),
        else: out

    action = text(body["action"], "action", pattern: @action_code)
    has_amount = given?(body["amount"])

    if Map.has_key?(out, "mandateId") and not has_amount and is_nil(action),
      do: Routes.fail!("IDENTITY_REQUIRED", ["amount"])

    if has_amount != given?(body["currency"]),
      do: Routes.fail!("IDENTITY_REQUIRED", [if(has_amount, do: "currency", else: "amount")])

    out =
      if has_amount do
        out
        |> Map.put("amount", amount(body["amount"], "amount"))
        |> Map.put(
          "currency",
          text(body["currency"], "currency", pattern: @currency, required: true)
        )
      else
        out
      end

    out
    |> put_given("subjectRef", reference(body["subjectRef"], "subjectRef"))
    |> put_given("context", verify_context(body["context"]))
    |> put_given("consume", boolean(body["consume"], "consume"))
    |> reserve_fields(body)
    |> put_given("action", action)
    |> put_given(
      "argumentsDigest",
      text(body["argumentsDigest"], "argumentsDigest", pattern: @arguments_digest)
    )
    |> put_given("sessionToken", session_token(body["sessionToken"], false))
    |> put_given("include", verify_include(body["include"]))
  end

  # `include` of agents.verify: distinct values of
  # Values.agent_verify_include_values/0; nil or [] sends nothing.
  defp verify_include(nil), do: nil
  defp verify_include([]), do: nil

  defp verify_include(values) when is_list(values) do
    allowed = Values.agent_verify_include_values()

    if length(values) > length(allowed), do: Routes.fail!("IDENTITY_VALUE", ["include"])

    values
    |> Enum.with_index()
    |> Enum.reduce([], fn {value, index}, acc ->
      path = "include[#{index}]"
      checked = one_of(value, path, allowed)
      # Each value at most once, as the Node SDK checks.
      if checked in acc, do: Routes.fail!("IDENTITY_VALUE", [path])
      acc ++ [checked]
    end)
  end

  defp verify_include(_values), do: Routes.fail!("IDENTITY_VALUE", ["include"])

  @doc false
  # Body of POST /api/v1/identity/agents/sessions. `surface`, `mandateId`,
  # `subjectRef` and `idempotencyKey` are required; `ttlSeconds` 60-86400,
  # `idleTimeoutSeconds` 60-3600, `context` only `toolName`.
  def open_session_body(request) do
    body =
      closed(Routes.fields(request, "IDENTITY_REQUEST"), nil, Values.agent_session_open_fields())

    if not given?(body["mandateId"]), do: Routes.fail!("IDENTITY_REQUIRED", ["mandateId"])

    context =
      if Map.has_key?(body, "context") do
        context = closed(body["context"], "context", Values.agent_session_open_context_fields())
        tool_name = text(context["toolName"], "context.toolName", pattern: @tool_name)
        if tool_name, do: %{"toolName" => tool_name}
      end

    %{
      "agentProof" => agent_proof(body["agentProof"]),
      "surface" => one_of(body["surface"], "surface", Values.agent_surfaces()),
      "mandateId" => mandate_id!(body["mandateId"]),
      "subjectRef" =>
        text(body["subjectRef"], "subjectRef",
          pattern: @reference,
          max: @max_reference,
          required: true
        ),
      "idempotencyKey" => idempotency_key(body["idempotencyKey"])
    }
    |> put_given("ttlSeconds", integer(body["ttlSeconds"], "ttlSeconds", @session_ttl))
    |> put_given(
      "idleTimeoutSeconds",
      integer(body["idleTimeoutSeconds"], "idleTimeoutSeconds", @session_idle)
    )
    |> put_given("context", context)
  end

  @doc false
  # Body of POST /api/v1/identity/agents/sessions/introspect:
  # %{sessionToken, agentProof?}. The proof is sent only when given (with it
  # the answer carries session.binding).
  def introspect_session_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_session_introspect_fields()
      )

    %{"sessionToken" => session_token(body["sessionToken"], true)}
    |> put_given(
      "agentProof",
      if(Map.has_key?(body, "agentProof"), do: agent_proof(body["agentProof"]))
    )
  end

  @doc false
  # Body of POST /api/v1/identity/agents/sessions/:sessionId/refresh:
  # %{idempotencyKey, ttlSeconds?}.
  def refresh_session_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_session_refresh_fields()
      )

    %{"idempotencyKey" => idempotency_key(body["idempotencyKey"])}
    |> put_given("ttlSeconds", integer(body["ttlSeconds"], "ttlSeconds", @session_ttl))
  end

  @doc false
  # Body of POST /api/v1/identity/agents/sessions/:sessionId/end:
  # %{endReason?}; nil is %{} (logout).
  def end_session_body(nil), do: %{}

  def end_session_body(request) do
    body =
      closed(Routes.fields(request, "IDENTITY_REQUEST"), nil, Values.agent_session_end_fields())

    put_given(
      %{},
      "endReason",
      if(given?(body["endReason"]),
        do: one_of(body["endReason"], "endReason", Values.agent_session_requested_end_reasons())
      )
    )
  end

  @doc false
  # Filters of GET /api/v1/identity/agent-mandates/:mandateId/sessions:
  # limit (1-100), cursor, status (active, ended, expired).
  def session_list_query(filters) do
    query = filters(filters, ~w(limit cursor status))

    query
    |> page_query()
    |> put_given(
      "status",
      if(given?(query["status"]),
        do: one_of(query["status"], "status", Values.agent_session_statuses(), "IDENTITY_FILTER")
      )
    )
  end

  @doc false
  # A session id: session.id of an open_session answer (trimmed).
  def session_id!(value), do: uuid!(value, "sessionId")

  # The error names the field (`sessionToken`), never the token.
  defp session_token(value, required),
    do: text(value, "sessionToken", pattern: @session_token, required: required)

  @doc false
  # Body of POST /api/v1/identity/agents/reservations/:reservationId/commit:
  # %{amount?, argumentsDigest?, idempotencyKey, confirmation?, currency?,
  # action?, recipientRef?, agentKeyId?}; the last four are compared with the
  # hold only when given.
  def commit_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_reservation_commit_fields()
      )

    %{}
    |> put_given("amount", if(given?(body["amount"]), do: amount(body["amount"], "amount")))
    |> put_given(
      "argumentsDigest",
      text(body["argumentsDigest"], "argumentsDigest", pattern: @arguments_digest)
    )
    |> Map.put("idempotencyKey", idempotency_key(body["idempotencyKey"]))
    |> put_given(
      "confirmation",
      if(Map.has_key?(body, "confirmation"), do: confirmation(body["confirmation"]))
    )
    |> put_given("currency", text(body["currency"], "currency", pattern: @currency))
    |> put_given("action", text(body["action"], "action", pattern: @action_code))
    |> put_given("recipientRef", reference(body["recipientRef"], "recipientRef"))
    |> put_given("agentKeyId", text(body["agentKeyId"], "agentKeyId", pattern: @agent_key_id))
  end

  @doc false
  # Body of POST
  # /api/v1/identity/agents/reservations/:reservationId/confirmation-challenge:
  # nothing, or %{recipientDisplay} checked with the Node SDK's rule (see
  # recipient_display/1). The value is sent as given; errors never carry it.
  def reservation_challenge_body(nil), do: %{}

  def reservation_challenge_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_reservation_challenge_fields()
      )

    case body["recipientDisplay"] do
      nil -> %{}
      value -> %{"recipientDisplay" => recipient_display(value)}
    end
  end

  # As the Node SDK: at most 128 UTF-16 code units as given and at least one
  # after trimming; the trimmed text has no control or line-separator
  # characters and at most 6 decimal digits. Sent as given (the server trims).
  defp recipient_display(value) do
    if not (is_binary(value) and String.valid?(value)),
      do: Routes.fail!("IDENTITY_VALUE", ["recipientDisplay"])

    display = Regex.replace(@js_whitespace, value, "")
    units = value |> :unicode.characters_to_binary(:utf8, :utf16) |> byte_size() |> div(2)
    digits = @decimal_digit |> Regex.scan(display) |> length()

    if display == "" or units > @max_recipient_display or Regex.match?(@display_control, display) or
         digits > @max_recipient_display_digits,
       do: Routes.fail!("IDENTITY_VALUE", ["recipientDisplay"])

    value
  end

  @doc false
  # Body of POST /api/v1/identity/agents/reservations/:reservationId/confirm:
  # %{confirmation, idempotencyKey}; `confirmation` is required here.
  def confirm_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_reservation_confirm_fields()
      )

    if not Map.has_key?(body, "confirmation"),
      do: Routes.fail!("IDENTITY_REQUIRED", ["confirmation"])

    %{
      "confirmation" => confirmation(body["confirmation"]),
      "idempotencyKey" => idempotency_key(body["idempotencyKey"])
    }
  end

  @doc false
  # Body of POST /api/v1/identity/agents/reservations/:reservationId/release:
  # %{idempotencyKey}.
  def release_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_reservation_release_fields()
      )

    %{"idempotencyKey" => idempotency_key(body["idempotencyKey"])}
  end

  @doc false
  # Body of POST /api/v1/identity/agent-mandates. `perTransactionMax` cannot
  # exceed `totalMax` (compared exactly). With `challenge: true` it is the body
  # of POST /api/v1/identity/agent-mandates/confirmation-challenges: the same
  # body, and a `confirmation` member is not sent (the challenge is bound to
  # the body without it, so the same request can be passed to both calls).
  def create_mandate_body(request, challenge \\ false) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_mandate_create_fields()
      )

    body = if challenge, do: Map.delete(body, "confirmation"), else: body

    body
    |> mandate_fields()
    |> put_given(
      "confirmation",
      if(Map.has_key?(body, "confirmation"), do: confirmation(body["confirmation"]))
    )
  end

  @doc false
  # Body of POST /api/v1/identity/agent-mandates/:mandateId/delegations: the
  # mandate fields (checked as a create, the no-money rule included), the
  # delegating agent's `agentProof` (with `httpSignature`) and `idempotencyKey`; no
  # `confirmation` (refused as an unknown field).
  def delegation_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_delegation_create_fields()
      )

    if not given?(body["agentProof"]), do: Routes.fail!("IDENTITY_REQUIRED", ["agentProof"])
    proof = agent_proof(body["agentProof"])

    if not Map.has_key?(proof, "httpSignature"),
      do: Routes.fail!("IDENTITY_REQUIRED", ["agentProof.httpSignature"])

    body
    |> mandate_fields()
    |> Map.put("agentProof", proof)
    |> Map.put("idempotencyKey", idempotency_key(body["idempotencyKey"]))
  end

  # The mandate fields shared by a create and a delegation body. Without
  # money limits (a no-money mandate) `actions` must list catalog codes only
  # (Values.agent_actions/0, no custom:), and `confirmationAbove` and
  # `velocity[].maxAmount` are refused (IDENTITY_VALUE); which catalog
  # actions carry no amount is the server's decision. The same rule applies
  # to a delegation.
  defp mandate_fields(body) do
    # A mandate is granted to the publisher's agent (issuerId); the server
    # refuses actorId, so it is refused here instead of being dropped.
    agent = closed(body["agent"], "agent", ~w(issuerId actorId))

    if Map.has_key?(agent, "actorId"),
      do: Routes.fail!("IDENTITY_AGENT_ACTOR_NOT_SUPPORTED", ["agent.actorId"])

    out_agent = %{
      "issuerId" => text(agent["issuerId"], "agent.issuerId", pattern: @agent_id, required: true)
    }

    %{
      "subject" => subject(body["subject"]),
      "agent" => out_agent
    }
    |> put_given("limits", limits(body["limits"], only_catalog_actions?(body["actions"])))
    |> put_given("scope", if(Map.has_key?(body, "scope"), do: scope(body["scope"])))
    |> put_given("validFrom", instant(body["validFrom"], "validFrom", false))
    |> Map.put("validUntil", instant(body["validUntil"], "validUntil", true))
    |> mandate_scope_fields(body)
    |> put_given(
      "integrity",
      if(Map.has_key?(body, "integrity"), do: integrity(body["integrity"]))
    )
    |> put_given(
      "delegation",
      if(Map.has_key?(body, "delegation"), do: delegation(body["delegation"]))
    )
    |> no_money_rules()
  end

  defp only_catalog_actions?([_ | _] = actions),
    do: Enum.all?(actions, &(is_map(&1) and &1["code"] in Values.agent_actions()))

  defp only_catalog_actions?(_actions), do: false

  # A no-money mandate cannot carry confirmationAbove or velocity[].maxAmount.
  defp no_money_rules(%{"limits" => %{"perTransactionMax" => _}} = out), do: out

  defp no_money_rules(out) do
    if Map.has_key?(out, "confirmationAbove"),
      do: Routes.fail!("IDENTITY_VALUE", ["confirmationAbove"])

    out
    |> Map.get("velocity", [])
    |> Enum.with_index()
    |> Enum.each(fn {rule, index} ->
      if Map.has_key?(rule, "maxAmount"),
        do: Routes.fail!("IDENTITY_VALUE", ["velocity[#{index}].maxAmount"])
    end)

    out
  end

  # delegation: %{allowed, maxDepth?}; maxDepth 1-3 with allowed: true, none
  # with allowed: false.
  defp delegation(value) do
    delegation = closed(value, "delegation", Values.agent_mandate_delegation_fields())

    allowed =
      case delegation["allowed"] do
        nil -> Routes.fail!("IDENTITY_REQUIRED", ["delegation.allowed"])
        flag -> boolean(flag, "delegation.allowed")
      end

    depth =
      integer(
        delegation["maxDepth"],
        "delegation.maxDepth",
        Values.agent_delegation_min_depth()..Values.agent_delegation_max_depth()
      )

    cond do
      allowed and is_nil(depth) -> Routes.fail!("IDENTITY_REQUIRED", ["delegation.maxDepth"])
      allowed -> %{"allowed" => true, "maxDepth" => depth}
      not is_nil(depth) -> Routes.fail!("IDENTITY_VALUE", ["delegation.maxDepth"])
      true -> %{"allowed" => false}
    end
  end

  @doc false
  # Filters of GET /api/v1/identity/agent-mandates/:mandateId/reservations:
  # limit (1-100), cursor, status (reserved, committed, released, expired).
  def reservation_list_query(filters) do
    query = filters(filters, ~w(limit cursor status))

    query
    |> page_query()
    |> put_given(
      "status",
      if(given?(query["status"]),
        do: one_of(query["status"], "status", @reservation_list_statuses, "IDENTITY_FILTER")
      )
    )
  end

  @doc false
  # Filters of GET /api/v1/identity/agents/verifications: limit (1-100),
  # cursor, classification, mandateId, action, recommendation, sessionId,
  # createdFrom, createdTo (ISO 8601 text or a DateTime).
  def verification_list_query(filters) do
    query =
      filters(
        filters,
        ~w(limit cursor classification mandateId action recommendation sessionId createdFrom createdTo)
      )

    query
    |> page_query()
    |> put_given(
      "classification",
      if(given?(query["classification"]),
        do:
          one_of(
            query["classification"],
            "classification",
            Values.agent_classifications(),
            "IDENTITY_FILTER"
          )
      )
    )
    |> put_given(
      "mandateId",
      if(given?(query["mandateId"]),
        do: uuid!(query["mandateId"], "mandateId", "IDENTITY_FILTER")
      )
    )
    |> put_given(
      "action",
      text(query["action"], "action", pattern: @action_code, code: "IDENTITY_FILTER")
    )
    |> put_given(
      "recommendation",
      if(given?(query["recommendation"]),
        do:
          one_of(
            query["recommendation"],
            "recommendation",
            Values.agent_recommendation_decisions(),
            "IDENTITY_FILTER"
          )
      )
    )
    |> put_given(
      "sessionId",
      if(given?(query["sessionId"]),
        do: uuid!(query["sessionId"], "sessionId", "IDENTITY_FILTER")
      )
    )
    |> put_given(
      "createdFrom",
      instant(query["createdFrom"], "createdFrom", false, "IDENTITY_FILTER")
    )
    |> put_given("createdTo", instant(query["createdTo"], "createdTo", false, "IDENTITY_FILTER"))
  end

  @doc false
  # Body of POST /api/v1/identity/agent-confirmation-keys: %{subject,
  # credentialId, publicKey (JWK), algorithm, rpId}.
  def register_key_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_confirmation_key_register_fields()
      )

    %{
      "subject" => subject(body["subject"]),
      "credentialId" => base64url(body["credentialId"], "credentialId", @max_credential_id),
      "publicKey" => public_key(body["publicKey"]),
      "algorithm" =>
        one_of(body["algorithm"], "algorithm", Values.agent_confirmation_algorithms()),
      "rpId" => text(body["rpId"], "rpId", max: @max_rp_id, required: true)
    }
  end

  @doc false
  # Body of POST /api/v1/identity/agent-confirmation-keys/query: %{subject,
  # status?, limit?, cursor?}. The customer id travels in the body, never in
  # the URL.
  def key_list_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        ~w(subject status limit cursor)
      )

    limit = body["limit"]

    if not is_nil(limit) and not (is_integer(limit) and limit in 1..@max_page),
      do: Routes.fail!("IDENTITY_VALUE", ["limit"])

    %{"subject" => subject(body["subject"])}
    |> put_given(
      "status",
      if(given?(body["status"]),
        do: one_of(body["status"], "status", Values.agent_confirmation_key_statuses())
      )
    )
    |> put_given("limit", limit)
    |> put_given("cursor", text(body["cursor"], "cursor", max: @max_cursor))
  end

  @doc false
  # A confirmation key id: the UUID register returned (trimmed).
  def key_id!(value), do: uuid!(value, "keyId")

  @doc false
  # A verification id: verificationId of a verify answer (agv_ + 32
  # lowercase hex, trimmed).
  def verification_id!(value) do
    trimmed = if is_binary(value), do: String.trim(value)

    if is_binary(trimmed) and Regex.match?(@verification_id, trimmed),
      do: trimmed,
      else: Routes.fail!("IDENTITY_VALUE", ["verificationId"])
  end

  @doc false
  # Filters of GET /api/v1/identity/agent-mandates: limit (1-100), cursor, status.
  def mandate_list_query(filters) do
    query = filters(filters, ~w(limit cursor status parentMandateId))

    query
    |> page_query()
    |> put_given(
      "status",
      if(given?(query["status"]),
        do: one_of(query["status"], "status", Values.agent_mandate_statuses(), "IDENTITY_FILTER")
      )
    )
    |> put_given(
      "parentMandateId",
      if(given?(query["parentMandateId"]),
        do: uuid!(query["parentMandateId"], "parentMandateId", "IDENTITY_FILTER")
      )
    )
  end

  @doc false
  # Body of POST /api/v1/identity/agent-mandates/revoke-all: exactly one of
  # subjectRef and issuerId, reason? (at most 256 characters).
  def revoke_all_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_revoke_all_fields()
      )

    case {given?(body["subjectRef"]), given?(body["issuerId"])} do
      {false, false} -> Routes.fail!("IDENTITY_REQUIRED", ["subjectRef", "issuerId"])
      {true, true} -> Routes.fail!("IDENTITY_VALUE", ["subjectRef", "issuerId"])
      _ -> :ok
    end

    %{}
    |> put_given("subjectRef", reference(body["subjectRef"], "subjectRef"))
    |> put_given("issuerId", text(body["issuerId"], "issuerId", pattern: @agent_id))
    |> put_given("reason", text(body["reason"], "reason", max: @max_reason))
  end

  @doc false
  # Body of POST /api/v1/identity/agent-mandates/search: subjectRef (required,
  # checked like revoke_all), status?, issuerId?, limit? (1-100), cursor?. The
  # error names the field, never the customer id.
  def mandate_search_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_mandate_search_fields()
      )

    if not given?(body["subjectRef"]), do: Routes.fail!("IDENTITY_REQUIRED", ["subjectRef"])

    limit = body["limit"]

    if not is_nil(limit) and not (is_integer(limit) and limit in 1..@max_page),
      do: Routes.fail!("IDENTITY_VALUE", ["limit"])

    %{"subjectRef" => reference(body["subjectRef"], "subjectRef")}
    |> put_given(
      "status",
      if(given?(body["status"]),
        do: one_of(body["status"], "status", Values.agent_mandate_statuses())
      )
    )
    |> put_given("issuerId", text(body["issuerId"], "issuerId", pattern: @agent_id))
    |> put_given("limit", limit)
    |> put_given("cursor", text(body["cursor"], "cursor", max: @max_cursor))
  end

  @doc false
  # Body of PUT /api/v1/identity/agents/policy/emergency-stop: %{suspended,
  # reason?}; a reason (not blank, at most 256 characters) is required to
  # turn the stop on.
  def emergency_stop_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_emergency_stop_fields()
      )

    suspended =
      case body["suspended"] do
        nil -> Routes.fail!("IDENTITY_REQUIRED", ["suspended"])
        flag -> boolean(flag, "suspended")
      end

    reason = text(body["reason"], "reason", max: @max_reason)

    # A blank reason is dropped when turning the stop off (the server
    # normalises it) and refused when turning it on.
    reason =
      if is_nil(reason) or Regex.replace(@js_whitespace, reason, "") == "", do: nil, else: reason

    if suspended and is_nil(reason), do: Routes.fail!("IDENTITY_REQUIRED", ["reason"])

    put_given(%{"suspended" => suspended}, "reason", reason)
  end

  @doc false
  # An agent publisher (issuer) id; sent percent-encoded in the path.
  def issuer_id!(value),
    do:
      text(if(is_binary(value), do: String.trim(value), else: value), "issuerId",
        pattern: @agent_id,
        required: true
      )

  @doc false
  # Query of GET /api/v1/identity/agents/issuers/:issuerId/history: keyId?.
  def issuer_history_query(options) do
    query = filters(options, ~w(keyId))
    put_given(%{}, "keyId", text(query["keyId"], "keyId", pattern: @agent_id))
  end

  @doc false
  # A publisher directory entry id (trimmed).
  def directory_id!(value) do
    trimmed = if is_binary(value), do: String.trim(value)

    if is_binary(trimmed) and Regex.match?(@directory_id, trimmed),
      do: trimmed,
      else: Routes.fail!("IDENTITY_VALUE", ["directoryId"])
  end

  @doc false
  # An agent endpoint domain record id (a UUID).
  def domain_id!(value), do: uuid!(value, "domainId")

  @doc false
  # Body of POST /api/v1/identity/agents/endpoint-domains: %{domain}, sent as
  # given once it passes the server's rules (endpoint_domain_rejection/1).
  def endpoint_domain_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_endpoint_domain_fields()
      )

    domain = body["domain"]

    cond do
      not given?(domain) -> Routes.fail!("IDENTITY_REQUIRED", ["domain"])
      not is_binary(domain) -> Routes.fail!("IDENTITY_VALUE", ["domain"])
      true -> checked_endpoint_domain(domain)
    end
  end

  defp checked_endpoint_domain(domain) do
    case endpoint_domain_rejection(domain) do
      nil -> %{"domain" => domain}
      reason -> Routes.fail!("IDENTITY_VALUE", ["domain"], reason)
    end
  end

  @doc false
  # The server's parseAgentEndpointDomain: the rejection reason
  # (Values.agent_endpoint_domain_rejections/0) or nil for a valid domain. A
  # host with an optional port, lower-cased; no scheme, path, wildcard, user
  # info, whitespace or IP address; at least two labels of 1-63 [a-z0-9-] (no
  # leading or trailing hyphen), at most 253 characters, the last label not
  # all digits.
  def endpoint_domain_rejection(raw) when is_binary(raw) do
    trimmed = Regex.replace(@js_whitespace, raw, "")
    value = String.downcase(trimmed)

    cond do
      trimmed == "" -> "required"
      utf16_length(raw) > @max_audience -> "too_long"
      String.contains?(value, "://") -> "scheme_not_allowed"
      Regex.match?(~r/[\s\x{FEFF}\x{2028}\x{2029}\p{Zs}]/u, value) -> "whitespace_not_allowed"
      String.contains?(value, "*") -> "wildcard_not_allowed"
      String.contains?(value, "@") -> "userinfo_not_allowed"
      String.contains?(value, ["/", "?", "#"]) -> "path_not_allowed"
      String.starts_with?(value, "[") -> "ip_literal_not_allowed"
      true -> host_rejection(value)
    end
  end

  def endpoint_domain_rejection(_raw), do: "required"

  defp host_rejection(value) do
    case :binary.matches(value, ":") do
      [] -> name_rejection(value)
      _ -> port_rejection(value)
    end
  end

  defp port_rejection(value) do
    [port | rest] = value |> String.split(":") |> Enum.reverse()
    host = rest |> Enum.reverse() |> Enum.join(":")

    cond do
      not Regex.match?(~r/\A[1-9][0-9]{0,4}\z/, port) or String.to_integer(port) > 65_535 ->
        "invalid_port"

      String.contains?(host, ":") ->
        "ip_literal_not_allowed"

      true ->
        name_rejection(host)
    end
  end

  defp name_rejection(value) do
    value =
      if String.ends_with?(value, "."),
        do: binary_part(value, 0, byte_size(value) - 1),
        else: value

    labels = String.split(value, ".")

    cond do
      Regex.match?(@ipv4, value) ->
        "ip_literal_not_allowed"

      value == "" or byte_size(value) > 253 or length(labels) < 2 or
        Regex.match?(~r/\A[0-9]+\z/, List.last(labels)) or
          not Enum.all?(labels, &Regex.match?(@domain_label, &1)) ->
        "invalid_hostname"

      true ->
        nil
    end
  end

  defp utf16_length(value),
    do: value |> :unicode.characters_to_binary(:utf8, :utf16) |> byte_size() |> div(2)

  @doc false
  # Body of POST /api/v1/identity/agent-mandates/:mandateId/revoke: %{reason?}.
  def revoke_body(options) do
    options =
      if is_nil(options),
        do: %{},
        else: closed(Routes.fields(options, "IDENTITY_REQUEST"), nil, ~w(reason))

    put_given(%{}, "reason", text(options["reason"], "reason", max: @max_reason))
  end

  @doc false
  # A mandate id: the UUID the create call returned (trimmed).
  def mandate_id!(value), do: uuid!(value, "mandateId")

  @doc false
  # A reservation id: mandateReservation.reservationId of a verification.
  def reservation_id!(value), do: uuid!(value, "reservationId")

  defp uuid!(value, path, code \\ "IDENTITY_VALUE") do
    trimmed = if is_binary(value), do: String.trim(value)

    if is_binary(trimmed) and Regex.match?(@uuid, trimmed),
      do: trimmed,
      else: Routes.fail!(code, [path])
  end

  # ── Answers ───────────────────────────────────────────────────────────────

  @doc false
  # A mandate or reservation that is not found is answered with HTTP 404
  # (code identity.agent_mandate.not_found or
  # identity.agent_mandate.reservation_not_found), already an
  # {:error, %Lunixi.Error{kind: :api}}. An envelope with `success: false`
  # under HTTP 200 is still tolerated: it becomes the same error with the
  # envelope's meta.statusCode and code instead of an empty value.
  def reject_failure({:ok, %Response{envelope: %{"success" => false} = envelope} = response}) do
    status =
      case envelope["meta"] do
        %{"statusCode" => code} when is_integer(code) and code in 0..999 -> code
        _ -> 0
      end

    code = envelope["code"]

    {:error,
     %Error{
       kind: :api,
       status: status,
       request_id: response.request_id,
       code:
         if(is_binary(code) and Regex.match?(~r/\A[A-Za-z0-9_.:-]{1,128}\z/, code),
           do: code,
           else: "HTTP_ERROR"
         )
     }}
  end

  def reject_failure(result), do: result

  # ── Parts ─────────────────────────────────────────────────────────────────

  # `agentProof`: only an HTTP message signature forwarded exactly as it
  # reached your server. None (or an empty map) means "no proof".
  defp agent_proof(nil), do: %{}

  defp agent_proof(value) do
    if is_map(value) and not is_struct(value) and not is_nil(value["botTrust"]),
      do: Routes.fail!("IDENTITY_AGENT_PROOF_TYPE_UNSUPPORTED", ["agentProof.botTrust"])

    proof = closed(value, "agentProof", ~w(httpSignature botTrust))

    case proof["httpSignature"] do
      nil -> %{}
      signature -> %{"httpSignature" => http_signature(signature)}
    end
  end

  defp http_signature(value) do
    proof = closed(value, "agentProof.httpSignature", Values.agent_http_signature_fields())

    headers =
      Enum.reduce(~w(signature signatureInput signatureAgent), %{}, fn header, acc ->
        put_given(
          acc,
          header,
          text(proof[header], "agentProof.httpSignature." <> header, max: @max_signature_header)
        )
      end)

    path =
      text(proof["path"], "agentProof.httpSignature.path", max: @max_path, required: true)

    if not String.starts_with?(path, "/"),
      do: Routes.fail!("IDENTITY_VALUE", ["agentProof.httpSignature.path"])

    query =
      case text(proof["query"], "agentProof.httpSignature.query", max: @max_path) do
        "?" <> rest -> rest
        other -> other
      end

    headers
    |> Map.put(
      "method",
      proof["method"]
      |> text("agentProof.httpSignature.method", pattern: @method, required: true)
      |> String.upcase()
    )
    |> Map.put(
      "authority",
      text(proof["authority"], "agentProof.httpSignature.authority",
        max: @max_authority,
        required: true
      )
    )
    |> Map.put("path", path)
    |> put_given("query", query)
    |> put_given(
      "contentDigest",
      text(proof["contentDigest"], "agentProof.httpSignature.contentDigest",
        max: @max_signature_header
      )
    )
    |> put_given(
      "bodyDigest",
      text(proof["bodyDigest"], "agentProof.httpSignature.bodyDigest",
        pattern: @body_digest,
        max: @max_body_digest
      )
    )
  end

  # The passkey assertion: %{type: "webauthn", challengeId, credentialId,
  # clientDataJSON, authenticatorData, signature}, the last four base64url as
  # the browser returned them. Shape and sizes only; Lunixi verifies it.
  defp confirmation(value) do
    assertion =
      closed(
        value,
        "confirmation",
        Values.agent_confirmation_fields()
      )

    if assertion["type"] != "webauthn",
      do: Routes.fail!("IDENTITY_VALUE", ["confirmation.type"])

    Enum.reduce(
      @confirmation_limits,
      %{
        "type" => "webauthn",
        "challengeId" => uuid!(assertion["challengeId"], "confirmation.challengeId")
      },
      fn {name, max}, acc ->
        Map.put(acc, name, base64url(assertion[name], "confirmation." <> name, max))
      end
    )
  end

  defp subject(value) do
    subject = closed(value, "subject", ~w(type id))
    if subject["type"] != "account", do: Routes.fail!("IDENTITY_VALUE", ["subject.type"])

    %{
      "type" => "account",
      "id" =>
        text(subject["id"], "subject.id",
          pattern: @reference,
          max: @max_reference,
          required: true
        )
    }
  end

  # The public JWK of a passkey; private members (d, p, q ...) are refused.
  defp public_key(value) do
    jwk = closed(value, "publicKey", Values.agent_confirmation_key_public_key_fields())

    out =
      %{"kty" => one_of(jwk["kty"], "publicKey.kty", ~w(EC RSA OKP))}
      |> put_given(
        "crv",
        if(given?(jwk["crv"]), do: one_of(jwk["crv"], "publicKey.crv", ~w(P-256 Ed25519)))
      )

    ~w(x y n e)
    |> Enum.reduce(out, fn name, acc ->
      put_given(
        acc,
        name,
        if(given?(jwk[name]), do: base64url(jwk[name], "publicKey." <> name, @max_jwk_member))
      )
    end)
    |> put_given("alg", text(jwk["alg"], "publicKey.alg", max: 16))
    |> put_given("use", if(given?(jwk["use"]), do: one_of(jwk["use"], "publicKey.use", ~w(sig))))
    |> put_given("kid", text(jwk["kid"], "publicKey.kid", max: 128))
  end

  defp base64url(value, path, max),
    do: text(value, path, pattern: @base64url, max: max, required: true)

  # Filters of a list route (a map or keyword list; nil is none).
  defp filters(nil, _allowed), do: %{}

  defp filters(value, allowed),
    do: closed(Routes.fields(value, "IDENTITY_FILTER"), nil, allowed, "IDENTITY_FILTER")

  # limit (1-100) and cursor of a keyset-paginated list.
  defp page_query(query) do
    limit = query["limit"]

    if not is_nil(limit) and not (is_integer(limit) and limit in 1..@max_page),
      do: Routes.fail!("IDENTITY_FILTER", ["limit"])

    %{}
    |> put_given("limit", limit)
    |> put_given(
      "cursor",
      text(query["cursor"], "cursor", max: @max_cursor, code: "IDENTITY_FILTER")
    )
  end

  defp verify_context(nil), do: nil

  defp verify_context(value) do
    context = closed(value, "context", Values.agent_verify_context_fields())

    out =
      %{}
      |> put_given("toolName", text(context["toolName"], "context.toolName", pattern: @tool_name))
      |> put_given(
        "productContext",
        if(given?(context["productContext"]),
          do:
            one_of(
              context["productContext"],
              "context.productContext",
              Values.agent_product_contexts()
            )
        )
      )

    out =
      @context_references
      |> Enum.reduce(out, fn name, acc ->
        put_given(acc, name, reference(context[name], "context." <> name))
      end)
      |> put_given(
        "lookbackDays",
        integer(context["lookbackDays"], "context.lookbackDays", 0..@max_lookback_days)
      )

    if out == %{}, do: nil, else: out
  end

  defp reserve_fields(out, body) do
    reserve = boolean(body["reserve"], "reserve")

    if reserve == true and out["consume"] == true,
      do: Routes.fail!("IDENTITY_VALUE", ["reserve"])

    ttl = body["reserveTtlSeconds"]

    if not is_nil(ttl) and reserve != true,
      do: Routes.fail!("IDENTITY_VALUE", ["reserveTtlSeconds"])

    out
    |> put_given("reserve", reserve)
    |> put_given("reserveTtlSeconds", integer(ttl, "reserveTtlSeconds", @reserve_ttl))
  end

  # actions, tools, audience, velocity and confirmationAbove of a mandate
  # (all optional).
  defp mandate_scope_fields(out, body) do
    out
    |> put_given("actions", if(Map.has_key?(body, "actions"), do: actions(body["actions"])))
    |> put_given(
      "tools",
      if(Map.has_key?(body, "tools"),
        do:
          bounded_list(body["tools"], "tools", @max_tools, fn entry, path ->
            text(entry, path, pattern: @tool_name, required: true)
          end)
      )
    )
    |> put_given("audience", text(body["audience"], "audience", max: @max_audience))
    |> put_given("velocity", if(Map.has_key?(body, "velocity"), do: velocity(body["velocity"])))
    |> put_given(
      "confirmationAbove",
      if(Map.has_key?(body, "confirmationAbove"),
        do: nonnegative_amount(body["confirmationAbove"], "confirmationAbove")
      )
    )
  end

  # integrity: %{requireBodyBound}, the flag required and boolean.
  defp integrity(value) do
    integrity = closed(value, "integrity", Values.agent_mandate_integrity_fields())

    case integrity["requireBodyBound"] do
      nil -> Routes.fail!("IDENTITY_REQUIRED", ["integrity.requireBodyBound"])
      flag -> %{"requireBodyBound" => boolean(flag, "integrity.requireBodyBound")}
    end
  end

  defp actions(value) do
    entries =
      bounded_list(value, "actions", @max_actions, fn entry, path ->
        action =
          closed(entry, path, ~w(code attributes limits requiresConfirmation requireBodyBound))

        %{"code" => text(action["code"], path <> ".code", pattern: @action_code, required: true)}
        |> put_given(
          "attributes",
          if(Map.has_key?(action, "attributes"),
            do: action_attributes(action["attributes"], path <> ".attributes")
          )
        )
        |> put_given(
          "limits",
          if(Map.has_key?(action, "limits"),
            do: action_limits(action["limits"], path <> ".limits")
          )
        )
        |> put_given(
          "requiresConfirmation",
          boolean(action["requiresConfirmation"], path <> ".requiresConfirmation")
        )
        |> put_given(
          "requireBodyBound",
          boolean(action["requireBodyBound"], path <> ".requireBodyBound")
        )
      end)

    _seen =
      entries
      |> Enum.with_index()
      |> Enum.reduce(MapSet.new(), fn {%{"code" => code}, index}, seen ->
        if MapSet.member?(seen, code),
          do: Routes.fail!("IDENTITY_VALUE", ["actions[#{index}].code"])

        MapSet.put(seen, code)
      end)

    entries
  end

  defp action_attributes(value, path) do
    attributes = closed(value, path, ~w(nature limitForms risk reversible))
    forms = Values.agent_action_limit_forms()

    %{}
    |> put_given(
      "nature",
      if(Map.has_key?(attributes, "nature"),
        do: one_of(attributes["nature"], path <> ".nature", Values.agent_action_natures())
      )
    )
    |> put_given(
      "limitForms",
      if(Map.has_key?(attributes, "limitForms"),
        do:
          bounded_list(attributes["limitForms"], path <> ".limitForms", length(forms), fn entry,
                                                                                          entry_path ->
            one_of(entry, entry_path, forms)
          end)
      )
    )
    |> put_given(
      "risk",
      if(Map.has_key?(attributes, "risk"),
        do: one_of(attributes["risk"], path <> ".risk", Values.agent_action_risks())
      )
    )
    |> put_given("reversible", boolean(attributes["reversible"], path <> ".reversible"))
  end

  defp action_limits(value, path) do
    limits = closed(value, path, ~w(perTransactionMax totalMax maxCount dataScope allowList))

    out =
      %{}
      |> put_given(
        "perTransactionMax",
        if(Map.has_key?(limits, "perTransactionMax"),
          do: amount(limits["perTransactionMax"], path <> ".perTransactionMax")
        )
      )
      |> put_given(
        "totalMax",
        if(Map.has_key?(limits, "totalMax"),
          do: amount(limits["totalMax"], path <> ".totalMax")
        )
      )

    with %{"perTransactionMax" => per_transaction, "totalMax" => total} <- out,
         true <- String.to_integer(per_transaction) > String.to_integer(total) do
      Routes.fail!("IDENTITY_VALUE", [path <> ".perTransactionMax"])
    end

    out
    |> put_given("maxCount", integer(limits["maxCount"], path <> ".maxCount", 1..@max_count))
    |> put_given(
      "dataScope",
      if(Map.has_key?(limits, "dataScope"),
        do: data_scope(limits["dataScope"], path <> ".dataScope")
      )
    )
    |> put_given(
      "allowList",
      if(Map.has_key?(limits, "allowList"),
        do: allow_list(limits["allowList"], path <> ".allowList")
      )
    )
  end

  defp data_scope(value, path) do
    scope = closed(value, path, ~w(accountRefs lookbackDays))

    out =
      %{}
      |> put_given(
        "accountRefs",
        if(Map.has_key?(scope, "accountRefs"),
          do: reference_list(scope["accountRefs"], path <> ".accountRefs")
        )
      )
      |> put_given(
        "lookbackDays",
        integer(scope["lookbackDays"], path <> ".lookbackDays", 1..@max_lookback_days)
      )

    if out == %{}, do: Routes.fail!("IDENTITY_REQUIRED", [path]), else: out
  end

  defp allow_list(value, path) do
    names = ~w(recipientRefs instrumentRefs institutionRefs)
    list = closed(value, path, names)

    out =
      Enum.reduce(names, %{}, fn name, acc ->
        put_given(
          acc,
          name,
          if(Map.has_key?(list, name), do: reference_list(list[name], path <> "." <> name))
        )
      end)

    if out == %{}, do: Routes.fail!("IDENTITY_REQUIRED", [path]), else: out
  end

  defp velocity(value) do
    entries =
      bounded_list(value, "velocity", @max_velocity_rules, fn entry, path ->
        rule = closed(entry, path, ~w(windowSeconds maxAmount maxCount))

        out =
          %{
            "windowSeconds" =>
              integer(rule["windowSeconds"], path <> ".windowSeconds", @velocity_window) ||
                Routes.fail!("IDENTITY_REQUIRED", [path <> ".windowSeconds"])
          }
          |> put_given(
            "maxAmount",
            if(Map.has_key?(rule, "maxAmount"),
              do: amount(rule["maxAmount"], path <> ".maxAmount")
            )
          )
          |> put_given("maxCount", integer(rule["maxCount"], path <> ".maxCount", 1..@max_count))

        if map_size(out) == 1, do: Routes.fail!("IDENTITY_REQUIRED", [path])
        out
      end)

    _seen =
      entries
      |> Enum.with_index()
      |> Enum.reduce(MapSet.new(), fn {%{"windowSeconds" => window}, index}, seen ->
        if MapSet.member?(seen, window),
          do: Routes.fail!("IDENTITY_VALUE", ["velocity[#{index}].windowSeconds"])

        MapSet.put(seen, window)
      end)

    entries
  end

  # A list of 1-max entries, each checked by `check`.
  defp bounded_list(value, path, max, check) do
    if not (is_list(value) and length(value) in 1..max),
      do: Routes.fail!("IDENTITY_VALUE", [path])

    value
    |> Enum.with_index()
    |> Enum.map(fn {entry, index} -> check.(entry, "#{path}[#{index}]") end)
  end

  defp reference_list(value, path) do
    bounded_list(value, path, @max_list_refs, fn entry, entry_path ->
      text(entry, entry_path, pattern: @reference, max: @max_reference, required: true)
    end)
  end

  defp integer(nil, _path, _range), do: nil

  defp integer(value, _path, first..last//_)
       when is_integer(value) and value >= first and value <= last, do: value

  defp integer(_value, path, _range), do: Routes.fail!("IDENTITY_VALUE", [path])

  defp boolean(nil, _path), do: nil
  defp boolean(value, _path) when is_boolean(value), do: value
  defp boolean(_value, path), do: Routes.fail!("IDENTITY_VALUE", [path])

  defp idempotency_key(value),
    do: text(value, "idempotencyKey", pattern: @idempotency_key, required: true)

  defp nonnegative_amount(value, path) do
    if Lunixi.Money.valid?(value, false), do: value, else: Routes.fail!("MONEY_STRING", [path])
  end

  # limits: the three money fields together (none of them only for catalog
  # actions alone), maxCount when given; nil when nothing is sent.
  defp limits(nil, true), do: nil
  defp limits(nil, false), do: Routes.fail!("IDENTITY_REQUIRED", ["limits"])

  defp limits(value, only_catalog) do
    limits = closed(value, "limits", ~w(perTransactionMax totalMax currency maxCount))
    money = Enum.any?(~w(perTransactionMax totalMax currency), &given?(limits[&1]))

    if not money and not only_catalog,
      do: Routes.fail!("IDENTITY_REQUIRED", ["limits.perTransactionMax"])

    count = limits["maxCount"]

    if not is_nil(count) and not (is_integer(count) and count in 1..@max_count),
      do: Routes.fail!("IDENTITY_VALUE", ["limits.maxCount"])

    out = if money, do: money_limits(limits), else: %{}

    case put_given(out, "maxCount", count) do
      empty when empty == %{} -> nil
      limits_out -> limits_out
    end
  end

  defp money_limits(limits) do
    per_transaction = amount(limits["perTransactionMax"], "limits.perTransactionMax")
    total = amount(limits["totalMax"], "limits.totalMax")

    if String.to_integer(per_transaction) > String.to_integer(total),
      do: Routes.fail!("IDENTITY_VALUE", ["limits.perTransactionMax"])

    %{
      "perTransactionMax" => per_transaction,
      "totalMax" => total,
      "currency" =>
        text(limits["currency"], "limits.currency", pattern: @currency, required: true)
    }
  end

  defp scope(value) do
    scope = closed(value, "scope", ~w(productContexts recipientRefs))
    contexts = Values.agent_product_contexts()

    %{}
    |> put_given(
      "productContexts",
      list(scope["productContexts"], "scope.productContexts", length(contexts), fn entry, path ->
        one_of(entry, path, contexts)
      end)
    )
    |> put_given(
      "recipientRefs",
      list(scope["recipientRefs"], "scope.recipientRefs", @max_recipients, fn entry, path ->
        text(entry, path, pattern: @reference, max: @max_reference, required: true)
      end)
    )
  end

  defp list(nil, _path, _max, _check), do: nil

  defp list(value, path, max, check) do
    if not is_list(value) or length(value) > max, do: Routes.fail!("IDENTITY_VALUE", [path])

    value
    |> Enum.with_index()
    |> Enum.map(fn {entry, index} -> check.(entry, "#{path}[#{index}]") end)
  end

  # ISO 8601 text (a DateTime or Date value arrives here as ISO 8601 text).
  defp instant(value, path, required, code \\ "IDENTITY_VALUE") do
    case text(value, path, max: 40, required: required, code: code) do
      nil ->
        nil

      text ->
        valid =
          match?({:ok, _, _}, DateTime.from_iso8601(text)) or
            match?({:ok, _}, NaiveDateTime.from_iso8601(text)) or
            match?({:ok, _}, Date.from_iso8601(text))

        if valid, do: text, else: Routes.fail!(code, [path])
    end
  end

  defp reference(value, path), do: text(value, path, pattern: @reference, max: @max_reference)

  defp amount(value, path) do
    if Lunixi.Money.valid?(value, true), do: value, else: Routes.fail!("MONEY_STRING", [path])
  end

  defp one_of(value, path, allowed, code \\ "IDENTITY_VALUE"),
    do: if(value in allowed, do: value, else: Routes.fail!(code, [path]))

  # Text: nil when missing / nil / ""; otherwise a string of at most `max`
  # characters matching `pattern`.
  defp text(value, path, opts) do
    code = Keyword.get(opts, :code, "IDENTITY_VALUE")

    cond do
      not given?(value) ->
        if Keyword.get(opts, :required, false), do: Routes.fail!("IDENTITY_REQUIRED", [path])
        nil

      not is_binary(value) ->
        Routes.fail!(code, [path])

      String.length(value) > Keyword.get(opts, :max, :infinity) ->
        Routes.fail!(code, [path])

      Keyword.has_key?(opts, :pattern) and not Regex.match?(opts[:pattern], value) ->
        Routes.fail!(code, [path])

      true ->
        value
    end
  end

  # A map with only the `allowed` keys (nil members dropped). `path` names the
  # map in errors (nil for the request itself).
  defp closed(value, path, allowed, code \\ "IDENTITY_FIELD") do
    if not (is_map(value) and not is_struct(value)),
      do:
        Routes.fail!(if(is_nil(path), do: "IDENTITY_REQUEST", else: "IDENTITY_VALUE"), [
          path || "request"
        ])

    Enum.reduce(value, %{}, fn {key, entry}, acc ->
      if key not in allowed, do: Routes.fail!(code, [join(path, key)])
      if is_nil(entry), do: acc, else: Map.put(acc, key, entry)
    end)
  end

  defp join(nil, key), do: to_string(key)
  defp join(path, key), do: "#{path}.#{key}"

  defp given?(value), do: value not in [nil, ""]

  defp put_given(map, _key, nil), do: map
  defp put_given(map, key, value), do: Map.put(map, key, value)
end
