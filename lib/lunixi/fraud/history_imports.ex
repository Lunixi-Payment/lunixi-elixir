defmodule Lunixi.Fraud.HistoryImports do
  @moduledoc """
  History import (`/api/v1/fraud/history-imports`): send up to 13 months of
  past events, outcome labels, block / trusted list entries and declared
  customer profiles before going live, so customer history, amount rules and
  outcome-based checks work from the first decision. Imported rows are not
  billed and raise no alerts.

  Writes need the `fraud:override` permission and take `actor_id`, sent as
  `X-Actor-Id` (the person in your organization running the import, 1–64
  characters of letters, digits and `. _ @ + -`); an invalid one returns code
  `ACTOR_ID` before any request. Reads need `fraud:view_decisions`. A batch is
  identified by kind + `batchSeq`: sending the same batch again returns the
  stored result (`replayed: true`). A bad row is rejected with a code
  (`rejections`); the rest of the batch is kept.

  Maps use the gateway's camelCase names (string or atom keys). Input that
  breaks the rules returns `{:error, %Lunixi.Error{kind: :invalid}}` before
  sending, with `fields` naming the offending path:

    * `HISTORY_IMPORT_ID`: the job id is not a UUID
    * `HISTORY_IMPORT_OBJECT`: a job, row or filter is not a map
    * `HISTORY_IMPORT_FIELD`: an unknown field (see `Lunixi.Fraud.HistoryImportValues`;
      event rows follow the live event contract and are not checked)
    * `HISTORY_IMPORT_VALUE`: a bad timestamp, `kinds`, `label`, kind,
      `batchSeq`, money amount, page size, status or cursor
    * `HISTORY_IMPORT_SIZE`: an empty batch, or more rows than the kind allows
  """

  alias Lunixi.{Client, Error, Routes}
  alias Lunixi.Fraud.HistoryImportValues

  @path "/api/v1/fraud/history-imports"
  @actor_pattern ~r/\A[A-Za-z0-9._@+-]{1,64}\z/
  @uuid ~r/\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z/
  @minor ~r/\A(0|[1-9][0-9]*)\z/
  @rejections_cursor ~r/\A\d{1,19}\z/

  # kind => {path segment, body key, batch size limit key, row fields (nil: not checked)}
  @batch_kinds %{
    "events" => {"events", "events", :events_per_batch, nil},
    "labels" => {"labels", "labels", :labels_per_batch, :label_fields},
    "list_entries" => {"list-entries", "entries", :list_entries_per_batch, :list_entry_fields},
    "customer_profiles" =>
      {"customer-profiles", "profiles", :customer_profiles_per_batch, :customer_profile_fields}
  }

  @type client :: GenServer.server()
  @type result :: {:ok, Lunixi.Response.t()} | {:error, Error.t()}
  @type page :: {:ok, Lunixi.Page.t()} | {:error, Error.t()}
  @type upload_summary :: %{
          batches: non_neg_integer(),
          last_batch_seq: pos_integer() | nil,
          received: non_neg_integer(),
          inserted: non_neg_integer(),
          deduplicated: non_neg_integer(),
          rejected: non_neg_integer(),
          rejections: [map()]
        }

  @doc """
  Opens a job (`rangeFrom`, optional `cutoverAt`, `kinds`, `label`).
  `rangeFrom` is at most 13 months before `cutoverAt` (default: now);
  timestamps need an explicit offset. Options: `idempotency_key`.
  """
  @spec create(client(), map(), String.t(), keyword()) :: result()
  def create(client, job, actor_id, opts \\ []) do
    write(client, fn -> {@path, check_create(job)} end, actor_id, opts)
  end

  @doc "Job status, per-kind counters, imported time range and field coverage."
  @spec get(client(), String.t()) :: result()
  def get(client, job_id) do
    guarded(fn -> Client.request(client, :get, job_path(job_id)) end)
  end

  @doc """
  Your jobs, newest first, as `%Lunixi.Page{}`. Filters: `limit` (1–100),
  `cursor` (the previous page's `next_cursor`), `status` (one of
  `Lunixi.Fraud.HistoryImportValues.statuses/0`).
  """
  @spec list(client(), map() | keyword()) :: page()
  def list(client, filters \\ %{}) do
    guarded(fn ->
      client
      |> Client.request(:get, @path, query: list_query(filters))
      |> Routes.route_page()
    end)
  end

  @doc """
  Rejected rows of a job (your `eventId` / `ref` and a code; values are not
  stored), as `%Lunixi.Page{}`. Filters: `limit` (1–500), `cursor`.
  """
  @spec list_rejections(client(), String.t(), map() | keyword()) :: page()
  def list_rejections(client, job_id, filters \\ %{}) do
    guarded(fn ->
      path = job_path(job_id) <> "/rejections"

      client
      |> Client.request(:get, path, query: rejections_query(filters))
      |> Routes.route_page()
    end)
  end

  @doc """
  Uploads up to 500 past events in the live event format. Events must be
  before the job's `cutoverAt` and not before `rangeFrom`. `batch_seq` is 1,
  2, 3, … per kind. Options: `idempotency_key`.
  """
  @spec record_events(client(), String.t(), pos_integer(), [map()], String.t(), keyword()) ::
          result()
  def record_events(client, job_id, batch_seq, events, actor_id, opts \\ []),
    do: record(client, "events", job_id, batch_seq, events, actor_id, opts)

  @doc """
  Uploads up to 1,000 outcome labels (`fraud`, `legit`, `loss_non_fraud`),
  each bound to one of your events by `eventId` (or the `paymentId` of an
  imported event). Needs the `labels` kind on the job.
  """
  @spec record_labels(client(), String.t(), pos_integer(), [map()], String.t(), keyword()) ::
          result()
  def record_labels(client, job_id, batch_seq, labels, actor_id, opts \\ []),
    do: record(client, "labels", job_id, batch_seq, labels, actor_id, opts)

  @doc """
  Uploads up to 1,000 block / trusted list entries. They take effect on live
  decisions as soon as they are written. Needs the `list_entries` kind.
  """
  @spec record_list_entries(client(), String.t(), pos_integer(), [map()], String.t(), keyword()) ::
          result()
  def record_list_entries(client, job_id, batch_seq, entries, actor_id, opts \\ []),
    do: record(client, "list_entries", job_id, batch_seq, entries, actor_id, opts)

  @doc """
  Uploads up to 1,000 declared customer profiles (monthly income and/or
  expected monthly volume as `%{amount, currency}` with a minor-unit string
  amount, e.g. `"2500000"`; a number is refused). For each customer the latest
  `declaredAt` wins. Needs the `customer_profiles` kind.
  """
  @spec record_customer_profiles(
          client(),
          String.t(),
          pos_integer(),
          [map()],
          String.t(),
          keyword()
        ) :: result()
  def record_customer_profiles(client, job_id, batch_seq, profiles, actor_id, opts \\ []),
    do: record(client, "customer_profiles", job_id, batch_seq, profiles, actor_id, opts)

  @doc """
  Splits `rows` of one kind (`"events"`, `"labels"`, `"list_entries"`,
  `"customer_profiles"`) into batches of the largest allowed size and uploads
  them one after another, numbering them from `start_batch_seq` (option,
  default 1). Every batch is checked before the first one is sent. To resume
  after an error, call again with the remaining rows and the next `batchSeq`;
  an already uploaded batch with the same content is returned as stored, not
  written twice.

  Returns `{:ok, %{batches, last_batch_seq, received, inserted, deduplicated,
  rejected, rejections}}`; every rejected row carries the `"batchSeq"` of its
  batch.
  """
  @spec upload(client(), String.t(), String.t() | atom(), [map()], String.t(), keyword()) ::
          {:ok, upload_summary()} | {:error, Error.t()}
  def upload(client, job_id, kind, rows, actor_id, opts \\ []) do
    guarded(fn ->
      kind = kind_text(kind)
      {_, _, max_key, _} = batch_kind(kind)
      unless is_list(rows) and rows != [], do: fail("HISTORY_IMPORT_SIZE", "rows")
      job_path(job_id)

      with {:ok, actor} <- actor(actor_id) do
        start = batch_seq(Keyword.get(opts, :start_batch_seq, 1))
        batches = Enum.chunk_every(rows, limit(max_key))
        batch_seq(start + length(batches) - 1)
        Enum.each(batches, &check_rows(kind, &1))
        send_batches(client, kind, job_id, Enum.with_index(batches, start), actor, summary())
      end
    end)
  end

  @doc "Marks the upload as finished; counters are built in the background."
  @spec seal(client(), String.t(), String.t()) :: result()
  def seal(client, job_id, actor_id), do: action(client, job_id, "seal", actor_id)

  @doc "Stops an open job. Imported rows are kept; use `rollback/3` to remove them."
  @spec cancel(client(), String.t(), String.t()) :: result()
  def cancel(client, job_id, actor_id), do: action(client, job_id, "cancel", actor_id)

  @doc """
  Removes the rows written by this job (live data is never touched). Allowed
  before counters are built. Large jobs are removed in parts: call again while
  the result's `completed` is false.
  """
  @spec rollback(client(), String.t(), String.t()) :: result()
  def rollback(client, job_id, actor_id), do: action(client, job_id, "rollback", actor_id)

  @doc "Queues a failed job again; building continues from the last completed step."
  @spec retry_rebuild(client(), String.t(), String.t()) :: result()
  def retry_rebuild(client, job_id, actor_id),
    do: action(client, job_id, "retry-rebuild", actor_id)

  defp record(client, kind, job_id, batch_seq, rows, actor_id, opts) do
    write(client, fn -> batch_request(kind, job_id, batch_seq, rows) end, actor_id, opts)
  end

  defp action(client, job_id, action, actor_id) do
    write(client, fn -> {job_path(job_id) <> "/" <> action, nil} end, actor_id, [])
  end

  defp batch_request(kind, job_id, batch_seq, rows) do
    {segment, key, _, _} = batch_kind(kind)
    path = job_path(job_id) <> "/" <> segment
    rows = check_rows(kind, rows)
    {path, %{"batchSeq" => batch_seq(batch_seq), key => rows}}
  end

  defp send_batches(_client, _kind, _job_id, [], _actor, summary), do: {:ok, summary}

  defp send_batches(client, kind, job_id, [{rows, seq} | rest], actor, summary) do
    {path, body} = batch_request(kind, job_id, seq, rows)

    case send_write(client, {path, body}, actor, []) do
      {:ok, response} ->
        send_batches(client, kind, job_id, rest, actor, add(summary, seq, response.data))

      error ->
        error
    end
  end

  defp summary do
    %{
      batches: 0,
      last_batch_seq: nil,
      received: 0,
      inserted: 0,
      deduplicated: 0,
      rejected: 0,
      rejections: []
    }
  end

  defp add(summary, seq, data) do
    data = if is_map(data), do: data, else: %{}

    rows = if is_list(data["rejections"]), do: data["rejections"], else: []

    rejections =
      for rejection <- rows do
        rejection = if is_map(rejection), do: rejection, else: %{}
        Map.put(rejection, "batchSeq", seq)
      end

    %{
      summary
      | batches: summary.batches + 1,
        last_batch_seq: seq,
        received: summary.received + count(data["received"]),
        inserted: summary.inserted + count(data["inserted"]),
        deduplicated: summary.deduplicated + count(data["deduplicated"]),
        rejected: summary.rejected + count(data["rejected"]),
        rejections: summary.rejections ++ rejections
    }
  end

  defp count(value) when is_integer(value) and value >= 0, do: value
  defp count(_), do: 0

  defp write(client, build, actor_id, opts) do
    with {:ok, actor} <- actor(actor_id) do
      guarded(fn -> send_write(client, build.(), actor, opts) end)
    end
  end

  defp send_write(client, {path, body}, actor, opts) do
    key = Keyword.get(opts, :idempotency_key)
    request_opts = [actor_id: actor]
    request_opts = if body, do: [{:body, body} | request_opts], else: request_opts

    request_opts =
      if is_binary(key) and key != "",
        do: [{:idempotency_key, key} | request_opts],
        else: request_opts

    Client.request(client, :post, path, request_opts)
  end

  defp guarded(fun) do
    fun.()
  catch
    {:history_import, code, path} -> Error.invalid(code, [path])
  end

  defp actor(actor_id) when is_binary(actor_id) do
    actor = String.trim(actor_id)
    if Regex.match?(@actor_pattern, actor), do: {:ok, actor}, else: Error.invalid("ACTOR_ID")
  end

  defp actor(_), do: Error.invalid("ACTOR_ID")

  defp job_path(job_id) when is_binary(job_id) do
    if Regex.match?(@uuid, job_id),
      do: @path <> "/" <> job_id,
      else: fail("HISTORY_IMPORT_ID", "jobId")
  end

  defp job_path(_), do: fail("HISTORY_IMPORT_ID", "jobId")

  defp kind_text(kind) when is_atom(kind) and not is_nil(kind) and not is_boolean(kind),
    do: Atom.to_string(kind)

  defp kind_text(kind), do: kind

  defp batch_kind(kind) do
    case Map.fetch(@batch_kinds, kind) do
      {:ok, spec} -> spec
      :error -> fail("HISTORY_IMPORT_VALUE", "kind")
    end
  end

  defp batch_seq(seq) do
    if is_integer(seq) and seq >= 1 and seq <= limit(:batch_seq_max),
      do: seq,
      else: fail("HISTORY_IMPORT_VALUE", "batchSeq")
  end

  defp check_create(job) do
    job = object(job, "job")
    unknown(job, HistoryImportValues.create_fields(), "")
    timestamp(job, "rangeFrom", true)
    timestamp(job, "cutoverAt", false)

    case Map.fetch(job, "kinds") do
      {:ok, kinds} ->
        kinds_valid =
          is_list(kinds) and kinds != [] and
            length(kinds) <= length(HistoryImportValues.kinds()) and
            Enum.all?(kinds, &(&1 in HistoryImportValues.kinds()))

        unless kinds_valid, do: fail("HISTORY_IMPORT_VALUE", "kinds")

      :error ->
        :ok
    end

    case Map.fetch(job, "label") do
      {:ok, label} ->
        unless is_binary(label) and String.length(label) <= limit(:label_length),
          do: fail("HISTORY_IMPORT_VALUE", "label")

      :error ->
        :ok
    end

    job
  end

  defp timestamp(object, field, required) do
    case Map.fetch(object, field) do
      {:ok, value} ->
        unless is_binary(value) and Regex.match?(HistoryImportValues.timestamp_pattern(), value),
          do: fail("HISTORY_IMPORT_VALUE", field)

      :error ->
        if required, do: fail("HISTORY_IMPORT_VALUE", field)
    end
  end

  defp check_rows(kind, rows) when is_list(rows) do
    {_, key, max_key, fields_name} = batch_kind(kind)
    count = length(rows)
    if count < 1 or count > limit(max_key), do: fail("HISTORY_IMPORT_SIZE", key)

    rows
    |> Enum.with_index()
    |> Enum.map(fn {row, index} ->
      where = "#{key}[#{index}]"
      row = object(row, where)

      if fields_name,
        do: unknown(row, apply(HistoryImportValues, fields_name, []), where <> ".")

      if kind == "customer_profiles" do
        money(row, "declaredMonthlyIncome", where)
        money(row, "expectedMonthlyVolume", where)
      end

      row
    end)
  end

  defp check_rows(kind, _rows) do
    {_, key, _, _} = batch_kind(kind)
    fail("HISTORY_IMPORT_OBJECT", key)
  end

  defp money(row, field, where) do
    case Map.fetch(row, field) do
      {:ok, value} ->
        valid =
          is_map(value) and not is_struct(value) and
            money_text(value, "amount", :amount, &Regex.match?(@minor, &1)) and
            money_text(value, "currency", :currency, &(&1 != ""))

        unless valid, do: fail("HISTORY_IMPORT_VALUE", where <> "." <> field)

      :error ->
        :ok
    end
  end

  defp money_text(money, field, atom, check) do
    value = Map.get(money, field, Map.get(money, atom))
    is_binary(value) and check.(value)
  end

  defp list_query(filters) do
    filters = object(filters, "filters")
    unknown(filters, ~w(limit cursor status), "")

    Enum.reduce(filters, %{}, fn
      {"limit", n}, acc ->
        Map.put(acc, "limit", page_size(n, :list_page_size_max))

      {"cursor", cursor}, acc when cursor in [nil, ""] ->
        acc

      {"cursor", cursor}, acc when is_binary(cursor) ->
        Map.put(acc, "cursor", cursor)

      {"status", status}, acc ->
        if status in HistoryImportValues.statuses(),
          do: Map.put(acc, "status", status),
          else: fail("HISTORY_IMPORT_VALUE", "status")

      {key, _}, _ ->
        fail("HISTORY_IMPORT_VALUE", key)
    end)
  end

  defp rejections_query(filters) do
    filters = object(filters, "filters")
    unknown(filters, ~w(limit cursor), "")

    Enum.reduce(filters, %{}, fn
      {"limit", n}, acc ->
        Map.put(acc, "limit", page_size(n, :rejections_page_size_max))

      {"cursor", cursor}, acc when cursor in [nil, ""] ->
        acc

      {"cursor", cursor}, acc when is_binary(cursor) ->
        if Regex.match?(@rejections_cursor, cursor),
          do: Map.put(acc, "cursor", cursor),
          else: fail("HISTORY_IMPORT_VALUE", "cursor")

      {key, _}, _ ->
        fail("HISTORY_IMPORT_VALUE", key)
    end)
  end

  defp page_size(n, max_key) do
    if is_integer(n) and n >= 1 and n <= limit(max_key),
      do: n,
      else: fail("HISTORY_IMPORT_VALUE", "limit")
  end

  defp limit(key), do: HistoryImportValues.limits()[key]

  # A map (or keyword list) with string keys (atom keys are converted).
  defp object(value, where) when is_list(value) do
    if Keyword.keyword?(value),
      do: object(Map.new(value), where),
      else: fail("HISTORY_IMPORT_OBJECT", where)
  end

  defp object(value, _where) when is_map(value) and not is_struct(value),
    do: Map.new(value, fn {key, entry} -> {key_text(key), entry} end)

  defp object(_, where), do: fail("HISTORY_IMPORT_OBJECT", where)

  defp key_text(key) when is_atom(key), do: Atom.to_string(key)
  defp key_text(key) when is_binary(key), do: key
  defp key_text(key), do: inspect(key)

  defp unknown(object, allowed, prefix) do
    case Enum.find(Map.keys(object), &(&1 not in allowed)) do
      nil -> :ok
      key -> fail("HISTORY_IMPORT_FIELD", prefix <> key)
    end
  end

  defp fail(code, path), do: throw({:history_import, code, path})
end
