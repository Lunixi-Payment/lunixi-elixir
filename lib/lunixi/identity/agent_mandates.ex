defmodule Lunixi.Identity.AgentMandates do
  @moduledoc """
  Agent mandates — `/api/v1/identity/agent-mandates`.

  A mandate records what a user allowed an agent to do: for which customer
  (`subject.id`, stored only as a keyed hash), which agent, the amount limits
  (minor-unit strings) and the validity window. It is evidence; it does not
  start or stop a payment. Debiting happens through
  `Lunixi.Identity.Agents.verify/2` with `consume: true`.

  A mandate that is not found (or another merchant's) is
  `{:error, %Lunixi.Error{kind: :api, status: 404, code: "identity.agent_mandate.not_found"}}`
  (the gateway answers HTTP 404).

  A mandate carries `userConfirmation` (`method` `"none"` or `"passkey"`,
  `confirmed`, `confirmedAt?`, `credentialIdHash?`; the last two only when
  confirmed). After the customer's data was erased `subject.hash` is `nil`
  and `subjectErasedAt` is set.

  Requests are checked before anything is sent, with the error codes listed
  in `Lunixi.Identity.Agents` (`IDENTITY_FILTER` for a bad filter); `fields`
  name the field path, never its value.
  """

  alias Lunixi.{Page, Routes}
  alias Lunixi.Identity.{AgentRequest, Values}

  @type client :: GenServer.server()
  @type fields :: map() | keyword()
  @type result :: {:ok, term()} | {:error, Lunixi.Error.t()}
  @type page :: {:ok, Page.t()} | {:error, Lunixi.Error.t()}

  @doc """
  Creates a mandate: `subject` (`%{type: "account", id: ...}`), `agent`
  (`%{issuerId: ...}`: a mandate is granted to the publisher's agent;
  `actorId` is refused with `IDENTITY_AGENT_ACTOR_NOT_SUPPORTED`, and
  `agent.actorId` in an answer may be present on mandates created before
  this change), `limits` (`%{perTransactionMax:
  "50000", totalMax: "200000", currency: "TRY", maxCount?: 10}`), `scope?`
  (`%{productContexts?: [...], recipientRefs?: [...]}`), `validFrom?`,
  `validUntil` (ISO 8601 text or a `DateTime`). `perTransactionMax` cannot
  exceed `totalMax`.

  Optional action scope: `actions` (1–50, codes unique: `%{code: ...,
  attributes?: %{nature, limitForms, risk, reversible}, limits?:
  %{perTransactionMax, totalMax, maxCount, dataScope: %{accountRefs,
  lookbackDays}, allowList: %{recipientRefs, instrumentRefs,
  institutionRefs}}, requiresConfirmation?: boolean}`; codes from
  `Lunixi.Identity.Values.agent_actions/0`, another `<family>.<type>` or
  `custom:<name>`), `tools` (1–50 names), `audience` (1–260 characters),
  `velocity` (1–5 `%{windowSeconds: 60..2678400, maxAmount?, maxCount?}`,
  windows unique) and `confirmationAbove` (canonical minor-unit text, `"0"`
  valid). Mandates without these fields behave as before.

  `delegation` (`%{allowed: true, maxDepth: 1..3}` or `%{allowed: false}`)
  lets the mandate's agent create delegated mandates
  (`create_delegation/3`). The money limits may be left out only when
  `actions` lists catalog codes alone (`Lunixi.Identity.Values.agent_actions/0`,
  no `custom:` or unknown code; otherwise `IDENTITY_REQUIRED`), and then
  `confirmationAbove` and `velocity[].maxAmount` are refused
  (`IDENTITY_VALUE`). The server accepts it only when every one of those
  actions carries no amount; such a mandate refuses a use with an amount
  (`amount_not_allowed`) and its answer has `limits.perTransactionMax`,
  `totalMax` and `currency` `nil`.

  Returns the mandate; `documentJws` is present only when
  `documentVerifiable` is true, and `actions`, `tools`, `audience`,
  `velocity`, `confirmationAbove`, `actionCatalogVersion` and `actionUsage`
  only on a mandate created with them.

  `confirmation` (optional) is the user's passkey assertion for a challenge
  from `create_confirmation_challenge/2` made with the same request. An
  assertion that is not accepted creates no mandate: an `:api` error with
  status 400, code `identity.agent_mandate.confirmation_invalid` and
  `details.reason` (one of
  `Lunixi.Identity.Values.agent_confirmation_reason_codes/0`).
  """
  @spec create(client(), fields()) :: result()
  def create(client, request) do
    with {:ok, body} <- Routes.checked(fn -> AgentRequest.create_mandate_body(request) end),
         do: send_call(client, "createAgentMandate", body: body)
  end

  @doc """
  A single-use challenge (5 minutes) for the user's passkey prompt before
  `create/2` (`POST /api/v1/identity/agent-mandates/confirmation-challenges`).
  `request` is the create request you are about to send, without
  `confirmation`: the challenge is bound to that body, so send exactly the
  same request to `create/2` afterwards, with `confirmation` added. Returns
  `challengeId`, `challenge`, `purpose`, `expiresAt`.
  """
  @spec create_confirmation_challenge(client(), fields()) :: result()
  def create_confirmation_challenge(client, request) do
    with {:ok, body} <-
           Routes.checked(fn -> AgentRequest.create_mandate_body(request, true) end),
         do: send_call(client, "createAgentMandateConfirmationChallenge", body: body)
  end

  @doc """
  The holds of a mandate, newest first, as `%Lunixi.Page{}` of `id`,
  `status`, `releaseReason`, `action`, `toolName`, `amount`, `currency`,
  `confirmationRequired`, `userConfirmed`, `createdAt`, `expiresAt`,
  `committedAt`, `releasedAt`. Filters: `limit` (1–100), `cursor`, `status`
  (`reserved`, `committed`, `released`, `expired`; an open hold past its
  expiry reads `expired`). A mandate that is not found is an `:api` error
  with status 404.
  """
  @spec list_reservations(client(), String.t(), fields() | nil) :: page()
  def list_reservations(client, mandate_id, filters \\ %{}) do
    with {:ok, {id, query}} <-
           Routes.checked(fn ->
             {AgentRequest.mandate_id!(mandate_id), AgentRequest.reservation_list_query(filters)}
           end) do
      client
      |> call("listAgentMandateReservations", params: %{"mandateId" => id}, query: query)
      |> AgentRequest.reject_failure()
      |> Routes.route_page()
    end
  end

  @doc """
  The agent sessions of a mandate, newest first, as `%Lunixi.Page{}` of
  `id`, `mandateId`, `status`, `endReason`, `agent` (`issuerId`, `keyId`),
  `createdAt`, `expiresAt`, `idleExpiresAt`, `lastSeenAt`, `endedAt`,
  `endedBy`, `verificationId`, `subjectErased`; never the token. Filters:
  `limit` (1–100), `cursor`, `status`
  (`Lunixi.Identity.Values.agent_session_statuses/0`; an active session past
  its expiry reads `expired`). A mandate that is not found is an `:api` error
  with status 404.
  """
  @spec list_sessions(client(), String.t(), fields() | nil) :: page()
  def list_sessions(client, mandate_id, filters \\ %{}) do
    with {:ok, {id, query}} <-
           Routes.checked(fn ->
             {AgentRequest.mandate_id!(mandate_id), AgentRequest.session_list_query(filters)}
           end) do
      client
      |> call("listAgentMandateSessions", params: %{"mandateId" => id}, query: query)
      |> AgentRequest.reject_failure()
      |> Routes.route_page()
    end
  end

  @doc "One mandate (`mandate_id` is the UUID `create/2` returned)."
  @spec get(client(), String.t()) :: result()
  def get(client, mandate_id) do
    with {:ok, id} <- Routes.checked(fn -> AgentRequest.mandate_id!(mandate_id) end),
         do: send_call(client, "getAgentMandate", params: %{"mandateId" => id})
  end

  @doc """
  One page, newest first, as `%Lunixi.Page{}`. Filters: `limit` (1–100),
  `cursor` (send `next_cursor` back unchanged), `status` (`active`,
  `revoked`, `exhausted`, `expired`), `parentMandateId` (only the direct
  delegated mandates of that mandate).
  """
  @spec list(client(), fields() | nil) :: page()
  def list(client, filters \\ %{}) do
    with {:ok, query} <- Routes.checked(fn -> AgentRequest.mandate_list_query(filters) end) do
      client
      |> call("listAgentMandates", query: query)
      |> AgentRequest.reject_failure()
      |> Routes.route_page()
    end
  end

  @doc """
  Every mandate one customer granted (delegated mandates of the same
  customer included), newest first, as `%Lunixi.Page{}` like `list/2`
  (`POST /api/v1/identity/agent-mandates/search`).

  `request`: `subjectRef` (required, your customer id; sent in the body,
  never in a URL, and not stored by Lunixi; missing is `IDENTITY_REQUIRED`,
  malformed `IDENTITY_VALUE`, `fields` `["subjectRef"]`), `status?`
  (`active`, `revoked`, `exhausted`, `expired`), `issuerId?` (one agent
  publisher), `limit?` (1–100), `cursor?` (send `next_cursor` back with the
  same request). An error never contains the customer id. Mandates of an
  erased customer are not matched.
  """
  @spec search(client(), fields()) :: page()
  def search(client, request) do
    with {:ok, body} <- Routes.checked(fn -> AgentRequest.mandate_search_body(request) end) do
      client
      |> call("searchAgentMandates", body: body)
      |> AgentRequest.reject_failure()
      |> Routes.route_page()
    end
  end

  @doc """
  Revokes every mandate of one customer (`subjectRef`) or of one agent
  publisher (`issuerId`) (`POST /api/v1/identity/agent-mandates/revoke-all`).

  `request`: exactly one of `subjectRef` and `issuerId` (none is
  `IDENTITY_REQUIRED`, both `IDENTITY_VALUE`, `fields`
  `["subjectRef", "issuerId"]`), `reason?`. Each mandate is revoked like
  `revoke/3`: its open holds are released (`releaseReason`
  `mandate_revoked`), its agent sessions end and its delegated mandates are
  revoked too. At most
  `Lunixi.Identity.Values.agent_revoke_all_batch_limit/0` mandates
  per call: send the same request again while `hasMore` is true. Returns
  `selector`, `mandatesRevoked`, `alreadyRevoked`, `reservationsReleased`,
  `sessionsEnded`, `processed`, `hasMore`, `batchLimit`. Idempotent.
  """
  @spec revoke_all(client(), fields()) :: result()
  def revoke_all(client, request) do
    with {:ok, body} <- Routes.checked(fn -> AgentRequest.revoke_all_body(request) end),
         do: send_call(client, "revokeAllAgentMandates", body: body)
  end

  @doc """
  Creates a delegated mandate under `mandate_id`
  (`POST /api/v1/identity/agent-mandates/{mandateId}/delegations`): the agent
  holding the parent mandate lets another publisher's agent
  (`agent.issuerId`) act under a narrower mandate.

  `request`: the create fields without `confirmation` (checked as
  `create/2` does, the no-money rule included; constraints the server
  inherits from the parent may be left out), plus `agentProof` (the
  delegating agent's `httpSignature`, verified like
  `Lunixi.Identity.Agents.verify/2` and replay-protected) and
  `idempotencyKey`. The parent must allow delegation; the child must fit
  inside it (same customer and currency, scope a subset, limits and validity
  within the parent's, depth at most `delegation.maxDepth`). Every use of
  the child also counts against every ancestor. Returns the delegated
  mandate with `replayed`. A refusal is an `:api` error 400
  `identity.agent_mandate.delegation_refused` (`details.field`,
  `details.reason`: `Lunixi.Identity.Values.agent_delegation_refusal_reasons/0`).
  """
  @spec create_delegation(client(), String.t(), fields()) :: result()
  def create_delegation(client, mandate_id, request) do
    with {:ok, {id, body}} <-
           Routes.checked(fn ->
             {AgentRequest.mandate_id!(mandate_id), AgentRequest.delegation_body(request)}
           end),
         do:
           send_call(client, "createAgentMandateDelegation",
             params: %{"mandateId" => id},
             body: body
           )
  end

  @doc """
  The delegation chain of a mandate
  (`GET /api/v1/identity/agent-mandates/{mandateId}/chain`): `mandateId`,
  `depth`, `ancestors` (root first) and `children` (each `id`, `depth`,
  `status`, `agentIssuerId`, `delegatedByIssuerId`, `validUntil`),
  `childrenHasMore`.
  """
  @spec get_chain(client(), String.t()) :: result()
  def get_chain(client, mandate_id) do
    with {:ok, id} <- Routes.checked(fn -> AgentRequest.mandate_id!(mandate_id) end),
         do: send_call(client, "getAgentMandateChain", params: %{"mandateId" => id})
  end

  @doc """
  Revokes a mandate; revoking a revoked mandate returns it unchanged. Its open
  holds are released, its agent sessions end and its delegated mandates are
  revoked too. Options: `reason` (at most 256 characters).
  """
  @spec revoke(client(), String.t(), fields()) :: result()
  def revoke(client, mandate_id, options \\ %{}) do
    with {:ok, {id, body}} <-
           Routes.checked(fn ->
             {AgentRequest.mandate_id!(mandate_id), AgentRequest.revoke_body(options)}
           end),
         do: send_call(client, "revokeAgentMandate", params: %{"mandateId" => id}, body: body)
  end

  defp send_call(client, name, opts),
    do: client |> call(name, opts) |> AgentRequest.reject_failure() |> Routes.data()

  defp call(client, name, opts),
    do: Routes.dispatch(client, %{code: "IDENTITY"}, Values.route(name), opts)
end
