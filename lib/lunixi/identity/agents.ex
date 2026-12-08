defmodule Lunixi.Identity.Agents do
  @moduledoc """
  Agent verification without a browser — `POST /api/v1/identity/agents/verify`.
  Call it from your server with your API key.

  The answer is evidence, not an allow / deny decision, and it never starts a
  payment: your own rule decides. An agent that could not be verified is an
  answer (`agent.classification` `"verification_failed"` or `"none"`), not an
  error.

  With `reserve: true` the amount (or count) is held instead of debited:
  confirm the hold with `commit_reservation/3` once your tool succeeded, give
  it back with `release_reservation/3` when it failed or your own rule
  refused. A hold that is neither committed nor released is given back when
  it expires. `arguments_digest/1` binds the hold to the exact tool
  arguments.

  When you chose an agent policy in the panel, the answer also carries
  `recommendation` (`allow`, `deny` or `require_confirmation` with reason
  codes). It is advice about the agent's call, not a payment or fraud
  decision: Lunixi never acts on it and your own rule still decides.
  `list_verifications/2` and `get_verification/2` read the durable record of
  every verification; `get_policy/1` the policy you chose.

  `open_session/2` lets the agent log in with the user's mandate instead of
  the user's password; `introspect_session/2` (or `verify/2` with
  `sessionToken`) checks the session on each later call; `refresh_session/3`
  and `end_session/3` extend and end it. The session token is a secret
  returned once: keep it on your server.

  `include: ["trust", "agentHistory"]` on `verify/2` names the trust layers
  separately (`trust`: `publisher`, `session`, `bodyBound`, `userConfirmed`,
  `history`; "verified" is not "trusted") and adds the facts about the
  publisher (`agentHistory`; facts, not a score). `set_emergency_stop/2`
  suspends every agent operation at once; `get_issuer_history/3`,
  `list_endpoint_domains/1`, `add_endpoint_domain/2`,
  `remove_endpoint_domain/2`, `list_publisher_directory/1`,
  `enable_publisher_directory_entry/2` and
  `disable_publisher_directory_entry/2` manage what your account knows about
  agent publishers and endpoints.

  Requests are maps or keyword lists with the gateway's camelCase names
  (string or atom keys), checked before anything is sent. A refused request is
  `{:error, %Lunixi.Error{kind: :invalid}}` whose `fields` name the field
  path, never its value:

    * `IDENTITY_REQUEST`: the request is not a map
    * `IDENTITY_FIELD`: an unknown field (see
      `Lunixi.Identity.Values.agent_verify_fields/0`)
    * `IDENTITY_REQUIRED`: a required field is missing (`surface`,
      `idempotencyKey`, `amount` with `mandateId` unless `action` is given,
      `amount` and `currency` together, the signature's `method`,
      `authority`, `path`)
    * `IDENTITY_VALUE`: a value breaks the gateway's rule
    * `MONEY_STRING`: `amount` is not canonical minor-unit text (`"12500"`)
    * `IDENTITY_AGENT_PROOF_TYPE_UNSUPPORTED`: `agentProof.botTrust` was given
      (only HTTP message signatures are accepted; the gateway answers 400
      `identity.agent_verify.proof_type_unsupported`)
    * `IDENTITY_AGENT_ACTOR_NOT_SUPPORTED`: `agent.actorId` was given to
      `Lunixi.Identity.AgentMandates.create/2` or
      `create_confirmation_challenge/2` (not supported: a mandate is granted to
      the publisher's agent, `agent.issuerId`; the server refuses the field)
  """

  alias Lunixi.Routes
  alias Lunixi.Identity.{AgentRequest, ArgumentsDigest, ConfirmationChallenge, Values}

  @type client :: GenServer.server()
  @type result :: {:ok, term()} | {:error, Lunixi.Error.t()}

  @doc """
  Verifies the agent proof that reached your server and checks (optionally
  debits) an agent mandate.

  `request`: `agentProof` (`%{httpSignature: %{signature, signatureInput,
  signatureAgent, method, authority, path, query?, contentDigest?,
  bodyDigest?}}`; missing or `%{}` for
  "no proof", sent as `{}`), `surface` (`"api"` | `"mcp"`), `idempotencyKey`,
  `mandateId?`, `amount?`, `currency?`, `subjectRef?`, `context?`
  (`toolName?`, `productContext?`, `recipientRef?`, `accountRef?`,
  `lookbackDays?` 0–3660, `instrumentRef?`, `institutionRef?`), `consume?`,
  `reserve?`, `reserveTtlSeconds?` (10–900, default 300, only with
  `reserve: true`), `action?` (a code of
  `Lunixi.Identity.Values.agent_actions/0`, another `<family>.<type>` or
  `custom:<name>`), `argumentsDigest?` (see `arguments_digest/1`),
  `sessionToken?` (the agent session token the agent presented, from
  `open_session/2`; the answer then carries `session` with `status` and
  `binding`, and the mandate is not debited or held when the session is not
  active, `session_not_active`, or the agent that signed this call did not
  open it, `session_binding_mismatch`). The
  signature headers are forwarded exactly as given; `method` is sent
  upper-cased and a leading `?` of `query` dropped.

  The idempotency key travels in the body (8–128 of `A-Z a-z 0-9 . _ : -`),
  not as an `Idempotency-Key` header. Send the same key for a retry of the
  same request: the first answer comes back with `replayed: true` and the
  mandate is not debited twice. The same key with a different request is 409
  `identity.agent_verify.idempotency_conflict`. `mandateId` needs `amount`
  unless `action` is given (actions that move no money); `amount` (canonical
  minor-unit text) and `currency` go together; `reserve` and `consume` cannot
  both be true.

  `contentDigest` is the agent request's `Content-Digest` header as it
  arrived (at most 8192 characters); `bodyDigest` is the digest you computed
  over the body you received (`content_digest/1`; `sha-256` or `sha-512`, at
  most 160 characters). The raw body is never sent.

  Returns `verificationId`, `snapshotId`, `surface`, `agent`,
  `mandateConsumption`, `mandateReservation` (only with `reserve`; carries
  `reservationId` and `expiresAt` when the hold was made), `action` (only
  with `action`), `proof`, `bodyBound`, `bodyDigestAlgorithm` (only when
  `bodyBound`), `recommendation` (only when you chose an agent policy:
  `decision`, `reasonCodes`, `policy`, `policyVersion`, with `observe` also
  `wouldDecide` and `wouldDecideReasonCodes`), `computedAt`, `expiresAt`,
  `replayed`. `agent.mandate.userConfirmed` is true when the mandate itself was
  confirmed with the user's passkey when it was created (the debit or hold
  reports `mandateUserConfirmed`); it is not a confirmation of this use.
  `proof.token` (the signed evidence) is present only when
  `proof.verifiable` is true. `bodyBound` is true when the verified signature
  covers `content-digest` and that digest equals your `bodyDigest`; when it is
  false `agent.reasonCodes` may carry
  `Lunixi.Identity.Values.agent_content_digest_reason_codes/0`. A hold made by
  this call stays held even when the recommendation is `deny` (release it
  yourself); a replay returns the recommendation of the first answer.
  """
  @spec verify(client(), map() | keyword()) :: result()
  def verify(client, request) do
    with {:ok, body} <- Routes.checked(fn -> AgentRequest.verify_body(request) end) do
      client
      |> Routes.dispatch(%{code: "IDENTITY"}, Values.route("verifyAgent"), body: body)
      |> AgentRequest.reject_failure()
      |> Routes.data()
    end
  end

  @doc """
  Confirms a hold that `verify/2` made with `reserve: true`
  (`POST /api/v1/identity/agents/reservations/{reservationId}/commit`).

  `request`: `amount?` (must equal the held amount; none for an action that
  moves no money), `argumentsDigest?` (must equal the digest given to
  `verify/2`), `idempotencyKey`, `confirmation?` (the user's passkey assertion
  for a challenge from `create_reservation_confirmation_challenge/2`:
  `%{type: "webauthn", challengeId, credentialId, clientDataJSON,
  authenticatorData, signature}`, base64url as the browser returned them),
  `currency?`, `action?`, `recipientRef?` (your recipient reference, hashed
  by the server and never stored), `agentKeyId?` (the `keyid` of the agent
  call that runs the tool). The last four are compared with the hold only
  when given: a mismatch answers `currency_mismatch`, `action_mismatch`,
  `recipient_mismatch` or `agent_key_mismatch` and the hold stays open.
  Returns `mandateId`, `reservationId`, `outcome`, `applied`, `replayed`,
  `reservationStatus`, `status`, `consumedTotal`, `consumedCount`,
  `availableTotal`, `confirmationRequired?`, `userConfirmed` (always
  present: a verified user confirmation is recorded on the hold),
  `confirmationReason?`: a hold that was not committed
  (`reservation_expired`, `reservation_released`, `amount_mismatch`,
  `arguments_mismatch`, `confirmation_required`, `confirmation_invalid`) is
  `{:ok, %{"applied" => false}}`, not an error. With `confirmation_required`
  (none was sent) or `confirmation_invalid` (`confirmationReason`, one of
  `Lunixi.Identity.Values.agent_confirmation_reason_codes/0`) the hold stays
  open: ask for a new challenge and commit again. A hold already confirmed
  with `confirm_reservation/3` needs no assertion. A committed hold gets a
  transaction receipt (`get_reservation_receipt/2`). A reservation that is not
  found is
  `{:error, %Lunixi.Error{kind: :api, status: 404, code: "identity.agent_mandate.reservation_not_found"}}`.
  """
  @spec commit_reservation(client(), String.t(), map() | keyword()) :: result()
  def commit_reservation(client, reservation_id, request) do
    with {:ok, {id, body}} <-
           Routes.checked(fn ->
             {AgentRequest.reservation_id!(reservation_id), AgentRequest.commit_body(request)}
           end) do
      reservation_call(client, "commitAgentReservation", id, body)
    end
  end

  @doc """
  Verifies the user's passkey confirmation of a held amount before your tool
  runs (`POST /api/v1/identity/agents/reservations/{reservationId}/confirm`)
  and records it on the hold, which stays reserved: commit it later without an
  assertion once your tool succeeded, or release it.

  `request`: `confirmation` (required; the assertion for a challenge from
  `create_reservation_confirmation_challenge/2`), `idempotencyKey`. Returns the
  step answer (as `commit_reservation/3`) with `outcome` `confirmed`, or
  `confirmation_invalid` (`confirmationReason`), `reservation_expired`,
  `reservation_committed`, `reservation_released` with `"applied" => false`;
  a hold that is already confirmed answers `confirmed` with
  `"applied" => false`. `userConfirmed` is always present. A reservation that
  is not found is an `:api` error with status 404 and code
  `identity.agent_mandate.reservation_not_found`.
  """
  @spec confirm_reservation(client(), String.t(), map() | keyword()) :: result()
  def confirm_reservation(client, reservation_id, request) do
    with {:ok, {id, body}} <-
           Routes.checked(fn ->
             {AgentRequest.reservation_id!(reservation_id), AgentRequest.confirm_body(request)}
           end) do
      reservation_call(client, "confirmAgentReservation", id, body)
    end
  end

  @doc """
  Gives a hold back
  (`POST /api/v1/identity/agents/reservations/{reservationId}/release`) when
  your tool failed or your own rule refused. `request`: `idempotencyKey`. A
  committed hold is never reversed and an expired one is already released:
  both are `{:ok, %{"applied" => false}}` with the `outcome`. A reservation
  that is not found is an `:api` error with status 404.
  """
  @spec release_reservation(client(), String.t(), map() | keyword()) :: result()
  def release_reservation(client, reservation_id, request) do
    with {:ok, {id, body}} <-
           Routes.checked(fn ->
             {AgentRequest.reservation_id!(reservation_id), AgentRequest.release_body(request)}
           end) do
      reservation_call(client, "releaseAgentReservation", id, body)
    end
  end

  @doc """
  The `argumentsDigest` of a tool call's arguments: `{:ok, "sha256:" <> hex}`
  with the lowercase hex SHA-256 of the canonical JSON of `value` (RFC 8785,
  integers only). Every Lunixi SDK returns the same digest for the same
  arguments.

  `value` may hold `nil`, `true`, `false`, strings, other atoms (as their
  text), integers, lists and maps with string or atom keys. Pass amounts and
  decimals as strings: a float that is not a whole number or an integer
  beyond ±9007199254740991 is
  `{:error, %Lunixi.Error{kind: :invalid, code: "IDENTITY_ARGUMENTS_DIGEST_NUMBER"}}`;
  a tuple (a keyword list is a list of tuples, not a map), a struct, a pid,
  invalid UTF-8 or a key given both as a string and an atom is
  `IDENTITY_ARGUMENTS_DIGEST_VALUE`. `fields` names the path, never the
  value.
  """
  @spec arguments_digest(term()) :: {:ok, String.t()} | {:error, Lunixi.Error.t()}
  def arguments_digest(value), do: ArgumentsDigest.digest(value)

  @doc """
  A single-use challenge for the user's passkey prompt before
  `commit_reservation/3`
  (`POST /api/v1/identity/agents/reservations/{reservationId}/confirmation-challenge`).
  It is derived from this open hold and expires after 5 minutes (never after
  the hold).

  `request` (optional): `recipientDisplay?`, the recipient as you will show it,
  masked by you (`"TR** **** **** **** **** **26"`): at most 128 characters,
  not blank, no control characters, at most 6 digits; it is sent as given (the
  server trims it), comes back in `statement.recipient` and is not stored. A value breaking these rules is
  `IDENTITY_VALUE` with `fields: ["recipientDisplay"]` (never the value).

  Returns `challengeId`, `challenge`, `purpose`, `expiresAt`, `serverNonce`,
  `contextDigest`, `context` (`typ`, `v`, `mandateId`, `reservationId`,
  `action`, `amount`, `currency`, `recipientHash` when the hold has a
  recipient, `argumentsDigest`, `agentIssuerId`, `agentKeyId`, `expiresAt`)
  and `statement` (`action`, `amount`, `currency`, `recipient` when you sent
  one, `agentPublisher`). Check the answer with
  `verify_confirmation_challenge/1`, show `statement` to the user exactly as
  returned, and only then pass `challenge` (base64url) to the browser's
  passkey prompt; send the assertion to `confirm_reservation/3` or as
  `confirmation` of `commit_reservation/3`. A hold that is no longer open is
  an `:api` error with status 409 and code
  `identity.agent_mandate.reservation_not_open`; one that is not found,
  status 404 and `identity.agent_mandate.reservation_not_found`.
  """
  @spec create_reservation_confirmation_challenge(client(), String.t(), map() | keyword() | nil) ::
          result()
  def create_reservation_confirmation_challenge(client, reservation_id, request \\ nil) do
    with {:ok, {id, body}} <-
           Routes.checked(fn ->
             {AgentRequest.reservation_id!(reservation_id),
              AgentRequest.reservation_challenge_body(request)}
           end) do
      reservation_call(client, "createAgentReservationConfirmationChallenge", id, body)
    end
  end

  @doc """
  The transaction receipt of a committed hold
  (`GET /api/v1/identity/agents/reservations/{reservationId}/receipt`):
  `reservationId`, `mandateId`, `receipt` (the agent verification with
  `verificationId`, `bodyBound` and the signature digest; the hold; the
  user's confirmation with the credential hash, challenge, context and
  statement digests; the commit time; `nil` after the customer's data was
  erased), `receiptDigest` (SHA-256 of the canonical JSON of `receipt`),
  `signingAlg`, `verifiable`, `receiptJws` and `signingKid` (only when
  `verifiable`), `createdAt` and `subjectErasedAt` (only after an erasure). A
  reservation that is not found is an `:api` error with status 404 and code
  `identity.agent_mandate.reservation_not_found`; one without a receipt (not
  committed), status 404 and `identity.agent_mandate.receipt_not_found`.
  """
  @spec get_reservation_receipt(client(), String.t()) :: result()
  def get_reservation_receipt(client, reservation_id) do
    with {:ok, id} <- Routes.checked(fn -> AgentRequest.reservation_id!(reservation_id) end) do
      client
      |> Routes.dispatch(%{code: "IDENTITY"}, Values.route("getAgentReservationReceipt"),
        params: %{"reservationId" => id}
      )
      |> AgentRequest.reject_failure()
      |> Routes.data()
    end
  end

  @doc """
  Whether a reservation challenge (the answer of
  `create_reservation_confirmation_challenge/3`) is consistent: `challenge` is
  `base64url(SHA-256(serverNonce bytes ‖ contextDigest bytes))` of the digest
  of `context`, and `contextDigest`, when present, is that digest (the
  lowercase hex SHA-256 of the canonical JSON of `context`); both compared in
  constant time. Anything malformed, a context whose `typ` is not
  `agent_confirmation_context`, whose `v` is not 1 or with a member other than
  `v` that is not a string or `nil`, an answer without `serverNonce` /
  `context` (a challenge that is not derived) or an answer that is not a map
  answers `false`. It does not check that the context is the transaction you
  expect: compare `context` with your own record before showing the
  statement. No request is sent.
  """
  @spec verify_confirmation_challenge(term()) :: boolean()
  def verify_confirmation_challenge(answer), do: ConfirmationChallenge.verify(answer)

  @doc """
  The `contextDigest` of a confirmation context: `{:ok, hex}` with the
  lowercase hex SHA-256 of its canonical JSON. Anything that is not a map is
  `{:error, %Lunixi.Error{kind: :invalid, code: "IDENTITY_CONFIRMATION_CONTEXT"}}`;
  a value canonical JSON cannot encode is the error of `arguments_digest/1`.
  """
  @spec confirmation_context_digest(term()) :: {:ok, String.t()} | {:error, Lunixi.Error.t()}
  def confirmation_context_digest(context), do: ConfirmationChallenge.context_digest(context)

  @doc """
  The `challenge` derived from a server nonce (base64url of 32 bytes) and a
  context digest (64 lowercase hex): `{:ok, challenge}` with
  `base64url(SHA-256(serverNonce bytes ‖ contextDigest bytes))` without
  padding. A malformed input is
  `{:error, %Lunixi.Error{kind: :invalid, code: "IDENTITY_VALUE"}}` whose
  `fields` name it (`serverNonce` or `contextDigest`), never its value.
  """
  @spec derive_confirmation_challenge(term(), term()) ::
          {:ok, String.t()} | {:error, Lunixi.Error.t()}
  def derive_confirmation_challenge(server_nonce, context_digest),
    do: ConfirmationChallenge.derive(server_nonce, context_digest)

  @doc """
  The durable record of your agent verifications, newest first, as
  `%Lunixi.Page{}`. Filters: `limit` (1–100), `cursor` (send `next_cursor`
  back unchanged), `classification`
  (`Lunixi.Identity.Values.agent_classifications/0`), `mandateId`, `action`,
  `recommendation` (`Lunixi.Identity.Values.agent_recommendation_decisions/0`),
  `sessionId` (an agent session: the verification that opened it and those
  made with its token), `createdFrom` / `createdTo` (ISO 8601 text or a `DateTime`, both
  inclusive). A record carries no raw signature, customer reference or body
  digest. A bad filter is `IDENTITY_FILTER`.
  """
  @spec list_verifications(client(), map() | keyword() | nil) ::
          {:ok, Lunixi.Page.t()} | {:error, Lunixi.Error.t()}
  def list_verifications(client, filters \\ %{}) do
    with {:ok, query} <- Routes.checked(fn -> AgentRequest.verification_list_query(filters) end) do
      client
      |> Routes.dispatch(%{code: "IDENTITY"}, Values.route("listAgentVerifications"),
        query: query
      )
      |> AgentRequest.reject_failure()
      |> Routes.route_page()
    end
  end

  @doc """
  One verification record by the `verificationId` of the `verify/2` answer.
  Not found (or another merchant's) is an `:api` error with status 404 and
  code `identity.agent_verification.not_found`.
  """
  @spec get_verification(client(), String.t()) :: result()
  def get_verification(client, verification_id) do
    with {:ok, id} <- Routes.checked(fn -> AgentRequest.verification_id!(verification_id) end) do
      client
      |> Routes.dispatch(%{code: "IDENTITY"}, Values.route("getAgentVerification"),
        params: %{"verificationId" => id}
      )
      |> AgentRequest.reject_failure()
      |> Routes.data()
    end
  end

  @doc """
  The agent policy you chose in the panel: `policy` (`%{"preset",
  "version", "changedBy", "changedAt"}` or `nil` when none was chosen;
  `verify/2` then answers no recommendation) and `history` (newest first).
  Read only: the policy is changed in the panel.
  """
  @spec get_policy(client()) :: result()
  def get_policy(client) do
    client
    |> Routes.dispatch(%{code: "IDENTITY"}, Values.route("getAgentPolicy"))
    |> AgentRequest.reject_failure()
    |> Routes.data()
  end

  @doc """
  The agent emergency stop (`GET /api/v1/identity/agents/policy/emergency-stop`):
  `suspended`, `version`, `changedBy`, `changedAt`, `reason` (of the last
  change; `nil` when never changed) and `history` (recent changes, newest
  first).
  """
  @spec get_emergency_stop(client()) :: result()
  def get_emergency_stop(client), do: agent_call(client, "getAgentEmergencyStop", [])

  @doc """
  Turns the agent emergency stop on or off
  (`PUT /api/v1/identity/agents/policy/emergency-stop`).

  `request`: `suspended` (boolean), `reason?` (required when `suspended` is
  true: not blank, at most 256 characters; a missing one is
  `IDENTITY_REQUIRED` with `fields` `["reason"]`). While the stop is on, no
  agent debit, hold, confirmation, commit, session opening or session refresh
  happens (reason `agent_operations_suspended`); `verify/2` still returns
  evidence and, with an agent policy, recommends `deny`. Ending sessions,
  revoking mandates and releasing holds keep working. Setting the current
  state again changes nothing (`"changed" => false`). Returns `changed` and
  the stop as `get_emergency_stop/1` returns it.
  """
  @spec set_emergency_stop(client(), map() | keyword()) :: result()
  def set_emergency_stop(client, request) do
    with {:ok, body} <- Routes.checked(fn -> AgentRequest.emergency_stop_body(request) end),
         do: agent_call(client, "setAgentEmergencyStop", body: body)
  end

  @doc """
  Facts about one agent publisher registered for your account
  (`GET /api/v1/identity/agents/issuers/{issuerId}/history`; the issuer id is
  percent-encoded): `issuerId`, `keyId`, `firstSeenAt`, `lastSeenAt`,
  `last24h` and `last30d` (`verifications`, `failedProofs`), `windowCapped`,
  `mandateRefusals` and `sessionsEnded` (counts by reason per window),
  `invalidConfirmations`, `computedAt`. Facts, not a score. Options:
  `keyId` (one signing key of the publisher). A publisher that is not
  registered is an `:api` error with status 404 and code
  `identity.agent_history.issuer_not_found`.
  """
  @spec get_issuer_history(client(), String.t(), map() | keyword() | nil) :: result()
  def get_issuer_history(client, issuer_id, options \\ %{}) do
    with {:ok, {id, query}} <-
           Routes.checked(fn ->
             {AgentRequest.issuer_id!(issuer_id), AgentRequest.issuer_history_query(options)}
           end),
         do:
           agent_call(client, "getAgentIssuerHistory",
             params: %{"issuerId" => id},
             query: query
           )
  end

  @doc """
  Your agent endpoint domains (`GET /api/v1/identity/agents/endpoint-domains`):
  `items` (`id`, `domain`, `createdBy`, `createdAt`) and `maxItems`. A verify
  signature whose `@authority` is one of them, or one of the origins of your
  identity publishable keys, is accepted. Passkey origins are not affected.
  """
  @spec list_endpoint_domains(client()) :: result()
  def list_endpoint_domains(client), do: agent_call(client, "listAgentEndpointDomains", [])

  @doc """
  Adds an agent endpoint domain (`POST /api/v1/identity/agents/endpoint-domains`).

  `request`: `domain`, a host with an optional port (`mcp.shop.example`,
  `api.shop.example:8443`), sent as given. A domain the server would refuse
  (scheme, path, wildcard, user info, whitespace, IP address, a single
  label; `Lunixi.Identity.Values.agent_endpoint_domain_rejections/0`) is
  `IDENTITY_VALUE` with `fields` `["domain"]` and the rejection in `reason`
  (`scheme_not_allowed`, `path_not_allowed` …) before sending. Adding a
  registered domain again changes nothing (`"added" => false`). At most 50 per
  account: one more is an `:api` error 409
  `identity.agent_endpoint_domain.limit_reached`. Returns `added` and
  `domain`.
  """
  @spec add_endpoint_domain(client(), map() | keyword()) :: result()
  def add_endpoint_domain(client, request) do
    with {:ok, body} <- Routes.checked(fn -> AgentRequest.endpoint_domain_body(request) end),
         do: agent_call(client, "addAgentEndpointDomain", body: body)
  end

  @doc """
  Removes an agent endpoint domain by its `id`
  (`DELETE /api/v1/identity/agents/endpoint-domains/{domainId}`); it takes
  effect for the next verification. Returns `removed` and `domain`. Not found
  is an `:api` error 404 `identity.agent_endpoint_domain.not_found`.
  """
  @spec remove_endpoint_domain(client(), String.t()) :: result()
  def remove_endpoint_domain(client, domain_id) do
    with {:ok, id} <- Routes.checked(fn -> AgentRequest.domain_id!(domain_id) end),
         do: agent_call(client, "removeAgentEndpointDomain", params: %{"domainId" => id})
  end

  @doc """
  The shared agent publisher directory curated by Lunixi
  (`GET /api/v1/identity/agents/publisher-directory`): `items`
  (`directoryId`, `displayName`, `issuerId`, `signatureAgent`,
  `keyDirectoryUrl`, `status`, `enabled`, `issuerStatus`, `updatedAt`). A
  suspended entry makes the publisher inactive for every account that enabled
  it.
  """
  @spec list_publisher_directory(client()) :: result()
  def list_publisher_directory(client), do: agent_call(client, "listAgentPublisherDirectory", [])

  @doc """
  Registers a directory publisher for your account without manual setup
  (`POST /api/v1/identity/agents/publisher-directory/{directoryId}/enable`);
  idempotent (`"changed" => false` when already enabled). Returns `changed`
  and `entry`. Unknown: 404 `identity.agent_publisher_directory.not_found`;
  suspended: 409 `identity.agent_publisher_directory.entry_suspended`;
  registered by hand: 409 `identity.agent_publisher_directory.issuer_conflict`.
  """
  @spec enable_publisher_directory_entry(client(), String.t()) :: result()
  def enable_publisher_directory_entry(client, directory_id),
    do: directory_call(client, "enableAgentPublisherDirectoryEntry", directory_id)

  @doc """
  Makes a directory publisher inactive for your account
  (`DELETE /api/v1/identity/agents/publisher-directory/{directoryId}`).
  Returns `changed` and `directoryId`. An entry that is not enabled for your
  account is an `:api` error 404
  `identity.agent_publisher_directory.not_enabled`.
  """
  @spec disable_publisher_directory_entry(client(), String.t()) :: result()
  def disable_publisher_directory_entry(client, directory_id),
    do: directory_call(client, "disableAgentPublisherDirectoryEntry", directory_id)

  defp directory_call(client, name, directory_id) do
    with {:ok, id} <- Routes.checked(fn -> AgentRequest.directory_id!(directory_id) end),
         do: agent_call(client, name, params: %{"directoryId" => id})
  end

  defp agent_call(client, name, opts) do
    client
    |> Routes.dispatch(%{code: "IDENTITY"}, Values.route(name), opts)
    |> AgentRequest.reject_failure()
    |> Routes.data()
  end

  @doc """
  Opens an agent session (`POST /api/v1/identity/agents/sessions`): the
  agent logs in with the user's mandate instead of the user's password.

  `request`: `agentProof` (as in `verify/2`), `surface` (`"api"` | `"mcp"`),
  `mandateId`, `subjectRef` (your customer id; must match the mandate's
  subject), `idempotencyKey`, `ttlSeconds?` (60–86400, default 900, never past
  the mandate's `validUntil`), `idleTimeoutSeconds?` (60–3600), `context?`
  (`toolName?`). The proof is verified as in `verify/2`, the mandate must
  allow `auth.login` (a mandate created before action catalog version 2
  cannot open sessions) and one login is debited; the session is bound to the
  mandate, the customer and the agent (publisher and signing key).

  Returns the evidence of `verify/2` plus `session`: `%{"opened" => true,
  "id", "mandateId", "token", "tokenReturned", "expiresAt", "idleExpiresAt"}`
  or `%{"opened" => false, "reason"}`. Gate on `session.opened`, not on the
  HTTP status. The token is returned once: keep it on your server (never in a
  URL or a log); a replay with the same `idempotencyKey` returns the same
  session id without `token` (`"tokenReturned" => false`, top-level
  `"replayed" => true`). At most 10 open sessions per mandate
  (`session_limit`). Evidence only: whether to let the agent in is your
  decision.
  """
  @spec open_session(client(), map() | keyword()) :: result()
  def open_session(client, request) do
    with {:ok, body} <- Routes.checked(fn -> AgentRequest.open_session_body(request) end) do
      client
      |> Routes.dispatch(%{code: "IDENTITY"}, Values.route("openAgentSession"), body: body)
      |> AgentRequest.reject_failure()
      |> Routes.data()
    end
  end

  @doc """
  Whether a session token is still valid and, with the signature of the
  agent's current call, whether that agent opened it
  (`POST /api/v1/identity/agents/sessions/introspect`).

  `request`: `sessionToken` (`ags_` and 43 base64url characters),
  `agentProof?`. Returns `session` (`status`:
  `Lunixi.Identity.Values.agent_session_lookup_statuses/0`; `id`,
  `mandateId`, `expiresAt`, `idleExpiresAt`, `endReason?`, and `binding`
  (`Lunixi.Identity.Values.agent_session_bindings/0`) only with
  `agentProof`), `recommendation?` and `checkedAt`. Allow the call only for
  `active` (and `matched` when you sent a proof). An unknown token and
  another merchant's token both answer `not_found`. An active session's idle
  timeout is renewed; an ended or expired one is never revived. The token
  travels in the body; a bad token is `IDENTITY_VALUE` with `fields`
  `["sessionToken"]`, never the token.
  """
  @spec introspect_session(client(), map() | keyword()) :: result()
  def introspect_session(client, request) do
    with {:ok, body} <- Routes.checked(fn -> AgentRequest.introspect_session_body(request) end) do
      client
      |> Routes.dispatch(%{code: "IDENTITY"}, Values.route("introspectAgentSession"), body: body)
      |> AgentRequest.reject_failure()
      |> Routes.data()
    end
  end

  @doc """
  Extends an active session within the mandate's validity
  (`POST /api/v1/identity/agents/sessions/{sessionId}/refresh`); the token
  does not change. The mandate must allow `auth.token_refresh` (one use is
  debited).

  `request`: `idempotencyKey`, `ttlSeconds?` (60–86400). Returns
  `refreshed`, `replayed`, `reason?` (`session_not_active` or a mandate
  reason) and `session` (the session view, never the token). A session that
  is not found is an `:api` error with status 404.
  """
  @spec refresh_session(client(), String.t(), map() | keyword()) :: result()
  def refresh_session(client, session_id, request) do
    with {:ok, {id, body}} <-
           Routes.checked(fn ->
             {AgentRequest.session_id!(session_id), AgentRequest.refresh_session_body(request)}
           end) do
      session_call(client, "refreshAgentSession", id, body)
    end
  end

  @doc """
  Ends a session at once
  (`POST /api/v1/identity/agents/sessions/{sessionId}/end`). `request`:
  `endReason?` (`logout`, the default, or `ended_by_merchant`); `nil` sends
  `{}`. Idempotent: an already ended or expired session answers
  `"ended" => false`. Returns `ended` and `session`. A session that is not
  found is an `:api` error with status 404.
  """
  @spec end_session(client(), String.t(), map() | keyword() | nil) :: result()
  def end_session(client, session_id, request \\ nil) do
    with {:ok, {id, body}} <-
           Routes.checked(fn ->
             {AgentRequest.session_id!(session_id), AgentRequest.end_session_body(request)}
           end) do
      session_call(client, "endAgentSession", id, body)
    end
  end

  @doc """
  The digest of a request body you received, in `Content-Digest` syntax:
  `{:ok, "sha-256=:" <> base64 <> ":"}` with the base64 of SHA-256 over the
  body bytes. Send it as `agentProof.httpSignature.bodyDigest` next to the
  agent's own `Content-Digest` header (`contentDigest`). A binary is hashed as
  it is (an Elixir string is its UTF-8 bytes); call it with the raw body
  exactly as it arrived, before any JSON decoding. Anything else is
  `{:error, %Lunixi.Error{kind: :invalid, code: "IDENTITY_CONTENT_DIGEST_BODY"}}`.
  """
  @spec content_digest(binary()) :: {:ok, String.t()} | {:error, Lunixi.Error.t()}
  def content_digest(body) when is_binary(body),
    do: {:ok, "sha-256=:" <> Base.encode64(:crypto.hash(:sha256, body)) <> ":"}

  def content_digest(_body),
    do:
      {:error,
       %Lunixi.Error{kind: :invalid, code: "IDENTITY_CONTENT_DIGEST_BODY", fields: ["body"]}}

  defp session_call(client, name, id, body) do
    client
    |> Routes.dispatch(%{code: "IDENTITY"}, Values.route(name),
      params: %{"sessionId" => id},
      body: body
    )
    |> AgentRequest.reject_failure()
    |> Routes.data()
  end

  defp reservation_call(client, name, id, body) do
    client
    |> Routes.dispatch(%{code: "IDENTITY"}, Values.route(name),
      params: %{"reservationId" => id},
      body: body
    )
    |> AgentRequest.reject_failure()
    |> Routes.data()
  end
end
