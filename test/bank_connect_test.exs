defmodule Lunixi.BankConnectTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{BankConnect, Client, Error, Page, TestTLS, Webhook}

  alias Lunixi.BankConnect.{
    ConnectionEvents,
    Events,
    Fx,
    PosAccounts,
    PosEvents,
    TransferEvents,
    TransferRecipients,
    Transfers
  }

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

  defp query_of(request), do: request.path |> URI.parse() |> Map.get(:query) |> URI.decode_query()
  defp path_of(request), do: URI.parse(request.path).path

  test "transfer preview sends one receiver without a key; create takes any one receiver" do
    client = start_client(fn _ -> {200, ~s({"data":{"rail":"FAST","arrival":"INSTANT"}})} end)

    assert {:ok, %{"rail" => "FAST", "arrival" => "INSTANT"}} =
             Transfers.preview(client, %{
               accountId: "acc-1",
               recipientId: "rcp-1",
               amountMinor: "150075",
               currency: "try"
             })

    request = sent()
    assert {request.method, request.path} == {"POST", @base <> "/transfers/preview"}
    assert request.headers["idempotency-key"] == nil

    assert Jason.decode!(request.body) == %{
             "accountId" => "acc-1",
             "recipientId" => "rcp-1",
             "amountMinor" => "150075",
             "currency" => "TRY"
           }

    base = %{"accountId" => "acc-1", "amountMinor" => "100"}

    both = Map.merge(base, %{"receiverIban" => "TR1", "recipientId" => "rcp-1"})

    for request <- [base, both] do
      assert {:error, %Error{code: "BANK_TRANSFER_RECEIVER"}} = Transfers.preview(client, request)
    end

    named = Map.merge(base, %{"recipientId" => "r", "receiverName" => "Ada"})
    assert {:error, %Error{code: "BANK_TRANSFER_FIELD"}} = Transfers.preview(client, named)

    assert {:error, %Error{code: "BANK_TRANSFER_VALUE"}} =
             Transfers.preview(client, Map.put(base, "receiverAccountId", "   "))

    assert {:error, %Error{code: "BANK_TRANSFER_RECEIVER"}} =
             Transfers.create(client, Map.put(@transfer, "recipientId", "rcp-1"))

    for save <- [%{"alias" => "x"}, "yes", %{"nickname" => String.duplicate("n", 65)}] do
      assert {:error, %Error{code: "BANK_TRANSFER_VALUE"}} =
               Transfers.create(client, Map.put(@transfer, "saveRecipient", save))
    end

    refute_received {:request, _}

    assert {:ok, _} =
             Transfers.create(
               client,
               %{"accountId" => "acc-1", "recipientId" => "rcp-1", "amountMinor" => "5000"},
               @key
             )

    assert Jason.decode!(sent().body) == %{
             "accountId" => "acc-1",
             "recipientId" => "rcp-1",
             "amountMinor" => "5000"
           }

    saved = Map.put(@transfer, "saveRecipient", %{nickname: "  Supplier  "})
    assert {:ok, _} = Transfers.create(client, saved)

    assert Jason.decode!(sent().body)["saveRecipient"] == %{"nickname" => "Supplier"}
  end

  test "saved recipients: list, create, update and delete are checked and signed" do
    client = start_client(fn _ -> {200, ~s({"data":{"items":[{"id":"rcp-1"}]}})} end)

    assert {:ok, %Page{items: [%{"id" => "rcp-1"}]}} =
             TransferRecipients.list(client, q: "  Test ", limit: 10)

    request = sent()
    assert {request.method, path_of(request)} == {"GET", @base <> "/transfer-recipients"}
    assert query_of(request) == %{"limit" => "10", "q" => "Test"}

    assert {:ok, _} =
             TransferRecipients.create(client, %{
               iban: "TR330006100519786457841326",
               name: " Test Receiver ",
               nickname: "Supplier"
             })

    request = sent()
    assert {request.method, request.path} == {"POST", @base <> "/transfer-recipients"}
    assert request.headers["idempotency-key"] == nil

    assert Jason.decode!(request.body) == %{
             "iban" => "TR330006100519786457841326",
             "name" => "Test Receiver",
             "nickname" => "Supplier"
           }

    assert {:ok, _} = TransferRecipients.update(client, "rcp-1", nickname: "")
    request = sent()
    assert {request.method, request.path} == {"PATCH", @base <> "/transfer-recipients/rcp-1"}
    assert Jason.decode!(request.body) == %{"nickname" => ""}

    assert {:ok, _} = TransferRecipients.delete(client, "rcp-1")
    assert %{method: "DELETE", path: @base <> "/transfer-recipients/rcp-1"} = sent()

    for {call, code} <- [
          {fn -> TransferRecipients.list(client, q: String.duplicate("q", 65)) end,
           "BANK_CONNECT_FILTER_VALUE"},
          {fn -> TransferRecipients.list(client, status: "ACTIVE") end, "BANK_CONNECT_FILTER"},
          {fn -> TransferRecipients.create(client, %{iban: "TR1"}) end, "BANK_TRANSFER_REQUIRED"},
          {fn -> TransferRecipients.create(client, %{iban: "TR1", name: "X"}) end,
           "BANK_TRANSFER_VALUE"},
          {fn -> TransferRecipients.update(client, "rcp-1", %{}) end, "BANK_TRANSFER_REQUIRED"},
          {fn -> TransferRecipients.update(client, "rcp-1", iban: "TR1") end,
           "BANK_TRANSFER_FIELD"},
          {fn -> TransferRecipients.update(client, " ", name: "Test Receiver") end,
           "RESOURCE_ID"},
          {fn -> TransferRecipients.delete(client, "") end, "RESOURCE_ID"}
        ] do
      assert {:error, %Error{code: ^code}} = call.()
    end

    refute_received {:request, _}
  end

  test "POS account reads are signed with checked filters" do
    client = start_client(fn _ -> {200, ~s({"data":{"items":[{"id":"p1"}]}})} end)

    assert {:ok, %Page{items: [%{"id" => "p1"}]}} =
             PosAccounts.list_transactions(client, "pos-1",
               terminalId: "T-01",
               from: ~U[2026-11-01 00:00:00Z],
               to: "2026-11-15T00:00:00+03:00",
               type: ["SALE", "REFUND"],
               cardBrand: " VISA ",
               minAmountMinor: "0",
               maxAmountMinor: "500000",
               provisional: false,
               limit: 25
             )

    request = sent()

    assert {request.method, path_of(request)} ==
             {"GET", @base <> "/pos-accounts/pos-1/transactions"}

    assert query_of(request) == %{
             "limit" => "25",
             "terminalId" => "T-01",
             "from" => "2026-11-01T00:00:00Z",
             "to" => "2026-11-15T00:00:00+03:00",
             "type" => "SALE,REFUND",
             "cardBrand" => "VISA",
             "minAmountMinor" => "0",
             "maxAmountMinor" => "500000",
             "provisional" => "false"
           }

    assert {:ok, _} = PosAccounts.list_accounts(client, connectionId: "c1")
    request = sent()

    assert {path_of(request), query_of(request)} ==
             {@base <> "/pos-accounts", %{"connectionId" => "c1"}}

    assert {:ok, _} = PosAccounts.get_account(client, "pos-1")
    assert sent().path == @base <> "/pos-accounts/pos-1"

    assert {:ok, _} = PosAccounts.list_terminals(client, "pos-1")
    assert sent().path == @base <> "/pos-accounts/pos-1/terminals"

    assert {:ok, _} =
             PosAccounts.list_statement(client, "pos-1", from: ~D[2026-12-01], to: "2026-12-31")

    request = sent()
    assert path_of(request) == @base <> "/pos-accounts/pos-1/statement"
    assert query_of(request) == %{"from" => "2026-12-01", "to" => "2026-12-31"}

    assert {:ok, _} = PosAccounts.get_day_summary(client, "pos-1", "2026-12-02")
    assert sent().path == @base <> "/pos-accounts/pos-1/days/2026-12-02"

    assert {:ok, _} = PosAccounts.request_sync(client, "pos-1")
    assert %{method: "POST", path: @base <> "/pos-accounts/pos-1/sync"} = sent()
  end

  test "POS account filter rules fail before sending" do
    client = start_client(fn _ -> {200, ~s({"data":{"items":[]}})} end)

    for {filters, code} <- [
          {[connectionId: "c1"], "BANK_CONNECT_FILTER"},
          {[type: "PURCHASE"], "BANK_CONNECT_FILTER_VALUE"},
          {[cardBrand: "VISA-1"], "BANK_CONNECT_FILTER_VALUE"},
          {[provisional: "true"], "BANK_CONNECT_FILTER_VALUE"},
          {[minAmountMinor: "-1"], "MONEY_STRING"},
          {[minAmountMinor: "500", maxAmountMinor: "100"], "BANK_CONNECT_AMOUNT_RANGE"},
          {[from: "2026-11-15T00:00:00Z", to: "2026-11-01T00:00:00Z"], "BANK_POS_RANGE"},
          {[from: ~U[2026-01-01 00:00:00Z], to: ~U[2026-04-03 00:00:01Z]], "BANK_POS_RANGE"}
        ] do
      assert {:error, %Error{code: ^code}} =
               PosAccounts.list_transactions(client, "pos-1", filters),
             inspect(filters)
    end

    assert {:error, %Error{code: "BANK_CONNECT_FILTER_VALUE"}} =
             PosAccounts.list_statement(client, "pos-1", from: "2026-12-01T00:00:00Z")

    assert {:error, %Error{code: "BANK_CONNECT_FILTER"}} =
             PosAccounts.list_terminals(client, "pos-1", terminalId: "T-01")

    assert {:error, %Error{code: "BANK_CONNECT_FILTER_VALUE"}} =
             PosAccounts.get_day_summary(client, "pos-1", "02.12.2026")

    assert {:error, %Error{code: "RESOURCE_ID"}} = PosAccounts.get_account(client, "")
    refute_received {:request, _}
  end

  test "POS day closed webhook data reader" do
    day = %{
      "acquiringAccountId" => "pos-1",
      "businessDate" => "2026-12-02",
      "saleCount" => 12,
      "saleAmountMinor" => "150000",
      "netAmountMinor" => "145000",
      "internalNote" => "dropped"
    }

    assert {:ok, data} = PosEvents.data(verified(PosEvents.day_closed(), day))
    assert {data["acquiringAccountId"], data["saleCount"]} == {"pos-1", 12}
    assert data["merchantNumber"] == nil
    assert Enum.sort(Map.keys(data)) == Enum.sort(PosEvents.fields())

    assert {:error, %Error{code: "BANK_POS_EVENT"}} =
             PosEvents.data(verified(TransferEvents.created(), day))

    assert {:error, %Error{code: "MONEY_STRING"}} =
             PosEvents.data(
               verified(PosEvents.day_closed(), %{day | "saleAmountMinor" => 150_000})
             )
  end

  test "provider changed webhook data reader" do
    changed = %{
      "previousConnectionId" => "conn-old",
      "connectionId" => "conn-new",
      "bankEftCode" => "0134",
      "previousProviderCode" => "AGGREGATOR_A",
      "providerCode" => "BANK_A",
      "providerDisplayName" => nil,
      "status" => "ACTIVE",
      "accountLinks" => [
        %{"fromAccountId" => "a1", "toAccountId" => "b1", "matchedBy" => "IBAN", "extra" => "x"},
        "not-a-link"
      ],
      "changedAt" => "2026-12-04T10:00:00.000Z",
      "internalNote" => "dropped"
    }

    assert {:ok, data} =
             ConnectionEvents.data(verified(ConnectionEvents.provider_changed(), changed))

    assert {data["previousConnectionId"], data["providerCode"]} == {"conn-old", "BANK_A"}
    assert data["providerDisplayName"] == nil
    assert data["bankName"] == nil

    assert data["accountLinks"] == [
             %{"fromAccountId" => "a1", "toAccountId" => "b1", "matchedBy" => "IBAN"}
           ]

    assert Enum.sort(Map.keys(data)) == Enum.sort(ConnectionEvents.fields())

    assert {:ok, %{"accountLinks" => []}} =
             ConnectionEvents.data(
               verified(ConnectionEvents.provider_changed(), %{"accountLinks" => nil})
             )

    assert {:error, %Error{code: "BANK_CONNECTION_EVENT"}} =
             ConnectionEvents.data(verified(PosEvents.day_closed(), changed))

    assert ConnectionEvents.pattern() == "bank_connection.*"
    assert ConnectionEvents.all() == ["bank_connection.provider_changed"]
  end

  test "provider choice values and connection fields pass through" do
    alias Lunixi.BankConnect.Values
    assert Values.provider_kinds() == ~w(BANK_DIRECT AGGREGATOR SIMULATOR)
    assert Values.onboarding_modes() == ~w(MANUAL API)

    assert Values.capability_statuses() ==
             ~w(ENABLED DISABLED SETUP_REQUIRED BANK_DENIED UNAVAILABLE)

    assert "merchant_disabled" in Values.capability_status_reasons()
    assert Values.status_reason_provider_migrated() == "provider_migrated"
    assert Values.account_link_matched_by() == ~w(IBAN ACCOUNT_NUMBER)

    client =
      start_client(fn _ ->
        {200,
         ~s({"data":{"connectionId":"c1","providerCode":"BANK_A","capabilities":["ACCOUNT_LIST"],) <>
           ~s("capabilityStatus":[{"capability":"POS_ACQUIRING","status":"DISABLED","reason":"merchant_disabled"},) <>
           ~s({"capability":"FX_EXCHANGE","status":"SOMETHING_NEW"}]}})}
      end)

    assert {:ok, connection} = BankConnect.get_connection(client, "c1")
    assert connection["providerCode"] == "BANK_A"

    assert [%{"reason" => "merchant_disabled"}, %{"status" => "SOMETHING_NEW"}] =
             connection["capabilityStatus"]

    assert %{method: "GET", path: @base <> "/connections/c1"} = sent()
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
