defmodule Lunixi.PhysicalPosManagementTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, PhysicalPosManagement, TestTLS}
  alias Lunixi.PhysicalPos.{CardDataRejectedError, Page, WriteResult}

  @base "/api/v1/physical-pos"
  @key "store-key-000001"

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
    assert request.headers["x-key-id"] == "mk_test_fixture"
    assert is_binary(request.headers["x-signature"])
    request
  end

  test "keyed creates send a new UUID key or the given one and report 201" do
    client = start_client(fn _ -> {201, ~s({"data":{"store":{"id":"s1"},"replayed":false}})} end)

    assert {:ok, %WriteResult{status_code: 201, replayed: false, idempotency_key: key} = result} =
             PhysicalPosManagement.create_store(client, %{"code" => "IST-01", "name" => "Kadikoy"})

    assert result.data["store"] == %{"id" => "s1"}
    request = sent()
    assert request.method == "POST"
    assert request.path == @base <> "/stores"
    assert request.headers["idempotency-key"] == key
    assert Jason.decode!(request.body) == %{"code" => "IST-01", "name" => "Kadikoy"}

    assert {:ok, %WriteResult{idempotency_key: @key}} =
             PhysicalPosManagement.create_store(client, %{code: "IST-02", name: "Moda"}, @key)

    assert sent().headers["idempotency-key"] == @key
  end

  test "updates send nil only for clearable fields and need a valid row version" do
    client = start_client(fn _ -> {200, ~s({"data":{"store":{"id":"s1","rowVersion":4}}})} end)

    assert {:ok, %{"id" => "s1"}} =
             PhysicalPosManagement.update_store(client, "s1", %{
               "rowVersion" => 3,
               "city" => nil,
               "name" => nil
             })

    request = sent()
    assert request.method == "PATCH"
    assert request.path == @base <> "/stores/s1"
    assert Jason.decode!(request.body) == %{"rowVersion" => 3, "city" => nil}

    for version <- [0, 2_147_483_648, "3"] do
      assert {:error, %Error{kind: :invalid, code: "ROW_VERSION"}} =
               PhysicalPosManagement.update_store(client, "s1", %{"rowVersion" => version})
    end

    assert {:error, %Error{code: "PHYSICAL_POS_REQUIRED"}} =
             PhysicalPosManagement.update_store(client, "s1", %{"name" => "x"})

    refute_received {:request, _}
  end

  test "status changes, device links and device identity go to their routes" do
    client = start_client(fn _ -> {200, ~s({"data":{"key":{"keyId":"k1"},"replayed":false}})} end)
    change = %{"rowVersion" => 2, "reasonCode" => "OTHER"}

    assert {:ok, _} = PhysicalPosManagement.archive_store(client, "s1", change)
    assert sent().path == @base <> "/stores/s1/archive"

    assert {:ok, %WriteResult{}} =
             PhysicalPosManagement.close_terminal_device_link(client, "t1", change)

    assert sent().path == @base <> "/terminals/t1/device-link/close"

    assert {:ok, %{"key" => %{"keyId" => "k1"}}} =
             PhysicalPosManagement.revoke_device_key(client, "d1", "k1", %{
               "rowVersion" => 1,
               "reasonCode" => "DEVICE_LOST"
             })

    assert sent().path == @base <> "/devices/d1/keys/k1/revoke"

    assert {:ok, _} =
             PhysicalPosManagement.revert_device_enrollment(client, "d1", "k1", %{
               "reasonCode" => "NOT_MY_DEVICE"
             })

    assert sent().path == @base <> "/devices/d1/keys/k1/revert-enrollment"

    assert {:ok, _} =
             PhysicalPosManagement.revoke_activation_code(client, "d1", %{
               "reasonCode" => "MERCHANT_REVOKED"
             })

    assert sent().path == @base <> "/devices/d1/activation-code/revoke"
  end

  test "terminal provider and acquirer rows" do
    client =
      start_client(fn request ->
        if request.method == "GET",
          do: {200, ~s({"data":{"items":[{"id":"tp1"}]},"pageInfo":{"hasMore":false}})},
          else: {201, ~s({"data":{"provider":{"id":"tp1"}}})}
      end)

    assert {:ok, %Page{items: [%{"id" => "tp1"}]}} =
             PhysicalPosManagement.list_terminal_providers(client, "t1", limit: 10)

    assert sent().path == @base <> "/terminals/t1/providers?limit=10"

    assert {:ok, %WriteResult{status_code: 201}} =
             PhysicalPosManagement.add_terminal_provider(client, "t1", %{
               "vendorAccountId" => "va1",
               "merchantCode" => "M1",
               "terminalCode" => "T1"
             })

    assert sent().path == @base <> "/terminals/t1/providers"

    assert {:error, %Error{code: "PHYSICAL_POS_VALUE"}} =
             PhysicalPosManagement.add_terminal_acquirer(client, "t1", %{
               "vendorAcquirerRef" => "a",
               "merchantNumber" => "1",
               "terminalNumber" => "2",
               "currencies" => "TRY"
             })

    refute_received {:request, _}
  end

  test "settlement policies: set, clear with expectedRowVersion, effective" do
    client =
      start_client(fn request ->
        if request.path =~ "effective",
          do: {200, ~s({"data":{"effective":{"sourceScopeType":"STORE"}}})},
          else: {200, ~s({"data":{"policy":{"mode":"SCHEDULED","rowVersion":2}}})}
      end)

    assert {:ok, %{"mode" => "SCHEDULED"}} =
             PhysicalPosManagement.set_store_settlement_policy(client, "s1", %{
               "mode" => "SCHEDULED",
               "scheduleTime" => "23:30",
               "scheduleDays" => ["MON", "TUE"]
             })

    request = sent()
    assert request.method == "PUT"
    assert request.path == @base <> "/stores/s1/settlement-policy"

    assert {:ok, _} = PhysicalPosManagement.clear_device_settlement_policy(client, "d1", 2)
    request = sent()
    assert request.method == "DELETE"
    assert request.path == @base <> "/devices/d1/settlement-policy?expectedRowVersion=2"

    assert {:ok, _} = PhysicalPosManagement.clear_account_settlement_policy(client)
    assert sent().path == @base <> "/settlement-policy"

    assert {:ok, %{"sourceScopeType" => "STORE"}} =
             PhysicalPosManagement.get_effective_settlement_policy(client, "d1")

    assert sent().path == @base <> "/devices/d1/settlement-policy/effective"

    assert {:error, %Error{code: "ROW_VERSION"}} =
             PhysicalPosManagement.clear_account_settlement_policy(client, 0)
  end

  test "device lists check their filters; card data in q is refused" do
    client = start_client(fn _ -> {200, ~s({"data":{"items":[]}})} end)

    assert {:ok, %Page{items: []}} =
             PhysicalPosManagement.list_devices(client,
               lifecycleStatus: "ACTIVE",
               includeTotal: false
             )

    assert sent().path == @base <> "/devices?includeTotal=false&lifecycleStatus=ACTIVE"

    assert {:error, %Error{code: "PHYSICAL_POS_FILTER"}} =
             PhysicalPosManagement.list_device_audit(client, "d1", status: "x")

    assert {:error, %CardDataRejectedError{field: "q"}} =
             PhysicalPosManagement.list_stores(client, q: "5500 0000 0000 0004")

    refute_received {:request, _}
  end

  test "overview and device reads unwrap their record" do
    client =
      start_client(fn request ->
        if request.path =~ "overview",
          do: {200, ~s({"data":{"overview":{"storeCount":2}}})},
          else: {200, ~s({"data":{"device":{"deviceId":"d1"}}})}
      end)

    assert {:ok, %{"storeCount" => 2}} = PhysicalPosManagement.get_overview(client)
    assert {:ok, %{"deviceId" => "d1"}} = PhysicalPosManagement.get_device(client, "d1")
  end
end
