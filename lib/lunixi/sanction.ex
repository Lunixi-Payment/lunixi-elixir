defmodule Lunixi.Sanction do
  @moduledoc """
  Sanctions screening (`/api/v1/sanction`, product SANCTION_SERVICE).

  The key needs the SANCTION_SERVICE product and the
  `sanction:view_results` permission (403 otherwise).

  Screening returns matches, not verdicts: the decision is yours. Read a
  result with `clear_screening?/1`: an empty match list is clear only when
  `coverageStatus` is `COMPLETE`. When a screening cannot run (no list
  publication can be pinned) the gateway answers 503 and the call returns
  `{:error, %Lunixi.Error{kind: :api, status: 503}}`; a 2xx answer whose
  `status` is not `"success"` is an error too (`kind: :api`, the envelope's
  code or `SANCTION_SCREENING_FAILED`). It never comes back as an empty
  result.

  Bodies and filters are maps or keyword lists with the gateway's camelCase
  names, checked against `Lunixi.Sanction.Values.routes/0` before anything is
  sent: an unknown field (`SANCTION_FIELD`), a missing required field or an
  empty any-of group (`SANCTION_REQUIRED`), a bad nested row or a value
  outside its set (`SANCTION_VALUE`), an unknown filter (`SANCTION_FILTER`).

  Answers are the envelope's `data`. The envelope's request id is the HTTP
  request's; the screening's own id is `screeningRequestId` (name
  screening). Lists return `{:ok, %Lunixi.Page{}}` and the `iterate_*`
  functions stream every page.
  """

  alias Lunixi.{Error, Page, Response, Routes}
  alias Lunixi.Sanction.Values

  @type client :: GenServer.server()
  @typedoc "A body or filter map (string or atom keys) or keyword list."
  @type fields :: map() | keyword()
  @type result :: {:ok, term()} | {:error, Error.t()}
  @type page :: {:ok, Page.t()} | {:error, Error.t()}

  # ── Screening ─────────────────────────────────────────────────────────────

  @doc """
  Screens a person or organization: `name` and optional `subjectType`,
  `country`, `dateOfBirth`, `identifiers` (`[%{"type", "value"}]`),
  `riskDomains`, `mode`, `threshold`, `customerReference`.
  """
  @spec screen_name(client(), fields()) :: result()
  def screen_name(client, request), do: screening(client, "screenName", request)

  @doc "Screens a crypto wallet address: `walletAddress` and optional `chain`, `mode`, `customerReference`."
  @spec screen_wallet(client(), fields()) :: result()
  def screen_wallet(client, request), do: screening(client, "screenWallet", request)

  @doc "Screens a bank account / IBAN against your deny list and account risk data: `accountValue`, `accountScheme`."
  @spec screen_account(client(), fields()) :: result()
  def screen_account(client, request), do: screening(client, "screenAccount", request)

  @doc "Screens every party and account of a transaction; `parties` or `accounts` is required."
  @spec screen_transaction(client(), fields()) :: result()
  def screen_transaction(client, request), do: screening(client, "screenTransaction", request)

  @doc """
  Screens public procurement debarment lists by `entityName`, `tckn` or
  `vkn` (at least one). The Turkish list is not published, so
  `coverageStatus` is `PARTIAL` and `uncoveredSources` names it: no match is
  not a clean result for it.
  """
  @spec screen_public_procurement_ban(client(), fields()) :: result()
  def screen_public_procurement_ban(client, request),
    do: screening(client, "screenPublicProcurementBan", request)

  @doc "Adverse media screening; runs only when your adverse-media policy is enabled."
  @spec screen_adverse_media(client(), fields()) :: result()
  def screen_adverse_media(client, request), do: screening(client, "screenAdverseMedia", request)

  @doc "Behavioural risk signal evaluation."
  @spec evaluate_behavioral_alert(client(), fields()) :: result()
  def evaluate_behavioral_alert(client, request),
    do: screening(client, "evaluateBehavioralAlert", request)

  @doc "Earlier screenings (audit trail), newest first. Filters: `limit`, `cursor`."
  @spec list_screening_history(client(), fields()) :: page()
  def list_screening_history(client, filters \\ %{}),
    do: list(client, "listScreeningHistory", filters)

  @doc "Every screening of `list_screening_history/2` (a lazy `Stream`; a failed page raises its error)."
  @spec iterate_screening_history(client(), fields()) :: Enumerable.t()
  def iterate_screening_history(client, filters \\ %{}),
    do: stream(&list_screening_history(client, &1), filters)

  # ── Ongoing monitoring ────────────────────────────────────────────────────

  @doc """
  Registers a subject for ongoing monitoring: `externalCustomerId` and
  optional `subjectType`, `profileJson`, `frequency`, `riskDomainScope`.
  `profile` (a map: name, dateOfBirth, country, identifiers …) is sent as
  `profileJson`; pass one of the two (both is `SANCTION_FIELD`). Answers
  `%{"monitoredEntityId" => ...}`.
  """
  @spec register_monitoring(client(), fields()) :: result()
  def register_monitoring(client, request) do
    with {:ok, body} <- Routes.checked(fn -> profile(request) end),
         do: client |> call("registerMonitoring", body: body) |> Routes.data()
  end

  @doc "New-match alerts raised by monitoring. Filters: `status`, `limit`, `cursor`, `includeTotal`."
  @spec list_monitoring_alerts(client(), fields()) :: page()
  def list_monitoring_alerts(client, filters \\ %{}),
    do: list(client, "listMonitoringAlerts", filters)

  @doc "Every alert of `list_monitoring_alerts/2` (a lazy `Stream`)."
  @spec iterate_monitoring_alerts(client(), fields()) :: Enumerable.t()
  def iterate_monitoring_alerts(client, filters \\ %{}),
    do: stream(&list_monitoring_alerts(client, &1), filters)

  @doc "Monitored subjects. Filters: `activeOnly` (the gateway's default is `true`), `limit`, `cursor`, `includeTotal`."
  @spec list_monitored_entities(client(), fields()) :: page()
  def list_monitored_entities(client, filters \\ %{}),
    do: list(client, "listMonitoredEntities", filters)

  @doc "Every subject of `list_monitored_entities/2` (a lazy `Stream`)."
  @spec iterate_monitored_entities(client(), fields()) :: Enumerable.t()
  def iterate_monitored_entities(client, filters \\ %{}),
    do: stream(&list_monitored_entities(client, &1), filters)

  @doc "Matches raised by monitoring. Filters: `status`, `limit`, `cursor`."
  @spec list_monitoring_matches(client(), fields()) :: page()
  def list_monitoring_matches(client, filters \\ %{}),
    do: list(client, "listMonitoringMatches", filters)

  @doc "Every match of `list_monitoring_matches/2` (a lazy `Stream`)."
  @spec iterate_monitoring_matches(client(), fields()) :: Enumerable.t()
  def iterate_monitoring_matches(client, filters \\ %{}),
    do: stream(&list_monitoring_matches(client, &1), filters)

  @doc "Freshness of the source lists: `%{\"manifest\" => ...}`; a manifest that could not be produced is an error."
  @spec get_dataset_freshness(client()) :: result()
  def get_dataset_freshness(client),
    do: client |> call("getDatasetFreshness") |> screened()

  # ── Entity intelligence ───────────────────────────────────────────────────

  @doc "Entity search by name. Filters: `q`, `limit`."
  @spec search_entities(client(), fields()) :: result()
  def search_entities(client, filters),
    do: client |> call("searchEntities", query: filters) |> Routes.data()

  @doc "Entity risk profile. Filter: `screeningRequestId` (read it on that screening's publication)."
  @spec get_entity_profile(client(), String.t(), fields()) :: result()
  def get_entity_profile(client, entity_id, filters \\ %{}),
    do: entity(client, "getEntityProfile", entity_id, filters)

  @doc "Relationship graph. Filter: `depth` 1–3."
  @spec get_entity_graph(client(), String.t(), fields()) :: result()
  def get_entity_graph(client, entity_id, filters \\ %{}),
    do: entity(client, "getEntityGraph", entity_id, filters)

  @doc "Indirect exposure paths. Filters: `maxDepth`, `entityIds` (the records of a merged match; a list or comma-separated text)."
  @spec get_indirect_exposure(client(), String.t(), fields()) :: result()
  def get_indirect_exposure(client, entity_id, filters \\ %{}),
    do: entity(client, "getIndirectExposure", entity_id, filters)

  @doc "Ownership aggregation (50% rule). Filters: `depth`, `entityIds`."
  @spec get_ownership_aggregation(client(), String.t(), fields()) :: result()
  def get_ownership_aggregation(client, entity_id, filters \\ %{}),
    do: entity(client, "getOwnershipAggregation", entity_id, filters)

  # ── Deny list ─────────────────────────────────────────────────────────────

  @doc "Your own deny-list entries (read only with an API key). Filters: `limit`, `cursor`."
  @spec list_blacklist_entries(client(), fields()) :: page()
  def list_blacklist_entries(client, filters \\ %{}),
    do: list(client, "listBlacklistEntries", filters)

  @doc "Every entry of `list_blacklist_entries/2` (a lazy `Stream`)."
  @spec iterate_blacklist_entries(client(), fields()) :: Enumerable.t()
  def iterate_blacklist_entries(client, filters \\ %{}),
    do: stream(&list_blacklist_entries(client, &1), filters)

  @doc "See `Lunixi.Sanction.Values.clear_screening?/1`."
  @spec clear_screening?(term()) :: boolean()
  defdelegate clear_screening?(result), to: Values

  # ── Internals ─────────────────────────────────────────────────────────────

  defp screening(client, name, request),
    do: client |> call(name, body: request) |> screened()

  defp list(client, name, filters),
    do: client |> call(name, query: filters) |> Routes.page(:sanction)

  defp entity(client, name, entity_id, filters) do
    with {:ok, query} <- Routes.checked(fn -> entity_ids(filters) end) do
      client
      |> call(name, params: %{"entityId" => entity_id}, query: query)
      |> Routes.data()
    end
  end

  defp stream(fetch, filters), do: Routes.stream(fetch, filters, "SANCTION_FILTER")

  defp call(client, name, opts \\ []),
    do: Routes.call(client, product(), name, Values.route(name), opts)

  # A 2xx answer that is not `status: "success"` is refused rather than read:
  # a screening that did not run must never look like an empty result.
  defp screened({:ok, %Response{envelope: envelope} = response} = result) do
    status = if is_map(envelope), do: envelope["status"]

    if is_binary(status) and status != "success" do
      code = envelope["code"]

      {:error,
       %Error{
         kind: :api,
         status: response.status,
         request_id: response.request_id,
         code:
           if(is_binary(code) and Regex.match?(~r/^[A-Za-z0-9_.:-]{1,128}$/, code),
             do: code,
             else: "SANCTION_SCREENING_FAILED"
           )
       }}
    else
      Routes.data(result)
    end
  end

  defp screened(error), do: error

  defp profile(request) do
    body = Routes.fields(request, "SANCTION_REQUEST")

    case Map.pop(body, "profile") do
      {nil, body} ->
        body

      {profile, body} ->
        if Map.has_key?(body, "profileJson"), do: Routes.fail!("SANCTION_FIELD")

        case Lunixi.JSON.encode(profile) do
          {:ok, json} -> Map.put(body, "profileJson", json)
          _ -> Routes.fail!("SANCTION_VALUE")
        end
    end
  end

  # Member ids of a merged match are sent comma-separated.
  defp entity_ids(filters) do
    filters = Routes.fields(filters, "SANCTION_FILTER")

    case filters["entityIds"] do
      ids when is_list(ids) ->
        ids = ids |> Enum.map(&id_text/1) |> Enum.reject(&(&1 == ""))
        Map.put(filters, "entityIds", if(ids == [], do: nil, else: Enum.join(ids, ",")))

      _ ->
        filters
    end
  end

  defp id_text(id) when is_binary(id), do: String.trim(id)
  defp id_text(_), do: Routes.fail!("SANCTION_FILTER")

  defp product,
    do: %{
      code: "SANCTION",
      amount_fields: [],
      nested: Values.nested_fields(),
      value_sets: Values.value_sets(),
      key: :required,
      key_check: fn _ -> false end
    }
end
