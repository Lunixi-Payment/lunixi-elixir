defmodule Lunixi.InsuranceTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Insurance, Page, Response, TestTLS, Webhook}
  alias Lunixi.Insurance.{Events, ReconciliationExport}
  alias Lunixi.Payment.BasketItem

  @base "/api/v1/insurance"
  @key "ins-order-0001"
  @intent "5f0c2b1e-1111-4222-8333-444455556666"
  @secret "whsec_test_insurance_0001"
  @now ~U[2026-11-15 10:00:00Z]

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
    assert is_binary(request.headers["x-signature"])
    request
  end

  @consent %{
    "termsVersion" => "v3",
    "termsSha256" => "abc",
    "acceptedAt" => "2026-11-15T09:00:00Z"
  }

  test "orders: the key is required, the body whitelisted, the consent rebuilt" do
    client =
      start_client(fn _ -> {201, ~s({"data":{"orderId":"inso_1","premiumAmount":"2500"}})} end)

    assert {:ok, %{"orderId" => "inso_1"}} =
             Insurance.create_order(client, %{quoteId: " insq_1 ", consent: @consent}, @key)

    request = sent()
    assert request.path == @base <> "/orders"
    assert request.headers["idempotency-key"] == @key
    assert Jason.decode!(request.body) == %{"quoteId" => "insq_1", "consent" => @consent}

    for key <- [nil, ""] do
      assert {:error, %Error{code: "IDEMPOTENCY_KEY_REQUIRED"}} =
               Insurance.create_order(client, %{quoteId: "q", consent: @consent}, key)
    end

    for key <- ["short", "with space", String.duplicate("k", 201)] do
      assert {:error, %Error{code: "IDEMPOTENCY_KEY"}} = Insurance.issue_policy(client, "o1", key)
    end

    assert {:error, %Error{code: "INSURANCE_FIELD"}} =
             Insurance.create_order(client, %{quoteId: "q", consent: @consent, price: "1"}, @key)

    assert {:error, %Error{code: "INSURANCE_FIELD"}} =
             Insurance.create_order(
               client,
               %{quoteId: "q", consent: Map.put(@consent, "ip", "1.1.1.1")},
               @key
             )

    refute_received {:request, _}
  end

  test "a quote takes the basket from the payment or the items, not both" do
    client = start_client(fn _ -> {201, ~s({"data":{"options":[],"excludedOptions":[]}})} end)
    item = %BasketItem{id: "i1", name: "Phone", item_type: "PHYSICAL", price: "10000"}

    assert {:error, %Error{code: "INSURANCE_BASKET_SOURCE"}} =
             Insurance.create_quote(client, %{
               insuranceType: "DEVICE_INSURANCE",
               currency: "TRY",
               paymentIntentId: @intent,
               context: %{items: [item]}
             })

    refute_received {:request, _}

    assert {:ok, _} =
             Insurance.create_quote(client, %{
               insuranceType: "DEVICE_INSURANCE",
               currency: "try",
               context: %{items: [item]},
               device: %{imei: "x"}
             })

    request = sent()
    assert request.path == @base <> "/quotes"
    assert request.headers["idempotency-key"] == nil
    body = Jason.decode!(request.body)
    assert body["currency"] == "TRY"

    assert [%{"id" => "i1", "itemType" => "PHYSICAL", "price" => "10000"}] =
             body["context"]["items"]
  end

  test "external payment, refund bodies and the empty refund object" do
    client = start_client(fn _ -> {200, ~s({"data":{"orderId":"inso_1"}})} end)

    payment = %{
      externalPaymentId: "pay-1",
      paidAmount: "2500",
      paidCurrency: "TRY",
      paidAt: ~U[2026-11-15 09:30:00Z]
    }

    assert {:ok, _} = Insurance.confirm_payment(client, "inso_1", payment, @key)
    request = sent()
    assert request.path == @base <> "/orders/inso_1/confirm-payment"
    assert Jason.decode!(request.body)["payment"]["paidAt"] == "2026-11-15T09:30:00Z"

    assert {:error, %Error{code: "MONEY_STRING"}} =
             Insurance.confirm_payment(client, "inso_1", %{payment | paidAmount: 2500}, @key)

    assert {:ok, _} = Insurance.refund_premium(client, "inso_1", @key)
    assert sent().body == "{}"

    assert {:ok, _} = Insurance.bind_payment(client, "inso_1", @intent)
    request = sent()
    assert request.path == @base <> "/orders/inso_1/bind-payment"
    assert request.headers["idempotency-key"] == nil

    assert {:error, %Error{code: "INSURANCE_VALUE"}} =
             Insurance.bind_payment(client, "inso_1", "not-a-uuid")
  end

  test "policy files are PDF bytes" do
    client =
      start_client(fn _ -> {200, "%PDF-1.7 policy", [{"content-type", "application/pdf"}]} end)

    for {fun, file} <- [
          {:get_policy_document, "document"},
          {:get_policy_receipt, "receipt"},
          {:get_policy_certificate, "certificate"}
        ] do
      assert {:ok, %Response{bytes: "%PDF-1.7 policy"}} =
               apply(Insurance, fun, [client, "insp_1"])

      request = sent()
      assert request.path == @base <> "/policies/insp_1/" <> file
      assert request.headers["accept"] == "application/pdf, application/json"
    end
  end

  test "the reconciliation export reads its trailer" do
    csv = "﻿orderId,policyId\ninso_1,insp_1\n# truncated=true orderCap=20000 nextCursor=abc123\n"

    client =
      start_client(fn _ -> {200, csv, [{"content-type", "text/csv; charset=utf-8"}]} end)

    assert {:error, %Error{code: "INSURANCE_REQUIRED"}} =
             Insurance.export_reconciliation(client, from: "2026-11-01T00:00:00Z")

    refute_received {:request, _}

    assert {:ok, %ReconciliationExport{truncated: true, next_cursor: "abc123", aborted: false}} =
             Insurance.export_reconciliation(client,
               from: "2026-11-01T00:00:00Z",
               to: ~U[2026-11-15 00:00:00Z]
             )

    request = sent()
    assert request.headers["accept"] == "text/csv, application/json"
    assert String.starts_with?(request.path, @base <> "/reconciliation/export?from=")
  end

  test "filters, reference kinds, leads and paging" do
    client =
      start_client(fn _ ->
        {200,
         ~s({"data":{"items":[{"leadId":"insl_1"}]},"pageInfo":{"hasMore":false,"nextCursor":null}})}
      end)

    assert {:error, %Error{code: "INSURANCE_REQUIRED"}} = Insurance.list_products(client, %{})
    assert {:error, %Error{code: "INSURANCE_FILTER"}} = Insurance.list_orders(client, status: "x")

    assert {:error, %Error{code: "INSURANCE_FILTER_VALUE"}} =
             Insurance.list_leads(client, status: "DONE")

    assert {:error, %Error{code: "INSURANCE_REFERENCE_KIND"}} =
             Insurance.list_reference_values(client, "ADDRESS_STREET")

    assert {:error, %Error{code: "INSURANCE_VALUE"}} =
             Insurance.create_lead(
               client,
               %{insuranceType: "CARGO", note: String.duplicate("n", 1001)},
               @key
             )

    refute_received {:request, _}

    assert {:ok, %Page{items: [%{"leadId" => "insl_1"}], has_more: false}} =
             Insurance.list_leads(client, status: "SUBMITTED", limit: 5)

    assert sent().path == @base <> "/leads?limit=5&status=SUBMITTED"

    assert {:ok, _} =
             Insurance.create_lead(client, %{insuranceType: "CARGO", note: " as given "}, @key)

    assert Jason.decode!(sent().body)["note"] == " as given "
  end

  test "consent and premium basket item helpers" do
    option = %{"quoteId" => "insq_1", "terms" => %{"version" => "v3", "sha256" => "abc"}}

    assert {:ok,
            %{
              "termsVersion" => "v3",
              "termsSha256" => "abc",
              "acceptedAt" => "2026-11-15T09:00:00Z"
            }} =
             Insurance.consent_from_quote(option, ~U[2026-11-15 09:00:00Z])

    assert {:error, %Error{code: "INSURANCE_VALUE"}} =
             Insurance.consent_from_quote(%{"quoteId" => "q"}, ~U[2026-11-15 09:00:00Z])

    order = %{
      "orderId" => "inso_1",
      "premiumAmount" => "2500",
      "premiumCollectedBy" => "MERCHANT"
    }

    assert {:ok,
            %BasketItem{id: "inso_1", price: "2500", item_type: "VIRTUAL", name: "Insurance"}} =
             Insurance.premium_basket_item(order, name: "Insurance", category1: "Insurance")

    assert {:error, %Error{code: "INSURANCE_VALUE"}} =
             Insurance.premium_basket_item(%{order | "premiumCollectedBy" => "PROVIDER"},
               name: "Insurance",
               category1: "Insurance"
             )
  end

  test "order and lead webhook data readers" do
    order = %{
      "eventId" => "evt_1",
      "insuranceOrderId" => "inso_1",
      "premiumAmount" => "2500",
      "extra" => 1
    }

    assert {:ok, data} = Events.order_data(verified(Events.policy_issued(), order))
    assert data["insuranceOrderId"] == "inso_1"
    refute Map.has_key?(data, "extra")
    assert Enum.sort(Map.keys(data)) == Enum.sort(Events.order_fields())

    assert {:error, %Error{code: "INSURANCE_EVENT"}} =
             Events.order_data(verified(Events.lead_submitted(), order))

    assert {:ok, %{"lead" => %{"leadId" => "insl_1"}}} =
             Events.lead_data(
               verified(Events.lead_submitted(), %{"lead" => %{"leadId" => "insl_1"}})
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
