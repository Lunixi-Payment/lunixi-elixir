defmodule Lunixi.PaymentOperationsTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Fraud, Payments, TestTLS}
  alias Lunixi.Payment.{InstallmentOptions, StoreCard}
  alias Lunixi.Test.OrderFixture

  @key "attempt-0000000001"
  @pan "4543110000000000"

  defp token, do: ~s({"access_token":"at_TEST_fixture","expires_in":1800})

  defp start_client(reply \\ fn _ -> {200, ~s({"data":{}})} end) do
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

  defp assert_signed(request) do
    canonical =
      request.method <>
        "\n" <>
        request.path <>
        "\nX-Date:" <> request.headers["x-date"] <> "\nX-Nonce:" <> request.headers["x-nonce"]

    canonical =
      if request.body == "" do
        refute Map.has_key?(request.headers, "digest")
        canonical
      else
        expected = "SHA-256=" <> Base.encode64(:crypto.hash(:sha256, request.body))
        assert request.headers["digest"] == expected
        canonical <> "\nDigest:" <> expected
      end

    seed = Base.decode64!("AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=")
    {public, _} = :crypto.generate_key(:eddsa, :ed25519, seed)
    assert request.headers["x-key-id"] == "mk_test_fixture"
    assert request.headers["authorization"] == "Bearer at_TEST_fixture"

    assert :crypto.verify(
             :eddsa,
             :none,
             canonical,
             Base.decode64!(request.headers["x-signature"]),
             [public, :ed25519]
           )
  end

  defp invalid(code), do: {:error, %Error{kind: :invalid, code: code}}

  defp marketplace(sellers, extra \\ %{}) do
    "10000"
    |> OrderFixture.details()
    |> Map.merge(%{
      "amount" => "10000",
      "currency" => "TRY",
      "orderId" => "order-2001",
      "callbackUrl" => "https://shop.example/callback",
      "sellers" => sellers
    })
    |> Map.merge(extra)
  end

  test "bin info, installment options and card taxonomy go signed" do
    client = start_client()

    assert {:ok, _} = Payments.bin_info(client, "45431100")
    assert_receive {:request, bin}
    assert bin.method == "POST"
    assert bin.path == "/api/v1/bin/info"
    assert Jason.decode!(bin.body) == %{"binOrPan" => "45431100"}
    assert_signed(bin)

    request = %InstallmentOptions{
      amount: "10000",
      currency: "try",
      bin_or_pan: "45431100",
      installment: 3,
      enabled_installments: [6, 1, 3]
    }

    assert {:ok, _} = Payments.installment_options(client, request)
    assert_receive {:request, options}
    assert options.path == "/api/v1/bin/installments"

    assert Jason.decode!(options.body) == %{
             "amount" => "10000",
             "currency" => "TRY",
             "binOrPan" => "45431100",
             "installment" => 3,
             "enabledInstallments" => [1, 3, 6]
           }

    assert_signed(options)

    assert {:ok, _} = Payments.card_taxonomy(client)
    assert_receive {:request, taxonomy}
    assert taxonomy.method == "GET"
    assert taxonomy.path == "/api/v1/bin/card-taxonomy"
    assert_signed(taxonomy)
  end

  test "installment and bin rules fail before any request without echoing the card number" do
    client = start_client()

    for counts <- [[], [2, 3], [1, 1], [1, 37], [1, "2"]] do
      assert Payments.installment_options(client, %{
               "amount" => "10000",
               "enabledInstallments" => counts
             }) == invalid("ENABLED_INSTALLMENTS")
    end

    assert Payments.installment_options(client, %{"amount" => 10_000}) ==
             invalid("INTEGER_MINOR_AMOUNT")

    assert Payments.installment_options(client, %{"currency" => "TRY"}) ==
             invalid("INSTALLMENT_OPTIONS")

    assert Payments.installment_options(client, %{"amount" => "100", "installment" => 0}) ==
             invalid("INSTALLMENT_OPTIONS")

    bad_pan = "4543 1100 0000 0000"
    assert {:error, error} = Payments.bin_info(client, bad_pan)
    assert error == %Error{kind: :invalid, code: "BIN_OR_PAN"}
    refute Exception.message(error) =~ "4543"

    assert Payments.installment_options(client, %{"amount" => "100", "binOrPan" => "12345"}) ==
             invalid("BIN_OR_PAN")

    refute inspect(%InstallmentOptions{amount: "100", bin_or_pan: @pan}) =~ @pan
    refute_received {:request, _}
  end

  test "stored cards: store and deactivate need the key, reads go signed" do
    client = start_client()
    card = %{"cardHolderName" => "Test Buyer", "cardNumber" => @pan, "expireMonth" => "12"}

    request = %StoreCard{
      card: card,
      card_user_key: "cuk_1",
      callback_url: "https://shop.example/cards",
      buyer: OrderFixture.buyer(),
      billing_address: OrderFixture.address()
    }

    refute inspect(request) =~ @pan

    assert {:ok, _} = Payments.store_card(client, request, @key)
    assert_receive {:request, store}
    assert store.method == "POST"
    assert store.path == "/api/v1/payments/cards"
    assert store.headers["idempotency-key"] == @key

    assert Jason.decode!(store.body) == %{
             "card" => card,
             "cardUserKey" => "cuk_1",
             "callbackUrl" => "https://shop.example/cards",
             "buyer" => OrderFixture.buyer(),
             "billingAddress" => OrderFixture.address()
           }

    assert_signed(store)

    assert {:ok, _} = Payments.list_stored_cards(client, "cuk_1")
    assert_receive {:request, list}
    assert list.path == "/api/v1/payments/cards?cardUserKey=cuk_1"
    assert_signed(list)

    assert {:ok, _} = Payments.get_stored_card(client, "sct_1")
    assert_receive {:request, get}
    assert get.path == "/api/v1/payments/cards/sct_1"

    assert {:ok, _} = Payments.deactivate_stored_card(client, "sct_1", @key)
    assert_receive {:request, delete}
    assert delete.method == "DELETE"
    assert delete.path == "/api/v1/payments/cards/sct_1"
    assert delete.headers["idempotency-key"] == @key
    assert_signed(delete)

    assert Payments.store_card(client, request, nil) == invalid("IDEMPOTENCY_KEY_REQUIRED")

    assert Payments.store_card(client, %{"card" => card, "cvv" => "123"}, @key) ==
             invalid("STORE_CARD")

    assert {:error, %Error{code: "ORDER_DETAILS_REQUIRED", fields: ["buyer", "billingAddress"]}} =
             Payments.store_card(client, %{request | buyer: nil, billing_address: nil}, @key)

    assert {:error, %Error{code: "ORDER_DETAILS_REQUIRED", fields: ["buyer.ip"]} = error} =
             Payments.store_card(
               client,
               %{request | buyer: Map.delete(OrderFixture.buyer(), "ip")},
               @key
             )

    refute inspect(error) =~ @pan

    assert Payments.deactivate_stored_card(client, "sct_1", nil) ==
             invalid("IDEMPOTENCY_KEY_REQUIRED")

    assert Payments.deactivate_stored_card(client, "../x", @key) == invalid("RESOURCE_ID")
    assert Payments.list_stored_cards(client, " ") == invalid("CARD_USER_KEY")
    refute_received {:request, _}
  end

  test "marketplace intent sends sellers whose amounts add up to the amount" do
    client = start_client()

    sellers = [
      %{"subDealerId" => "sd_1", "amountMinor" => "6000"},
      %{
        "subDealerId" => "sd_2",
        "amountMinor" => "4000",
        "scenario" => %{"code" => "MARKETPLACE"}
      }
    ]

    assert {:ok, _} =
             Payments.create_marketplace_intent(
               client,
               marketplace(sellers, %{"enabledInstallments" => [3, 1]}),
               @key
             )

    assert_receive {:request, sent}
    assert sent.method == "POST"
    assert sent.path == "/api/v1/payments/marketplace/intents"
    assert sent.headers["idempotency-key"] == @key
    assert_signed(sent)
    decoded = Jason.decode!(sent.body)
    assert decoded["sellers"] == sellers
    assert decoded["enabledInstallments"] == [1, 3]

    short = [%{"subDealerId" => "sd_1", "amountMinor" => "6000"}]

    assert Payments.create_marketplace_intent(client, marketplace(short), @key) ==
             invalid("MARKETPLACE_TOTAL")

    numeric = [%{"subDealerId" => "sd_1", "amountMinor" => 10_000}]

    assert Payments.create_marketplace_intent(client, marketplace(numeric), @key) ==
             invalid("MARKETPLACE_SELLERS")

    assert Payments.create_marketplace_intent(client, marketplace([]), @key) ==
             invalid("MARKETPLACE_SELLERS")

    assert Payments.create_marketplace_intent(
             client,
             marketplace(sellers, %{"price" => "10000"}),
             @key
           ) == invalid("REMOVED_PAYMENT_FIELD")

    assert Payments.create_marketplace_intent(client, marketplace(sellers), nil) ==
             invalid("IDEMPOTENCY_KEY_REQUIRED")

    no_ip = put_in(marketplace(sellers), ["buyer"], Map.delete(OrderFixture.buyer(), "ip"))
    assert {:ok, _} = Payments.create_marketplace_intent(client, no_ip, @key)
    assert_receive {:request, _}

    assert {:error, %Error{code: "ORDER_DETAILS_REQUIRED", fields: ["billingAddress"]}} =
             Payments.create_marketplace_intent(
               client,
               Map.delete(marketplace(sellers), "billingAddress"),
               @key
             )

    refute_received {:request, _}
  end

  test "analytics endpoints send their filters" do
    client = start_client()

    assert {:ok, _} =
             Payments.failover_recovery_analytics(client, from: "2026-11-01", to: "2026-11-15")

    assert_receive {:request, failover}
    assert failover.method == "GET"

    assert failover.path ==
             "/api/v1/payments/analytics/failover-recovery?from=2026-11-01&to=2026-11-15"

    assert_signed(failover)

    assert {:ok, _} = Payments.provider_credential_analytics(client, "cred_1", %{"range" => "7d"})
    assert_receive {:request, credential}
    assert credential.path == "/api/v1/payments/analytics/provider-credentials/cred_1?range=7d"

    assert Payments.failover_recovery_analytics(client, from: %{"x" => 1}) ==
             invalid("ANALYTICS_FILTER")

    assert Payments.provider_credential_analytics(client, "a/b") == invalid("RESOURCE_ID")
    refute_received {:request, _}
  end

  test "fraud latest_for_payment reads the newest decision or nil" do
    client =
      start_client(fn request ->
        if String.contains?(request.path, "paymentId=pay_1"),
          do:
            {200,
             ~s({"data":[{"traceId":"tr_1","decision":"allow"}],"pageInfo":{"hasMore":true}})},
          else: {200, ~s({"data":[],"pageInfo":{"hasMore":false}})}
      end)

    assert Fraud.latest_for_payment(client, "pay_1") ==
             {:ok, %{"traceId" => "tr_1", "decision" => "allow"}}

    assert_receive {:request, sent}
    assert sent.method == "GET"
    assert sent.path == "/api/v1/fraud/decision-logs?paymentId=pay_1&limit=1"
    assert_signed(sent)

    assert Fraud.latest_for_payment(client, "pay_2") == {:ok, nil}
    assert Fraud.latest_for_payment(client, "") == invalid("PAYMENT_ID")
  end

  test "fraud record_batch sends a signed JSON array" do
    client = start_client()

    event = %{
      "eventId" => "ev_1",
      "subjectType" => "payment",
      "eventType" => "chargeback",
      "occurredAt" => "2026-11-15T10:00:00Z"
    }

    assert {:ok, _} = Fraud.record_batch(client, [event, %{event | "eventId" => "ev_2"}], @key)
    assert_receive {:request, sent}
    assert sent.method == "POST"
    assert sent.path == "/api/v1/fraud/events/transactions/batch"
    assert sent.headers["idempotency-key"] == @key
    assert [%{"eventId" => "ev_1"}, %{"eventId" => "ev_2"}] = Jason.decode!(sent.body)
    assert_signed(sent)

    assert Fraud.record_batch(client, []) == invalid("FRAUD_EVENT_BATCH")

    assert Fraud.record_batch(client, [Map.delete(event, "eventId")]) ==
             invalid("FRAUD_EVENT_BATCH")

    assert Fraud.record_batch(client, List.duplicate(event, 501)) == invalid("FRAUD_EVENT_BATCH")
    assert Fraud.record_batch(client, event) == invalid("FRAUD_EVENT_BATCH")
    refute_received {:request, _}
  end
end
