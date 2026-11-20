defmodule Lunixi.SubscriptionsTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Page, Subscriptions, TestTLS}
  alias Lunixi.Subscriptions.{Cards, Customers, Features, Invoices, Plans, Portal, Usage}

  @key "sub-key-0001"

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
    request
  end

  defp ok(_), do: {200, ~s({"success":true,"data":{"id":"x1"}})}

  test "create requires the key and sends it in the header and the body" do
    client = start_client(&ok/1)
    request = %{customerId: "c1", planId: "p1", collectionMethod: "AUTO_CHARGE"}

    assert {:error, %Error{kind: :invalid, code: "IDEMPOTENCY_KEY_REQUIRED"}} =
             Subscriptions.create(client, request)

    assert {:error, %Error{code: "IDEMPOTENCY_KEY_MISMATCH"}} =
             Subscriptions.create(client, Map.put(request, :idempotencyKey, "other"), @key)

    assert {:error, %Error{code: "SUBSCRIPTION_VALUE"}} =
             Subscriptions.create(client, %{request | collectionMethod: "CASH"}, @key)

    assert {:error, %Error{code: "SUBSCRIPTION_VALUE"}} =
             Subscriptions.create(client, Map.put(request, :skipTrial, "yes"), @key)

    assert {:error, %Error{code: "SUBSCRIPTION_FIELD"}} =
             Subscriptions.create(client, Map.put(request, :cardNumber, "4111"), @key)

    refute_received {:request, _}

    assert {:ok, %{"id" => "x1"}} = Subscriptions.create(client, request, " " <> @key <> " ")
    request_sent = sent()
    assert request_sent.method == "POST"
    assert request_sent.path == "/api/v1/subscriptions/subscriptions"
    assert request_sent.headers["idempotency-key"] == @key
    assert is_binary(request_sent.headers["x-signature"])

    assert Jason.decode!(request_sent.body) == %{
             "customerId" => "c1",
             "planId" => "p1",
             "collectionMethod" => "AUTO_CHARGE",
             "idempotencyKey" => @key
           }

    assert {:ok, _} = Subscriptions.create(client, Map.put(request, "idempotencyKey", @key))
    assert sent().headers["idempotency-key"] == @key
  end

  test "cancel, pause, resume and change_plan bodies" do
    client = start_client(&ok/1)

    assert {:ok, _} = Subscriptions.cancel(client, "s/1", atPeriodEnd: true, reason: "moved")
    request = sent()
    assert request.path == "/api/v1/subscriptions/subscriptions/s%2F1/cancel"
    assert Jason.decode!(request.body) == %{"cancelAtPeriodEnd" => true, "reason" => "moved"}

    assert {:ok, _} = Subscriptions.cancel(client, "s1")
    assert Jason.decode!(sent().body) == %{"cancelAtPeriodEnd" => false}

    assert {:ok, _} = Subscriptions.pause(client, "s1")
    request = sent()
    assert request.path == "/api/v1/subscriptions/subscriptions/s1/pause"
    assert request.body == ""

    assert {:ok, _} = Subscriptions.resume(client, "s1")
    assert sent().path == "/api/v1/subscriptions/subscriptions/s1/resume"

    assert {:ok, _} =
             Subscriptions.change_plan(client, "s1", %{newPlanId: "p2", behavior: "next_period"})

    request = sent()
    assert request.headers["idempotency-key"] == nil
    assert Jason.decode!(request.body) == %{"newPlanId" => "p2", "behavior" => "NEXT_PERIOD"}

    assert {:error, %Error{code: "SUBSCRIPTION_VALUE"}} =
             Subscriptions.cancel(client, "s1", atPeriodEnd: "yes")

    assert {:error, %Error{code: "SUBSCRIPTION_FIELD"}} =
             Subscriptions.cancel(client, "s1", when: "now")

    assert {:error, %Error{code: "SUBSCRIPTION_VALUE"}} =
             Subscriptions.change_plan(client, "s1", %{newPlanId: "p2", behavior: "LATER"})

    assert {:error, %Error{code: "RESOURCE_ID"}} = Subscriptions.get(client, " ")
    refute_received {:request, _}
  end

  test "routes without a key refuse one" do
    client = start_client(&ok/1)

    assert {:error, %Error{code: "IDEMPOTENCY_KEY_NOT_ACCEPTED"}} =
             Subscriptions.invoke(client, "get",
               params: %{"subscriptionId" => "s1"},
               idempotency_key: @key
             )

    assert {:error, %Error{code: "IDEMPOTENCY_KEY"}} =
             Invoices.retry_charge(client, "inv1", "bad\nkey")

    refute_received {:request, _}

    assert {:ok, _} = Invoices.retry_charge(client, "inv1", @key)
    request = sent()
    assert request.path == "/api/v1/subscriptions/invoices/inv1/retry-charge"
    assert request.headers["idempotency-key"] == @key
    assert request.body == ""
  end

  test "plans: a free plan, the billing rule and money strings" do
    client = start_client(&ok/1)

    plan = %{
      productId: "prod1",
      code: " basic ",
      name: "Basic",
      price: "0",
      currency: "try",
      billing: %{frequency: "monthly", byMonthDay: [1, 15]}
    }

    assert {:ok, _} = Plans.create(client, plan, @key)
    request = sent()
    assert request.path == "/api/v1/subscriptions/plans"
    assert request.headers["idempotency-key"] == @key

    assert Jason.decode!(request.body) == %{
             "productId" => "prod1",
             "code" => "basic",
             "name" => "Basic",
             "price" => "0",
             "currency" => "TRY",
             "billing" => %{"frequency" => "MONTHLY", "interval" => 1, "byMonthDay" => [1, 15]}
           }

    for price <- [9900, "99.00", "-1", "0100"] do
      assert {:error, %Error{code: "MONEY_STRING"}} =
               Plans.create(client, %{plan | price: price}),
             inspect(price)
    end

    assert {:error, %Error{code: "SUBSCRIPTION_REQUIRED"}} =
             Plans.create(client, Map.delete(plan, :price))

    assert {:error, %Error{code: "CURRENCY"}} = Plans.create(client, %{plan | currency: "XYZ"})

    for billing <- [
          %{frequency: "HOURLY"},
          %{frequency: "MONTHLY", interval: 0},
          %{frequency: "MONTHLY", byMonthDay: [32]},
          %{frequency: "MONTHLY", lastDayOfMonthFix: "yes"}
        ] do
      assert {:error, %Error{code: "SUBSCRIPTION_VALUE"}} =
               Plans.create(client, %{plan | billing: billing}),
             inspect(billing)
    end

    assert {:error, %Error{code: "SUBSCRIPTION_FIELD"}} =
             Plans.create(client, %{plan | billing: %{frequency: "MONTHLY", every: 2}})

    assert {:error, %Error{code: "SUBSCRIPTION_VALUE"}} =
             Plans.create(client, Map.put(plan, :trialPeriodDays, -1))

    assert {:error, %Error{code: "MONEY_STRING"}} = Plans.update(client, "p1", %{price: 100})
    assert {:error, %Error{code: "SUBSCRIPTION_REQUEST"}} = Plans.update(client, "p1", "price")
    refute_received {:request, _}

    assert {:ok, _} = Plans.archive(client, "p1")
    assert %{method: "DELETE", path: "/api/v1/subscriptions/plans/p1"} = sent()

    assert {:ok, _} = Plans.upsert_translation(client, "p1", "en-GB", %{name: "Basic"})
    assert %{method: "PATCH", path: "/api/v1/subscriptions/plans/p1/translations/en-GB"} = sent()
  end

  test "lists read the page token and the page size" do
    client =
      start_client(fn _ ->
        {200,
         ~s({"success":true,"data":[{"id":"s1"},{"id":"s2"}],"nextPageToken":"t2","pageSize":2})}
      end)

    assert {:ok,
            %Page{
              items: [%{"id" => "s1"}, %{"id" => "s2"}],
              has_more: true,
              next_cursor: "t2",
              page_size: 2
            }} = Subscriptions.list(client, customerId: "c1", pageSize: 2)

    assert sent().path == "/api/v1/subscriptions/subscriptions?customerId=c1&pageSize=2"

    assert {:ok, %Page{next_cursor: "t2"}} = Customers.list(client, %{search: "ada"})
    assert sent().path == "/api/v1/subscriptions/customers?search=ada"

    assert {:error, %Error{code: "SUBSCRIPTION_FILTER"}} = Invoices.list(client, %{unknown: 1})
    refute_received {:request, _}

    assert {:ok, _} = Features.list(client, %{productId: "prod1", active: true})
    assert sent().path == "/api/v1/subscriptions/features?active=true&productId=prod1"
  end

  test "cards: no card number, the customer filter and currencies" do
    client = start_client(&ok/1)
    card = %{customerId: "c1", paymentMethodToken: "pm_tok", verificationMode: "ON_ADD"}

    assert {:error, %Error{code: "SUBSCRIPTION_FIELD"} = error} =
             Cards.add(client, Map.put(card, :cardNumber, "5400000000000004"))

    refute inspect(error) =~ "5400000000000004"
    refute Exception.message(error) =~ "5400000000000004"

    assert {:error, %Error{code: "SUBSCRIPTION_VALUE"}} =
             Cards.add(client, %{card | verificationMode: "ALWAYS"})

    assert {:error, %Error{code: "CURRENCY"}} =
             Cards.add(client, Map.put(card, :supportedCurrencies, ["TRY", "XXX"]))

    assert {:error, %Error{code: "SUBSCRIPTION_REQUIRED"}} = Cards.list(client, " ")
    refute_received {:request, _}

    assert {:ok, _} = Cards.add(client, Map.put(card, :supportedCurrencies, ["try"]))
    assert Jason.decode!(sent().body)["supportedCurrencies"] == ["TRY"]

    assert {:ok, _} = Cards.list(client, "c1", pageSize: 10)

    assert sent().path ==
             "/api/v1/subscriptions/cards?customerId=c1&includeInactive=false&pageSize=10"

    assert {:ok, _} = Cards.deactivate(client, "card1", "lost")
    request = sent()
    assert request.method == "DELETE"
    assert Jason.decode!(request.body) == %{"reason" => "lost"}

    assert {:ok, _} = Cards.verify(client, "card1")
    assert sent().body == ""
  end

  test "portal: panel routes and the SDK session merged from root and data" do
    client =
      start_client(fn request ->
        if String.ends_with?(request.path, "/sdk-session"),
          do:
            {200,
             ~s({"success":true,"portalToken":"pt","sessionProof":"sp","nonce":"n1","expiresAt":"2026-12-01T00:00:00Z"})},
          else: {200, ~s({"success":true,"data":{"id":"l1","token":"tok 1"}})}
      end)

    assert {:ok, session} =
             Portal.create_sdk_session(client, "c1", "https://shop.example", sdkMode: "HYBRID")

    assert session["portalToken"] == "pt"
    assert session["proofNonce"] == "n1"
    assert session["proofExpiresAt"] == "2026-12-01T00:00:00Z"
    request = sent()
    assert request.path == "/api/v1/subscriptions/portal/sdk-session"

    assert Jason.decode!(request.body) == %{
             "customerId" => "c1",
             "origin" => "https://shop.example",
             "sdkMode" => "HYBRID"
           }

    assert {:error, %Error{code: "SUBSCRIPTION_VALUE"}} =
             Portal.create_sdk_session(client, "c1", "https://shop.example", sdkMode: "MINI")

    refute_received {:request, _}

    assert {:ok, link} = Portal.create_portal_link(client, "c1", %{defaultPlanId: "p1"})
    request = sent()
    assert request.path == "/api/panel/v1/subscriptions/portal/links"
    assert Jason.decode!(request.body) == %{"customerId" => "c1", "defaultPlanId" => "p1"}
    assert Subscriptions.portal_url(link) == "https://portal.lunixi.com/?token=tok%201"

    assert {:ok, _} = Portal.revoke_link(client, "l1")

    assert %{method: "DELETE", path: "/api/panel/v1/subscriptions/portal/links/l1", body: ""} =
             sent()

    assert {:ok, _} = Portal.get_settings(client)
    assert sent().path == "/api/panel/v1/subscriptions/portal/settings"
  end

  test "answers with a numeric amount are refused" do
    client =
      start_client(fn _ -> {200, ~s({"success":true,"data":{"id":"i1","totalAmount":9900}})} end)

    assert {:error, %Error{code: "MONEY_STRING"}} = Invoices.get(client, "i1")
    assert sent().path == "/api/v1/subscriptions/invoices/i1"
  end

  test "usage and entitlement take free bodies" do
    client = start_client(&ok/1)

    assert {:ok, _} = Usage.record(client, %{customerId: "c1", featureKey: "api", quantity: 3})
    request = sent()
    assert request.path == "/api/v1/subscriptions/usage/record"
    assert Jason.decode!(request.body)["quantity"] == 3

    assert {:error, %Error{code: "SUBSCRIPTION_REQUEST"}} = Usage.check_entitlement(client, nil)
  end

  test "status helpers" do
    assert Subscriptions.active?(%{"status" => "PAST_DUE"})
    refute Subscriptions.active?("PAUSED")
    assert Subscriptions.terminal?("CANCELED")
    refute Subscriptions.terminal?(nil)
    assert Subscriptions.portal_url("t", "https://p.example/") == "https://p.example/?token=t"
  end

  test "a customer upsert requires the identity and billing details" do
    client = start_client(&ok/1)

    customer = %{
      externalId: "u1",
      name: "Ada",
      surname: "Yilmaz",
      email: "ada@example.com",
      gsmNumber: "+905350000000",
      identityNumber: "11111111111",
      billingAddress: "Example Street 1",
      billingCity: "Istanbul",
      billingCountry: "Turkey",
      billingZipCode: "34000"
    }

    assert {:ok, _} = Customers.upsert(client, customer)
    request = sent()
    assert request.method == "PUT"
    assert Jason.decode!(request.body)["billingZipCode"] == "34000"

    assert {:error, %Error{code: "SUBSCRIPTION_REQUIRED"}} =
             Customers.upsert(client, Map.delete(customer, :surname))

    assert {:error, %Error{code: "SUBSCRIPTION_FIELD"}} =
             Customers.upsert(client, Map.put(customer, :locale, "tr"))

    refute_received {:request, _}

    assert Lunixi.Subscriptions.Values.customer_error_codes() == %{
             field_required: "subscription.customer.field_required",
             field_invalid: "subscription.customer.field_invalid"
           }
  end
end
