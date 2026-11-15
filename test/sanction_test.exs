defmodule Lunixi.SanctionTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Page, Sanction, TestTLS}

  @base "/api/v1/sanction"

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

  defp sent do
    assert_received {:request, request}
    request
  end

  test "a name screening is posted with its checked body" do
    client =
      start_client(fn _ ->
        {200,
         ~s({"status":"success","data":{"screeningRequestId":"s1","matches":[],"coverageStatus":"COMPLETE"}})}
      end)

    request = %{
      name: "Ada Lovelace",
      subjectType: "person",
      riskDomains: ["sanctions", "pep"],
      identifiers: [%{type: "TCKN", value: "10000000146"}]
    }

    assert {:ok, %{"screeningRequestId" => "s1"} = result} = Sanction.screen_name(client, request)
    assert Sanction.clear_screening?(result)
    request_sent = sent()
    assert request_sent.method == "POST"
    assert request_sent.path == @base <> "/screening/name"

    assert Jason.decode!(request_sent.body)["identifiers"] == [
             %{"type" => "TCKN", "value" => "10000000146"}
           ]
  end

  test "a 2xx that is not success is an error, never an empty result" do
    client =
      start_client(fn _ ->
        {200, ~s({"status":"failure","code":"sanction.screen_name.failed","data":{"matches":[]}})}
      end)

    assert {:error, %Error{kind: :api, code: "sanction.screen_name.failed", status: 200}} =
             Sanction.screen_name(client, %{name: "Ada"})

    client =
      start_client(fn _ ->
        {503, ~s({"status":"failure","code":"sanction.screen_wallet.failed"})}
      end)

    assert {:error, %Error{kind: :api, status: 503}} =
             Sanction.screen_wallet(client, %{walletAddress: "0xabc"})
  end

  test "bodies are checked against the route table before sending" do
    client = start_client(fn _ -> {200, ~s({"status":"success","data":{}})} end)

    assert {:error, %Error{code: "SANCTION_FIELD"}} =
             Sanction.screen_name(client, %{name: "Ada", nationality: "TR"})

    assert {:error, %Error{code: "SANCTION_REQUIRED"}} = Sanction.screen_name(client, %{name: ""})

    assert {:error, %Error{code: "SANCTION_VALUE"}} =
             Sanction.screen_name(client, %{name: "Ada", riskDomains: ["sanctions", "crime"]})

    assert {:error, %Error{code: "SANCTION_VALUE"}} =
             Sanction.screen_wallet(client, %{walletAddress: "0xabc", mode: "full_risk"})

    assert {:error, %Error{code: "SANCTION_REQUIRED"}} =
             Sanction.screen_transaction(client, %{amount: "100", parties: []})

    assert {:error, %Error{code: "SANCTION_REQUIRED"}} =
             Sanction.screen_transaction(client, %{parties: [%{role: "payer"}]})

    assert {:error, %Error{code: "SANCTION_REQUIRED"}} =
             Sanction.screen_public_procurement_ban(client, %{onlyActive: true})

    assert {:error, %Error{code: "SANCTION_FIELD"}} =
             Sanction.register_monitoring(client, %{
               externalCustomerId: "c1",
               profile: %{name: "Ada"},
               profileJson: "{}"
             })

    assert {:error, %Error{code: "SANCTION_FILTER"}} =
             Sanction.list_monitoring_alerts(client, %{severity: "high"})

    refute_received {:request, _}
  end

  test "monitoring profile, entity ids and list paging" do
    client =
      start_client(fn request ->
        if request.method == "GET",
          do: {200, ~s({"data":{"items":[{"id":"m1"}],"nextCursor":"c2","totalCount":3}})},
          else: {200, ~s({"data":{"monitoredEntityId":"me1"}})}
      end)

    assert {:ok, %{"monitoredEntityId" => "me1"}} =
             Sanction.register_monitoring(client,
               externalCustomerId: "c1",
               profile: %{name: "Ada"}
             )

    assert Jason.decode!(sent().body) == %{
             "externalCustomerId" => "c1",
             "profileJson" => ~s({"name":"Ada"})
           }

    assert {:ok, _} =
             Sanction.get_indirect_exposure(client, "e1", entityIds: ["e2", "e3"], maxDepth: 2)

    assert sent().path ==
             @base <> "/intelligence/indirect-exposure/e1?maxDepth=2&entityIds=e2%2Ce3"

    assert {:ok,
            %Page{items: [%{"id" => "m1"}], has_more: true, next_cursor: "c2", total_count: 3}} =
             Sanction.list_monitored_entities(client, activeOnly: false, includeTotal: true)

    assert sent().path == @base <> "/monitoring/entities?activeOnly=false&includeTotal=true"
  end

  test "clear reading rule" do
    clear = %{"matches" => [], "coverageStatus" => "COMPLETE"}
    assert Sanction.clear_screening?(clear)
    assert Sanction.clear_screening?(%{"hits" => []})
    refute Sanction.clear_screening?(%{clear | "coverageStatus" => "PARTIAL"})
    refute Sanction.clear_screening?(%{clear | "coverageStatus" => "DEGRADED"})
    refute Sanction.clear_screening?(%{clear | "coverageStatus" => nil})
    refute Sanction.clear_screening?(%{clear | "matches" => [%{"entityId" => "e1"}]})
    refute Sanction.clear_screening?(Map.put(clear, "publicationHits", [%{}]))
    refute Sanction.clear_screening?(Map.put(clear, "isSanctioned", true))
    refute Sanction.clear_screening?(Map.put(clear, "isBlacklisted", true))
    refute Sanction.clear_screening?(Map.put(clear, "caseRequired", true))
    refute Sanction.clear_screening?(Map.put(clear, "decision", "REVIEW"))
    refute Sanction.clear_screening?(nil)
  end
end
