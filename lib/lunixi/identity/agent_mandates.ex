defmodule Lunixi.Identity.AgentMandates do
  @moduledoc """
  Agent mandates — `/api/v1/identity/agent-mandates`.

  A mandate records what a user allowed an agent to do: for which customer
  (`subject.id`, stored only as a keyed hash), which agent, the amount limits
  (minor-unit strings) and the validity window. It is evidence; it does not
  start or stop a payment. Debiting happens through
  `Lunixi.Identity.Agents.verify/2` with `consume: true`.

  A mandate that is not found (or another merchant's) is
  `{:error, %Lunixi.Error{kind: :api, status: 404, code: "identity.agent_mandate.not_found"}}`,
  although the gateway answers it with HTTP 200 and `success: false`.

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
  (`%{issuerId: ..., actorId?: ...}`), `limits` (`%{perTransactionMax:
  "50000", totalMax: "200000", currency: "TRY", maxCount?: 10}`), `scope?`
  (`%{productContexts?: [...], recipientRefs?: [...]}`), `validFrom?`,
  `validUntil` (ISO 8601 text or a `DateTime`). `perTransactionMax` cannot
  exceed `totalMax`. Returns the mandate; `documentJws` is present only when
  `documentVerifiable` is true.
  """
  @spec create(client(), fields()) :: result()
  def create(client, request) do
    with {:ok, body} <- Routes.checked(fn -> AgentRequest.create_mandate_body(request) end),
         do: send_call(client, "createAgentMandate", body: body)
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
  `revoked`, `exhausted`, `expired`).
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
  Revokes a mandate; revoking a revoked mandate returns it unchanged.
  Options: `reason` (at most 256 characters).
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
