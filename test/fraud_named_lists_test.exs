defmodule Lunixi.FraudNamedListsTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Response, TestTLS}
  alias Lunixi.Fraud.{NamedLists, NamedListValues}

  @list_id "0b8f2c1e-4a7d-4c55-9a51-2f0e6c1d9b10"
  @item_id "7c1d2e3f-0a1b-4c2d-8e3f-405162738495"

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

  test "value sets follow the gateway contract" do
    assert length(NamedListValues.value_kinds()) == 13

    assert Enum.all?(
             NamedListValues.personal_data_kinds(),
             &(&1 in NamedListValues.value_kinds())
           )

    assert NamedListValues.limits().items_per_call == 5_000
    assert NamedListValues.reference_prefix() == "@list:"
  end

  test "list reads without X-Actor-Id and passes includeArchived" do
    client = start_client(ok(~s({"success":true,"data":{"lists":[{"slug":"blocked_bins"}]}})))

    assert {:ok, %Response{data: %{"lists" => [%{"slug" => "blocked_bins"}]}}} =
             NamedLists.list(client, include_archived: true)

    assert_received {:request, request}
    assert request.method == "GET"
    assert request.path == "/api/v1/fraud/named-lists?includeArchived=true"
    refute Map.has_key?(request.headers, "x-actor-id")

    assert {:ok, _} = NamedLists.list(client)
    assert_received {:request, %{path: "/api/v1/fraud/named-lists"}}
  end

  test "writes send X-Actor-Id to the documented routes" do
    client = start_client(ok(~s({"success":true,"data":{"id":"l1"}})))
    item_path = "/api/v1/fraud/named-lists/" <> @list_id

    assert {:ok, _} =
             NamedLists.create(
               client,
               %{slug: "blocked_bins", label: "Blocked BINs", valueKind: "bin"},
               " risk.lead "
             )

    assert {:ok, _} = NamedLists.update(client, @list_id, %{"label" => "Card BINs"}, "risk.lead")
    assert {:ok, _} = NamedLists.archive(client, @list_id, "risk.lead")

    assert {:ok, _} =
             NamedLists.add_items(
               client,
               @list_id,
               [
                 %{
                   "value" => "411111",
                   "note" => "chargebacks",
                   "expiresAt" => "2027-01-01T00:00:00Z"
                 }
               ],
               "risk.lead",
               dry_run: true
             )

    assert {:ok, _} =
             NamedLists.remove_items(
               client,
               @list_id,
               %{values: ["411111"], itemIds: [@item_id]},
               "risk.lead"
             )

    requests =
      for _ <- 1..5 do
        assert_received {:request, request}
        request
      end

    assert Enum.map(requests, &{&1.method, &1.path}) == [
             {"POST", "/api/v1/fraud/named-lists"},
             {"PATCH", item_path},
             {"DELETE", item_path},
             {"POST", item_path <> "/items"},
             {"POST", item_path <> "/items/remove"}
           ]

    assert Enum.all?(requests, &(&1.headers["x-actor-id"] == "risk.lead"))
    assert Jason.decode!(Enum.at(requests, 0).body)["valueKind"] == "bin"

    assert %{"dryRun" => true, "items" => [%{"note" => "chargebacks"}]} =
             Jason.decode!(Enum.at(requests, 3).body)

    assert Jason.decode!(Enum.at(requests, 4).body) == %{
             "values" => ["411111"],
             "itemIds" => [@item_id]
           }
  end

  test "add_items returns the per-row verdicts" do
    reply =
      ~s({"success":true,"data":{"dryRun":false,"listVersion":2,"itemCount":5,"added":1,"duplicates":0,"invalid":1,"rows":[{"index":0,"verdict":"new","value":"411111"},{"index":1,"verdict":"invalid","reason":"invalid_value"}]}})

    client = start_client(ok(reply))

    assert {:ok,
            %Response{
              data: %{"rows" => [_, %{"verdict" => "invalid", "reason" => "invalid_value"}]}
            }} =
             NamedLists.add_items(
               client,
               @list_id,
               [%{value: "411111"}, %{value: "x"}],
               "risk.lead"
             )

    assert_received {:request, request}
    refute Map.has_key?(Jason.decode!(request.body), "dryRun")
  end

  test "list_items sends the page query" do
    client =
      start_client(ok(~s({"success":true,"data":{"items":[],"total":0,"limit":20,"offset":40}})))

    assert {:ok, %Response{data: %{"offset" => 40}}} =
             NamedLists.list_items(client, @list_id, limit: 20, offset: 40, search: "411111")

    assert_received {:request, request}
    assert request.method == "GET"
    uri = URI.parse(request.path)
    assert uri.path == "/api/v1/fraud/named-lists/#{@list_id}/items"

    assert URI.decode_query(uri.query) == %{
             "limit" => "20",
             "offset" => "40",
             "search" => "411111"
           }
  end

  test "invalid input fails before sending" do
    client = start_client(ok("{}"))
    list = %{"slug" => "blocked_bins", "label" => "Blocked", "valueKind" => "bin"}

    for {result, code} <- [
          {NamedLists.create(client, list, ""), "ACTOR_ID"},
          {NamedLists.create(client, list, "risk lead"), "ACTOR_ID"},
          {NamedLists.create(client, %{list | "slug" => "Blocked"}, "a"), "NAMED_LIST_VALUE"},
          {NamedLists.create(client, %{list | "label" => " "}, "a"), "NAMED_LIST_VALUE"},
          {NamedLists.create(client, %{list | "valueKind" => "iban"}, "a"), "NAMED_LIST_VALUE"},
          {NamedLists.create(client, Map.put(list, "merchantId", "m"), "a"), "NAMED_LIST_FIELD"},
          {NamedLists.update(client, "not-a-uuid", %{label: "B"}, "a"), "NAMED_LIST_ID"},
          {NamedLists.update(client, @list_id, %{}, "a"), "NAMED_LIST_VALUE"},
          {NamedLists.update(client, @list_id, %{slug: "x"}, "a"), "NAMED_LIST_FIELD"},
          {NamedLists.archive(client, "../x", "a"), "NAMED_LIST_ID"},
          {NamedLists.add_items(client, @list_id, [], "a"), "NAMED_LIST_SIZE"},
          {NamedLists.add_items(client, @list_id, [%{value: ""}], "a"), "NAMED_LIST_VALUE"},
          {NamedLists.add_items(client, @list_id, [%{value: "1", expiresAt: "tomorrow"}], "a"),
           "NAMED_LIST_VALUE"},
          {NamedLists.add_items(client, @list_id, [%{value: "1", listId: "x"}], "a"),
           "NAMED_LIST_FIELD"},
          {NamedLists.add_items(client, @list_id, List.duplicate(%{value: "1"}, 5_001), "a"),
           "NAMED_LIST_SIZE"},
          {NamedLists.remove_items(client, @list_id, %{}, "a"), "NAMED_LIST_SIZE"},
          {NamedLists.remove_items(client, @list_id, %{itemIds: ["item_1"]}, "a"),
           "NAMED_LIST_VALUE"},
          {NamedLists.list_items(client, @list_id, limit: 501), "NAMED_LIST_VALUE"},
          {NamedLists.list_items(client, @list_id, page: 2), "NAMED_LIST_FIELD"}
        ] do
      assert {:error, %Error{kind: :invalid, code: ^code}} = result
    end

    refute_received {:request, _}
  end
end
