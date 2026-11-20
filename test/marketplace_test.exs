defmodule Lunixi.MarketplaceTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Marketplace, Page, Response, TestTLS}
  alias Lunixi.Payment.Intent
  alias Lunixi.Test.OrderFixture

  @key "mp-idempotency-key-0001"
  @pan "5400000000000004"

  defp start_client(reply) do
    parent = self()

    server =
      TestTLS.start(fn request ->
        if request.path == "/api/v1/auth/token" do
          {200, ~s({"access_token":"at_TEST_fixture","expires_in":1800})}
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

  defp legs,
    do: [
      %{subDealerId: "d_alice", amountMinor: "60000"},
      %{subDealerId: "d_bob", amountMinor: "40000", scenario: %{type: "DYNAMIC_RATE"}}
    ]

  defp intent(amount \\ "100000"),
    do:
      struct!(
        Intent,
        [
          amount: amount,
          currency: "TRY",
          order_id: "WC-7",
          callback_url: "https://shop.example/return"
        ] ++ OrderFixture.intent_fields(amount)
      )

  defp charge_request(amount \\ "100000"),
    do: %{
      "amount" => amount,
      "currency" => "TRY",
      "orderId" => "ORD-MP-1",
      "card" => %{
        "cardHolderName" => "Ada Yilmaz",
        "cardNumber" => @pan,
        "expireMonth" => "12",
        "expireYear" => "28",
        "cvcNumber" => "123"
      },
      "buyer" => OrderFixture.buyer(),
      "billingAddress" => OrderFixture.address(),
      "shippingAddress" => OrderFixture.address(),
      "basketItems" => [
        %{
          "id" => "SKU-1",
          "price" => amount,
          "name" => "Demo",
          "category1" => "Goods",
          "itemType" => "PHYSICAL"
        }
      ]
    }

  test "create_checkout_intent sends the split with the key" do
    client =
      start_client(fn _ ->
        {201,
         ~s({"success":true,"paymentId":"pi_1","token":"tok_1","checkoutFormContent":"<s/>"})}
      end)

    assert {:ok, %Response{envelope: %{"token" => "tok_1"}}} =
             Marketplace.create_checkout_intent(client, intent(), legs(), "ALL_OR_NOTHING", @key)

    request = sent()
    assert request.path == "/api/v1/payments/marketplace/intents"
    assert request.headers["idempotency-key"] == @key
    body = Jason.decode!(request.body)
    assert body["amount"] == "100000"
    assert body["multiSellerPolicy"] == "ALL_OR_NOTHING"
    assert Enum.at(body["sellers"], 0) == %{"subDealerId" => "d_alice", "amountMinor" => "60000"}
    assert Enum.at(body["sellers"], 1)["scenario"] == %{"type" => "DYNAMIC_RATE"}
    assert body["buyer"]["email"] == "ada@example.com"
    assert hd(body["basketItems"])["category1"] == "Digital"
  end

  test "a checkout intent without the order details is refused with the paths" do
    client = start_client(fn _ -> {200, ~s({"success":true,"token":"t"})} end)
    bare = %{intent("1000") | buyer: nil, basket_items: []}

    assert {:error, %Error{kind: :invalid, code: "ORDER_DETAILS_REQUIRED", fields: fields}} =
             Marketplace.create_checkout_intent(
               client,
               bare,
               [%{subDealerId: "d_1", amountMinor: "1000"}],
               "ALL_OR_NOTHING",
               @key
             )

    assert fields == ["buyer", "basketItems"]
    refute_received {:request, _}
  end

  test "an intent answer without a token is an error" do
    client =
      start_client(fn _ ->
        {200, ~s({"success":false,"code":"marketplace.payment.seller_not_eligible"})}
      end)

    assert {:error, %Error{kind: :api, code: "marketplace.payment.seller_not_eligible"}} =
             Marketplace.create_checkout_intent(
               client,
               intent("1000"),
               [%{subDealerId: "d_1", amountMinor: "1000"}],
               "ALL_OR_NOTHING",
               @key
             )
  end

  test "seller legs are checked before sending" do
    client = start_client(fn _ -> {200, ~s({"success":true,"token":"t"})} end)
    one = [%{subDealerId: "d_1", amountMinor: "1000"}]

    for sellers <- [
          [],
          nil,
          [%{subDealerId: "d_1", amountMinor: "0"}],
          [%{subDealerId: "d_1", amountMinor: 1000}],
          [%{subDealerId: " ", amountMinor: "1000"}],
          [%{subDealerId: "d_1", amountMinor: "1000", iban: "TR00"}],
          [%{subDealerId: "d_1", amountMinor: "1000", scenario: "flat"}]
        ] do
      assert {:error, %Error{code: "MARKETPLACE_SELLERS"}} =
               Marketplace.create_checkout_intent(
                 client,
                 intent("1000"),
                 sellers,
                 "ALL_OR_NOTHING",
                 @key
               ),
             inspect(sellers)
    end

    assert {:error, %Error{code: "MARKETPLACE_TOTAL"}} =
             Marketplace.create_checkout_intent(
               client,
               intent("1000"),
               [%{subDealerId: "d_1", amountMinor: "999"}],
               "ALL_OR_NOTHING",
               @key
             )

    assert {:error, %Error{code: "MARKETPLACE_VALUE"}} =
             Marketplace.create_checkout_intent(client, intent("1000"), one, "SOME", @key)

    assert {:error, %Error{code: "MARKETPLACE_FIELD"}} =
             Marketplace.create_checkout_intent(
               client,
               %{"amount" => "1000", "currency" => "TRY", "sellers" => []},
               one,
               "ALL_OR_NOTHING",
               @key
             )

    assert {:error, %Error{code: "IDEMPOTENCY_KEY_REQUIRED"}} =
             Marketplace.create_checkout_intent(client, intent("1000"), one)

    refute_received {:request, _}
  end

  test "card charges go to 2d / 3d with the legs" do
    client =
      start_client(fn _ ->
        {200, ~s({"status":"success","data":{"paymentId":"pay_1","status":"SUCCEEDED"}})}
      end)

    assert {:ok, %Response{data: %{"paymentId" => "pay_1"}}} =
             Marketplace.charge_marketplace_card2d(
               client,
               charge_request(),
               legs(),
               "PARTIAL_ALLOWED",
               @key
             )

    request = sent()
    assert request.path == "/api/v1/payments/marketplace/2d"
    assert request.headers["idempotency-key"] == @key
    body = Jason.decode!(request.body)
    assert body["multiSellerPolicy"] == "PARTIAL_ALLOWED"
    assert length(body["sellers"]) == 2
    assert body["card"]["cardNumber"] == @pan

    request_3d = Map.put(charge_request(), "callbackUrl", "https://shop.example/3ds")
    assert {:ok, _} = Marketplace.charge_marketplace_card3d(client, request_3d, legs())
    request = sent()
    assert request.path == "/api/v1/payments/marketplace/3d"
    assert request.headers["idempotency-key"] == nil
    assert Jason.decode!(request.body)["multiSellerPolicy"] == "ALL_OR_NOTHING"
  end

  test "a bad charge is refused without echoing the card" do
    client = start_client(fn _ -> {200, ~s({"success":true,"data":{}})} end)

    cases = [
      {"MARKETPLACE_REQUIRED",
       fn ->
         Marketplace.charge_marketplace_card2d(
           client,
           Map.delete(charge_request(), "orderId"),
           legs()
         )
       end},
      {"ORDER_DETAILS_REQUIRED",
       fn ->
         Marketplace.charge_marketplace_card2d(
           client,
           Map.delete(charge_request(), "buyer"),
           legs()
         )
       end},
      {"ORDER_DETAILS_REQUIRED",
       fn ->
         Marketplace.charge_marketplace_card2d(
           client,
           %{charge_request() | "basketItems" => []},
           legs()
         )
       end},
      {"ORDER_DETAILS_REQUIRED",
       fn ->
         Marketplace.charge_marketplace_card(
           client,
           Map.delete(charge_request(), "shippingAddress")
         )
       end},
      {"REMOVED_PAYMENT_FIELD",
       fn ->
         Marketplace.charge_marketplace_card2d(
           client,
           Map.put(charge_request(), "price", "100000"),
           legs()
         )
       end},
      {"PREAUTH",
       fn ->
         Marketplace.charge_marketplace_card2d(
           client,
           Map.put(charge_request(), "preauth", "false"),
           legs()
         )
       end},
      {"INTEGER_MINOR_AMOUNT",
       fn ->
         Marketplace.charge_marketplace_card(client, %{charge_request() | "amount" => 100_000})
       end}
    ]

    for {code, call} <- cases do
      assert {:error, %Error{kind: :invalid, code: ^code} = error} = call.()
      refute inspect(error) =~ @pan
      refute Exception.message(error) =~ @pan
      refute inspect(error) =~ "123"
    end

    refute_received {:request, _}
  end

  test "dealer lifecycle routes" do
    client =
      start_client(fn _ -> {201, ~s({"success":true,"data":{"id":"d_1","status":"DRAFT"}})} end)

    assert {:ok, %{"id" => "d_1"}} =
             Marketplace.create_dealer(client, %{
               legalName: "Acme",
               taxId: "123",
               externalRef: "42"
             })

    request = sent()
    assert request.path == "/api/v1/marketplace/dealers"

    assert Jason.decode!(request.body) == %{
             "legalName" => "Acme",
             "taxId" => "123",
             "externalRef" => "42"
           }

    assert {:ok, _} = Marketplace.update_dealer_status(client, "d_1", "SUSPENDED")
    request = sent()
    assert request.method == "PUT"
    assert request.path == "/api/v1/marketplace/dealers/d_1/status"
    assert Jason.decode!(request.body) == %{"status" => "SUSPENDED"}

    assert {:ok, _} = Marketplace.activate_dealer(client, "d_1")
    assert %{path: "/api/v1/marketplace/dealers/d_1/activate", body: ""} = sent()

    assert {:ok, _} =
             Marketplace.bulk_create_dealers(client, [%{legalName: "A"}, %{legalName: "B"}])

    assert length(Jason.decode!(sent().body)["dealers"]) == 2

    assert {:error, %Error{code: "MARKETPLACE_VALUE"}} =
             Marketplace.update_dealer_status(client, "d_1", "GONE")

    assert {:error, %Error{code: "MARKETPLACE_VALUE"}} =
             Marketplace.create_dealer(client, %{legalName: "Acme", dealerType: "PARTNER"})

    assert {:error, %Error{code: "MARKETPLACE_REQUIRED"}} =
             Marketplace.create_dealer(client, %{taxId: "123"})

    assert {:error, %Error{code: "MARKETPLACE_REQUIRED"}} =
             Marketplace.bulk_create_dealers(client, [])

    assert {:error, %Error{code: "IDEMPOTENCY_KEY_NOT_ACCEPTED"}} =
             Lunixi.Routes.dispatch(
               client,
               %{code: "MARKETPLACE"},
               Marketplace.Values.route("getDealer"),
               params: %{"dealerId" => "d_1"},
               idempotency_key: @key
             )

    refute_received {:request, _}
  end

  test "onboarding link and URL" do
    client = start_client(fn _ -> {200, ~s({"success":true,"token":"ob 1"})} end)
    assert {:ok, link} = Marketplace.onboarding_token(client, "d_1")
    assert sent().path == "/api/v1/marketplace/dealers/d_1/onboarding-token"
    assert Marketplace.onboarding_url(link) == "https://altbayi.lunixi.com/m/ob%201"
    assert Marketplace.onboarding_url(%{"url" => "https://x.example/o"}) == "https://x.example/o"
  end

  test "commissions, payouts and lists" do
    client =
      start_client(fn _ ->
        {200,
         ~s({"success":true,"data":{"items":[{"id":"r1","fixedAmountMinor":"250"}],"total":1}})}
      end)

    assert {:ok, _} =
             Marketplace.resolve_commission(client, "d_1",
               categoryCode: "BOOKS",
               mtdVolumeMinor: "500000"
             )

    assert sent().path ==
             "/api/v1/marketplace/commission/resolve?subDealerId=d_1&categoryCode=BOOKS&mtdVolumeMinor=500000"

    assert {:error, %Error{code: "MONEY_STRING"}} =
             Marketplace.resolve_commission(client, "d_1", mtdVolumeMinor: 500_000)

    assert {:error, %Error{code: "MARKETPLACE_FILTER"}} =
             Marketplace.resolve_commission(client, "d_1", month: "11")

    assert {:error, %Error{code: "MONEY_STRING"}} =
             Marketplace.create_payout(client, %{subDealerId: "d_1", amountMinor: "0"})

    assert {:error, %Error{code: "MARKETPLACE_REQUIRED"}} =
             Marketplace.bulk_mark_payouts_paid(client, [])

    refute_received {:request, _}

    assert {:ok, %Page{items: [%{"id" => "r1"}], total_count: 1, has_more: false}} =
             Marketplace.commission_rules(client, limit: 10)

    assert sent().path == "/api/v1/marketplace/commission-rules?limit=10"

    assert {:ok, _} =
             Marketplace.bulk_mark_payouts_paid(client, ["po1", "po2"], %{reference: "R1"})

    request = sent()
    assert request.path == "/api/v1/marketplace/payouts/bulk-mark-paid"
    assert Jason.decode!(request.body) == %{"payoutIds" => ["po1", "po2"], "reference" => "R1"}

    assert {:ok, _} = Marketplace.verify_audit_log(client)
    assert sent().path == "/api/v1/marketplace/audit-log/verify"
  end

  test "an answer with a numeric money member is refused" do
    client =
      start_client(fn _ ->
        {200, ~s({"success":true,"data":{"items":[{"payoutAmountMinor":100}]}})}
      end)

    assert {:error, %Error{code: "MONEY_STRING"}} = Marketplace.payout_ledger(client)
    assert sent().path == "/api/v1/marketplace/payout-ledger"
  end
end
