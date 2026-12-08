defmodule Lunixi.IdentityAgentTest do
  # Contract source: api-gateway `identity-agent.controller.ts` /
  # `dtos/verify-agent.dto.ts` (POST /api/v1/identity/agents/verify) and
  # `identity-agent-mandate.controller.ts` / `dtos/create-agent-mandate.dto.ts`
  # (/api/v1/identity/agent-mandates). Every key, id, header and reference here
  # is made up.
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Page, TestTLS}
  alias Lunixi.Identity.{AgentMandates, Agents, Values}

  @mandate_id "3b2e8f4a-1c5d-4e7f-9a0b-c1d2e3f4a5b6"

  @signature %{
    signature: "sig1=:ZmFrZS1zaWduYXR1cmUtZm9yLXRlc3Rz:",
    signatureInput:
      ~s|sig1=("@method" "@authority" "@path" "signature-agent");created=1765180800;expires=1765181100;nonce="n-test-1";keyid="kid-test";tag="web-bot-auth"|,
    signatureAgent: ~s("https://agent.example"),
    method: "post",
    authority: "shop.example.com",
    path: "/mcp?session=abc"
  }

  @verification %{
    "verificationId" => "agv_0123456789abcdef0123456789abcdef",
    "snapshotId" => "idsnp_agv_0123456789abcdef0123456789abcdef",
    "surface" => "mcp",
    "agent" => %{
      "classification" => "verified_agent",
      "declaredBy" => "signature",
      "mandate" => %{"status" => "valid", "userConfirmed" => false},
      "reasonCodes" => []
    },
    "mandateConsumption" => %{
      "requested" => true,
      "performed" => true,
      "outcome" => "allowed",
      "replayed" => false,
      "status" => "active",
      "remainingTotal" => "187500"
    },
    "proof" => %{
      "verifiable" => true,
      "token" => "eyJhbGciOiJFUzI1NiJ9.e30.c2ln",
      "alg" => "ES256",
      "kid" => "kid-es-1"
    },
    "computedAt" => "2026-12-08T10:00:00.000Z",
    "expiresAt" => "2026-12-08T10:05:00.000Z",
    "replayed" => false
  }

  defp mandate(status) do
    %{
      "id" => @mandate_id,
      "status" => status,
      "subject" => %{"type" => "account", "hash" => "h_0f0f0f"},
      "agent" => %{"issuerId" => "agent.example", "actorId" => "assistant-01"},
      "limits" => %{
        "perTransactionMax" => "50000",
        "totalMax" => "200000",
        "currency" => "TRY",
        "maxCount" => 10
      },
      "validUntil" => "2027-01-08T00:00:00.000Z",
      "signingAlg" => "HS256",
      "documentVerifiable" => false,
      "revokedAt" => nil
    }
  end

  defp envelope(data), do: Jason.encode!(%{"success" => true, "data" => data})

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
    request
  end

  defp body(request), do: Jason.decode!(request.body)

  test "route rows and value sets" do
    assert Values.route("verifyAgent").path == "/api/v1/identity/agents/verify"
    assert Values.route("verifyAgent").idempotency_key == "none"
    assert Values.route("createAgentMandate").path == "/api/v1/identity/agent-mandates"
    assert Values.route("listAgentMandates").query == ~w(limit cursor status)
    assert Values.agent_surfaces() == ~w(api mcp)
    assert length(Values.agent_product_contexts()) == 7

    assert Keyword.fetch!(Values.agent_error_codes(), :mandate_not_found) ==
             "identity.agent_mandate.not_found"
  end

  test "verify sends the forwarded signature, mandate and context; no Idempotency-Key header" do
    client =
      start_client(fn _ ->
        {200,
         Jason.encode!(%{
           "success" => true,
           "code" => "identity.agent_verify.verified",
           "data" => @verification
         })}
      end)

    assert {:ok, @verification} =
             Agents.verify(client, %{
               agentProof: %{httpSignature: @signature},
               surface: "mcp",
               idempotencyKey: "agk_test-0001",
               mandateId: @mandate_id,
               amount: "12500",
               currency: "TRY",
               subjectRef: "customer-test-42",
               context: %{
                 toolName: "start_payment",
                 productContext: "direct_api",
                 recipientRef: "merchant-order-1"
               },
               consume: true
             })

    request = sent()
    assert request.method == "POST"
    assert request.path == "/api/v1/identity/agents/verify"
    refute Map.has_key?(request.headers, "idempotency-key")
    sent_body = body(request)
    assert sent_body["idempotencyKey"] == "agk_test-0001"
    assert sent_body["amount"] == "12500"
    assert sent_body["agentProof"]["httpSignature"]["method"] == "POST"
    assert sent_body["agentProof"]["httpSignature"]["path"] == "/mcp?session=abc"
    assert sent_body["consume"] == true
  end

  test "verify without a proof sends an empty agentProof; verification_failed is an answer" do
    failed =
      @verification
      |> put_in(["agent", "classification"], "verification_failed")
      |> Map.put("proof", %{"verifiable" => false, "alg" => "HS256"})

    client = start_client(fn _ -> {200, envelope(failed)} end)

    assert {:ok, result} =
             Agents.verify(client, surface: "api", idempotencyKey: "order-7f3a-0001")

    assert result["agent"]["classification"] == "verification_failed"
    assert result["proof"]["verifiable"] == false
    refute Map.has_key?(result["proof"], "token")
    assert body(sent())["agentProof"] == %{}
  end

  test "verify refuses what the gateway refuses, before sending" do
    client = start_client(fn _ -> {200, envelope(%{})} end)
    base = %{surface: "mcp", idempotencyKey: "agk_test-0002"}

    cases = [
      {%{agentProof: %{botTrust: %{token: "x"}}}, "IDENTITY_AGENT_PROOF_TYPE_UNSUPPORTED",
       "agentProof.botTrust"},
      {%{surface: "browser"}, "IDENTITY_VALUE", "surface"},
      {%{idempotencyKey: "short"}, "IDENTITY_VALUE", "idempotencyKey"},
      {%{mandateId: @mandate_id}, "IDENTITY_REQUIRED", "amount"},
      {%{amount: "100"}, "IDENTITY_REQUIRED", "currency"},
      {%{amount: 125, currency: "TRY"}, "MONEY_STRING", "amount"},
      {%{amount: "12.50", currency: "TRY"}, "MONEY_STRING", "amount"},
      {%{amount: "100", currency: "try"}, "IDENTITY_VALUE", "currency"},
      {%{mandateId: "not-a-uuid", amount: "1", currency: "TRY"}, "IDENTITY_VALUE", "mandateId"},
      {%{merchantId: "m_1"}, "IDENTITY_FIELD", "merchantId"},
      {%{context: %{toolName: "bad name"}}, "IDENTITY_VALUE", "context.toolName"},
      {%{context: %{productContext: "checkout"}}, "IDENTITY_VALUE", "context.productContext"},
      {%{agentProof: %{httpSignature: %{@signature | path: "mcp"}}}, "IDENTITY_VALUE",
       "agentProof.httpSignature.path"},
      {%{consume: "yes"}, "IDENTITY_VALUE", "consume"}
    ]

    for {change, code, field} <- cases do
      assert {:error, %Error{kind: :invalid, code: ^code, fields: [^field]}} =
               Agents.verify(client, Map.merge(base, change)),
             "#{code} #{field}"
    end

    assert {:error, %Error{code: "IDENTITY_REQUEST"}} = Agents.verify(client, "x")
    refute_received {:request, _}
  end

  test "verify errors name the field, never the signature or reference value" do
    client = start_client(fn _ -> {200, envelope(%{})} end)
    secret = "sig1=:c2VjcmV0LXNpZ25hdHVyZQ==:"

    assert {:error, %Error{} = error} =
             Agents.verify(client, %{
               surface: "mcp",
               idempotencyKey: "agk_test-0003",
               agentProof: %{
                 httpSignature: %{@signature | signature: String.duplicate(secret, 400)}
               }
             })

    assert error.fields == ["agentProof.httpSignature.signature"]
    refute Exception.message(error) =~ secret
    refute inspect(error) =~ secret

    assert {:error, %Error{} = error} =
             Agents.verify(client, %{
               surface: "mcp",
               idempotencyKey: "agk_test-0004",
               subjectRef: " customer-with-space "
             })

    assert error.fields == ["subjectRef"]
    refute inspect(error) =~ "customer-with-space"
  end

  test "verify passes gateway errors through (409 conflict, 503 unavailable)" do
    conflict =
      start_client(fn _ ->
        {409,
         ~s({"success":false,"code":"identity.agent_verify.idempotency_conflict","message":"Idempotency key was already used with a different request."})}
      end)

    assert {:error,
            %Error{kind: :api, status: 409, code: "identity.agent_verify.idempotency_conflict"}} =
             Agents.verify(conflict, surface: "mcp", idempotencyKey: "agk_test-0005")

    down =
      start_client(fn _ ->
        {503,
         ~s({"success":false,"code":"identity.agent_verify.verification_unavailable","message":"Agent verification is temporarily unavailable."})}
      end)

    assert {:error,
            %Error{
              kind: :api,
              status: 503,
              code: "identity.agent_verify.verification_unavailable"
            }} =
             Agents.verify(down, surface: "mcp", idempotencyKey: "agk_test-0006")
  end

  @valid_mandate %{
    subject: %{type: "account", id: "customer-test-42"},
    agent: %{issuerId: "agent.example"},
    limits: %{perTransactionMax: "50000", totalMax: "200000", currency: "TRY"},
    validUntil: "2027-01-08T00:00:00Z"
  }

  test "create sends the mandate with string limits" do
    client = start_client(fn _ -> {200, envelope(mandate("active"))} end)

    assert {:ok, created} =
             AgentMandates.create(client, %{
               subject: %{type: "account", id: "customer-test-42"},
               agent: %{issuerId: "agent.example", actorId: "assistant-01"},
               limits: %{
                 perTransactionMax: "50000",
                 totalMax: "200000",
                 currency: "TRY",
                 maxCount: 10
               },
               scope: %{productContexts: ["direct_api"]},
               validUntil: ~U[2027-01-08 00:00:00Z]
             })

    assert created["documentVerifiable"] == false
    refute Map.has_key?(created, "documentJws")
    request = sent()
    assert request.method == "POST"
    assert request.path == "/api/v1/identity/agent-mandates"
    refute Map.has_key?(request.headers, "idempotency-key")
    sent_body = body(request)

    assert sent_body["limits"] == %{
             "perTransactionMax" => "50000",
             "totalMax" => "200000",
             "currency" => "TRY",
             "maxCount" => 10
           }

    assert sent_body["validUntil"] == "2027-01-08T00:00:00Z"
  end

  test "create refuses bad limits and fields before sending" do
    client = start_client(fn _ -> {200, envelope(%{})} end)
    limits = @valid_mandate.limits

    cases = [
      {%{limits: %{limits | perTransactionMax: "300000"}}, "IDENTITY_VALUE",
       "limits.perTransactionMax"},
      {%{limits: %{limits | totalMax: 200_000}}, "MONEY_STRING", "limits.totalMax"},
      {%{limits: Map.put(limits, :maxCount, 0)}, "IDENTITY_VALUE", "limits.maxCount"},
      {%{subject: %{type: "email", id: "x"}}, "IDENTITY_VALUE", "subject.type"},
      {%{scope: %{productContexts: ["checkout"]}}, "IDENTITY_VALUE", "scope.productContexts[0]"},
      {%{validUntil: "next month"}, "IDENTITY_VALUE", "validUntil"},
      {%{validUntil: nil}, "IDENTITY_REQUIRED", "validUntil"},
      {%{merchantId: "m_1"}, "IDENTITY_FIELD", "merchantId"}
    ]

    for {change, code, field} <- cases do
      assert {:error, %Error{kind: :invalid, code: ^code, fields: [^field]}} =
               AgentMandates.create(client, Map.merge(@valid_mandate, change)),
             "#{code} #{field}"
    end

    refute_received {:request, _}
  end

  test "get, list (keyset page) and revoke" do
    client =
      start_client(fn request ->
        cond do
          request.method == "GET" and String.contains?(request.path, "/agent-mandates?") ->
            page =
              if String.contains?(request.path, "cursor=cur_test_2"),
                do: %{
                  "success" => true,
                  "data" => [mandate("revoked")],
                  "pageInfo" => %{"hasMore" => false, "nextCursor" => nil, "totalCount" => nil}
                },
                else: %{
                  "success" => true,
                  "data" => [mandate("active")],
                  "pageInfo" => %{
                    "hasMore" => true,
                    "nextCursor" => "cur_test_2",
                    "totalCount" => nil
                  }
                }

            {200, Jason.encode!(page)}

          request.method == "POST" ->
            {200, envelope(Map.put(mandate("revoked"), "revokedAt", "2026-12-08T11:00:00.000Z"))}

          true ->
            {200, envelope(mandate("active"))}
        end
      end)

    assert {:ok, %{"id" => @mandate_id}} = AgentMandates.get(client, @mandate_id)
    assert sent().path == "/api/v1/identity/agent-mandates/#{@mandate_id}"

    assert {:ok, %Page{items: [_], next_cursor: "cur_test_2", has_more: true}} =
             AgentMandates.list(client, limit: 1, status: "active")

    assert sent().path == "/api/v1/identity/agent-mandates?limit=1&status=active"

    assert {:ok, %Page{items: [%{"status" => "revoked"}], has_more: false}} =
             AgentMandates.list(client, %{limit: 1, cursor: "cur_test_2"})

    assert sent().path =~ "cursor=cur_test_2"

    assert {:ok, %{"status" => "revoked"}} =
             AgentMandates.revoke(client, @mandate_id, reason: "user_request")

    request = sent()
    assert request.path == "/api/v1/identity/agent-mandates/#{@mandate_id}/revoke"
    assert body(request) == %{"reason" => "user_request"}

    assert {:ok, _} = AgentMandates.revoke(client, @mandate_id)
    assert body(sent()) == %{}

    assert {:error, %Error{code: "IDENTITY_VALUE", fields: ["mandateId"]}} =
             AgentMandates.get(client, "42")

    assert {:error, %Error{code: "IDENTITY_FILTER", fields: ["limit"]}} =
             AgentMandates.list(client, limit: 101)

    assert {:error, %Error{code: "IDENTITY_FILTER", fields: ["status"]}} =
             AgentMandates.list(client, status: "deleted")

    assert {:error, %Error{code: "IDENTITY_FILTER", fields: ["subjectId"]}} =
             AgentMandates.list(client, subjectId: "x")

    refute_received {:request, _}
  end

  test "a mandate that is not found (HTTP 200, success: false) is an API error" do
    client =
      start_client(fn _ ->
        {200,
         ~s({"success":false,"code":"identity.agent_mandate.not_found","message":"Agent mandate not found.","meta":{"statusCode":404}})}
      end)

    assert {:error, %Error{kind: :api, status: 404, code: "identity.agent_mandate.not_found"}} =
             AgentMandates.get(client, @mandate_id)

    assert {:error, %Error{kind: :api, code: "identity.agent_mandate.not_found"}} =
             AgentMandates.revoke(client, @mandate_id)

    assert {:error, %Error{kind: :api, status: 404}} = AgentMandates.list(client)
  end
end
