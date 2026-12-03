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

  alias Lunixi.{Error, Page, Response, Routes, Transport}
  alias Lunixi.Sanction.Values

  @batch_file_types %{
    ".csv" => "text/csv",
    ".xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
  }

  @type client :: GenServer.server()
  @typedoc "A body or filter map (string or atom keys) or keyword list."
  @type fields :: map() | keyword()
  @type result :: {:ok, term()} | {:error, Error.t()}

  @typedoc """
  Options of the name, wallet, website, account, transaction and public procurement ban
  screenings: `idempotency_key:` is sent as the `Idempotency-Key` header
  (8–120 printable ASCII characters without spaces; the gateway answers 400
  `sanction.idempotency_key.invalid` otherwise). Nothing is sent without it.
  """
  @type screening_opts :: [idempotency_key: String.t()]
  @type page :: {:ok, Page.t()} | {:error, Error.t()}

  # ── Screening ─────────────────────────────────────────────────────────────

  @doc """
  Screens a person or organization: `name` and optional `subjectType`,
  `country`, `dateOfBirth`, `identifiers` (`[%{"type", "value"}]`),
  `riskDomains`, `mode`, `threshold`, `customerReference`, `nationality`,
  `residenceCountry`, `registrationCountry`.

  `nationality` and `residenceCountry` (a person) and `registrationCountry`
  (an organization) are ISO 3166-1 alpha-2 codes read only by the country
  risk lists, never by name matching; the answer's `jurisdictionRisk` reports
  them. A field that does not apply to the subject type is refused with 400 `sanction.screen_name.failed`,
  details.issues[].code `FIELD_NOT_APPLICABLE_FOR_SUBJECT_TYPE`; an invalid code likewise
  (`NATIONALITY_INVALID`, `RESIDENCE_COUNTRY_INVALID`,
  `REGISTRATION_COUNTRY_INVALID`). A country on the FATF call-for-action list
  turns an allow into a review (`REVIEW_HIGH_RISK_JURISDICTION`); a country
  never blocks on its own.
  """
  @spec screen_name(client(), fields(), screening_opts()) :: result()
  def screen_name(client, request, opts \\ []),
    do: keyed_screening(client, "screenName", request, opts)

  @doc "Screens a crypto wallet address: `walletAddress` and optional `chain`, `mode`, `customerReference`."
  @spec screen_wallet(client(), fields(), screening_opts()) :: result()
  def screen_wallet(client, request, opts \\ []),
    do: keyed_screening(client, "screenWallet", request, opts)

  @doc """
  Screens a website or host against the websites of the active list
  publication: `website` (a URL or host, at most 2048 characters) and optional
  `customerReference`. The host is compared in canonical form (lower case,
  punycode, no `www.`, port or path): a hit is the listed host itself
  (`EXACT_HOST`) or a subdomain of it (`PARENT_DOMAIN`). The answer carries
  `screeningRequestId`, `website`, `domain`, `matched`, `riskScore`,
  `decision` (`review` or `allow`, never a block), `hits` and the publication
  evidence.
  """
  @spec screen_website(client(), fields(), screening_opts()) :: result()
  def screen_website(client, request, opts \\ []),
    do: keyed_screening(client, "screenWebsite", request, opts)

  @doc "Screens a bank account / IBAN against your deny list and account risk data: `accountValue`, `accountScheme`."
  @spec screen_account(client(), fields(), screening_opts()) :: result()
  def screen_account(client, request, opts \\ []),
    do: keyed_screening(client, "screenAccount", request, opts)

  @doc "Screens every party and account of a transaction; `parties` or `accounts` is required."
  @spec screen_transaction(client(), fields(), screening_opts()) :: result()
  def screen_transaction(client, request, opts \\ []),
    do: keyed_screening(client, "screenTransaction", request, opts)

  @doc """
  Screens public procurement debarment lists by `entityName`, `tckn` or
  `vkn` (at least one). The Turkish list is not published, so
  `coverageStatus` is `PARTIAL` and `uncoveredSources` names it: no match is
  not a clean result for it.
  """
  @spec screen_public_procurement_ban(client(), fields(), screening_opts()) :: result()
  def screen_public_procurement_ban(client, request, opts \\ []),
    do: keyed_screening(client, "screenPublicProcurementBan", request, opts)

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

  # ── Bulk screening ────────────────────────────────────────────────────────
  #
  # Writes need sanction:batch_screen and an actor id, sent as X-Actor-Id (the
  # person in your organization acting; required with an API key). Reads need
  # sanction:batch_view. Heavy writes may answer 503
  # `sanction.batch.capacity_busy` with Retry-After.

  @doc "The lists a bulk screening job can cover: `%{\"lists\" => [...]}`. Filter: `riskDomain`."
  @spec list_catalog(client(), fields()) :: result()
  def list_catalog(client, filters \\ %{}),
    do: client |> call("listCatalog", query: filters) |> Routes.data()

  @doc """
  Opens a job (`DRAFT`): `name` and optional `retentionDays` (1–90, default
  30), `defaultSubjectType`, `listScope`, `headlineGroups`. Answers
  `%{"batch" => ...}`. `idempotency_key` (8–160 printable characters) makes a
  retry return the same job; without one a random key is sent.
  """
  @spec create_batch(client(), fields(), String.t(), String.t() | nil) :: result()
  def create_batch(client, request, actor_id, idempotency_key \\ nil) do
    client
    |> call("createBatch",
      body: request,
      actor_id: actor(actor_id),
      idempotency_key: idempotency_key
    )
    |> Routes.data()
  end

  @doc "Adds API rows to a `DRAFT` job: `chunkNo` (0–99) and `rows` (at most 5000). Answers `accepted`, `rowCount`."
  @spec append_batch_rows(client(), String.t(), fields(), String.t()) :: result()
  def append_batch_rows(client, batch_id, request, actor_id),
    do: batch_write(client, "appendBatchRows", batch_id, request, actor_id)

  @doc "File upload, step 1: `fileName`, `contentType`, `bytes`, `sha256`. Answers `uploadId`, `partSize`, `expiresAt`, `parts`."
  @spec create_batch_upload_session(client(), String.t(), fields(), String.t()) :: result()
  def create_batch_upload_session(client, batch_id, request, actor_id),
    do: batch_write(client, "createBatchUploadSession", batch_id, request, actor_id)

  @doc "File upload, last step: `uploadId` and `parts` (`[%{\"partNo\", \"etag\"}]`)."
  @spec complete_batch_upload(client(), String.t(), fields(), String.t()) :: result()
  def complete_batch_upload(client, batch_id, request, actor_id),
    do: batch_write(client, "completeBatchUpload", batch_id, request, actor_id)

  @doc """
  Uploads a `.csv` or `.xlsx` file in one call: its sha256, the upload
  session, a PUT of every part to its signed URL and the completion. The PUTs
  go straight to the storage host with only the body and its content-length,
  never the access token. A failed PUT is not retried and the upload is not
  completed; call `upload_batch_file/4` again (a new session replaces the
  open one). Answers what `complete_batch_upload/4` answers.
  """
  @spec upload_batch_file(client(), String.t(), Path.t(), String.t()) :: result()
  def upload_batch_file(client, batch_id, path, actor_id) do
    name = Path.basename(path)
    type = Map.get(@batch_file_types, String.downcase(Path.extname(name)))

    with true <- is_binary(type) || Error.invalid("SANCTION_BATCH_FILE"),
         {:ok, content} <- read_file(path),
         {:ok, session} <-
           create_batch_upload_session(
             client,
             batch_id,
             %{
               "fileName" => name,
               "contentType" => type,
               "bytes" => byte_size(content),
               "sha256" => :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)
             },
             actor_id
           ),
         {:ok, parts} <- upload_parts(session, byte_size(content)),
         {:ok, settings} <- Lunixi.Client.settings(client),
         {:ok, uploaded} <- put_parts(settings, parts, content) do
      complete_batch_upload(
        client,
        batch_id,
        %{"uploadId" => session["uploadId"], "parts" => uploaded},
        actor_id
      )
    end
  end

  @doc """
  Confirms which file column is which field: `mapping` (`%{"column header" =>
  "field"}`) and optional `defaultSubjectType`. Answers `%{"batch" => ...}`.
  """
  @spec set_batch_column_mapping(client(), String.t(), fields(), String.t()) :: result()
  def set_batch_column_mapping(client, batch_id, request, actor_id),
    do: batch_write(client, "setBatchColumnMapping", batch_id, request, actor_id)

  @doc "Validation summary: `status`, `counts`, `invalidByReason`, `samples`."
  @spec get_batch_validation(client(), String.t()) :: result()
  def get_batch_validation(client, batch_id),
    do: batch_read(client, "getBatchValidation", batch_id)

  @doc "What the job will cost: `estimateRows`, `estimateAmountMinor`, `unitFeeMinor`, `currency`, `pricingSource`."
  @spec get_batch_estimate(client(), String.t()) :: result()
  def get_batch_estimate(client, batch_id), do: batch_read(client, "getBatchEstimate", batch_id)

  @doc """
  Queues the job, confirming the `estimateAmountMinor` of
  `get_batch_estimate/2` (409 `sanction.batch.estimate_mismatch` when it
  changed). Answers `%{"batch" => ...}`.
  """
  @spec submit_batch(client(), String.t(), String.t(), String.t()) :: result()
  def submit_batch(client, batch_id, estimate_amount_minor, actor_id) do
    if is_binary(estimate_amount_minor) and
         Regex.match?(~r/^(0|[1-9][0-9]*)$/, estimate_amount_minor) do
      body = %{"confirmEstimate" => true, "estimateAmountMinor" => estimate_amount_minor}
      batch_write(client, "submitBatch", batch_id, body, actor_id)
    else
      Error.invalid("SANCTION_VALUE")
    end
  end

  @doc "Cancels the job: optional `reason`. Rows screened before stay billed."
  @spec cancel_batch(client(), String.t(), fields(), String.t()) :: result()
  def cancel_batch(client, batch_id, request, actor_id),
    do: batch_write(client, "cancelBatch", batch_id, request, actor_id)

  @doc "Your jobs, newest first. Filters: `limit`, `cursor`, `status` (one or a list)."
  @spec list_batches(client(), fields()) :: page()
  def list_batches(client, filters \\ %{}) do
    with {:ok, query} <- Routes.checked(fn -> csv(filters, ~w(status)) end),
         do: list(client, "listBatches", query)
  end

  @doc "Every job of `list_batches/2` (a lazy `Stream`)."
  @spec iterate_batches(client(), fields()) :: Enumerable.t()
  def iterate_batches(client, filters \\ %{}),
    do: stream(&list_batches(client, &1), filters)

  @doc "One job: `%{\"batch\" => ...}`."
  @spec get_batch(client(), String.t()) :: result()
  def get_batch(client, batch_id), do: batch_read(client, "getBatch", batch_id)

  @doc """
  Result rows without hits. Filters: `limit`, `cursor`, `decision`, `tier`,
  `group`, `listId`, `basis`, `customerReference`, `status` (`decision` and
  `status`: one or a list).
  """
  @spec list_batch_results(client(), String.t(), fields()) :: page()
  def list_batch_results(client, batch_id, filters \\ %{}) do
    with {:ok, query} <- Routes.checked(fn -> csv(filters, ~w(decision status)) end) do
      client
      |> call("listBatchResults", params: %{"batchId" => batch_id}, query: query)
      |> Routes.page(:sanction)
    end
  end

  @doc "Every row of `list_batch_results/3` (a lazy `Stream`)."
  @spec iterate_batch_results(client(), String.t(), fields()) :: Enumerable.t()
  def iterate_batch_results(client, batch_id, filters \\ %{}),
    do: stream(&list_batch_results(client, batch_id, &1), filters)

  @doc "One result row with its hits: `%{\"row\" => ...}`; `row_no` starts at 1."
  @spec get_batch_result_row(client(), String.t(), pos_integer()) :: result()
  def get_batch_result_row(client, batch_id, row_no) when is_integer(row_no) and row_no > 0 do
    client
    |> call("getBatchResultRow",
      params: %{"batchId" => batch_id, "rowNo" => Integer.to_string(row_no)}
    )
    |> Routes.data()
  end

  def get_batch_result_row(_client, _batch_id, _row_no), do: Error.invalid("SANCTION_VALUE")

  @doc """
  A signed report URL (300 s): `url`, `expiresAt`, `sha256`, `bytes`,
  `fileName`. `format` is one of `Lunixi.Sanction.Values.batch_report_formats/0`;
  `lang` (`"tr"`, `"en"`) picks the language of `pdf`.
  """
  @spec get_batch_report_url(client(), String.t(), String.t(), String.t() | nil) :: result()
  def get_batch_report_url(client, batch_id, format, lang \\ nil) do
    if format in Values.batch_report_formats() and lang in [nil, "tr", "en"] do
      client
      |> call("getBatchReportUrl",
        params: %{"batchId" => batch_id, "format" => format},
        query: %{"lang" => lang}
      )
      |> Routes.data()
    else
      Error.invalid("SANCTION_VALUE")
    end
  end

  @doc "Erases the job's rows, results and reports now: optional `reason`. Answers `%{\"certificate\" => ...}`."
  @spec erase_batch(client(), String.t(), fields(), String.t()) :: result()
  def erase_batch(client, batch_id, request, actor_id),
    do: batch_write(client, "eraseBatch", batch_id, request, actor_id)

  @doc "The erasure certificate of an erased job: `%{\"certificate\" => ...}`."
  @spec get_batch_erasure_certificate(client(), String.t()) :: result()
  def get_batch_erasure_certificate(client, batch_id),
    do: batch_read(client, "getBatchErasureCertificate", batch_id)

  @doc "See `Lunixi.Sanction.Values.clear_screening?/1`."
  @spec clear_screening?(term()) :: boolean()
  defdelegate clear_screening?(result), to: Values

  # ── Internals ─────────────────────────────────────────────────────────────

  defp screening(client, name, request),
    do: client |> call(name, body: request) |> screened()

  # A screening with the optional Idempotency-Key (8–120 printable characters).
  defp keyed_screening(client, name, request, opts) do
    case Keyword.get(opts, :idempotency_key) do
      nil ->
        screening(client, name, request)

      key ->
        keyed = %{
          product()
          | key: :required,
            key_check: &Regex.match?(~r/^[\x21-\x7E]{8,120}$/, &1)
        }

        client
        |> Routes.call(keyed, name, Map.put(Values.route(name), :idempotency_key, true),
          body: request,
          idempotency_key: key
        )
        |> screened()
    end
  end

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

  defp batch_write(client, name, batch_id, request, actor_id) do
    client
    |> call(name,
      params: %{"batchId" => batch_id},
      body: request || %{},
      actor_id: actor(actor_id)
    )
    |> Routes.data()
  end

  defp batch_read(client, name, batch_id),
    do: client |> call(name, params: %{"batchId" => batch_id}) |> Routes.data()

  # The X-Actor-Id value, trimmed; an invalid one is refused by the client
  # before anything is sent (`ACTOR_ID`).
  defp actor(actor_id) when is_binary(actor_id), do: String.trim(actor_id)
  defp actor(_), do: ""

  # One value or a list, sent comma-separated (the gateway splits it).
  defp csv(filters, keys) do
    filters = Routes.fields(filters || %{}, "SANCTION_FILTER")

    Enum.reduce(keys, filters, fn key, acc ->
      case acc[key] do
        values when is_list(values) ->
          texts = values |> Enum.map(&id_text/1) |> Enum.reject(&(&1 == ""))
          Map.put(acc, key, if(texts == [], do: nil, else: Enum.join(texts, ",")))

        _ ->
          acc
      end
    end)
  end

  defp read_file(path) do
    case File.read(path) do
      {:ok, content} when byte_size(content) > 0 -> {:ok, content}
      _ -> Error.invalid("SANCTION_BATCH_FILE")
    end
  end

  # The session's parts, used only if they are 1..n with http(s) URLs adding
  # up to the file.
  defp upload_parts(%{"uploadId" => upload_id, "parts" => [_ | _] = parts}, size)
       when is_binary(upload_id) and upload_id != "" do
    usable =
      parts
      |> Enum.with_index(1)
      |> Enum.all?(fn {part, index} ->
        is_map(part) and part["partNo"] == index and is_binary(part["url"]) and
          String.starts_with?(part["url"], ["https://", "http://"]) and is_integer(part["bytes"]) and
          part["bytes"] > 0
      end)

    if usable and Enum.sum(Enum.map(parts, & &1["bytes"])) == size,
      do: {:ok, parts},
      else: {:error, %Error{kind: :response, code: "SANCTION_UPLOAD_SESSION"}}
  end

  defp upload_parts(_session, _size),
    do: {:error, %Error{kind: :response, code: "SANCTION_UPLOAD_SESSION"}}

  defp put_parts(settings, parts, content) do
    parts
    |> Enum.reduce_while({:ok, [], 0}, fn part, {:ok, done, offset} ->
      case Transport.upload_part(
             settings,
             part["url"],
             binary_part(content, offset, part["bytes"])
           ) do
        {:ok, etag} ->
          {:cont,
           {:ok, [%{"partNo" => part["partNo"], "etag" => etag} | done], offset + part["bytes"]}}

        error ->
          {:halt, error}
      end
    end)
    |> case do
      {:ok, done, _offset} -> {:ok, Enum.reverse(done)}
      error -> error
    end
  end

  defp product,
    do: %{
      code: "SANCTION",
      amount_fields: [],
      nested: Values.nested_fields(),
      value_sets: Values.value_sets(),
      # Only createBatch takes an Idempotency-Key; a random one when none is given.
      key: :generated,
      key_check: &Regex.match?(~r/^[\x21-\x7E]{8,160}$/, &1)
    }
end
