defmodule Lunixi.IdentityAgentTest do
  # Contract source: api-gateway `identity-agent.controller.ts` /
  # `dtos/verify-agent.dto.ts` (POST /api/v1/identity/agents/verify) and
  # `identity-agent-mandate.controller.ts` / `dtos/create-agent-mandate.dto.ts`
  # (/api/v1/identity/agent-mandates). Every key, id, header and reference here
  # is made up.
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Page, TestTLS}
  alias Lunixi.Identity.{AgentConfirmationKeys, AgentMandates, Agents, Values}

  @mandate_id "3b2e8f4a-1c5d-4e7f-9a0b-c1d2e3f4a5b6"
  @reservation_id "7c9d1e2f-3a4b-4c5d-8e6f-a0b1c2d3e4f5"
  @reservations "/api/v1/identity/agents/reservations"
  @digest "sha256:" <> String.duplicate("0", 63) <> "1"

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
    assert Values.route("listAgentMandates").query == ~w(limit cursor status parentMandateId)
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
               agent: %{issuerId: "agent.example"},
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
    assert sent_body["agent"] == %{"issuerId" => "agent.example"}
    # A mandate created before the change still shows its actor.
    assert created["agent"]["actorId"] == "assistant-01"
  end

  test "create and its confirmation challenge refuse agent.actorId, naming the field" do
    client = start_client(fn _ -> {200, envelope(%{})} end)

    request =
      Map.put(@valid_mandate, :agent, %{issuerId: "agent.example", actorId: "assistant-01"})

    for call <- [
          fn -> AgentMandates.create(client, request) end,
          fn -> AgentMandates.create_confirmation_challenge(client, request) end
        ] do
      assert {:error,
              %Error{
                kind: :invalid,
                code: "IDENTITY_AGENT_ACTOR_NOT_SUPPORTED",
                fields: ["agent.actorId"]
              }} = call.()
    end

    refute_received {:request, _}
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

  defp step(outcome, applied, state) do
    %{
      "mandateId" => @mandate_id,
      "reservationId" => @reservation_id,
      "outcome" => outcome,
      "applied" => applied,
      "replayed" => false,
      "reservationStatus" => state,
      "status" => "active",
      "consumedTotal" => "12500",
      "consumedCount" => 1,
      "availableTotal" => "187500"
    }
  end

  @scoped_mandate %{
    subject: %{type: "account", id: "customer-test-42"},
    agent: %{issuerId: "agent.example"},
    limits: %{perTransactionMax: "50000", totalMax: "200000", currency: "TRY"},
    validUntil: "2027-01-08T00:00:00Z",
    actions: [
      %{
        code: "transfer.fast",
        limits: %{
          perTransactionMax: "25000",
          totalMax: "100000",
          maxCount: 20,
          allowList: %{recipientRefs: ["TR000000000000000000000001"]}
        },
        requiresConfirmation: true
      },
      %{
        code: "account.transactions_read",
        limits: %{dataScope: %{accountRefs: ["account-001"], lookbackDays: 90}}
      },
      %{
        code: "custom:loyalty-boost",
        attributes: %{
          nature: "setting_change",
          limitForms: ["count"],
          risk: "low",
          reversible: false
        }
      }
    ],
    tools: ["create_transfer", "read_transactions"],
    audience: "mcp.example.com",
    velocity: [
      %{windowSeconds: 86_400, maxAmount: "100000", maxCount: 10},
      %{windowSeconds: 3600, maxCount: 3}
    ],
    confirmationAbove: "0"
  }

  test "action catalog values" do
    assert Values.agent_action_catalog_version() == 2
    assert length(Values.agent_action_families()) == 14
    assert length(Values.agent_actions()) == 76
    assert hd(Values.agent_actions()) == "account.balance_read"
    assert List.last(Values.agent_actions()) == "auth.session_list"
    assert Values.agent_actions() == Enum.uniq(Values.agent_actions())

    for code <- Values.agent_actions() do
      [family, _type] = String.split(code, ".", parts: 2)
      assert family in Values.agent_action_families(), code
    end

    assert Values.agent_action_risks() == ~w(low medium high)

    assert Keyword.fetch!(Values.agent_error_codes(), :reservation_not_found) ==
             "identity.agent_mandate.reservation_not_found"

    assert Values.route("commitAgentReservation").path ==
             "/api/v1/identity/agents/reservations/:reservationId/commit"
  end

  test "verify sends reserve, action, digest and the scope context" do
    reservation = %{
      "requested" => true,
      "performed" => true,
      "outcome" => "allowed",
      "reservationId" => @reservation_id,
      "expiresAt" => "2026-12-08T10:05:00.000Z",
      "reservationStatus" => "reserved",
      "availableTotal" => "187500"
    }

    client =
      start_client(fn _ ->
        {200, envelope(Map.put(@verification, "mandateReservation", reservation))}
      end)

    assert {:ok, %{"mandateReservation" => %{"reservationId" => @reservation_id}}} =
             Agents.verify(client, %{
               agentProof: %{httpSignature: @signature},
               surface: "mcp",
               idempotencyKey: "agk_test-0101",
               mandateId: @mandate_id,
               amount: "12500",
               currency: "TRY",
               subjectRef: "customer-test-42",
               reserve: true,
               reserveTtlSeconds: 120,
               action: "transfer.fast",
               argumentsDigest: @digest,
               context: %{
                 toolName: "create_transfer",
                 recipientRef: "TR000000000000000000000001",
                 accountRef: "account-001",
                 instrumentRef: "card-001",
                 institutionRef: "institution-001",
                 lookbackDays: 0
               }
             })

    sent_body = body(sent())
    assert sent_body["reserve"] == true
    assert sent_body["reserveTtlSeconds"] == 120
    assert sent_body["action"] == "transfer.fast"
    assert sent_body["argumentsDigest"] == @digest
    refute Map.has_key?(sent_body, "consume")

    assert sent_body["context"] == %{
             "toolName" => "create_transfer",
             "recipientRef" => "TR000000000000000000000001",
             "accountRef" => "account-001",
             "instrumentRef" => "card-001",
             "institutionRef" => "institution-001",
             "lookbackDays" => 0
           }
  end

  test "verify with an action needs no amount; unknown and custom codes pass" do
    client = start_client(fn _ -> {200, envelope(@verification)} end)

    assert {:ok, _} =
             Agents.verify(client, %{
               surface: "api",
               idempotencyKey: "agk_test-0102",
               mandateId: @mandate_id,
               action: "account.balance_read"
             })

    sent_body = body(sent())
    assert sent_body["action"] == "account.balance_read"
    refute Map.has_key?(sent_body, "amount")

    for code <- ["treasury.sweep", "custom:loyalty-boost.v2"] do
      assert {:ok, _} =
               Agents.verify(client,
                 surface: "api",
                 idempotencyKey: "agk_test-0103",
                 action: code
               )

      assert body(sent())["action"] == code
    end
  end

  test "verify refuses bad reserve, action, digest and scope fields before sending" do
    client = start_client(fn _ -> {200, envelope(%{})} end)
    base = %{surface: "mcp", idempotencyKey: "agk_test-0104"}

    cases = [
      {%{reserve: true, consume: true}, "IDENTITY_VALUE", "reserve"},
      {%{reserveTtlSeconds: 60}, "IDENTITY_VALUE", "reserveTtlSeconds"},
      {%{reserve: false, reserveTtlSeconds: 60}, "IDENTITY_VALUE", "reserveTtlSeconds"},
      {%{reserve: true, reserveTtlSeconds: 9}, "IDENTITY_VALUE", "reserveTtlSeconds"},
      {%{reserve: true, reserveTtlSeconds: 901}, "IDENTITY_VALUE", "reserveTtlSeconds"},
      {%{reserve: true, reserveTtlSeconds: 60.0}, "IDENTITY_VALUE", "reserveTtlSeconds"},
      {%{reserve: "yes"}, "IDENTITY_VALUE", "reserve"},
      {%{action: "Transfer.Fast"}, "IDENTITY_VALUE", "action"},
      {%{action: "transfer"}, "IDENTITY_VALUE", "action"},
      {%{argumentsDigest: String.upcase(@digest)}, "IDENTITY_VALUE", "argumentsDigest"},
      {%{mandateId: @mandate_id}, "IDENTITY_REQUIRED", "amount"},
      {%{action: "transfer.fast", amount: "100"}, "IDENTITY_REQUIRED", "currency"},
      {%{context: %{lookbackDays: -1}}, "IDENTITY_VALUE", "context.lookbackDays"},
      {%{context: %{lookbackDays: 3661}}, "IDENTITY_VALUE", "context.lookbackDays"},
      {%{context: %{instrumentRef: String.duplicate("i", 257)}}, "IDENTITY_VALUE",
       "context.instrumentRef"},
      {%{context: %{institutionRef: "institution-001 "}}, "IDENTITY_VALUE",
       "context.institutionRef"},
      {%{context: %{accountRef: " TR000000000000000000000001"}}, "IDENTITY_VALUE",
       "context.accountRef"}
    ]

    for {change, code, field} <- cases do
      assert {:error, %Error{kind: :invalid, code: ^code, fields: [^field]} = error} =
               Agents.verify(client, Map.merge(base, change)),
             "#{code} #{field}"

      refute inspect(error) =~ "TR000000000000000000000001"
    end

    refute_received {:request, _}
  end

  test "commit and release a reservation" do
    client =
      start_client(fn request ->
        if String.ends_with?(request.path, "/commit"),
          do: {200, envelope(step("committed", true, "committed"))},
          else: {200, envelope(step("reservation_committed", false, "committed"))}
      end)

    assert {:ok, %{"applied" => true, "outcome" => "committed"}} =
             Agents.commit_reservation(client, @reservation_id,
               amount: "12500",
               argumentsDigest: @digest,
               idempotencyKey: "commit-test-0001"
             )

    request = sent()
    assert request.method == "POST"
    assert request.path == "#{@reservations}/#{@reservation_id}/commit"
    refute Map.has_key?(request.headers, "idempotency-key")

    assert body(request) == %{
             "amount" => "12500",
             "argumentsDigest" => @digest,
             "idempotencyKey" => "commit-test-0001"
           }

    assert {:ok, %{"applied" => false, "outcome" => "reservation_committed"}} =
             Agents.release_reservation(client, " #{@reservation_id} ", %{
               idempotencyKey: "release-test-0001"
             })

    request = sent()
    assert request.path == "#{@reservations}/#{@reservation_id}/release"
    assert body(request) == %{"idempotencyKey" => "release-test-0001"}

    assert {:ok, _} =
             Agents.commit_reservation(client, @reservation_id,
               idempotencyKey: "commit-test-0002"
             )

    assert body(sent()) == %{"idempotencyKey" => "commit-test-0002"}

    cases = [
      {fn ->
         Agents.commit_reservation(client, "not-a-uuid", idempotencyKey: "commit-test-0003")
       end, "IDENTITY_VALUE", "reservationId"},
      {fn -> Agents.release_reservation(client, nil, idempotencyKey: "release-test-0003") end,
       "IDENTITY_VALUE", "reservationId"},
      {fn -> Agents.commit_reservation(client, @reservation_id, idempotencyKey: "short") end,
       "IDENTITY_VALUE", "idempotencyKey"},
      {fn -> Agents.release_reservation(client, @reservation_id, %{}) end, "IDENTITY_REQUIRED",
       "idempotencyKey"},
      {fn ->
         Agents.commit_reservation(client, @reservation_id,
           amount: 12_500,
           idempotencyKey: "commit-test-0004"
         )
       end, "MONEY_STRING", "amount"},
      {fn ->
         Agents.commit_reservation(client, @reservation_id,
           amount: "0",
           idempotencyKey: "commit-test-0005"
         )
       end, "MONEY_STRING", "amount"},
      {fn ->
         Agents.commit_reservation(client, @reservation_id,
           argumentsDigest: "md5:00",
           idempotencyKey: "commit-test-0006"
         )
       end, "IDENTITY_VALUE", "argumentsDigest"},
      {fn ->
         Agents.release_reservation(client, @reservation_id,
           idempotencyKey: "release-test-0004",
           reason: "x"
         )
       end, "IDENTITY_FIELD", "reason"}
    ]

    for {call, code, field} <- cases do
      assert {:error, %Error{kind: :invalid, code: ^code, fields: [^field]}} = call.(),
             "#{code} #{field}"
    end

    refute_received {:request, _}
  end

  test "a reservation that is not found is an API error (HTTP 404 or success: false)" do
    for {status, reply} <- [
          {404,
           ~s({"success":false,"code":"identity.agent_mandate.reservation_not_found","message":"Agent mandate reservation not found."})},
          {200,
           ~s({"success":false,"code":"identity.agent_mandate.reservation_not_found","meta":{"statusCode":404}})}
        ] do
      client = start_client(fn _ -> {status, reply} end)

      assert {:error,
              %Error{
                kind: :api,
                status: 404,
                code: "identity.agent_mandate.reservation_not_found"
              }} =
               Agents.commit_reservation(client, @reservation_id,
                 idempotencyKey: "commit-test-0007"
               )

      assert {:error, %Error{kind: :api, status: 404}} =
               Agents.release_reservation(client, @reservation_id,
                 idempotencyKey: "release-test-0007"
               )
    end
  end

  test "create sends the action scope" do
    view =
      "active"
      |> mandate()
      |> Map.merge(%{
        "actions" => [
          %{
            "code" => "transfer.fast",
            "limits" => %{"allowList" => %{"recipientHashes" => ["h_r1"]}}
          }
        ],
        "confirmationAbove" => "0",
        "actionCatalogVersion" => 1,
        "actionUsage" => %{"transfer.fast" => %{"consumedTotal" => "12500", "consumedCount" => 1}}
      })

    client = start_client(fn _ -> {200, envelope(view)} end)
    assert {:ok, %{"actionCatalogVersion" => 1}} = AgentMandates.create(client, @scoped_mandate)
    sent_body = body(sent())

    assert Enum.at(sent_body["actions"], 0) == %{
             "code" => "transfer.fast",
             "requiresConfirmation" => true,
             "limits" => %{
               "perTransactionMax" => "25000",
               "totalMax" => "100000",
               "maxCount" => 20,
               "allowList" => %{"recipientRefs" => ["TR000000000000000000000001"]}
             }
           }

    assert Enum.at(sent_body["actions"], 1)["limits"] == %{
             "dataScope" => %{"accountRefs" => ["account-001"], "lookbackDays" => 90}
           }

    assert Enum.at(sent_body["actions"], 2)["attributes"] == %{
             "nature" => "setting_change",
             "limitForms" => ["count"],
             "risk" => "low",
             "reversible" => false
           }

    assert sent_body["tools"] == ["create_transfer", "read_transactions"]
    assert sent_body["audience"] == "mcp.example.com"

    assert sent_body["velocity"] == [
             %{"windowSeconds" => 86_400, "maxAmount" => "100000", "maxCount" => 10},
             %{"windowSeconds" => 3600, "maxCount" => 3}
           ]

    assert sent_body["confirmationAbove"] == "0"
  end

  test "create refuses a bad action scope before sending" do
    client = start_client(fn _ -> {200, envelope(%{})} end)
    base = @scoped_mandate

    action = fn index, change ->
      %{base | actions: List.update_at(base.actions, index, &Map.merge(&1, change))}
    end

    limits = fn index, change ->
      action.(index, %{limits: Map.merge(Enum.at(base.actions, index).limits, change)})
    end

    attributes = fn change ->
      action.(2, %{attributes: Map.merge(Enum.at(base.actions, 2).attributes, change)})
    end

    window = fn index, change ->
      %{base | velocity: List.update_at(base.velocity, index, &Map.merge(&1, change))}
    end

    cases = [
      {%{base | actions: []}, "IDENTITY_VALUE", "actions"},
      {%{base | actions: List.duplicate(%{code: "payment.bill"}, 51)}, "IDENTITY_VALUE",
       "actions"},
      {action.(0, %{code: "Transfer"}), "IDENTITY_VALUE", "actions[0].code"},
      {action.(1, %{code: nil}), "IDENTITY_REQUIRED", "actions[1].code"},
      {action.(1, %{code: "transfer.fast"}), "IDENTITY_VALUE", "actions[1].code"},
      {action.(0, %{scope: "x"}), "IDENTITY_FIELD", "actions[0].scope"},
      {attributes.(%{nature: "payment"}), "IDENTITY_VALUE", "actions[2].attributes.nature"},
      {attributes.(%{limitForms: ["time"]}), "IDENTITY_VALUE",
       "actions[2].attributes.limitForms[0]"},
      {attributes.(%{limitForms: []}), "IDENTITY_VALUE", "actions[2].attributes.limitForms"},
      {attributes.(%{risk: "critical"}), "IDENTITY_VALUE", "actions[2].attributes.risk"},
      {attributes.(%{reversible: "no"}), "IDENTITY_VALUE", "actions[2].attributes.reversible"},
      {action.(0, %{requiresConfirmation: "yes"}), "IDENTITY_VALUE",
       "actions[0].requiresConfirmation"},
      {limits.(0, %{perTransactionMax: "250.00"}), "MONEY_STRING",
       "actions[0].limits.perTransactionMax"},
      {limits.(0, %{perTransactionMax: "200000"}), "IDENTITY_VALUE",
       "actions[0].limits.perTransactionMax"},
      {limits.(0, %{maxCount: 1_000_001}), "IDENTITY_VALUE", "actions[0].limits.maxCount"},
      {limits.(1, %{dataScope: %{}}), "IDENTITY_REQUIRED", "actions[1].limits.dataScope"},
      {limits.(1, %{dataScope: %{lookbackDays: 0}}), "IDENTITY_VALUE",
       "actions[1].limits.dataScope.lookbackDays"},
      {limits.(1, %{dataScope: %{accountRefs: []}}), "IDENTITY_VALUE",
       "actions[1].limits.dataScope.accountRefs"},
      {limits.(0, %{allowList: %{}}), "IDENTITY_REQUIRED", "actions[0].limits.allowList"},
      {limits.(0, %{allowList: %{institutionRefs: ["institution-001 "]}}), "IDENTITY_VALUE",
       "actions[0].limits.allowList.institutionRefs[0]"},
      {limits.(0, %{allowList: %{instrumentRefs: List.duplicate("card-001", 51)}}),
       "IDENTITY_VALUE", "actions[0].limits.allowList.instrumentRefs"},
      {%{base | tools: []}, "IDENTITY_VALUE", "tools"},
      {%{base | tools: "create_transfer"}, "IDENTITY_VALUE", "tools"},
      {%{base | tools: ["bad tool"]}, "IDENTITY_VALUE", "tools[0]"},
      {%{base | audience: String.duplicate("a", 261)}, "IDENTITY_VALUE", "audience"},
      {%{base | velocity: []}, "IDENTITY_VALUE", "velocity"},
      {%{base | velocity: List.duplicate(%{windowSeconds: 60, maxCount: 1}, 6)}, "IDENTITY_VALUE",
       "velocity"},
      {window.(0, %{windowSeconds: 59}), "IDENTITY_VALUE", "velocity[0].windowSeconds"},
      {window.(0, %{windowSeconds: 2_678_401}), "IDENTITY_VALUE", "velocity[0].windowSeconds"},
      {window.(1, %{windowSeconds: 86_400}), "IDENTITY_VALUE", "velocity[1].windowSeconds"},
      {window.(1, %{maxCount: nil}), "IDENTITY_REQUIRED", "velocity[1]"},
      {window.(0, %{maxAmount: "0"}), "MONEY_STRING", "velocity[0].maxAmount"},
      {%{base | confirmationAbove: "-1"}, "MONEY_STRING", "confirmationAbove"},
      {%{base | confirmationAbove: 0}, "MONEY_STRING", "confirmationAbove"},
      {%{base | confirmationAbove: "007"}, "MONEY_STRING", "confirmationAbove"}
    ]

    for {request, code, field} <- cases do
      assert {:error, %Error{kind: :invalid, code: ^code, fields: [^field]}} =
               AgentMandates.create(client, request),
             "#{code} #{field}"
    end

    refute_received {:request, _}
  end

  # ── User confirmation, body binding, policy and records ──────────────────

  @key_id "5d6e7f80-91a2-4b3c-8d4e-5f60718293a4"
  @challenge_id "9a8b7c6d-5e4f-4a3b-9c2d-1e0f2a3b4c5d"
  @verification_id "agv_0123456789abcdef0123456789abcdef"
  @keys "/api/v1/identity/agent-confirmation-keys"
  @mandates "/api/v1/identity/agent-mandates"

  @confirmation %{
    "type" => "webauthn",
    "challengeId" => @challenge_id,
    "credentialId" => "Y3JlZC10ZXN0LTAx",
    "clientDataJSON" => "eyJ0eXBlIjoid2ViYXV0aG4uZ2V0In0",
    "authenticatorData" => "AAAAAAAAAAAAAAAAAAAA",
    "signature" => "c2lnbmF0dXJlLXRlc3Q"
  }

  @public_key %{
    "kty" => "EC",
    "crv" => "P-256",
    "x" => "eC1jb29yZGluYXRlLXRlc3Q",
    "y" => "eS1jb29yZGluYXRlLXRlc3Q"
  }

  @challenge %{
    "challengeId" => @challenge_id,
    "challenge" => "Y2hhbGxlbmdlLXRlc3Q",
    "purpose" => "mandate_create",
    "expiresAt" => "2026-12-08T10:05:00.000Z"
  }

  defp key_view(status) do
    %{
      "id" => @key_id,
      "status" => status,
      "subject" => %{"type" => "account", "hash" => "h_0f0f0f"},
      "credentialIdHash" => "h_c1",
      "algorithm" => "ES256",
      "rpId" => "shop.example.com",
      "createdBy" => "api_key",
      "createdAt" => "2026-12-08T10:00:00.000Z",
      "lastUsedAt" => nil,
      "revokedAt" => nil
    }
  end

  defp key_request(change \\ %{}) do
    Map.merge(
      %{
        subject: %{type: "account", id: "customer-test-42"},
        credentialId: "Y3JlZC10ZXN0LTAx",
        publicKey: @public_key,
        algorithm: "ES256",
        rpId: "shop.example.com"
      },
      change
    )
  end

  defp confirmation_mandate do
    %{
      subject: %{type: "account", id: "customer-test-42"},
      agent: %{issuerId: "agent.example"},
      limits: %{perTransactionMax: "50000", totalMax: "200000", currency: "TRY"},
      validUntil: "2027-01-08T00:00:00Z",
      actions: [%{code: "transfer.fast", requiresConfirmation: true}],
      confirmationAbove: "0"
    }
  end

  test "content_digest vectors" do
    assert {:ok, "sha-256=:47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU=:"} =
             Agents.content_digest("")

    assert {:ok, "sha-256=:k6I5cakU5erL8KjSUVTNownDwccvu5kU1Hxg88toFYg=:"} =
             Agents.content_digest(~s({"hello":"world"}))

    assert {:ok, digest} = Agents.content_digest(~s({"amount":"12500"}))
    assert digest =~ ~r/\A(?:sha-256|sha-512)=:[A-Za-z0-9+\/]+={0,2}:\z/

    for body <- [nil, 42, %{"hello" => "world"}, ~c"chars"] do
      assert {:error, %Error{kind: :invalid, code: "IDENTITY_CONTENT_DIGEST_BODY"}} =
               Agents.content_digest(body)
    end
  end

  test "verify sends contentDigest and bodyDigest; bodyBound and recommendation are read" do
    answer =
      Map.merge(@verification, %{
        "bodyBound" => true,
        "bodyDigestAlgorithm" => "sha-256",
        "recommendation" => %{
          "decision" => "allow",
          "reasonCodes" => [],
          "policy" => "observe",
          "policyVersion" => 2,
          "wouldDecide" => "deny",
          "wouldDecideReasonCodes" => ["mandate_not_provided"]
        }
      })

    client = start_client(fn _ -> {200, envelope(answer)} end)
    {:ok, digest} = Agents.content_digest(~s({"amount":"12500"}))

    signature = Map.merge(@signature, %{contentDigest: digest, bodyDigest: digest})

    assert {:ok, %{"bodyBound" => true, "recommendation" => %{"wouldDecide" => "deny"}}} =
             Agents.verify(client, %{
               agentProof: %{httpSignature: signature},
               surface: "api",
               idempotencyKey: "agk_test-0201"
             })

    proof = body(sent())["agentProof"]["httpSignature"]
    assert proof["contentDigest"] == digest
    assert proof["bodyDigest"] == digest

    cases = [
      {%{bodyDigest: "md5=:AAAA:"}, "agentProof.httpSignature.bodyDigest"},
      {%{bodyDigest: "sha-256=:a b:"}, "agentProof.httpSignature.bodyDigest"},
      {%{bodyDigest: "sha-512=:" <> String.duplicate("A", 160) <> ":"},
       "agentProof.httpSignature.bodyDigest"},
      {%{contentDigest: String.duplicate("a", 8193)}, "agentProof.httpSignature.contentDigest"},
      {%{contentDigest: 42}, "agentProof.httpSignature.contentDigest"}
    ]

    for {change, field} <- cases do
      assert {:error, %Error{kind: :invalid, code: "IDENTITY_VALUE", fields: [^field]}} =
               Agents.verify(client, %{
                 agentProof: %{httpSignature: Map.merge(@signature, change)},
                 surface: "api",
                 idempotencyKey: "agk_test-0202"
               }),
             field
    end

    refute_received {:request, _}
  end

  test "commit carries the confirmation; confirmation_invalid is an answer" do
    answer =
      Map.merge(step("confirmation_invalid", false, "reserved"), %{
        "confirmationRequired" => true,
        "confirmationReason" => "challenge_expired"
      })

    client = start_client(fn _ -> {200, envelope(answer)} end)

    assert {:ok,
            %{"outcome" => "confirmation_invalid", "confirmationReason" => "challenge_expired"}} =
             Agents.commit_reservation(client, @reservation_id,
               idempotencyKey: "commit-test-0101",
               confirmation: @confirmation
             )

    assert body(sent()) == %{
             "idempotencyKey" => "commit-test-0101",
             "confirmation" => @confirmation
           }

    cases = [
      {%{"type" => "passkey"}, "IDENTITY_VALUE", "confirmation.type"},
      {%{"challengeId" => "challenge-1"}, "IDENTITY_VALUE", "confirmation.challengeId"},
      {%{"credentialId" => "Y3JlZA=="}, "IDENTITY_VALUE", "confirmation.credentialId"},
      {%{"clientDataJSON" => String.duplicate("a", 4097)}, "IDENTITY_VALUE",
       "confirmation.clientDataJSON"},
      {%{"authenticatorData" => String.duplicate("a", 2049)}, "IDENTITY_VALUE",
       "confirmation.authenticatorData"},
      {%{"signature" => String.duplicate("a", 1025)}, "IDENTITY_VALUE", "confirmation.signature"},
      {%{"signature" => nil}, "IDENTITY_REQUIRED", "confirmation.signature"},
      {%{"userHandle" => "dXNlcg"}, "IDENTITY_FIELD", "confirmation.userHandle"}
    ]

    for {change, code, field} <- cases do
      assert {:error, %Error{kind: :invalid, code: ^code, fields: [^field]}} =
               Agents.commit_reservation(client, @reservation_id,
                 idempotencyKey: "commit-test-0102",
                 confirmation: Map.merge(@confirmation, change)
               ),
             "#{code} #{field}"
    end

    refute_received {:request, _}
  end

  test "reservation confirmation challenge: route, not open and both not-found forms" do
    client =
      start_client(fn _ -> {200, envelope(%{@challenge | "purpose" => "reservation_commit"})} end)

    assert {:ok, %{"challengeId" => @challenge_id, "purpose" => "reservation_commit"}} =
             Agents.create_reservation_confirmation_challenge(client, " #{@reservation_id} ")

    request = sent()
    assert request.method == "POST"
    assert request.path == "#{@reservations}/#{@reservation_id}/confirmation-challenge"

    assert {:error, %Error{code: "IDENTITY_VALUE", fields: ["reservationId"]}} =
             Agents.create_reservation_confirmation_challenge(client, "reservation-1")

    refute_received {:request, _}

    for {status, reply, expected_status, code} <- [
          {409,
           ~s({"code":"identity.agent_mandate.reservation_not_open","message":"Reservation is not open."}),
           409, "identity.agent_mandate.reservation_not_open"},
          {404, ~s({"success":false,"code":"identity.agent_mandate.reservation_not_found"}), 404,
           "identity.agent_mandate.reservation_not_found"},
          {200,
           ~s({"success":false,"code":"identity.agent_mandate.reservation_not_found","meta":{"statusCode":404}}),
           404, "identity.agent_mandate.reservation_not_found"}
        ] do
      refusing = start_client(fn _ -> {status, reply} end)

      assert {:error, %Error{kind: :api, status: ^expected_status, code: ^code}} =
               Agents.create_reservation_confirmation_challenge(refusing, @reservation_id)
    end
  end

  test "mandate confirmation challenge binds the create body; create carries the confirmation" do
    confirmed =
      Map.put(mandate("active"), "userConfirmation", %{
        "method" => "passkey",
        "confirmed" => true,
        "confirmedAt" => "2026-12-08T10:01:00.000Z",
        "credentialIdHash" => "h_c1"
      })

    client =
      start_client(fn request ->
        if String.ends_with?(request.path, "/confirmation-challenges"),
          do: {200, envelope(@challenge)},
          else: {200, envelope(confirmed)}
      end)

    assert {:ok, %{"challengeId" => @challenge_id}} =
             AgentMandates.create_confirmation_challenge(client, confirmation_mandate())

    challenge_request = sent()
    assert challenge_request.method == "POST"
    assert challenge_request.path == "#{@mandates}/confirmation-challenges"

    assert {:ok, %{"userConfirmation" => %{"confirmed" => true}}} =
             AgentMandates.create(
               client,
               Map.put(confirmation_mandate(), :confirmation, @confirmation)
             )

    created = body(sent())
    assert created["confirmation"] == @confirmation
    assert Map.delete(created, "confirmation") == body(challenge_request)

    assert {:ok, _} =
             AgentMandates.create_confirmation_challenge(
               client,
               Map.put(confirmation_mandate(), :confirmation, @confirmation)
             )

    assert body(sent()) == body(challenge_request), "confirmation is not sent with the challenge"

    assert {:error, %Error{code: "IDENTITY_VALUE", fields: ["limits.perTransactionMax"]}} =
             AgentMandates.create_confirmation_challenge(
               client,
               Map.put(confirmation_mandate(), :limits, %{
                 perTransactionMax: "300000",
                 totalMax: "200000",
                 currency: "TRY"
               })
             )

    assert {:error, %Error{code: "IDENTITY_VALUE", fields: ["confirmation.challengeId"]}} =
             AgentMandates.create(
               client,
               Map.put(confirmation_mandate(), :confirmation, %{
                 @confirmation
                 | "challengeId" => "1"
               })
             )

    refute_received {:request, _}

    refusing =
      start_client(fn _ ->
        {400,
         ~s({"code":"identity.agent_mandate.confirmation_invalid","message":"refused","details":{"reason":"signature_invalid"}})}
      end)

    assert {:error,
            %Error{kind: :api, status: 400, code: "identity.agent_mandate.confirmation_invalid"}} =
             AgentMandates.create(
               refusing,
               Map.put(confirmation_mandate(), :confirmation, @confirmation)
             )
  end

  test "list the reservations of a mandate" do
    row = %{
      "id" => @reservation_id,
      "status" => "reserved",
      "releaseReason" => nil,
      "action" => "transfer.fast",
      "amount" => "12500",
      "currency" => "TRY",
      "confirmationRequired" => true,
      "userConfirmed" => false
    }

    client =
      start_client(fn _ ->
        {200,
         Jason.encode!(%{
           "success" => true,
           "data" => [row],
           "pageInfo" => %{"hasMore" => true, "nextCursor" => "cur_test_3", "totalCount" => nil}
         })}
      end)

    assert {:ok, %Page{items: [^row], next_cursor: "cur_test_3", has_more: true}} =
             AgentMandates.list_reservations(client, @mandate_id, limit: 10, status: "reserved")

    request = sent()
    assert request.method == "GET"
    assert request.path == "#{@mandates}/#{@mandate_id}/reservations?limit=10&status=reserved"

    cases = [
      {fn -> AgentMandates.list_reservations(client, "mandate-1") end, "IDENTITY_VALUE",
       "mandateId"},
      {fn -> AgentMandates.list_reservations(client, @mandate_id, status: "rejected") end,
       "IDENTITY_FILTER", "status"},
      {fn -> AgentMandates.list_reservations(client, @mandate_id, limit: 0) end,
       "IDENTITY_FILTER", "limit"},
      {fn ->
         AgentMandates.list_reservations(client, @mandate_id, cursor: String.duplicate("c", 513))
       end, "IDENTITY_FILTER", "cursor"},
      {fn -> AgentMandates.list_reservations(client, @mandate_id, reservationId: "x") end,
       "IDENTITY_FILTER", "reservationId"}
    ]

    for {call, code, field} <- cases do
      assert {:error, %Error{kind: :invalid, code: ^code, fields: [^field]}} = call.(),
             "#{code} #{field}"
    end

    refute_received {:request, _}

    for {status, reply} <- [
          {404, ~s({"success":false,"code":"identity.agent_mandate.not_found"})},
          {200,
           ~s({"success":false,"code":"identity.agent_mandate.not_found","meta":{"statusCode":404}})}
        ] do
      refusing = start_client(fn _ -> {status, reply} end)

      assert {:error, %Error{kind: :api, status: 404, code: "identity.agent_mandate.not_found"}} =
               AgentMandates.list_reservations(refusing, @mandate_id)
    end
  end

  test "verification records and the agent policy" do
    record = %{
      "verificationId" => @verification_id,
      "classification" => "verified_agent",
      "bodyBound" => true,
      "recommendation" => nil
    }

    policy = %{
      "policy" => %{
        "preset" => "observe",
        "version" => 3,
        "changedBy" => "user_1",
        "changedAt" => "2026-12-08T09:00:00.000Z"
      },
      "history" => []
    }

    client =
      start_client(fn request ->
        cond do
          String.starts_with?(request.path, "/api/v1/identity/agents/verifications?") ->
            {200,
             Jason.encode!(%{
               "success" => true,
               "data" => [record],
               "pageInfo" => %{"hasMore" => false, "nextCursor" => nil}
             })}

          request.path == "/api/v1/identity/agents/policy" ->
            {200, envelope(policy)}

          true ->
            {200, envelope(record)}
        end
      end)

    assert {:ok, %Page{items: [^record], has_more: false}} =
             Agents.list_verifications(client,
               limit: 5,
               classification: "verified_agent",
               mandateId: @mandate_id,
               action: "transfer.fast",
               recommendation: "deny",
               createdFrom: ~U[2026-12-01 00:00:00Z],
               createdTo: "2026-12-08T23:59:59Z"
             )

    request = sent()
    assert request.method == "GET"
    [path, query] = String.split(request.path, "?")
    assert path == "/api/v1/identity/agents/verifications"

    assert URI.decode_query(query) == %{
             "limit" => "5",
             "classification" => "verified_agent",
             "mandateId" => @mandate_id,
             "action" => "transfer.fast",
             "recommendation" => "deny",
             "createdFrom" => "2026-12-01T00:00:00Z",
             "createdTo" => "2026-12-08T23:59:59Z"
           }

    assert {:ok, %{"verificationId" => @verification_id}} =
             Agents.get_verification(client, @verification_id)

    request = sent()

    assert {request.method, request.path} ==
             {"GET", "/api/v1/identity/agents/verifications/#{@verification_id}"}

    assert {:ok, %{"policy" => %{"preset" => "observe"}}} = Agents.get_policy(client)
    request = sent()
    assert {request.method, request.path} == {"GET", "/api/v1/identity/agents/policy"}

    cases = [
      {fn -> Agents.get_verification(client, "agv_XYZ") end, "IDENTITY_VALUE", "verificationId"},
      {fn -> Agents.list_verifications(client, classification: "human") end, "IDENTITY_FILTER",
       "classification"},
      {fn -> Agents.list_verifications(client, recommendation: "review") end, "IDENTITY_FILTER",
       "recommendation"},
      {fn -> Agents.list_verifications(client, mandateId: "mandate-1") end, "IDENTITY_FILTER",
       "mandateId"},
      {fn -> Agents.list_verifications(client, action: "Transfer") end, "IDENTITY_FILTER",
       "action"},
      {fn -> Agents.list_verifications(client, createdFrom: "yesterday") end, "IDENTITY_FILTER",
       "createdFrom"},
      {fn -> Agents.list_verifications(client, limit: 101) end, "IDENTITY_FILTER", "limit"},
      {fn -> Agents.list_verifications(client, subjectRef: "customer-test-42") end,
       "IDENTITY_FILTER", "subjectRef"}
    ]

    for {call, code, field} <- cases do
      assert {:error, %Error{kind: :invalid, code: ^code, fields: [^field]}} = call.(),
             "#{code} #{field}"
    end

    refute_received {:request, _}

    for {status, reply} <- [
          {404, ~s({"success":false,"code":"identity.agent_verification.not_found"})},
          {200,
           ~s({"success":false,"code":"identity.agent_verification.not_found","meta":{"statusCode":404}})}
        ] do
      refusing = start_client(fn _ -> {status, reply} end)

      assert {:error,
              %Error{kind: :api, status: 404, code: "identity.agent_verification.not_found"}} =
               Agents.get_verification(refusing, @verification_id)
    end
  end

  test "confirmation keys: register, list and revoke" do
    client =
      start_client(fn request ->
        cond do
          String.ends_with?(request.path, "/query") ->
            {200,
             Jason.encode!(%{
               "success" => true,
               "data" => [key_view("active")],
               "pageInfo" => %{"hasMore" => true, "nextCursor" => "cur_key_2"}
             })}

          String.ends_with?(request.path, "/revoke") ->
            {200, envelope(key_view("revoked"))}

          true ->
            {200, envelope(key_view("active"))}
        end
      end)

    assert {:ok, %{"id" => @key_id}} = AgentConfirmationKeys.register(client, key_request())
    request = sent()
    assert {request.method, request.path} == {"POST", @keys}

    assert body(request) == %{
             "subject" => %{"type" => "account", "id" => "customer-test-42"},
             "credentialId" => "Y3JlZC10ZXN0LTAx",
             "publicKey" => @public_key,
             "algorithm" => "ES256",
             "rpId" => "shop.example.com"
           }

    assert {:ok, %Page{items: [%{"id" => @key_id}], next_cursor: "cur_key_2"}} =
             AgentConfirmationKeys.list(client,
               subject: %{type: "account", id: "customer-test-42"},
               status: "active",
               limit: 1
             )

    request = sent()
    assert {request.method, request.path} == {"POST", "#{@keys}/query"}

    assert body(request) == %{
             "subject" => %{"type" => "account", "id" => "customer-test-42"},
             "status" => "active",
             "limit" => 1
           }

    assert {:ok, %{"status" => "revoked"}} = AgentConfirmationKeys.revoke(client, @key_id)
    request = sent()
    assert {request.method, request.path} == {"POST", "#{@keys}/#{@key_id}/revoke"}

    cases = [
      {%{subject: %{type: "email", id: "x"}}, "IDENTITY_VALUE", "subject.type"},
      {%{subject: %{type: "account"}}, "IDENTITY_REQUIRED", "subject.id"},
      {%{subject: %{type: "account", id: " customer-test-42"}}, "IDENTITY_VALUE", "subject.id"},
      {%{credentialId: "Y3Jl+ZA=="}, "IDENTITY_VALUE", "credentialId"},
      {%{credentialId: String.duplicate("a", 1365)}, "IDENTITY_VALUE", "credentialId"},
      {%{publicKey: Map.put(@public_key, "d", "cHJpdmF0ZQ")}, "IDENTITY_FIELD", "publicKey.d"},
      {%{publicKey: %{@public_key | "kty" => "oct"}}, "IDENTITY_VALUE", "publicKey.kty"},
      {%{publicKey: %{@public_key | "crv" => "P-384"}}, "IDENTITY_VALUE", "publicKey.crv"},
      {%{publicKey: %{@public_key | "x" => String.duplicate("a", 701)}}, "IDENTITY_VALUE",
       "publicKey.x"},
      {%{publicKey: Map.put(@public_key, "use", "enc")}, "IDENTITY_VALUE", "publicKey.use"},
      {%{algorithm: "PS256"}, "IDENTITY_VALUE", "algorithm"},
      {%{rpId: String.duplicate("a", 254)}, "IDENTITY_VALUE", "rpId"},
      {%{rpId: nil}, "IDENTITY_REQUIRED", "rpId"},
      {%{merchantId: "m_1"}, "IDENTITY_FIELD", "merchantId"}
    ]

    for {change, code, field} <- cases do
      assert {:error, %Error{kind: :invalid, code: ^code, fields: [^field]}} =
               AgentConfirmationKeys.register(client, key_request(change)),
             "#{code} #{field}"
    end

    assert {:error, %Error{code: "IDENTITY_VALUE", fields: ["subject"]}} =
             AgentConfirmationKeys.list(client, status: "active")

    assert {:error, %Error{code: "IDENTITY_VALUE", fields: ["status"]}} =
             AgentConfirmationKeys.list(client,
               subject: %{type: "account", id: "c-1"},
               status: "expired"
             )

    assert {:error, %Error{code: "IDENTITY_VALUE", fields: ["limit"]}} =
             AgentConfirmationKeys.list(client, subject: %{type: "account", id: "c-1"}, limit: 0)

    assert {:error, %Error{code: "IDENTITY_VALUE", fields: ["keyId"]}} =
             AgentConfirmationKeys.revoke(client, "key-1")

    refute_received {:request, _}

    for {status, reply} <- [
          {404, ~s({"success":false,"code":"identity.agent_confirmation_key.not_found"})},
          {200,
           ~s({"success":false,"code":"identity.agent_confirmation_key.not_found","meta":{"statusCode":404}})}
        ] do
      refusing = start_client(fn _ -> {status, reply} end)

      assert {:error,
              %Error{kind: :api, status: 404, code: "identity.agent_confirmation_key.not_found"}} =
               AgentConfirmationKeys.revoke(refusing, @key_id)
    end
  end

  test "confirmation, policy and body-digest value sets and routes" do
    assert Values.agent_recommendation_decisions() == ~w(allow deny require_confirmation)
    assert Values.agent_policy_presets() == ~w(strict balanced observe)
    assert Values.agent_confirmation_algorithms() == ~w(ES256 RS256 EdDSA)
    assert Values.agent_confirmation_key_statuses() == ~w(active revoked)
    assert Values.agent_content_digest_algorithms() == ~w(sha-256 sha-512)
    assert length(Values.agent_confirmation_reason_codes()) == 17
    assert length(Values.agent_content_digest_reason_codes()) == 7
    assert length(Values.agent_recommendation_reason_codes()) == 9
    assert Enum.at(Values.agent_mandate_reason_codes(), 25) == "confirmation_required"

    assert Enum.slice(Values.agent_reservation_outcomes(), 7, 3) ==
             ~w(confirmation_required confirmation_invalid confirmed)

    assert "confirmation" in Values.agent_reservation_commit_fields()
    assert "confirmation" in Values.agent_mandate_create_fields()

    assert Keyword.fetch!(Values.agent_error_codes(), :verification_not_found) ==
             "identity.agent_verification.not_found"

    assert length(Values.agent_error_codes()) == 49
    assert Enum.take(Values.agent_http_signature_fields(), -2) == ~w(contentDigest bodyDigest)

    assert Values.agent_confirmation_fields() ==
             ~w(type challengeId credentialId clientDataJSON authenticatorData signature)

    assert Values.agent_confirmation_key_register_fields() ==
             ~w(subject credentialId publicKey algorithm rpId)

    assert Values.agent_confirmation_key_public_key_fields() == ~w(kty crv x y n e alg use kid)

    for {name, method, path} <- [
          {"registerAgentConfirmationKey", "POST", @keys},
          {"listAgentConfirmationKeys", "POST", "#{@keys}/query"},
          {"revokeAgentConfirmationKey", "POST", "#{@keys}/:keyId/revoke"},
          {"createAgentMandateConfirmationChallenge", "POST",
           "#{@mandates}/confirmation-challenges"},
          {"listAgentMandateReservations", "GET", "#{@mandates}/:mandateId/reservations"},
          {"createAgentReservationConfirmationChallenge", "POST",
           "#{@reservations}/:reservationId/confirmation-challenge"},
          {"listAgentVerifications", "GET", "/api/v1/identity/agents/verifications"},
          {"getAgentVerification", "GET",
           "/api/v1/identity/agents/verifications/:verificationId"},
          {"getAgentPolicy", "GET", "/api/v1/identity/agents/policy"}
        ] do
      route = Values.route(name)
      assert {route.method, route.path, route.idempotency_key} == {method, path, "none"}, name
    end
  end

  test "confirm a held amount; an already confirmed hold is applied false; commit needs no assertion" do
    confirmed = Map.merge(step("confirmed", true, "reserved"), %{"userConfirmed" => true})

    client =
      start_client(fn request ->
        cond do
          String.ends_with?(request.path, "/commit") ->
            {200, envelope(Map.put(step("committed", true, "committed"), "userConfirmed", true))}

          request.body =~ "confirm-test-0002" ->
            {200, envelope(Map.put(confirmed, "applied", false))}

          true ->
            {200, envelope(confirmed)}
        end
      end)

    assert {:ok,
            %{
              "outcome" => "confirmed",
              "applied" => true,
              "reservationStatus" => "reserved",
              "userConfirmed" => true
            }} =
             Agents.confirm_reservation(client, @reservation_id,
               confirmation: @confirmation,
               idempotencyKey: "confirm-test-0001"
             )

    request = sent()

    assert {request.method, request.path} ==
             {"POST", "#{@reservations}/#{@reservation_id}/confirm"}

    refute Map.has_key?(request.headers, "idempotency-key")

    assert body(request) == %{
             "confirmation" => @confirmation,
             "idempotencyKey" => "confirm-test-0001"
           }

    assert {:ok, %{"outcome" => "confirmed", "applied" => false, "userConfirmed" => true}} =
             Agents.confirm_reservation(client, @reservation_id, %{
               confirmation: @confirmation,
               idempotencyKey: "confirm-test-0002"
             })

    _ = sent()

    assert {:ok, %{"outcome" => "committed"}} =
             Agents.commit_reservation(client, @reservation_id,
               amount: "12500",
               idempotencyKey: "commit-test-0201"
             )

    assert body(sent()) == %{"amount" => "12500", "idempotencyKey" => "commit-test-0201"}

    cases = [
      {[idempotencyKey: "confirm-test-0003"], "IDENTITY_REQUIRED", "confirmation"},
      {[confirmation: @confirmation], "IDENTITY_REQUIRED", "idempotencyKey"},
      {[confirmation: @confirmation, idempotencyKey: "short"], "IDENTITY_VALUE",
       "idempotencyKey"},
      {[confirmation: %{@confirmation | "signature" => nil}, idempotencyKey: "confirm-test-0004"],
       "IDENTITY_REQUIRED", "confirmation.signature"},
      {[
         confirmation: %{@confirmation | "type" => "passkey"},
         idempotencyKey: "confirm-test-0005"
       ], "IDENTITY_VALUE", "confirmation.type"},
      {[confirmation: @confirmation, idempotencyKey: "confirm-test-0006", amount: "12500"],
       "IDENTITY_FIELD", "amount"}
    ]

    for {request, code, field} <- cases do
      assert {:error, %Error{kind: :invalid, code: ^code, fields: [^field]}} =
               Agents.confirm_reservation(client, @reservation_id, request),
             "#{code} #{field}"
    end

    assert {:error, %Error{code: "IDENTITY_VALUE", fields: ["reservationId"]}} =
             Agents.confirm_reservation(client, "reservation-1",
               confirmation: @confirmation,
               idempotencyKey: "confirm-test-0007"
             )

    refute_received {:request, _}

    for {status, reply} <- [
          {404, ~s({"success":false,"code":"identity.agent_mandate.reservation_not_found"})},
          {200,
           ~s({"success":false,"code":"identity.agent_mandate.reservation_not_found","meta":{"statusCode":404}})}
        ] do
      refusing = start_client(fn _ -> {status, reply} end)

      assert {:error,
              %Error{
                kind: :api,
                status: 404,
                code: "identity.agent_mandate.reservation_not_found"
              }} =
               Agents.confirm_reservation(refusing, @reservation_id,
                 confirmation: @confirmation,
                 idempotencyKey: "confirm-test-0008"
               )
    end

    route = Values.route("confirmAgentReservation")

    assert {route.method, route.path, route.required, route.idempotency_key} ==
             {"POST", "#{@reservations}/:reservationId/confirm", ~w(confirmation idempotencyKey),
              "none"}

    assert Values.agent_reservation_confirm_fields() == ~w(confirmation idempotencyKey)
  end
end
