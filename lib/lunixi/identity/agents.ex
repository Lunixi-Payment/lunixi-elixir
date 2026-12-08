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
  """

  alias Lunixi.Routes
  alias Lunixi.Identity.{AgentRequest, ArgumentsDigest, Values}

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
  `custom:<name>`), `argumentsDigest?` (see `arguments_digest/1`). The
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
  authenticatorData, signature}`, base64url as the browser returned them).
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
  with `confirm_reservation/3` needs no assertion. A reservation that is not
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
  It is bound to this open hold (amount, currency, action and
  `argumentsDigest`) and expires after 5 minutes (never after the hold).

  Returns `challengeId`, `challenge`, `purpose`, `expiresAt`: pass
  `challenge` (base64url) to the browser's passkey prompt as is, then send the
  assertion as `confirmation` of `commit_reservation/3`. A hold that is no
  longer open is an `:api` error with status 409 and code
  `identity.agent_mandate.reservation_not_open`; one that is not found,
  status 404 and `identity.agent_mandate.reservation_not_found`.
  """
  @spec create_reservation_confirmation_challenge(client(), String.t()) :: result()
  def create_reservation_confirmation_challenge(client, reservation_id) do
    with {:ok, id} <- Routes.checked(fn -> AgentRequest.reservation_id!(reservation_id) end) do
      client
      |> Routes.dispatch(
        %{code: "IDENTITY"},
        Values.route("createAgentReservationConfirmationChallenge"),
        params: %{"reservationId" => id}
      )
      |> AgentRequest.reject_failure()
      |> Routes.data()
    end
  end

  @doc """
  The durable record of your agent verifications, newest first, as
  `%Lunixi.Page{}`. Filters: `limit` (1–100), `cursor` (send `next_cursor`
  back unchanged), `classification`
  (`Lunixi.Identity.Values.agent_classifications/0`), `mandateId`, `action`,
  `recommendation` (`Lunixi.Identity.Values.agent_recommendation_decisions/0`),
  `createdFrom` / `createdTo` (ISO 8601 text or a `DateTime`, both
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
