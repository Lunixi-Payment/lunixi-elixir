defmodule Lunixi.BankConnectTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{BankConnect, Client, Error, Page, TestTLS, Webhook}
  alias Lunixi.BankConnect.{Events, Fx, TransferEvents, Transfers}

  @base "/api/v1/bank-connect"
  @key "payout-000123"
  @secret "whsec_test_bank_connect_0001"
  @now ~U[2026-11-15 10:00:00Z]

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
    assert is_binary(request.headers["x-signature"])
    request
  end

  @transfer %{
    "accountId" => " acc-1 ",
    "receiverIban" => "TR330006100519786457841326",
    "receiverName" => "Ada Lovelace",
    "amountMinor" => "150075"
  }

  test "reads are signed GETs with checked filters; lists read the envelope pageInfo" do
    client =
      start_client(fn _ ->
        {200,
         ~s({"data":{"items":[{"accountId":"a1"}]},"pageInfo":{"hasMore":true,"nextCursor":"n2"}})}
      end)

    assert {:ok, %Page{items: [%{"accountId" => "a1"}], has_more: true, next_cursor: "n2"}} =
             BankConnect.list_connections(client, status: ["ACTIVE", "DEGRADED"], limit: 10)

    request = sent()
    assert request.method == "GET"
    assert request.path == @base <> "/connections?limit=10&status=ACTIVE%2CDEGRADED"

    assert {:ok, _} =
             BankConnect.list_balances(client, %{accountId: ["a1", " a2 "], currency: "try"})

    assert sent().path == @base <> "/balances?accountId=a1%2Ca2&currency=TRY"

    assert {:ok, _} = BankConnect.request_sync(client, "a1")
    assert %{method: "POST", path: @base <> "/accounts/a1/sync"} = sent()
  end

  test "filter rules fail before sending" do
    client = start_client(fn _ -> {200, ~s({"data":{"items":[]}})} end)

    assert {:error, %Error{code: "BANK_CONNECT_FILTER"}} =
             BankConnect.list_banks(client, environment: "LIVE")

    for {list, filters} <- [
          {:list_balances, [limit: 0]},
          {:list_balances, [limit: 101]},
          {:list_accounts, [status: "OPEN"]},
          {:list_balances, [accountId: Enum.map(1..101, &"a#{&1}")]},
          {:list_balances, [accountId: "a,b"]},
          {:list_balances, [currency: "TL"]}
        ] do
      assert {:error, %Error{code: "BANK_CONNECT_FILTER_VALUE"}} =
               apply(BankConnect, list, [client, filters]),
             inspect(filters)
    end

    assert {:error, %Error{code: "MONEY_STRING"}} =
             BankConnect.list_transactions(client, minAmountMinor: 100)

    assert {:error, %Error{code: "BANK_CONNECT_AMOUNT_RANGE"}} =
             BankConnect.list_transactions(client, minAmountMinor: "500", maxAmountMinor: "100")

    assert {:error, %Error{code: "BANK_CONNECT_BOOKED_RANGE"}} =
             BankConnect.list_transactions(client, bookedTo: "2026-11-01T00:00:00Z")

    assert {:error, %Error{code: "BANK_CONNECT_BOOKED_RANGE"}} =
             BankConnect.list_transactions(client,
               bookedFrom: "2026-11-02T00:00:00Z",
               bookedTo: "2026-11-01T00:00:00Z"
             )

    assert {:error, %Error{code: "BANK_CONNECT_BOOKED_RANGE"}} =
             BankConnect.list_transactions(client,
               bookedFrom: ~U[2026-01-01 00:00:00Z],
               bookedTo: ~U[2026-04-03 00:00:01Z]
             )

    refute_received {:request, _}

    assert {:ok, _} =
             BankConnect.list_transactions(client,
               bookedFrom: ~U[2026-01-01 00:00:00Z],
               bookedTo: "2026-04-03T00:00:00+03:00",
               direction: "CREDIT",
               canonicalType: ["FEE", "TAX"]
             )

    assert sent().path ==
             @base <>
               "/transactions?bookedFrom=2026-01-01T00%3A00%3A00Z&bookedTo=2026-04-03T00%3A00%3A00%2B03%3A00&direction=CREDIT&canonicalType=FEE%2CTAX"
  end

  test "a transfer without a key gets a UUID; a given key is checked and sent as is" do
    client =
      start_client(fn _ -> {201, ~s({"data":{"transfer":{"id":"t1"},"replayed":false}})} end)

    assert {:ok, %{"transfer" => %{"id" => "t1"}}} = Transfers.create(client, @transfer)
    request = sent()
    assert request.path == @base <> "/transfers"

    assert Regex.match?(
             ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/,
             request.headers["idempotency-key"]
           )

    assert Jason.decode!(request.body)["accountId"] == "acc-1"

    assert {:ok, _} = Transfers.create(client, Map.put(@transfer, "currency", "try"), @key)
    request = sent()
    assert request.headers["idempotency-key"] == @key
    assert Jason.decode!(request.body)["currency"] == "TRY"

    for key <- ["short", "has space key", String.duplicate("k", 201)] do
      assert {:error, %Error{code: "IDEMPOTENCY_KEY"}} = Transfers.create(client, @transfer, key)
    end

    refute_received {:request, _}
  end

  test "a 5xx is retried with the same key" do
    counter = :counters.new(1, [])

    client =
      start_client(
        fn _ ->
          :counters.add(counter, 1, 1)

          if :counters.get(counter, 1) == 1,
            do: {503, ~s({"code":"UNAVAILABLE"})},
            else: {201, ~s({"data":{"order":{"id":"o1"},"replayed":false}})}
        end,
        max_retries: 1
      )

    assert {:ok, %{"order" => %{"id" => "o1"}}} = Fx.create_order(client, %{quoteId: "q1"})
    first = sent()
    second = sent()
    assert first.path == @base <> "/fx/orders"
    assert first.headers["idempotency-key"] == second.headers["idempotency-key"]
    assert first.body == second.body
  end

  test "transfer and quote bodies are checked before sending" do
    client = start_client(fn _ -> {201, ~s({"data":{}})} end)

    assert {:error, %Error{code: "BANK_TRANSFER_FIELD"}} =
             Transfers.create(client, Map.put(@transfer, "environment", "LIVE"))

    assert {:error, %Error{code: "BANK_TRANSFER_REQUIRED"}} =
             Transfers.create(client, Map.delete(@transfer, "receiverName"))

    for amount <- ["0", 150_075, "1.5"] do
      assert {:error, %Error{code: "MONEY_STRING"}} =
               Transfers.create(client, Map.put(@transfer, "amountMinor", amount))
    end

    for {field, value} <- [
          {"receiverName", "A"},
          {"receiverIban", String.duplicate("1", 43)},
          {"paymentPurpose", "bad purpose"},
          {"description", String.duplicate("d", 141)},
          {"currency", "TL"}
        ] do
      assert {:error, %Error{code: "BANK_TRANSFER_VALUE"}} =
               Transfers.create(client, Map.put(@transfer, field, value)),
             field
    end

    quote = %{sourceAccountId: "a1", targetAccountId: "a2"}

    assert {:error, %Error{code: "BANK_FX_AMOUNT_SIDE"}} = Fx.create_quote(client, quote)

    assert {:error, %Error{code: "BANK_FX_AMOUNT_SIDE"}} =
             Fx.create_quote(
               client,
               Map.merge(quote, %{sourceAmountMinor: "100", targetAmountMinor: "100"})
             )

    assert {:error, %Error{code: "BANK_FX_SAME_ACCOUNT"}} =
             Fx.create_quote(client, %{
               sourceAccountId: "a1",
               targetAccountId: "a1",
               sourceAmountMinor: "100"
             })

    assert {:error, %Error{code: "BANK_CONNECT_FILTER_VALUE"}} =
             Transfers.list(client, status: "DONE")

    refute_received {:request, _}

    assert {:ok, _} = Fx.create_quote(client, Map.put(quote, :targetAmountMinor, "100"))
    request = sent()
    assert request.path == @base <> "/fx/quotes"
    assert request.headers["idempotency-key"] == nil
  end

  test "transfer and transaction webhook data readers" do
    transfer = %{
      "transferId" => "t1",
      "status" => "COMPLETED",
      "amountMinor" => "150075",
      "currency" => "TRY",
      "internalNote" => "dropped"
    }

    assert {:ok, data} = TransferEvents.data(verified(TransferEvents.completed(), transfer))
    assert data["transferId"] == "t1"
    assert data["failureCode"] == nil
    refute Map.has_key?(data, "internalNote")
    assert Enum.sort(Map.keys(data)) == Enum.sort(TransferEvents.fields())

    assert {:error, %Error{code: "BANK_TRANSFER_EVENT"}} =
             TransferEvents.data(verified("payment.bank_transfer.received", transfer))

    assert {:error, %Error{code: "MONEY_STRING"}} =
             TransferEvents.data(
               verified(TransferEvents.failed(), %{transfer | "amountMinor" => 150_075})
             )

    assert {:ok, %{"direction" => "CREDIT"}} =
             Events.transaction_received(
               verified(Events.transaction_received_type(), %{
                 "direction" => "CREDIT",
                 "amountMinor" => "100"
               })
             )
  end

  defp verified(type, data) do
    raw = Jason.encode!(%{"id" => "evt_1", "type" => type, "data" => data})
    timestamp = DateTime.to_iso8601(@now)
    mac = :crypto.mac(:hmac, :sha256, @secret, "evt_1." <> timestamp <> "." <> raw)

    headers = [
      {"x-lunixi-event-id", "evt_1"},
      {"x-lunixi-signature-timestamp", timestamp},
      {"x-lunixi-signature", "v2=" <> Base.encode16(mac, case: :lower)}
    ]

    {:ok, event} = Webhook.verify(raw, headers, secrets: [@secret], now: @now)
    event
  end
end
