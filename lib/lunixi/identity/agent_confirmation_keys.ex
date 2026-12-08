defmodule Lunixi.Identity.AgentConfirmationKeys do
  @moduledoc """
  User confirmation keys — `/api/v1/identity/agent-confirmation-keys`.

  The user creates a passkey on your domain (your own registration
  ceremony); you register its public key here so that the user's
  confirmation of an agent mandate or of a held amount can be verified.
  Lunixi does not check attestation. The customer id is stored only as a
  keyed hash; a key never carries the public key or the raw credential id.

  A key that is not found (or another merchant's) is
  `{:error, %Lunixi.Error{kind: :api, status: 404, code: "identity.agent_confirmation_key.not_found"}}`.
  Requests are checked before anything is sent, with the error codes listed
  in `Lunixi.Identity.Agents`; `fields` name the field path, never its value.
  """

  alias Lunixi.Routes
  alias Lunixi.Identity.{AgentRequest, Values}

  @type client :: GenServer.server()
  @type fields :: map() | keyword()
  @type result :: {:ok, term()} | {:error, Lunixi.Error.t()}

  @doc """
  Registers a key: `subject` (`%{type: "account", id: ...}`),
  `credentialId` (the passkey's rawId, base64url, at most 1364 characters),
  `publicKey` (the public JWK: `kty` `"EC"` with `crv` `"P-256"`, `"RSA"`,
  or `"OKP"` with `crv` `"Ed25519"`; members base64url, at most 700
  characters; private members are refused), `algorithm`
  (`Lunixi.Identity.Values.agent_confirmation_algorithms/0`), `rpId` (one of
  your registered domains, at most 253 characters).

  Returns `id`, `status`, `subject`, `credentialIdHash`, `algorithm`, `rpId`,
  `createdBy`, `createdAt`, `lastUsedAt`, `revokedAt`. A credential that is
  already an active key is an `:api` error with status 409 and code
  `identity.agent_confirmation_key.already_registered`.
  """
  @spec register(client(), fields()) :: result()
  def register(client, request) do
    with {:ok, body} <- Routes.checked(fn -> AgentRequest.register_key_body(request) end),
         do: send_call(client, "registerAgentConfirmationKey", body: body)
  end

  @doc """
  The keys of one customer, newest first, as `%Lunixi.Page{}`. `request`:
  `subject` (`%{type: "account", id: ...}`), `status?` (`active`,
  `revoked`), `limit?` (1–100), `cursor?`. The customer id travels in the
  body (POST), never in the URL.
  """
  @spec list(client(), fields()) :: {:ok, Lunixi.Page.t()} | {:error, Lunixi.Error.t()}
  def list(client, request) do
    with {:ok, body} <- Routes.checked(fn -> AgentRequest.key_list_body(request) end) do
      client
      |> call("listAgentConfirmationKeys", body: body)
      |> AgentRequest.reject_failure()
      |> Routes.route_page()
    end
  end

  @doc """
  Revokes a key; revoking a revoked key returns it unchanged. A revoked key
  verifies nothing.
  """
  @spec revoke(client(), String.t()) :: result()
  def revoke(client, key_id) do
    with {:ok, id} <- Routes.checked(fn -> AgentRequest.key_id!(key_id) end),
         do: send_call(client, "revokeAgentConfirmationKey", params: %{"keyId" => id})
  end

  defp send_call(client, name, opts),
    do: client |> call(name, opts) |> AgentRequest.reject_failure() |> Routes.data()

  defp call(client, name, opts),
    do: Routes.dispatch(client, %{code: "IDENTITY"}, Values.route(name), opts)
end
