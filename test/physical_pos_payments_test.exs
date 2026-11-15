defmodule Lunixi.PhysicalPosPaymentsTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, PhysicalPos, TestTLS}

  alias Lunixi.PhysicalPos.{
    CardDataRejectedError,
    OutcomeUnknownError,
    Page,
    PaymentWriteResult,
    RateLimitError,
    VoidAfterSettlementError,
    WriteResult
  }

  @key "pos-key-0000000001"
  @payment_id "0192f3a1-0000-7000-8000-000000000001"
  @device_id "5f0c2b1e-1111-4222-8333-444455556666"
  @base "/api/v1/physical-pos"
  @sale %{
    "operation" => "SALE",
    "target" => %{"deviceId" => @device_id},
    "amountMinor" => "4500",
    "currency" => "TRY",
    "merchantReference" => "ORD-2026-000123",
    "allowDuplicateReference" => false
  }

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

  defp payment(status, extra \\ %{}) do
    Jason.encode!(%{
      "success" => true,
      "data" =>
        Map.merge(
          %{
            "payment" => %{
              "paymentId" => @payment_id,
              "paymentStatus" => status,
              "amountMinor" => "4500",
              "currency" => "TRY"
            }
          },
          extra
        )
    })
  end

  defp failure(code, details \\ %{}),
    do: Jason.encode!(%{"success" => false, "code" => code, "details" => details})

  defp assert_signed(request) do
    assert request.headers["x-key-id"] == "mk_test_fixture"
    assert request.headers["authorization"] == "Bearer at_TEST_fixture"
    assert is_binary(request.headers["x-signature"])
  end

  defp requests(acc \\ []) do
    receive do
      {:request, request} -> requests([request | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  describe "create_payment/3" do
    test "sends the checked body signed with the key exactly as given (202 new)" do
      client = start_client(fn _ -> {202, payment("NOT_STARTED")} end)

      request =
        Map.merge(@sale, %{
          "items" => [
            %{
              "lineNo" => 1,
              "name" => "Simit 8691234567012",
              "quantityMilli" => 2000,
              "unitCode" => "C62",
              "unitPriceMinor" => "2250",
              "taxGroupCode" => "KDV10",
              "lineTotalMinor" => "4500"
            }
          ],
          "installmentCount" => nil,
          "terminalAcquirerId" => ""
        })

      assert {:ok, %PaymentWriteResult{} = result} =
               PhysicalPos.create_payment(client, request, @key)

      assert result.status_code == 202
      assert result.replayed == false
      assert result.idempotency_key == @key
      assert result.payment["paymentId"] == @payment_id

      assert_received {:request, sent}
      assert sent.method == "POST"
      assert sent.path == @base <> "/payments"
      assert sent.headers["idempotency-key"] == @key
      assert_signed(sent)

      body = Jason.decode!(sent.body)
      assert body["installmentCount"] == nil
      assert Map.has_key?(body, "installmentCount")
      refute Map.has_key?(body, "terminalAcquirerId")
      assert body["allowDuplicateReference"] == false
      assert [%{"taxGroupCode" => "KDV10", "unitPriceMinor" => "2250"}] = body["items"]
    end

    test "a replay with the same key is 200 with replayed: true" do
      client = start_client(fn _ -> {200, payment("APPROVED", %{"replayed" => true})} end)

      assert {:ok, %PaymentWriteResult{status_code: 200, replayed: true}} =
               PhysicalPos.create_payment(client, @sale, @key)
    end

    test "keyword requests with atom keys are accepted" do
      client = start_client(fn _ -> {202, payment("NOT_STARTED")} end)

      request = [
        operation: "SALE",
        target: %{externalRef: "till-7"},
        amountMinor: "100",
        currency: "TRY"
      ]

      assert {:ok, _} = PhysicalPos.create_payment(client, request, @key)
      assert_received {:request, sent}
      assert Jason.decode!(sent.body)["target"] == %{"externalRef" => "till-7"}
    end

    test "the key is required, checked and never trimmed; nothing is sent" do
      client = start_client(fn _ -> {202, payment("NOT_STARTED")} end)

      assert {:error, %Error{kind: :invalid, code: "IDEMPOTENCY_KEY_REQUIRED"}} =
               PhysicalPos.create_payment(client, @sale, nil)

      for key <- [" pos-key-1", "pos-key-1 ", "short", "pos key 01", "pos-key-ş1"] do
        assert {:error, %Error{kind: :invalid, code: "IDEMPOTENCY_KEY"}} =
                 PhysicalPos.create_payment(client, @sale, key)
      end

      assert requests() == []
    end

    test "local field checks run before anything is sent" do
      client = start_client(fn _ -> {202, payment("NOT_STARTED")} end)

      cases = [
        {Map.put(@sale, "unknownField", "x"), "PHYSICAL_POS_FIELD"},
        {Map.delete(@sale, "currency"), "PHYSICAL_POS_REQUIRED"},
        {Map.put(@sale, "amountMinor", 4500), "MONEY_STRING"},
        {Map.put(@sale, "amountMinor", "0"), "MONEY_STRING"},
        {Map.put(@sale, "amountMinor", nil), "MONEY_STRING"},
        {Map.put(@sale, "installmentCount", "3"), "PHYSICAL_POS_VALUE"},
        {Map.put(@sale, "allowDuplicateReference", "false"), "PHYSICAL_POS_VALUE"},
        {Map.put(@sale, "target", %{"deviceId" => @device_id, "store" => "x"}),
         "PHYSICAL_POS_FIELD"},
        {Map.put(@sale, "items", []), "PHYSICAL_POS_VALUE"},
        {Map.put(@sale, "items", [%{"lineNo" => 1}]), "PHYSICAL_POS_REQUIRED"},
        {"not a map", "PHYSICAL_POS_REQUEST"}
      ]

      for {request, code} <- cases do
        assert {:error, %Error{kind: :invalid, code: ^code}} =
                 PhysicalPos.create_payment(client, request, @key)
      end

      assert requests() == []
    end

    test "card data is refused before sending, with the field path only" do
      client = start_client(fn _ -> {202, payment("NOT_STARTED")} end)

      cases = [
        {Map.put(@sale, "cardNumber", "4111111111111111"), "cardNumber"},
        {Map.put(@sale, "target", %{"deviceId" => @device_id, "pan" => "x"}), "target.pan"},
        {Map.put(@sale, "merchantReference", "4111 1111 1111 1111"), "merchantReference"},
        {Map.put(@sale, "items", [
           %{
             "lineNo" => 1,
             "name" => "4111111111111111",
             "quantityMilli" => 1000,
             "unitCode" => "C62",
             "unitPriceMinor" => "4500",
             "taxGroupCode" => "KDV10",
             "lineTotalMinor" => "4500"
           }
         ]), "items[0].name"}
      ]

      for {request, field} <- cases do
        assert {:error, %CardDataRejectedError{field: ^field, status: 0, kind: :invalid} = error} =
                 PhysicalPos.create_payment(client, request, @key)

        refute Exception.message(error) =~ "4111"
      end

      assert requests() == []
    end

    test "a 5xx that does not say not-started is retried with the same key, then unknown" do
      client =
        start_client(fn _ -> {503, failure("physical_pos.service.unavailable")} end,
          max_retries: 1
        )

      assert {:error, %OutcomeUnknownError{} = error} =
               PhysicalPos.create_payment(client, @sale, @key)

      assert error.attempts == 2
      assert error.status == 503
      assert error.idempotency_key == @key

      [first, second] = requests()
      assert first.headers["idempotency-key"] == @key
      assert second.headers["idempotency-key"] == @key
      assert first.body == second.body
      refute first.headers["x-nonce"] == second.headers["x-nonce"]
    end

    test "no HTTP answer leaves the outcome unknown" do
      client =
        start_client(fn _ -> exit(:normal) end, max_retries: 0)

      assert {:error, %OutcomeUnknownError{status: 0, attempts: 1, idempotency_key: @key}} =
               PhysicalPos.create_payment(client, @sale, @key)
    end

    test "a later answer after an ambiguous attempt is still unknown" do
      {:ok, counter} = Agent.start_link(fn -> 0 end)

      client =
        start_client(
          fn _ ->
            case Agent.get_and_update(counter, &{&1, &1 + 1}) do
              0 -> {502, failure("BAD_GATEWAY")}
              _ -> {409, failure("physical_pos.idempotency_mismatch")}
            end
          end,
          max_retries: 2
        )

      assert {:error, %OutcomeUnknownError{status: 409, attempts: 2}} =
               PhysicalPos.create_payment(client, @sale, @key)
    end

    test "a not-started 5xx is retried and returned as an API error" do
      client =
        start_client(fn _ -> {503, failure("physical_pos.service.busy")} end, max_retries: 1)

      assert {:error, %Error{kind: :api, status: 503, code: "physical_pos.service.busy"}} =
               PhysicalPos.create_payment(client, @sale, @key)

      assert length(requests()) == 2
    end

    test "a 2xx without a payment is unknown" do
      client = start_client(fn _ -> {202, ~s({"data":{}})} end)

      assert {:error, %OutcomeUnknownError{status: 202}} =
               PhysicalPos.create_payment(client, @sale, @key)
    end

    test "a 4xx stops at once with a typed error" do
      client =
        start_client(
          fn _ ->
            {429, failure("RATE_LIMITED", %{"retryAfterSeconds" => 7}), [{"retry-after", "3"}]}
          end,
          max_retries: 2
        )

      assert {:error, %RateLimitError{retry_after: 3, idempotency_key: @key}} =
               PhysicalPos.create_payment(client, @sale, @key)

      assert length(requests()) == 1
    end

    test "the gateway's card-data refusal keeps the field" do
      client =
        start_client(fn _ ->
          {400, failure("physical_pos.payment.card_data_rejected", %{"field" => "items[0].name"})}
        end)

      assert {:error, %CardDataRejectedError{kind: :api, status: 400, field: "items[0].name"}} =
               PhysicalPos.create_payment(client, @sale, @key)
    end
  end

  describe "reversals and cancel" do
    test "create_reversal sends to the payment's reversals with the key" do
      client = start_client(fn _ -> {202, payment("NOT_STARTED")} end)

      request = %{
        "operation" => "REFUND",
        "currency" => "TRY",
        "items" => [%{"lineNo" => 1, "quantityMilli" => 1000}]
      }

      assert {:ok, %PaymentWriteResult{status_code: 202}} =
               PhysicalPos.create_reversal(client, @payment_id, request, @key)

      assert_received {:request, sent}
      assert sent.path == @base <> "/payments/#{@payment_id}/reversals"
      assert sent.headers["idempotency-key"] == @key

      assert Jason.decode!(sent.body) == %{
               "operation" => "REFUND",
               "currency" => "TRY",
               "items" => [%{"lineNo" => 1, "quantityMilli" => 1000}]
             }
    end

    test "create_reversal requires the key and a valid payment id" do
      client = start_client(fn _ -> {202, payment("NOT_STARTED")} end)
      request = %{"operation" => "VOID", "currency" => "TRY"}

      assert {:error, %Error{code: "IDEMPOTENCY_KEY_REQUIRED"}} =
               PhysicalPos.create_reversal(client, @payment_id, request, nil)

      assert {:error, %Error{code: "RESOURCE_ID"}} =
               PhysicalPos.create_reversal(client, "..", request, @key)

      assert requests() == []
    end

    test "a void after end-of-day names the allowed operation" do
      client =
        start_client(fn _ ->
          {409,
           failure("physical_pos.payment.void_after_settlement", %{"allowedOperation" => "REFUND"})}
        end)

      assert {:error, %VoidAfterSettlementError{allowed_operation: "REFUND", status: 409}} =
               PhysicalPos.create_reversal(
                 client,
                 @payment_id,
                 %{"operation" => "VOID", "currency" => "TRY"},
                 @key
               )
    end

    test "cancel_payment sends an empty body with a new UUID key" do
      client = start_client(fn _ -> {200, payment("EXPIRED", %{"replayed" => false})} end)

      assert {:ok, %PaymentWriteResult{status_code: 200, idempotency_key: key}} =
               PhysicalPos.cancel_payment(client, @payment_id)

      assert key =~ ~r/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/
      assert_received {:request, sent}
      assert sent.path == @base <> "/payments/#{@payment_id}/cancel"
      assert sent.body == "{}"
      assert sent.headers["idempotency-key"] == key
    end
  end

  describe "reads" do
    test "get_payment returns the payment; ids are URL-encoded" do
      client = start_client(fn _ -> {200, payment("APPROVED")} end)

      assert {:ok, %{"paymentId" => @payment_id}} = PhysicalPos.get_payment(client, "a/b")
      assert_received {:request, sent}
      assert sent.method == "GET"
      assert sent.path == @base <> "/payments/a%2Fb"
      assert_signed(sent)
    end

    test "list_payments sends the checked filters and reads the page" do
      client =
        start_client(fn _ ->
          {200,
           ~s({"data":{"items":[{"paymentId":"p1","amountMinor":"10"}]},"pageInfo":{"hasMore":true,"nextCursor":"c2","totalCount":5}})}
        end)

      assert {:ok, %Page{items: [%{"paymentId" => "p1"}], has_more: true, next_cursor: "c2"}} =
               PhysicalPos.list_payments(client,
                 limit: 20,
                 paymentStatus: "APPROVED",
                 createdFrom: ~U[2026-11-01 00:00:00Z],
                 cursor: nil
               )

      assert_received {:request, sent}

      assert sent.path ==
               @base <>
                 "/payments?limit=20&paymentStatus=APPROVED&createdFrom=2026-11-01T00%3A00%3A00Z"
    end

    test "filters are checked before sending" do
      client = start_client(fn _ -> {200, ~s({"data":{"items":[]}})} end)

      for filters <- [
            [limit: 0],
            [limit: 101],
            [limit: "10"],
            [status: "APPROVED"],
            [createdFrom: 20_261_101]
          ] do
        assert {:error, %Error{kind: :invalid, code: "PHYSICAL_POS_FILTER"}} =
                 PhysicalPos.list_payments(client, filters)
      end

      assert {:error, %Error{code: "MONEY_STRING"}} =
               PhysicalPos.list_transactions(client, amountFromMinor: 100)

      assert {:error, %CardDataRejectedError{field: "merchantReference"}} =
               PhysicalPos.list_payments(client, merchantReference: "4111111111111111")

      assert {:error, %CardDataRejectedError{field: "pan"}} =
               PhysicalPos.list_payments(client, pan: "x")

      assert requests() == []
    end

    test "reports take business days and send the summary as data" do
      client = start_client(fn _ -> {200, ~s({"data":{"totals":[{"netMinor":"-50"}]}})} end)

      assert {:ok, %{"totals" => [%{"netMinor" => "-50"}]}} =
               PhysicalPos.get_sales_summary(client,
                 dateFrom: ~D[2026-11-01],
                 dateTo: "2026-11-15",
                 groupBy: "DAY"
               )

      assert_received {:request, sent}

      assert sent.path ==
               @base <> "/reports/sales-summary?dateFrom=2026-11-01&dateTo=2026-11-15&groupBy=DAY"
    end

    test "number money in a response is refused" do
      client = start_client(fn _ -> {200, ~s({"data":{"payment":{"amountMinor":4500}}})} end)

      assert {:error, %Error{kind: :invalid, code: "MONEY_STRING"}} =
               PhysicalPos.get_payment(client, @payment_id)
    end

    test "iterate_payments follows the cursor" do
      client =
        start_client(fn request ->
          if request.path =~ "cursor=c2",
            do: {200, ~s({"data":{"items":[{"paymentId":"p2"}]},"pageInfo":{"hasMore":false}})},
            else:
              {200,
               ~s({"data":{"items":[{"paymentId":"p1"}]},"pageInfo":{"hasMore":true,"nextCursor":"c2"}})}
        end)

      assert client |> PhysicalPos.iterate_payments(limit: 1) |> Enum.map(& &1["paymentId"]) ==
               ["p1", "p2"]
    end
  end

  describe "end-of-day" do
    test "start_settlement is keyed and accepted with 202" do
      client =
        start_client(fn _ -> {202, ~s({"data":{"run":{"runId":"r1"},"replayed":false}})} end)

      assert {:ok, %WriteResult{status_code: 202, replayed: false, idempotency_key: key} = result} =
               PhysicalPos.start_settlement(client, @device_id)

      assert result.data["run"] == %{"runId" => "r1"}
      assert_received {:request, sent}
      assert sent.path == @base <> "/devices/#{@device_id}/settlement"
      assert sent.headers["idempotency-key"] == key
    end

    test "get_settlement_run returns the run and list_settlement_runs pages" do
      client =
        start_client(fn request ->
          if request.path =~ "settlement-runs/",
            do: {200, ~s({"data":{"run":{"runId":"r1"}}})},
            else: {200, ~s({"data":{"items":[]},"pageInfo":{"hasMore":false,"totalCount":0}})}
        end)

      assert {:ok, %{"runId" => "r1"}} = PhysicalPos.get_settlement_run(client, "r1")

      assert {:ok, %Page{items: [], total_count: 0, has_more: false}} =
               PhysicalPos.list_settlement_runs(client, includeTotal: true, runStatus: "FAILED")

      assert_received {:request, _}
      assert_received {:request, sent}
      assert sent.path == @base <> "/settlement-runs?includeTotal=true&runStatus=FAILED"
    end
  end
end
