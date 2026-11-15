defmodule Lunixi.Identity.Values do
  @moduledoc """
  Identity route table (`/api/v1/identity/live-sessions`): the same table as
  the other Lunixi SDKs and the shared catalog. The browser fingerprint SDK
  uses the publishable key (`/identity/sdk/init`), which is not here.
  """

  live = "/api/v1/identity/live-sessions"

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
    "listSessions" => route.("GET", live, %{query: ~w(fingerprintId deviceId paymentId limit)})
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
end
