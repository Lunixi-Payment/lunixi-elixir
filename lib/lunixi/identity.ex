defmodule Lunixi.Identity do
  @moduledoc """
  Identity signals (`/api/v1/identity/live-sessions`). The browser
  fingerprint SDK produces a `traceId`; your server reads the linked accounts
  of that trace and flags or blocks when the device is shared ("one person,
  many accounts", `device_shared?/2`).

  This is a signal surface: it carries risk flags, reason codes, similarity
  probabilities and the identity snapshot, not an allow / review / block
  verdict (that is the fraud decision).

  Bodies and filters are maps or keyword lists with the gateway's camelCase
  field names, checked against `Lunixi.Identity.Values.routes/0` before
  anything is sent (`IDENTITY_FIELD`, `IDENTITY_REQUIRED`, `IDENTITY_VALUE`,
  `IDENTITY_FILTER`). Calls return the envelope's `data`; `list_sessions/2`
  returns `{:ok, %Lunixi.Page{}}`.

  Agents that call your API or MCP tool without a browser are verified with
  `Lunixi.Identity.Agents.verify/2`; what a user allowed an agent to do is
  recorded with `Lunixi.Identity.AgentMandates`; the user's passkey for
  confirming a mandate or a held amount is registered with
  `Lunixi.Identity.AgentConfirmationKeys`.
  """

  alias Lunixi.{Page, Routes}
  alias Lunixi.Identity.Values

  @type client :: GenServer.server()
  @type fields :: map() | keyword()
  @type result :: {:ok, term()} | {:error, Lunixi.Error.t()}
  @type page :: {:ok, Page.t()} | {:error, Lunixi.Error.t()}

  @nested ~w(customer device session source account metadata)

  @doc """
  Synchronous analysis: optional `subjectType` and `subjectId` (together),
  `productContext`, `integrationMode`, `customer`, `device`, `session`,
  `source`, `account`, `metadata` (maps), `paymentId`, `requestNonce`.
  Returns `traceId`, `analysisStatus`, `riskFlags`, `reasonCodes`,
  `identitySnapshot` …

  Replay protection: the server refuses a synchronous analysis without
  `requestNonce` (`identity.analysis.nonce_required`). Without one the SDK
  generates a random nonce for the call (32 hex characters); every attempt of
  the call sends the same nonce, so a repeat gets the stored result. Give your
  own (1-200 characters) to repeat a call yourself; a nonce reused with a
  different body is refused (`identity.analysis.nonce_reuse`). A bad nonce is
  `IDENTITY_VALUE` with `fields: ["requestNonce"]`.
  """
  @spec analyze_sync(client(), fields()) :: result()
  def analyze_sync(client, request), do: analyze_call(client, "analyzeSync", request)

  @doc "Queues the analysis and returns the `traceId` at once; same body (`requestNonce` included) as `analyze_sync/2`."
  @spec analyze(client(), fields()) :: result()
  def analyze(client, request), do: analyze_call(client, "analyze", request)

  @doc "Other accounts seen on this device, fingerprint or IP (account keys hashed)."
  @spec account_links(client(), String.t()) :: result()
  def account_links(client, trace_id), do: invoke(client, "accountLinks", params(trace_id))

  @doc "One live session."
  @spec get_session(client(), String.t()) :: result()
  def get_session(client, trace_id), do: invoke(client, "getSession", params(trace_id))

  @doc "Recent sessions of the same device-identity cluster; optional `limit`."
  @spec related_sessions(client(), String.t(), pos_integer() | nil) :: result()
  def related_sessions(client, trace_id, limit \\ nil),
    do: invoke(client, "relatedSessions", params(trace_id) ++ [query: %{"limit" => limit}])

  @doc "The session summary and its recorded lifecycle events."
  @spec timeline(client(), String.t()) :: result()
  def timeline(client, trace_id), do: invoke(client, "timeline", params(trace_id))

  @doc "Source domains ranked by repeated risky activity. Filters: `days`, `limit`."
  @spec top_sources(client(), fields()) :: result()
  def top_sources(client, filters \\ %{}), do: invoke(client, "topSources", query: filters)

  @doc "Live sessions. Filters: `fingerprintId`, `deviceId`, `paymentId`, `limit`."
  @spec list_sessions(client(), fields()) :: page()
  def list_sessions(client, filters \\ %{}),
    do: client |> call("listSessions", query: filters) |> Routes.route_page()

  @doc """
  True when the device of an `account_links/2` answer is shared by at least
  `threshold` accounts, counting the current one (`linkedAccounts` excludes
  it). With the default 2, a second account on the device trips it.
  """
  @spec device_shared?(map() | nil, pos_integer()) :: boolean()
  def device_shared?(account_links, threshold \\ 2) do
    linked =
      case account_links do
        %{"linkedAccounts" => accounts} when is_list(accounts) -> length(accounts)
        _ -> 0
      end

    linked + 1 >= max(2, threshold)
  end

  @doc "The distinct `linkReasons` of an `account_links/2` answer's sessions (`same_device_cluster`, `same_fingerprint` …)."
  @spec link_reasons(map() | nil) :: [String.t()]
  def link_reasons(%{"sessions" => sessions}) when is_list(sessions) do
    sessions
    |> Enum.flat_map(fn
      %{"linkReasons" => reasons} when is_list(reasons) -> Enum.map(reasons, &to_string/1)
      _ -> []
    end)
    |> Enum.uniq()
  end

  def link_reasons(_), do: []

  defp analyze_call(client, name, request) do
    with {:ok, body} <- Routes.checked(fn -> analyze_body(request) end),
         do: invoke(client, name, body: body)
  end

  defp analyze_body(request) do
    body = Routes.fields(request, "IDENTITY_REQUEST")

    if Enum.any?(
         @nested,
         &(not is_nil(body[&1]) and not (is_map(body[&1]) and not is_struct(body[&1])))
       ),
       do: Routes.fail!("IDENTITY_VALUE")

    if is_nil(body["subjectType"]) != is_nil(body["subjectId"]),
      do: Routes.fail!("IDENTITY_REQUIRED")

    Map.put(body, "requestNonce", request_nonce(body["requestNonce"]))
  end

  # The caller's nonce (checked, never shown in an error) or a new random one.
  # Runs once per call, before the transport, so a repeated attempt carries the
  # same nonce and the server answers it idempotently.
  defp request_nonce(nil), do: 16 |> :crypto.strong_rand_bytes() |> Base.encode16(case: :lower)

  defp request_nonce(nonce) when is_binary(nonce) do
    if String.trim(nonce) == "" or String.length(nonce) > Values.request_nonce_max_length(),
      do: Routes.fail!("IDENTITY_VALUE", ["requestNonce"]),
      else: nonce
  end

  defp request_nonce(_), do: Routes.fail!("IDENTITY_VALUE", ["requestNonce"])

  defp params(trace_id), do: [params: %{"traceId" => trace_id}]

  defp invoke(client, name, opts), do: client |> call(name, opts) |> Routes.data()

  defp call(client, name, opts),
    do: Routes.dispatch(client, %{code: "IDENTITY"}, Values.route(name), opts)
end
