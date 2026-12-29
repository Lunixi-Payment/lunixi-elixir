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

  test "a business end user without phone, a W2W cancel and the operation lookup filters" do
    client =
      start_client(fn _ ->
        {200,
         ~s({"data":{"operationId":"op1","status":"FAILED","failureCode":"WALLET_TRANSFER_CANCELLED"}})}
      end)

    business = %{programId: "p1", accountType: "BUSINESS", externalCustomerId: "biz-1"}
    assert {:ok, _} = EndUsers.create(client, business, @key)

    assert Jason.decode!(sent().body) == %{
             "programId" => "p1",
             "accountType" => "BUSINESS",
             "externalCustomerId" => "biz-1"
           }

    assert {:ok, %{"failureCode" => "WALLET_TRANSFER_CANCELLED"}} =
             Transfers.cancel_w2w(client, @op, %{endUserId: "eu1"})

    cancel = sent()
    assert cancel.method == "POST"
    assert cancel.path == "/api/v1/wallet/transfers/w2w/#{@op}/cancel"
    refute Map.has_key?(cancel.headers, "idempotency-key")
    assert Jason.decode!(cancel.body) == %{"endUserId" => "eu1"}

    assert {:ok, _} =
             Operations.list(client, %{
               "createdFrom" => "2026-12-22T00:00:00Z",
               "orderRefPrefix" => "TABLE-12-",
               "idempotencyKey" => "ord-1"
             })

    query = sent().path |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

    assert query == %{
             "createdFrom" => "2026-12-22T00:00:00Z",
             "orderRefPrefix" => "TABLE-12-",
             "idempotencyKey" => "ord-1"
           }

    assert {:error, %Error{kind: :invalid}} =
             EndUsers.create(client, %{programId: "p1", accountType: "PERSONAL"}, @key)

    assert {:error, %Error{kind: :invalid}} =
             EndUsers.create(client, %{programId: "p1", accountType: "BUSINESS"}, @key)

    refute_received {:request, _}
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

  test "fee quote takes the customer and initiate takes the signed fee quote back" do
    client =
      start_client(fn _ ->
        {200,
         ~s({"data":{"feeAmount":"250","resultKind":"ALLOWANCE","feeQuoteToken":"signed.quote"}})}
      end)

    assert {:ok, %{"feeQuoteToken" => token}} =
             Fees.quote(client, %{
               "programId" => "p1",
               "operationType" => "W2IBAN_WITHDRAW",
               "currency" => "TRY",
               "amount" => "50000",
               "endUserId" => "eu1",
               "rail" => "FAST",
               "recipientType" => "PERSONAL",
               "merchantEndUserId" => "biz1"
             })

    quote_body = Jason.decode!(sent().body)
    assert quote_body["rail"] == "FAST"
    assert quote_body["endUserId"] == "eu1"

    iban = %{
      "endUserId" => "eu1",
      "sourceWalletAccountId" => "wa1",
      "beneficiaryName" => "Ada",
      "iban" => "TR330006100519786457841326",
      "amount" => "50000",
      "currency" => "TRY",
      "feeQuoteToken" => token
    }

    assert {:ok, _} = Transfers.initiate_w2_iban(client, iban, @key)
    assert Jason.decode!(sent().body)["feeQuoteToken"] == "signed.quote"
    assert {:ok, _} = Lunixi.Wallet.Withdrawals.initiate(client, iban, @key)
    assert Jason.decode!(sent().body)["feeQuoteToken"] == "signed.quote"
  end

  test "a card spending quote carries the merchant code, spend region and card entry mode" do
    alias Lunixi.Wallet.Values

    client =
      start_client(fn _ ->
        {200, ~s({"data":{"feeAmount":"150","taxTotal":"0","totalCharge":"150"}})}
      end)

    assert {:ok, _} =
             Fees.quote(client, %{
               "programId" => "p1",
               "operationType" => "CARD_AUTH",
               "currency" => "TRY",
               "amount" => "50000",
               "merchantCode" => "5411",
               "spendRegion" => "INTERNATIONAL",
               "cardEntryMode" => "CONTACTLESS"
             })

    body = Jason.decode!(sent().body)
    assert body["operationType"] == "CARD_AUTH"
    assert body["merchantCode"] == "5411"
    assert body["spendRegion"] == "INTERNATIONAL"
    assert body["cardEntryMode"] == "CONTACTLESS"
    assert Values.fee_spend_regions() == ~w(DOMESTIC INTERNATIONAL)
    assert Values.fee_card_entry_modes() == ~w(CONTACTLESS CHIP ECOMMERCE OTHER)
  end

  test "a card top-up quote flags an amount the fee would consume" do
    alias Lunixi.Wallet.Values

    client =
      start_client(fn _ ->
        {200,
         ~s({"data":{"feeAmount":"500","taxTotal":"0","totalCharge":"500","amountTooLow":true}})}
      end)

    assert {:ok, %{"amountTooLow" => true}} =
             Fees.quote(client, %{
               "programId" => "p1",
               "operationType" => "TOPUP_CARD",
               "currency" => "TRY",
               "amount" => "300"
             })

    assert Values.fee_error_codes().topup_amount_too_low == "WALLET_TOPUP_AMOUNT_TOO_LOW"
  end

  test "fee values follow the gateway" do
    alias Lunixi.Wallet.Values

    assert length(Values.fee_operation_types()) == 15
    assert "CARD_AUTH" in Values.fee_operation_types()

    for value <-
          ~w(CASHOUT_ATM CASHOUT_QR TOPUP_TRANSFER BULK_PAYOUT_WALLET BULK_PAYOUT_IBAN CRYPTO_SWAP CRYPTO_TRANSFER) do
      assert value in Values.fee_operation_types()
    end

    assert "FEE_GOODWILL_CREDIT" in Values.operation_types()
    assert Values.fee_result_kinds() == ~w(NO_TARIFF TARIFF OWN_FEE DISCOUNT FREE ALLOWANCE)
    assert Values.fee_reasons() == ~w(NO_FEE TARIFF OWN_FEE DISCOUNT FREE ALLOWANCE)
    assert length(Values.initiation_channels()) == 14
    assert Values.fee_error_codes().bulk_insufficient_funds == "WALLET_BULK_INSUFFICIENT_FUNDS"
  end

  test "a changed fee asks for a new quote, other refusals do not" do
    alias Lunixi.Wallet.Values

    for message <- [
          "quote expired: fee changed since quote — re-quote required",
          "quote expired: fee quote is no longer valid — re-quote required",
          "quote expired: fee schedule version changed since quote — re-quote required"
        ] do
      assert Values.fee_requote_required?("WALLET_VALIDATION", message)
    end

    assert Values.fee_requote_required?("WALLET_INTEGRITY_INVALID", nil)
    refute Values.fee_requote_required?("WALLET_VALIDATION", "amount must be positive")

    refute Values.fee_requote_required?(
             "WALLET_LIMIT_EXCEEDED",
             "quote expired: re-quote required"
           )

    refute Values.fee_requote_required?("WALLET_VALIDATION", nil)
  end

  test "a fee requote and a bulk shortfall are read from the answer without keeping its text" do
    alias Lunixi.Wallet.Values

    client =
      start_client(fn _ ->
        {400,
         ~s({"code":"WALLET_VALIDATION","message":"quote expired: fee changed since quote — re-quote required"})}
      end)

    iban = %{
      "endUserId" => "eu1",
      "sourceWalletAccountId" => "wa1",
      "beneficiaryName" => "Ada",
      "iban" => "TR330006100519786457841326",
      "amount" => "50000",
      "currency" => "TRY",
      "feeQuoteToken" => "signed.quote"
    }

    assert {:error, %Error{reason: "fee_requote_required"} = error} =
             Transfers.initiate_w2_iban(client, iban, @key)

    assert Values.fee_requote_required?(error)
    refute Exception.message(error) =~ "quote expired"

    client =
      start_client(fn _ ->
        {422,
         ~s({"code":"WALLET_BULK_INSUFFICIENT_FUNDS","message":"short","details":{"requiredMinor":"150310","availableMinor":"150000","shortfallMinor":"310","amountMinor":"150000","feeTotalMinor":"300","taxTotalMinor":"10","currency":"TRY","note":"x"}})}
      end)

    assert {:error, %Error{details: details}} = BulkPayouts.approve(client, "batch-1")
    assert details["shortfallMinor"] == "310"

    assert Map.keys(details) |> Enum.sort() ==
             Enum.sort(Values.bulk_insufficient_funds_detail_fields())
  end

  test "card fee status and fee refund purpose" do
    alias Lunixi.Wallet.Values
    assert Values.card_fee_statuses() == ~w(NONE RESERVED CHARGED RETURNED)
    assert Values.fee_refund_movement("FEE_REFUND:CASHOUT_ATM") == "CASHOUT_ATM"

    for purpose <- [nil, "", "ORDER", "FEE_REFUND:", "FEE_REFUND:x y"] do
      assert Values.fee_refund_movement(purpose) == nil
    end
  end

  test "price_basket is unkeyed and the payment carries the quote" do
    alias Lunixi.Wallet.Payments
    client = start_client(fn _ -> {200, ~s({"data":{"quoteId":"q-1"}})} end)
    basket = OrderFixture.basket("10050")

    price = %{
      "amount" => "10050",
      "currency" => "TRY",
      "basketItems" => basket,
      "buyerWalletNo" => "1000000001"
    }

    assert {:ok, %{"quoteId" => "q-1"}} = Payments.price_basket(client, price)
    priced = sent()
    assert priced.method == "POST"
    assert priced.path == "/api/v1/wallet/baskets/price"
    refute Map.has_key?(priced.headers, "idempotency-key")
    assert Jason.decode!(priced.body) == price

    pay = Map.merge(price, %{"paymentPurpose" => "ORDER", "priceQuoteId" => "q-1"})
    assert {:ok, _} = Payments.request(client, pay, @key)
    assert Jason.decode!(sent().body)["priceQuoteId"] == "q-1"

    collect = %{
      "code" => "123456",
      "amount" => "10050",
      "currency" => "TRY",
      "basketItems" => basket,
      "priceQuoteId" => "q-1"
    }

    assert {:ok, _} = Payments.collect(client, collect, @key)
    assert Jason.decode!(sent().body)["priceQuoteId"] == "q-1"

    assert {:error, %Error{kind: :invalid}} =
             Payments.price_basket(client, Map.put(price, "businessAccountId", "ba_1"))

    refute_received {:request, _}
  end

  test "funding cards: setup, its state, the list and removal" do
    client = start_client(fn _ -> {200, ~s({"data":{"setupId":"setup-1"}})} end)
    bare = %{"returnUrl" => "https://shop.example/cards"}

    assert {:error, %Error{code: "ORDER_DETAILS_REQUIRED", fields: ["buyer", "billingAddress"]}} =
             EndUsers.start_funding_card_setup(client, "eu1", bare, "fc-setup-1")

    refute_received {:request, _}
    request = Map.merge(bare, OrderFixture.parties())
    assert {:ok, _} = EndUsers.start_funding_card_setup(client, "eu1", request, "fc-setup-1")
    setup = sent()
    base = "/api/v1/wallet/end-users/eu1/funding-cards"
    assert setup.path == base <> "/setup"
    assert setup.headers["idempotency-key"] == "fc-setup-1"
    assert Jason.decode!(setup.body)["buyer"]["ip"] == "198.51.100.7"

    assert {:ok, _} = EndUsers.get_funding_card_setup(client, "eu1", "setup-1")
    assert %{method: "GET", path: path} = sent()
    assert path == base <> "/setups/setup-1"

    assert {:ok, _} = EndUsers.list_funding_cards(client, "eu1")
    assert %{method: "GET", path: ^base} = sent()

    assert {:ok, _} = EndUsers.delete_funding_card(client, "eu1", "card-1")
    removal = sent()
    assert removal.method == "DELETE"
    assert removal.path == base <> "/card-1"
    refute Map.has_key?(removal.headers, "idempotency-key")
  end

  test "claim code and partner coupons" do
    alias Lunixi.Wallet.Coupons
    client = start_client(fn _ -> {200, ~s({"data":{"coupon":null}})} end)
    claim = %{"programId" => "p1", "endUserId" => "eu1", "requestRef" => "claim-1"}

    assert {:ok, _} = Coupons.claim_code(client, "camp-1", claim)
    claimed = sent()
    assert claimed.path == "/api/v1/wallet/campaigns/camp-1/claim-code"
    refute Map.has_key?(claimed.headers, "idempotency-key")
    assert Jason.decode!(claimed.body) == claim

    code = %{"programId" => "p1", "couponCode" => "AB12-CD34"}
    assert {:ok, _} = Coupons.verify_partner(client, code)
    verified = sent()
    assert verified.path == "/api/v1/wallet/coupons/partner/verify"
    refute Map.has_key?(verified.headers, "idempotency-key")

    redeem = Map.put(code, "partnerReference", "till-7")
    assert {:ok, _} = Coupons.redeem_partner(client, redeem, "partner-redeem-1")
    redeemed = sent()
    assert redeemed.path == "/api/v1/wallet/coupons/partner/redeem"
    assert redeemed.headers["idempotency-key"] == "partner-redeem-1"
    assert Jason.decode!(redeemed.body)["partnerReference"] == "till-7"

    assert {:ok, _} = Coupons.list_redemptions(client, %{"channel" => "PARTNER"})
    assert String.ends_with?(sent().path, "/coupon-redemptions?channel=PARTNER")

    assert {:error, %Error{code: "IDEMPOTENCY_KEY_REQUIRED"}} =
             Coupons.redeem_partner(client, redeem, nil)

    refute_received {:request, _}
  end

  test "card top-up methods, campaign apply mode, spend scope and channel" do
    alias Lunixi.Wallet.{Campaigns, Values}
    client = start_client(fn _ -> {200, ~s({"data":{}})} end)

    topup =
      Map.merge(OrderFixture.parties(), %{
        "creditWalletAccountId" => "wa1",
        "amount" => "12550",
        "currency" => "TRY",
        "paymentMethods" => ["CARD", "BANK_TRANSFER"]
      })

    assert {:ok, _} = Topups.start_card(client, topup, @key)
    assert Jason.decode!(sent().body)["paymentMethods"] == ["CARD", "BANK_TRANSFER"]

    instant = %{
      "programId" => "p1",
      "name" => "Instant",
      "asset" => "TRY",
      "applyMode" => "INSTANT",
      "calculatorType" => "nth_item_discount",
      "rewardSpendScope" => %{"categories" => ["GROCERY"], "storeCodes" => ["S-1"]}
    }

    assert {:ok, _} = Campaigns.create(client, instant)
    created = sent()
    assert created.path == "/api/v1/wallet/campaigns"
    assert Jason.decode!(created.body) == instant

    partner = %{
      "programId" => "p1",
      "name" => "Partner",
      "asset" => "TRY",
      "kind" => "COUPON",
      "redemptionChannel" => "PARTNER",
      "partnerName" => "Partner Cafe"
    }

    assert {:ok, _} = Campaigns.create(client, partner)
    assert Jason.decode!(sent().body)["partnerName"] == "Partner Cafe"

    assert "INSTANT" in Values.campaign_apply_modes()
    assert "nth_item_discount" in Values.campaign_calculator_types()
    assert length(Values.campaign_calculator_types()) == 9
    assert Values.coupon_redemption_channels() == ~w(WALLET PARTNER)
    assert length(Values.partner_coupon_statuses()) == 5
    assert Values.funding_card_setup_statuses() == ~w(PENDING COMPLETED FAILED)
    assert length(Values.funding_card_failure_reasons()) == 4
    assert Values.topup_form_methods() == ~w(CARD BANK_TRANSFER OPEN_BANKING SHOPPING_LOAN)
    assert Values.price_quote_error_codes().expired == "WALLET_PRICE_QUOTE_EXPIRED"
  end

  test "top-up methods, method banks, loan code resend and consent" do
    alias Lunixi.Wallet.Values
    client = start_client(fn _ -> {200, ~s({"data":{}})} end)

    assert {:ok, _} = Topups.get_methods(client, "p1")
    assert %{method: "GET", path: "/api/v1/wallet/programs/p1/topup-methods"} = sent()

    assert {:ok, _} =
             Topups.list_method_banks(client, %{"programId" => "p1", "method" => "OPEN_BANKING"})

    banks = sent()
    uri = URI.parse(banks.path)
    assert banks.method == "GET"
    assert uri.path == "/api/v1/wallet/topups/method/banks"
    assert URI.decode_query(uri.query) == %{"programId" => "p1", "method" => "OPEN_BANKING"}

    assert {:ok, _} = Topups.resend_loan_verification(client, @op)
    resend = sent()
    assert resend.method == "POST"
    assert resend.path == "/api/v1/wallet/topups/#{@op}/loan/verification/resend"
    refute Map.has_key?(resend.headers, "idempotency-key")

    consent = %{
      "textId" => "loan-consent-tr",
      "version" => "2026-12-01",
      "acceptedAt" => "2026-12-27T10:15:00Z"
    }

    assert {:ok, _} =
             Topups.start_loan(client, @op, %{"offerId" => "offer-1", "consent" => consent}, @key)

    start = sent()
    assert Jason.decode!(start.body) == %{"offerId" => "offer-1", "consent" => consent}
    assert start.headers["idempotency-key"] == @key

    topup =
      Map.merge(OrderFixture.parties(), %{
        "creditWalletAccountId" => "wa1",
        "amount" => "12550",
        "currency" => "TRY",
        "fundingCardId" => "fc1",
        "endUserId" => "eu1"
      })

    assert {:ok, _} = Topups.start_card(client, topup, @key)
    card = Jason.decode!(sent().body)
    assert {card["fundingCardId"], card["endUserId"]} == {"fc1", "eu1"}

    assert {:error, %Error{}} = Topups.list_method_banks(client, %{"programId" => "p1"})
    refute_received {:request, _}

    assert Values.loan_topup_error_codes().code_invalid == "WALLET_LOAN_CODE_INVALID"
    assert Values.loan_topup_error_codes().applicant_invalid == "WALLET_LOAN_APPLICANT_INVALID"
    assert Values.loan_topup_error_codes().not_eligible == "WALLET_LOAN_NOT_ELIGIBLE"
    assert map_size(Values.loan_topup_error_codes()) == 10
  end
end
