defmodule Lunixi.RefundToWalletTest do
  @moduledoc "Refund to wallet: the signed refund and the read-only eligibility check (mirrors node/test/refund-to-wallet.test.js)."
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Payments, TestTLS}

  alias Lunixi.Payment.{
    RefundToWallet,
    RefundToWalletEligibilityReason,
    RefundToWalletMatchedBy,
    RefundToWalletMatchStrength
  }

  @intent "pi_01HZX"
  @key "rtw-order-key-0001"

  defp token, do: ~s({"access_token":"at_TEST_fixture","expires_in":1800})

  defp start_client(
         reply \\ fn _ -> {200, ~s({"data":{"id":"pi_01HZX","status":"REFUNDED"}})} end
       ) do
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

  # Verifies a request the way the gateway's signature guard does (Digest when there is a body).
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

  test "the field lists and values match the gateway" do
    assert RefundToWallet.fields() == ~w(amount reason programId customerId)
    assert RefundToWallet.eligibility_fields() == ~w(customerId programId)
    assert RefundToWalletMatchStrength.all() == ~w(STRONG WEAK NONE)
    assert RefundToWalletMatchStrength.strong() == "STRONG"
    assert RefundToWalletMatchedBy.all() == ~w(CUSTOMER_ID PHONE NONE)

    assert RefundToWalletEligibilityReason.all() ==
             ~w(MATCHED NO_CANDIDATE NOT_FOUND LOOKUP_UNAVAILABLE MARKETPLACE_EXCLUDED WALLET_REQUIRES_LIVE_PAYMENT)

    assert RefundToWalletEligibilityReason.wallet_requires_live_payment() ==
             "WALLET_REQUIRES_LIVE_PAYMENT"

    assert RefundToWallet.wallet_partial_refund_unsupported() ==
             "payment.refund.wallet_partial_unsupported"
  end

  test "refund_to_wallet is signed with the key and the given fields" do
    client = start_client()

    request = %{
      "amount" => "1500",
      :reason => "store credit",
      :program_id => "wp_1",
      "customerId" => "cust_10241"
    }

    assert {:ok, _} = Payments.refund_to_wallet(client, @intent, request, @key)
    assert_receive {:request, sent}
    assert sent.method == "POST"
    assert sent.path == "/api/v1/payments/#{@intent}/refund-to-wallet"

    assert Jason.decode!(sent.body) == %{
             "amount" => "1500",
             "reason" => "store credit",
             "programId" => "wp_1",
             "customerId" => "cust_10241"
           }

    assert sent.headers["idempotency-key"] == @key
    assert_signed(sent)
  end

  test "an empty refund_to_wallet sends no body (the remaining refundable amount)" do
    client = start_client()

    for request <- [%{}, nil, %{"amount" => nil}] do
      assert {:ok, _} = Payments.refund_to_wallet(client, @intent, request, @key)
      assert_receive {:request, sent}
      assert sent.body == ""
      assert sent.headers["idempotency-key"] == @key
      assert_signed(sent)
    end
  end

  test "eligibility posts the customer id without a key" do
    answer =
      ~s({"data":{"eligible":true,"matchedBy":"CUSTOMER_ID","matchStrength":"STRONG","maskedTarget":"A*** L***","defaultDestination":"CARD","reason":"MATCHED"}})

    client = start_client(fn _ -> {200, answer} end)

    assert {:ok, response} =
             Payments.refund_to_wallet_eligibility(client, @intent, %{customer_id: "cust_10241"})

    assert response.data["defaultDestination"] == "CARD"
    assert_receive {:request, sent}
    assert sent.method == "POST"
    assert sent.path == "/api/v1/payments/#{@intent}/refund-to-wallet/eligibility"
    assert Jason.decode!(sent.body) == %{"customerId" => "cust_10241"}
    refute Map.has_key?(sent.headers, "idempotency-key")
    assert_signed(sent)

    assert {:ok, _} = Payments.refund_to_wallet_eligibility(client, @intent)
    assert_receive {:request, empty}
    assert empty.body == "{}", "an empty body is sent (signed)"
    assert_signed(empty)
  end

  test "refund_to_wallet calls are checked before sending" do
    client = start_client()
    invalid = fn code -> {:error, %Error{kind: :invalid, code: code}} end
    field = fn code, fields -> {:error, %Error{kind: :invalid, code: code, fields: fields}} end

    cases = [
      {Payments.refund_to_wallet(client, @intent, %{"amount" => "1500"}, nil),
       invalid.("IDEMPOTENCY_KEY_REQUIRED")},
      {Payments.refund_to_wallet(client, @intent, %{"amount" => "1500"}, "short"),
       invalid.("IDEMPOTENCY_KEY_REQUIRED")},
      {Payments.refund_to_wallet(client, @intent, %{"amount" => 1500}, @key),
       invalid.("REFUND_TO_WALLET_AMOUNT")},
      {Payments.refund_to_wallet(client, @intent, %{"amount" => "0"}, @key),
       invalid.("REFUND_TO_WALLET_AMOUNT")},
      {Payments.refund_to_wallet(client, @intent, %{"amount" => "15.00"}, @key),
       invalid.("REFUND_TO_WALLET_AMOUNT")},
      {Payments.refund_to_wallet(client, @intent, %{"phone" => "+905551112233"}, @key),
       field.("REFUND_TO_WALLET_FIELD", ["phone"])},
      {Payments.refund_to_wallet(client, @intent, %{"paymentIntentId" => @intent}, @key),
       field.("REFUND_TO_WALLET_FIELD", ["paymentIntentId"])},
      {Payments.refund_to_wallet(client, @intent, %{"customerId" => ""}, @key),
       field.("REFUND_TO_WALLET_TEXT", ["customerId"])},
      {Payments.refund_to_wallet(client, @intent, %{"programId" => 7}, @key),
       field.("REFUND_TO_WALLET_TEXT", ["programId"])},
      {Payments.refund_to_wallet(client, @intent, %{"customerId" => "a", customer_id: "b"}, @key),
       field.("REFUND_TO_WALLET_FIELD", ["customerId"])},
      {Payments.refund_to_wallet(client, @intent, [amount: "1500"], @key),
       invalid.("REFUND_TO_WALLET_REQUEST")},
      {Payments.refund_to_wallet(client, "", %{}, @key), invalid.("RESOURCE_ID")},
      {Payments.refund_to_wallet(client, "pi/../x", %{}, @key), invalid.("RESOURCE_ID")},
      {Payments.refund_to_wallet_eligibility(client, @intent, %{"amount" => "1500"}),
       field.("REFUND_TO_WALLET_FIELD", ["amount"])},
      {Payments.refund_to_wallet_eligibility(client, @intent, %{"customerId" => " "}),
       field.("REFUND_TO_WALLET_TEXT", ["customerId"])},
      {Payments.refund_to_wallet_eligibility(client, " "), invalid.("RESOURCE_ID")}
    ]

    for {result, expected} <- cases, do: assert(result == expected)
    refute_received {:request, _}
  end
end
