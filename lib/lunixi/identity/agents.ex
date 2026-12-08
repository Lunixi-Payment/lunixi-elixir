defmodule Lunixi.Identity.Agents do
  @moduledoc """
  Agent verification without a browser — `POST /api/v1/identity/agents/verify`.
  Call it from your server with your API key.

  The answer is evidence, not an allow / deny decision, and it never starts a
  payment: your own rule decides. An agent that could not be verified is an
  answer (`agent.classification` `"verification_failed"` or `"none"`), not an
  error.

  Requests are maps or keyword lists with the gateway's camelCase names
  (string or atom keys), checked before anything is sent. A refused request is
  `{:error, %Lunixi.Error{kind: :invalid}}` whose `fields` name the field
  path, never its value:

    * `IDENTITY_REQUEST`: the request is not a map
    * `IDENTITY_FIELD`: an unknown field (see
      `Lunixi.Identity.Values.agent_verify_fields/0`)
    * `IDENTITY_REQUIRED`: a required field is missing (`surface`,
      `idempotencyKey`, `amount` with `mandateId`, `amount` and `currency`
      together, the signature's `method`, `authority`, `path`)
    * `IDENTITY_VALUE`: a value breaks the gateway's rule
    * `MONEY_STRING`: `amount` is not canonical minor-unit text (`"12500"`)
    * `IDENTITY_AGENT_PROOF_TYPE_UNSUPPORTED`: `agentProof.botTrust` was given
      (only HTTP message signatures are accepted; the gateway answers 400
      `identity.agent_verify.proof_type_unsupported`)
  """

  alias Lunixi.Routes
  alias Lunixi.Identity.{AgentRequest, Values}

  @type client :: GenServer.server()
  @type result :: {:ok, term()} | {:error, Lunixi.Error.t()}

  @doc """
  Verifies the agent proof that reached your server and checks (optionally
  debits) an agent mandate.

  `request`: `agentProof` (`%{httpSignature: %{signature, signatureInput,
  signatureAgent, method, authority, path, query?}}`; missing or `%{}` for
  "no proof", sent as `{}`), `surface` (`"api"` | `"mcp"`), `idempotencyKey`,
  `mandateId?`, `amount?`, `currency?`, `subjectRef?`, `context?`
  (`toolName?`, `productContext?`, `recipientRef?`), `consume?`. The
  signature headers are forwarded exactly as given; `method` is sent
  upper-cased and a leading `?` of `query` dropped.

  The idempotency key travels in the body (8–128 of `A-Z a-z 0-9 . _ : -`),
  not as an `Idempotency-Key` header. Send the same key for a retry of the
  same request: the first answer comes back with `replayed: true` and the
  mandate is not debited twice. The same key with a different request is 409
  `identity.agent_verify.idempotency_conflict`. `mandateId` needs `amount`;
  `amount` (canonical minor-unit text) and `currency` go together.

  Returns `verificationId`, `snapshotId`, `surface`, `agent`,
  `mandateConsumption`, `proof`, `computedAt`, `expiresAt`, `replayed`.
  `proof.token` (the signed evidence) is present only when `proof.verifiable`
  is true.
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
end
