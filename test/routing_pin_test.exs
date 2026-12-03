defmodule Lunixi.RoutingPinTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Payments, TestTLS}

  alias Lunixi.Payment.{
    DirectMethodPayment,
    InstallmentOptions,
    PaymentConnectionEvents,
    PaymentConnectionStatus,
    PaymentLink,
    RoutingPin,
    RoutingPinErrorCode,
    RoutingPinMismatch,
    RoutingPinMode,
    RoutingPinOutcome,
    Split
  }

  alias Lunixi.Test.OrderFixture

  @credential "8b1f2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d"

  defp start_client(answer \\ ~s({"data":{"connections":[]}})) do
    parent = self()

    server =
      TestTLS.start(fn request ->
        if request.path == "/api/v1/auth/token" do
          {200, ~s({"access_token":"at_TEST_fixture","expires_in":1800})}
        else
          send(parent, {:request, request})
          {200, answer}
        end
      end)

    start_supervised!({Client, config: TestTLS.config(server)}, id: make_ref())
  end

  test "values match the contract" do
    assert RoutingPinMode.all() == ~w(PREFER STRICT)
    assert RoutingPinOutcome.all() == ~w(APPLIED FALLBACK)
    assert RoutingPinErrorCode.pin_not_eligible() == "payment.routing.pin_not_eligible"
    assert RoutingPinErrorCode.pin_violation() == "payment.routing.pin_violation"

    assert RoutingPinMismatch.all() ==
             ~w(PROVIDER_CREDENTIAL BLOCK_PROVIDER PAYMENT_METHOD ENVIRONMENT)

    assert PaymentConnectionEvents.status_changed() == "payment.connection.status_changed"
    assert PaymentConnectionStatus.all() == ~w(ACTIVE MAINTENANCE INACTIVE DELETED)

    assert PaymentConnectionEvents.fields() ==
             ~w(credentialId merchantId providerCode displayName environment status previousStatus)

    assert PaymentLink.create_only_fields() == ~w(environment)
    assert Lunixi.Subscriptions.Events.routing_pin_blocked() == "subscription.routing_pin_blocked"
    assert Lunixi.Subscriptions.Values.routing_fields() == ~w(requested blocked)
    assert Lunixi.Subscriptions.Values.routing_block_fields() == ~w(code reason at)

    assert Lunixi.Subscriptions.Values.routing_pin_blocked_fields() ==
             ~w(subscriptionId invoiceId routing code reason blockedAt)

    assert RoutingPin.fields() == ~w(providerCode credentialId mode)
    assert "routing" in Lunixi.Payment.Method.direct_payment_fields()
    assert "routing" in Split.leg_fields()
  end

  test "an invalid pin is refused locally" do
    for value <- [
          %{},
          %{"mode" => "STRICT"},
          %{"credentialId" => "x"},
          %{"providerCode" => "p", "mode" => "ALWAYS"},
          %{"providerCode" => "p", "extra" => 1},
          "p"
        ] do
      assert {:error, %Error{kind: :invalid}} = RoutingPin.validate(value)
    end

    assert {:ok, %{"credentialId" => @credential, "mode" => "STRICT"}} =
             RoutingPin.validate(%{credential_id: @credential, mode: "STRICT"})
  end

  test "direct payment pin rules" do
    card =
      DirectMethodPayment.new("10000", "TRY", "order_1")
      |> DirectMethodPayment.with_card(%{"cardUserKey" => "u", "cardToken" => "t"})
      |> DirectMethodPayment.with_routing(%{"providerCode" => "test_bank"})

    base = OrderFixture.details("10000")

    assert {:ok, %{"routing" => %{"providerCode" => "test_bank"}}} =
             card
             |> DirectMethodPayment.with_buyer(base["buyer"])
             |> DirectMethodPayment.with_billing_address(base["billingAddress"])
             |> DirectMethodPayment.with_basket_items(base["basketItems"])
             |> DirectMethodPayment.to_map()

    wallet =
      Map.merge(base, %{
        "paymentMethod" => "WALLET",
        "amount" => "10000",
        "currency" => "TRY",
        "orderId" => "order_1",
        "wallet" => %{"providerCode" => "wallet_a"},
        "routing" => %{"providerCode" => "wallet_b"}
      })

    assert {:error, %Error{code: "ROUTING_PROVIDER_MISMATCH"}} =
             DirectMethodPayment.validate(wallet)

    transfer =
      Map.merge(base, %{
        "paymentMethod" => "BANK_TRANSFER",
        "amount" => "10000",
        "currency" => "TRY",
        "orderId" => "order_1",
        "bankTransfer" => %{"bankCode" => "0062"},
        "routing" => %{"credentialId" => @credential}
      })

    assert {:error, %Error{code: "BANK_TRANSFER_ROUTING"}} =
             DirectMethodPayment.validate(transfer)
  end

  test "split leg and installment quote pins" do
    leg = %{
      "paymentMethod" => "WALLET",
      "amount" => "100",
      "wallet" => %{"providerCode" => "a"},
      "routing" => %{"providerCode" => "b"}
    }

    assert {:error, %Error{code: "ROUTING_PROVIDER_MISMATCH"}} = Split.leg_blocks(leg)

    assert {:ok, %{"routing" => %{"credentialId" => @credential}}} =
             InstallmentOptions.to_map(%InstallmentOptions{
               amount: "1000",
               currency: "TRY",
               routing: %{"credentialId" => @credential}
             })
  end

  test "connections are listed with a signed GET" do
    client = start_client()
    assert {:ok, _} = Payments.Connections.list(client, "QR")
    assert_receive {:request, sent}
    assert sent.method == "GET"
    assert sent.path == "/api/v1/payments/connections?paymentMethod=QR_CODE"
    assert sent.headers["x-signature"]
  end

  test "routing result and status change event" do
    assert %{"reason" => "NEW_REASON"} =
             RoutingPin.result(%{
               "data" => %{"routing" => %{"outcome" => "FALLBACK", "reason" => "NEW_REASON"}}
             })

    assert RoutingPin.result(%{"data" => %{"paymentId" => "p"}}) == nil

    assert {:ok,
            %{
              status: "DELETED",
              previous_status: "ACTIVE",
              merchant_id: "m-1",
              environment: "LIVE"
            }} =
             PaymentConnectionEvents.status_changed("payment.connection.status_changed", %{
               "credentialId" => @credential,
               "merchantId" => "m-1",
               "providerCode" => "p",
               "displayName" => "Next day",
               "environment" => "LIVE",
               "status" => "DELETED",
               "previousStatus" => "ACTIVE"
             })

    assert PaymentConnectionStatus.deleted() == "DELETED"

    assert {:error, %Error{}} =
             PaymentConnectionEvents.status_changed("connection.status_changed", %{})
  end

  test "an installment quote the STRICT target does not offer keeps routing without an outcome" do
    routing = %{
      "requested" => %{"providerCode" => nil, "credentialId" => @credential, "mode" => "STRICT"},
      "outcome" => nil,
      "reason" => "MAINTENANCE"
    }

    assert %{"outcome" => nil, "reason" => "MAINTENANCE"} =
             RoutingPin.result(%{"data" => %{"binding" => false, "routing" => routing}})
  end

  test "a payment link's pin is checkout.routing" do
    assert {:ok, %{"checkout" => %{"routing" => %{"credentialId" => @credential}}}} =
             PaymentLink.update_body(%{
               "checkout" => %{"routing" => %{"credentialId" => @credential}}
             })

    assert {:error, %Error{}} =
             PaymentLink.update_body(%{"routing" => %{"credentialId" => @credential}})

    assert {:error, %Error{}} =
             PaymentLink.update_body(%{"checkout" => %{"routing" => %{"mode" => "STRICT"}}})
  end

  test "subscription update_routing sends a pin, or null to remove it" do
    answer =
      ~s({"data":{"id":"sub_1","status":"PAST_DUE","routing":{"requested":{"providerCode":null,"credentialId":"#{@credential}","mode":"STRICT"},"blocked":{"code":"payment.routing.pin_not_eligible","reason":"TWO_D_NOT_SUPPORTED","at":"2026-11-25T10:00:00.000Z"}}}})

    client = start_client(answer)

    assert {:ok, subscription} =
             Lunixi.Subscriptions.update_routing(
               client,
               "sub_1",
               %{"credentialId" => @credential, "mode" => "STRICT"},
               reason: "new account"
             )

    assert_receive {:request, first}
    assert first.method == "POST"
    assert first.path == "/api/v1/subscriptions/subscriptions/sub_1/routing"

    assert Jason.decode!(first.body) == %{
             "routing" => %{"credentialId" => @credential, "mode" => "STRICT"},
             "reason" => "new account"
           }

    assert {:ok, _} = Lunixi.Subscriptions.update_routing(client, "sub_1", nil)
    assert_receive {:request, second}
    assert Jason.decode!(second.body) == %{"routing" => nil}

    assert %{
             requested: %{"credentialId" => @credential, "mode" => "STRICT"},
             blocked: %{code: "payment.routing.pin_not_eligible"}
           } =
             Lunixi.Subscriptions.routing(subscription)

    assert {:error, %Error{}} =
             Lunixi.Subscriptions.update_routing(client, "sub_1", %{"mode" => "STRICT"})

    assert {:error, %Error{}} =
             Lunixi.Subscriptions.update_routing(client, "sub_1", nil,
               reason: String.duplicate("x", 501)
             )

    assert {:ok, %{invoice_id: "inv_1", reason: nil, routing: %{"mode" => "STRICT"}}} =
             Lunixi.Subscriptions.Events.routing_pin_blocked(
               "subscription.routing_pin_blocked",
               %{
                 "subscriptionId" => "sub_1",
                 "invoiceId" => "inv_1",
                 "routing" => %{"credentialId" => @credential, "mode" => "STRICT"},
                 "code" => "payment.routing.pin_not_eligible",
                 "reason" => nil,
                 "blockedAt" => "2026-11-25T10:00:00.000Z"
               }
             )
  end
end
