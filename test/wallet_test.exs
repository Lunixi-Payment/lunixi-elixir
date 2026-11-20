defmodule Lunixi.WalletTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Page, Response, TestTLS, Wallet}
  alias Lunixi.Test.OrderFixture
  alias Lunixi.Wallet.{BulkPayouts, Corporate, EndUsers, Fees, Operations, Qr, Topups, Transfers}

  @key "wallet-key-0001"
  @op "5f0c2b1e-1111-4222-8333-444455556666"

  defp token, do: ~s({"access_token":"at_TEST_fixture","expires_in":1800})

  defp start_client(reply, options \\ []) do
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

    start_supervised!({Client, config: TestTLS.config(server, options)}, id: make_ref())
  end

  defp sent do
    assert_received {:request, request}
    assert request.headers["x-key-id"] == "mk_test_fixture"
    assert is_binary(request.headers["x-signature"])
    request
  end

  test "ping and a keyed create go to their routes, signed, with the key" do
    client = start_client(fn _ -> {200, ~s({"data":{"endUserId":"eu1"}})} end)

    assert {:ok, %{"endUserId" => "eu1"}} = Wallet.ping(client)
    assert %{method: "GET", path: "/api/v1/wallet/ping"} = sent()

    request = %{programId: "p1", accountType: "PERSONAL", phone: "+905551112233"}
    assert {:ok, _} = EndUsers.create(client, request, "  " <> @key <> " ")
    request_sent = sent()
    assert request_sent.method == "POST"
    assert request_sent.path == "/api/v1/wallet/end-users"
    assert request_sent.headers["idempotency-key"] == @key

    assert Jason.decode!(request_sent.body) == %{
             "programId" => "p1",
             "accountType" => "PERSONAL",
             "phone" => "+905551112233"
           }
  end

  test "path parameters are encoded and filters become the query" do
    client = start_client(fn _ -> {200, ~s({"data":{}})} end)

    assert {:ok, _} = EndUsers.get_limits(client, "eu/1", operationType: "W2W", currency: "TRY")
    request = sent()
    assert request.method == "GET"

    assert request.path ==
             "/api/v1/wallet/end-users/eu%2F1/limits?operationType=W2W&currency=TRY"

    assert {:ok, _} = EndUsers.get_by_external_id(client, "cust-9")
    assert sent().path == "/api/v1/wallet/end-users/by-external/cust-9"
  end

  test "lists read items and the cursor; iterate follows it" do
    client =
      start_client(fn request ->
        if String.contains?(request.path, "cursor=c2"),
          do: {200, ~s({"data":{"operations":[{"id":"o2"}],"nextCursor":null}})},
          else:
            {200,
             ~s({"data":{"operations":[{"id":"o1"}],"items":[{"id":"o1"}],"nextCursor":"c2"}})}
      end)

    assert {:ok, %Page{items: [%{"id" => "o1"}], has_more: true, next_cursor: "c2"}} =
             Operations.list(client, %{limit: 1})

    assert sent().path == "/api/v1/wallet/operations?limit=1"
    assert Enum.map(Operations.iterate(client, %{limit: 1}), & &1["id"]) == ["o1", "o2"]
  end

  test "complete puts operationId in the body and refuses another one" do
    client = start_client(fn _ -> {200, ~s({"data":{"status":"COMPLETED"}})} end)
    request = %{"endUserId" => "eu1", "integrityHash" => "h", "nonce" => "n"}

    assert {:ok, _} = Transfers.complete_w2w(client, @op, request, @key)
    request_sent = sent()
    assert request_sent.path == "/api/v1/wallet/transfers/w2w/#{@op}/complete"
    assert Jason.decode!(request_sent.body)["operationId"] == @op

    assert {:error, %Error{kind: :invalid, code: "WALLET_OPERATION_ID"}} =
             Transfers.complete_w2_iban(client, @op, Map.put(request, "operationId", "x"), @key)

    refute_received {:request, _}
  end

  test "idempotency key rules" do
    client = start_client(fn _ -> {200, ~s({"data":{}})} end)
    request = %{programId: "p1", accountType: "PERSONAL", phone: "+905551112233"}

    for key <- [nil, "", "   "] do
      assert {:error, %Error{code: "IDEMPOTENCY_KEY_REQUIRED"}} =
               EndUsers.create(client, request, key)
    end

    assert {:error, %Error{code: "IDEMPOTENCY_KEY"}} =
             EndUsers.create(client, request, String.duplicate("k", 129))

    assert {:error, %Error{code: "IDEMPOTENCY_KEY"}} =
             EndUsers.create(client, request, "bad\nkey")

    assert {:error, %Error{code: "IDEMPOTENCY_KEY_NOT_ACCEPTED"}} =
             Wallet.invoke(client, "ping", idempotency_key: @key)

    refute_received {:request, _}
  end

  test "bodies are checked against the route table before sending" do
    client = start_client(fn _ -> {200, ~s({"data":{}})} end)
    quote = %{programId: "p1", operationType: "W2W", currency: "TRY", amount: "12550"}

    assert {:error, %Error{code: "WALLET_FIELD"}} =
             Fees.quote(client, Map.put(quote, :businessAccountId, "b1"))

    assert {:error, %Error{code: "WALLET_REQUIRED"}} =
             Fees.quote(client, Map.delete(quote, :currency))

    for amount <- [12_550, "125.50", "-1", "0", "0100", String.duplicate("9", 19)] do
      assert {:error, %Error{code: "MONEY_STRING"}} =
               Fees.quote(client, Map.put(quote, :amount, amount)),
             inspect(amount)
    end

    assert {:error, %Error{code: "WALLET_FILTER"}} = Operations.list(client, %{unknown: "x"})
    assert {:error, %Error{code: "RESOURCE_ID"}} = Operations.get(client, " ")
    refute_received {:request, _}
  end

  test "nested rows and bulk items are checked element by element" do
    client = start_client(fn _ -> {200, ~s({"data":{}})} end)

    assert {:error, %Error{code: "WALLET_REQUIRED"}} =
             Corporate.import_employees(client, "ca1", [], @key)

    assert {:error, %Error{code: "WALLET_REQUIRED"}} =
             Corporate.import_employees(client, "ca1", [%{displayName: "A"}], @key)

    assert {:error, %Error{code: "WALLET_FIELD"}} =
             Corporate.import_employees(client, "ca1", [%{phone: "1", iban: "TR"}], @key)

    batch = %{
      programId: "p1",
      sourceWalletAccountId: "a1",
      currency: "TRY",
      items: [%{targetType: "IBAN", targetRef: "TR00", amount: 100}]
    }

    assert {:error, %Error{code: "MONEY_STRING"}} = BulkPayouts.create(client, batch, @key)
    refute_received {:request, _}

    assert {:ok, _} = BulkPayouts.approve(client, "b1")
    request = sent()
    assert request.path == "/api/v1/wallet/bulk-payouts/b1/approve"
    assert Jason.decode!(request.body) == %{"approve" => true}
  end

  test "the QR image is returned as bytes" do
    client = start_client(fn _ -> {200, "<svg/>", [{"content-type", "image/svg+xml"}]} end)

    assert {:ok, %Response{bytes: "<svg/>", content_type: "image/svg+xml"}} =
             Qr.image(client, "qr1", scale: 4)

    request = sent()
    assert request.path == "/api/v1/wallet/qr/qr1/image?scale=4"
    assert request.headers["accept"] == "image/svg+xml, application/json"
    assert {:error, %Error{code: "QR_FORMAT"}} = Qr.image(client, "qr1", format: "gif")
    assert {:error, %Error{code: "QR_SCALE"}} = Qr.image(client, "qr1", scale: 21)
  end

  test "a card top-up requires the buyer and the billing address, the shipping address is optional" do
    client = start_client(fn _ -> {200, ~s({"data":{"operationId":"op1"}})} end)
    request = %{creditWalletAccountId: "wa1", amount: "5000", currency: "TRY"}

    assert {:error, %Error{code: "ORDER_DETAILS_REQUIRED", fields: ["buyer", "billingAddress"]}} =
             Topups.start_card(client, request, @key)

    assert {:error, %Error{code: "ORDER_DETAILS_REQUIRED", fields: ["buyer.ip"]}} =
             Topups.start_card(
               client,
               Map.merge(request, %{
                 buyer: Map.delete(OrderFixture.buyer(), "ip"),
                 billingAddress: OrderFixture.address()
               }),
               @key
             )

    refute_received {:request, _}

    full =
      Map.merge(request, %{
        buyer: OrderFixture.buyer(),
        billingAddress: OrderFixture.address(),
        shippingAddress: OrderFixture.address()
      })

    assert {:ok, _} = Topups.start_card(client, full, @key)
    request_sent = sent()
    assert request_sent.path == "/api/v1/wallet/topups/card"
    assert Jason.decode!(request_sent.body)["buyer"]["ip"] == "198.51.100.7"
  end
end
