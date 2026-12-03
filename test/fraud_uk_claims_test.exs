defmodule Lunixi.FraudUkClaimsTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Fraud, Response, TestTLS}
  alias Lunixi.Fraud.{Events, UkClaims}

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

  defp claim do
    %{
      "role" => "sending",
      "reportedAt" => "2026-11-24T09:15:00Z",
      "externalClaimRef" => "RCMS-2026-000123",
      "payerType" => "individual",
      "scamType" => "impersonation_bank_police",
      "payments" => [
        %{
          "executedAt" => "2026-11-23T16:02:00Z",
          "amountMinor" => "250000",
          "scheme" => "faster_payments",
          "receivingPspCode" => "040004"
        }
      ]
    }
  end

  defp payment(fields), do: [Map.merge(hd(claim()["payments"]), fields)]

  defp accepted do
    {201,
     ~s({"success":true,"data":{"id":"claim_1","caseId":"case_1","regime":"UK_APP_FPS","claimState":"open","channel":"api","deadlineAlerts":[]}})}
  end

  test "open posts the claim with X-Actor-Id and returns the claim view" do
    client = start_client(fn _ -> accepted() end)

    assert {:ok, %Response{data: %{"id" => "claim_1", "channel" => "api"}}} =
             UkClaims.open(client, claim(), " analyst.7 ")

    assert_received {:request, request}
    assert request.method == "POST"
    assert request.path == "/api/v1/fraud/uk-claims"
    assert request.headers["x-actor-id"] == "analyst.7"
    assert hd(Jason.decode!(request.body)["payments"])["amountMinor"] == "250000"
  end

  test "atom keys are sent with the gateway's names" do
    client = start_client(fn _ -> accepted() end)

    request = %{
      role: "receiving",
      reportedAt: "2026-11-24T09:15:00Z",
      payments: [%{executedAt: "2026-11-23T16:02:00Z", amountMinor: "1"}]
    }

    assert {:ok, _} = UkClaims.open(client, request, "analyst.7")
    assert_received {:request, sent}

    assert Jason.decode!(sent.body)["payments"] == [
             %{"executedAt" => "2026-11-23T16:02:00Z", "amountMinor" => "1"}
           ]
  end

  test "X-Actor-Id is sent only on this call" do
    client = start_client(fn _ -> {200, ~s({"success":true,"data":{"items":[]}})} end)
    assert {:ok, _} = Fraud.decisions(client)
    assert_received {:request, request}
    refute Map.has_key?(request.headers, "x-actor-id")
  end

  test "open requires a valid actor id before any request" do
    client = start_client(fn _ -> accepted() end)

    for actor <- [nil, "", "   ", "a:b", "a b", String.duplicate("x", 65), 7] do
      assert {:error, %Error{kind: :invalid, code: "ACTOR_ID"}} =
               UkClaims.open(client, claim(), actor),
             inspect(actor)
    end

    refute_received {:request, _}
  end

  test "unknown fields, numeric amounts and non-GBP are rejected before sending" do
    client = start_client(fn _ -> accepted() end)
    open = &UkClaims.open(client, &1, "analyst.7")

    assert {:error, %Error{code: "UK_CLAIM_FIELD", fields: ["merchantId"]}} =
             open.(Map.put(claim(), "merchantId", "other"))

    assert {:error, %Error{code: "UK_CLAIM_FIELD", fields: ["tenantId"]}} =
             open.(Map.put(claim(), :tenantId, "other"))

    assert {:error, %Error{code: "UK_CLAIM_FIELD", fields: ["payments[0].merchantId"]}} =
             open.(%{claim() | "payments" => payment(%{"merchantId" => "x"})})

    assert {:error, %Error{code: "UK_CLAIM_MINOR", fields: ["payments[0].amountMinor"]}} =
             open.(%{claim() | "payments" => payment(%{"amountMinor" => 250_000})})

    assert {:error, %Error{code: "UK_CLAIM_MINOR", fields: ["payments[0].amountMinor"]}} =
             open.(%{claim() | "payments" => payment(%{"amountMinor" => "0"})})

    assert {:error, %Error{code: "UK_CLAIM_MINOR", fields: ["payerAnnualIncomeGbpMinor"]}} =
             open.(Map.put(claim(), "payerAnnualIncomeGbpMinor", 3_000_000))

    assert {:error, %Error{code: "UK_CLAIM_VALUE", fields: ["payerStaffCount"]}} =
             open.(Map.put(claim(), "payerStaffCount", "5"))

    assert {:error, %Error{code: "UK_CLAIM_CURRENCY"}} =
             open.(Map.put(claim(), "currency", "EUR"))

    assert {:error, %Error{code: "UK_CLAIM_VALUE", fields: ["role"]}} =
             open.(%{claim() | "role" => "payer"})

    assert {:error, %Error{code: "UK_CLAIM_REQUIRED", fields: ["role"]}} =
             open.(Map.delete(claim(), "role"))

    assert {:error, %Error{code: "UK_CLAIM_REQUIRED", fields: ["reportedAt"]}} =
             open.(Map.delete(claim(), "reportedAt"))

    assert {:error, %Error{code: "UK_CLAIM_REQUIRED", fields: ["payments[0].amountMinor"]}} =
             open.(%{
               claim()
               | "payments" => [Map.delete(hd(claim()["payments"]), "amountMinor")]
             })

    assert {:error, %Error{code: "UK_CLAIM_REQUIRED", fields: ["payments[0].executedAt"]}} =
             open.(%{claim() | "payments" => [Map.delete(hd(claim()["payments"]), "executedAt")]})

    assert {:error, %Error{code: "UK_CLAIM_VALUE", fields: ["payments[0].scheme"]}} =
             open.(%{claim() | "payments" => payment(%{"scheme" => "wire"})})

    refute_received {:request, _}
  end

  test "payments must hold 1 to 200 entries" do
    client = start_client(fn _ -> accepted() end)
    open = &UkClaims.open(client, &1, "analyst.7")
    one = hd(claim()["payments"])

    assert {:error, %Error{code: "UK_CLAIM_PAYMENTS"}} = open.(%{claim() | "payments" => []})

    assert {:error, %Error{code: "UK_CLAIM_PAYMENTS"}} =
             open.(%{claim() | "payments" => List.duplicate(one, 201)})

    assert {:error, %Error{code: "UK_CLAIM_PAYMENTS"}} = open.(Map.delete(claim(), "payments"))
    refute_received {:request, _}

    assert {:ok, _} = open.(%{claim() | "payments" => List.duplicate(one, 200)})
    assert_received {:request, _}
  end

  test "the UK claim deadline webhook event" do
    assert Events.uk_claim_deadline() == "fraud.uk_claim.deadline"
    assert List.last(Events.all()) == "fraud.uk_claim.deadline"
  end
end
