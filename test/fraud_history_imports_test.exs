defmodule Lunixi.FraudHistoryImportsTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Page, Response, TestTLS}
  alias Lunixi.Fraud.{DecisionWarningValues, HistoryImports, HistoryImportValues}

  @job_id "3f2b6c1d-8e4a-4b7c-9d10-2a3b4c5d6e7f"
  @job_path "/api/v1/fraud/history-imports/" <> @job_id
  @key "hist-import-create-0001"

  @batch_reply ~s({"success":true,"data":{"received":2,"inserted":1,"deduplicated":0,"rejected":1,"replayed":false,"rejections":[{"index":1,"ref":"evt_2","code":"event_after_cutover"}]}})

  defp token, do: ~s({"access_token":"at_TEST_fixture","expires_in":1800})

  defp start_client(reply) do
    parent = self()

    server =
      TestTLS.start(fn request ->
        if request.path == "/api/v1/auth/token" do
          {200, token()}
        else
          send(parent, {:request, request})
          reply.(request)
        end
      end)

    start_supervised!({Client, config: TestTLS.config(server)}, id: make_ref())
  end

  defp ok(body), do: fn _ -> {200, body} end

  defp received(count) do
    for _ <- 1..count do
      assert_received {:request, request}
      request
    end
  end

  test "value sets follow the gateway contract" do
    assert HistoryImportValues.kinds() == ~w(events labels list_entries customer_profiles)
    assert length(HistoryImportValues.statuses()) == 7
    assert HistoryImportValues.limits().events_per_batch == 500
    assert HistoryImportValues.limits().labels_per_batch == 1_000
    assert Regex.match?(HistoryImportValues.timestamp_pattern(), "2026-01-02T10:00:00.123+03:00")
    refute Regex.match?(HistoryImportValues.timestamp_pattern(), "2026-01-02T10:00:00")
    assert DecisionWarningValues.codes() == ["field_missing"]
    assert length(DecisionWarningValues.affects()) == 7
  end

  test "writes send X-Actor-Id to the documented routes" do
    client = start_client(ok(@batch_reply))

    assert {:ok, _} =
             HistoryImports.create(
               client,
               %{
                 rangeFrom: "2025-11-01T00:00:00Z",
                 cutoverAt: "2026-12-01T00:00:00+03:00",
                 kinds: ["events", "labels"],
                 label: "Backfill"
               },
               " risk.lead ",
               idempotency_key: @key
             )

    assert {:ok, %Response{data: %{"rejections" => [%{"code" => "event_after_cutover"}]}}} =
             HistoryImports.record_events(
               client,
               @job_id,
               1,
               [%{eventId: "evt_1"}, %{eventId: "evt_2"}],
               "risk.lead"
             )

    assert {:ok, _} =
             HistoryImports.record_labels(
               client,
               @job_id,
               2,
               [%{eventId: "evt_1", label: "fraud", labeledAt: "2026-01-02T10:00:00Z"}],
               "risk.lead"
             )

    assert {:ok, _} =
             HistoryImports.record_list_entries(
               client,
               @job_id,
               1,
               [%{ref: "r1", listType: "block", dataType: "email", value: "a@example.com"}],
               "risk.lead"
             )

    assert {:ok, _} =
             HistoryImports.record_customer_profiles(
               client,
               @job_id,
               1,
               [
                 %{
                   ref: "p1",
                   customerId: "c1",
                   declaredMonthlyIncome: %{amount: "2500000", currency: "TRY"},
                   declaredAt: "2026-01-01T00:00:00Z"
                 }
               ],
               "risk.lead"
             )

    assert {:ok, _} = HistoryImports.seal(client, @job_id, "risk.lead")
    assert {:ok, _} = HistoryImports.cancel(client, @job_id, "risk.lead")
    assert {:ok, _} = HistoryImports.rollback(client, @job_id, "risk.lead")
    assert {:ok, _} = HistoryImports.retry_rebuild(client, @job_id, "risk.lead")

    requests = received(9)

    assert Enum.map(requests, &{&1.method, &1.path}) == [
             {"POST", "/api/v1/fraud/history-imports"},
             {"POST", @job_path <> "/events"},
             {"POST", @job_path <> "/labels"},
             {"POST", @job_path <> "/list-entries"},
             {"POST", @job_path <> "/customer-profiles"},
             {"POST", @job_path <> "/seal"},
             {"POST", @job_path <> "/cancel"},
             {"POST", @job_path <> "/rollback"},
             {"POST", @job_path <> "/retry-rebuild"}
           ]

    assert Enum.all?(requests, &(&1.headers["x-actor-id"] == "risk.lead"))
    assert Enum.at(requests, 0).headers["idempotency-key"] == @key
    refute Map.has_key?(Enum.at(requests, 1).headers, "idempotency-key")
    assert Jason.decode!(Enum.at(requests, 0).body)["kinds"] == ["events", "labels"]

    assert %{"batchSeq" => 1, "events" => [_, %{"eventId" => "evt_2"}]} =
             Jason.decode!(Enum.at(requests, 1).body)

    assert %{"labels" => [%{"label" => "fraud"}]} = Jason.decode!(Enum.at(requests, 2).body)
    assert %{"entries" => [%{"listType" => "block"}]} = Jason.decode!(Enum.at(requests, 3).body)

    assert %{"profiles" => [%{"declaredMonthlyIncome" => %{"amount" => "2500000"}}]} =
             Jason.decode!(Enum.at(requests, 4).body)
  end

  test "reads need no actor and return pages" do
    client =
      start_client(fn request ->
        cond do
          String.contains?(request.path, "/rejections") ->
            {200,
             ~s({"success":true,"data":[{"kind":"labels","ref":"evt_9","code":"FRAUD_HISTORY_IMPORT_LABEL_REFERENCE_NOT_FOUND"}],"pageInfo":{"hasMore":true,"nextCursor":"42","totalCount":3}})}

          String.starts_with?(request.path, "/api/v1/fraud/history-imports?") ->
            {200,
             ~s({"success":true,"data":[{"id":"j1","status":"OPEN"}],"pageInfo":{"hasMore":false,"nextCursor":null,"totalCount":1}})}

          true ->
            {200, ~s({"success":true,"data":{"id":"j1","status":"OPEN"}})}
        end
      end)

    assert {:ok, %Response{data: %{"status" => "OPEN"}}} = HistoryImports.get(client, @job_id)

    assert {:ok, %Page{items: [%{"id" => "j1"}], has_more: false}} =
             HistoryImports.list(client, limit: 20, cursor: "c_1", status: "OPEN")

    assert {:ok,
            %Page{
              items: [%{"code" => "FRAUD_HISTORY_IMPORT_LABEL_REFERENCE_NOT_FOUND"}],
              has_more: true,
              next_cursor: "42",
              total_count: 3
            }} = HistoryImports.list_rejections(client, @job_id, limit: 500, cursor: "17")

    [get, list, rejections] = received(3)
    assert Enum.all?([get, list, rejections], &(&1.method == "GET"))
    assert Enum.all?([get, list, rejections], &(not Map.has_key?(&1.headers, "x-actor-id")))
    assert get.path == @job_path

    list_uri = URI.parse(list.path)
    assert list_uri.path == "/api/v1/fraud/history-imports"

    assert URI.decode_query(list_uri.query) == %{
             "limit" => "20",
             "cursor" => "c_1",
             "status" => "OPEN"
           }

    rejections_uri = URI.parse(rejections.path)
    assert rejections_uri.path == @job_path <> "/rejections"
    assert URI.decode_query(rejections_uri.query) == %{"limit" => "500", "cursor" => "17"}
  end

  test "upload splits rows into numbered batches" do
    client = start_client(ok(@batch_reply))
    rows = for i <- 0..1000, do: %{"eventId" => "evt_#{i}"}

    assert {:ok, summary} =
             HistoryImports.upload(client, @job_id, "events", rows, "risk.lead",
               start_batch_seq: 4
             )

    assert summary.batches == 3
    assert summary.last_batch_seq == 6
    assert summary.received == 6
    assert summary.inserted == 3
    assert summary.rejected == 3
    assert length(summary.rejections) == 3
    assert List.last(summary.rejections)["batchSeq"] == 6
    assert hd(summary.rejections)["code"] == "event_after_cutover"

    requests = received(3)
    bodies = Enum.map(requests, &Jason.decode!(&1.body))
    assert Enum.map(bodies, & &1["batchSeq"]) == [4, 5, 6]
    assert Enum.map(bodies, &length(&1["events"])) == [500, 500, 1]
    assert Enum.all?(requests, &(&1.headers["x-actor-id"] == "risk.lead"))
  end

  test "invalid input fails before sending" do
    client = start_client(ok("{}"))
    job = %{"rangeFrom" => "2025-11-01T00:00:00Z"}
    profile = %{"ref" => "p"}

    for {result, code} <- [
          {HistoryImports.create(client, job, ""), "ACTOR_ID"},
          {HistoryImports.create(client, job, "risk lead"), "ACTOR_ID"},
          {HistoryImports.create(client, %{"rangeFrom" => "2025-11-01T00:00:00"}, "a"),
           "HISTORY_IMPORT_VALUE"},
          {HistoryImports.create(client, %{}, "a"), "HISTORY_IMPORT_VALUE"},
          {HistoryImports.create(client, Map.put(job, "kinds", []), "a"), "HISTORY_IMPORT_VALUE"},
          {HistoryImports.create(client, Map.put(job, "kinds", ["payments"]), "a"),
           "HISTORY_IMPORT_VALUE"},
          {HistoryImports.create(client, Map.put(job, "label", String.duplicate("x", 121)), "a"),
           "HISTORY_IMPORT_VALUE"},
          {HistoryImports.create(client, Map.put(job, "merchantId", "m"), "a"),
           "HISTORY_IMPORT_FIELD"},
          {HistoryImports.get(client, "not-a-uuid"), "HISTORY_IMPORT_ID"},
          {HistoryImports.seal(client, "../x", "a"), "HISTORY_IMPORT_ID"},
          {HistoryImports.record_events(client, @job_id, 1, [], "a"), "HISTORY_IMPORT_SIZE"},
          {HistoryImports.record_events(client, @job_id, 0, [%{eventId: "e"}], "a"),
           "HISTORY_IMPORT_VALUE"},
          {HistoryImports.record_events(client, @job_id, 2_147_483_648, [%{eventId: "e"}], "a"),
           "HISTORY_IMPORT_VALUE"},
          {HistoryImports.record_events(client, @job_id, 1, ["evt_1"], "a"),
           "HISTORY_IMPORT_OBJECT"},
          {HistoryImports.record_labels(client, @job_id, 1, [%{eventId: "e", score: 1}], "a"),
           "HISTORY_IMPORT_FIELD"},
          {HistoryImports.record_customer_profiles(
             client,
             @job_id,
             1,
             [Map.put(profile, "declaredMonthlyIncome", %{amount: 2_500_000, currency: "TRY"})],
             "a"
           ), "HISTORY_IMPORT_VALUE"},
          {HistoryImports.record_customer_profiles(
             client,
             @job_id,
             1,
             [Map.put(profile, "expectedMonthlyVolume", %{amount: "01", currency: "TRY"})],
             "a"
           ), "HISTORY_IMPORT_VALUE"},
          {HistoryImports.record_events(
             client,
             @job_id,
             1,
             List.duplicate(%{eventId: "e"}, 501),
             "a"
           ), "HISTORY_IMPORT_SIZE"},
          {HistoryImports.upload(client, @job_id, "payments", [%{}], "a"),
           "HISTORY_IMPORT_VALUE"},
          {HistoryImports.upload(client, @job_id, "events", [], "a"), "HISTORY_IMPORT_SIZE"},
          {HistoryImports.upload(
             client,
             @job_id,
             "labels",
             [%{eventId: "e"}, %{eventId: "e", x: 1}],
             "a"
           ), "HISTORY_IMPORT_FIELD"},
          {HistoryImports.list(client, limit: 101), "HISTORY_IMPORT_VALUE"},
          {HistoryImports.list(client, status: "open"), "HISTORY_IMPORT_VALUE"},
          {HistoryImports.list(client, page: 2), "HISTORY_IMPORT_FIELD"},
          {HistoryImports.list_rejections(client, @job_id, cursor: "abc"), "HISTORY_IMPORT_VALUE"}
        ] do
      assert {:error, %Error{kind: :invalid, code: ^code}} = result
    end

    refute_received {:request, _}
  end
end
