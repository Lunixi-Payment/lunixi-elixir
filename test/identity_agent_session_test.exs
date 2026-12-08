defmodule Lunixi.IdentityAgentSessionTest do
  # Contract source: api-gateway `identity-agent.controller.ts` (the five
  # session routes), `identity-agent-mandate.controller.ts` (GET :id/sessions),
  # `dtos/agent-session.dto.ts`, `dtos/verify-agent.dto.ts` (sessionToken),
  # `dtos/query-agent-verification.dto.ts` (sessionId); identity-service
  # `interfaces/agent-session.interface.ts`. Every id, token and reference here
  # is made up.
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Page, TestTLS}
  alias Lunixi.Identity.{AgentMandates, Agents, Values}

  @mandate_id "3b2e8f4a-1c5d-4e7f-9a0b-c1d2e3f4a5b6"
  @session_id "5d6e7f80-9a1b-4c2d-8e3f-405162738495"
  @token "ags_TESTtokenTESTtokenTESTtokenTESTtokenTESTtok"
  @sessions "/api/v1/identity/agents/sessions"

  @signature %{
    signature: "sig1=:ZmFrZS1zaWduYXR1cmU=:",
    signatureInput: ~s|sig1=("@method" "@authority" "@path");created=1765180800;nonce="n-test-1"|,
    signatureAgent: ~s("https://agent.example"),
    method: "post",
    authority: "shop.example.com",
    path: "/mcp"
  }

  @login %{
    agentProof: %{httpSignature: @signature},
    surface: "mcp",
    mandateId: @mandate_id,
    subjectRef: "customer-test-42",
    idempotencyKey: "login-test-0001"
  }

  defp view(status) do
    %{
      "id" => @session_id,
      "mandateId" => @mandate_id,
      "status" => status,
      "endReason" => if(status == "ended", do: "logout"),
      "agent" => %{"issuerId" => "agent.example", "keyId" => "kid-test"},
      "createdAt" => "2026-12-08T10:00:00.000Z",
      "expiresAt" => "2026-12-08T10:15:00.000Z",
      "idleExpiresAt" => nil,
      "lastSeenAt" => nil,
      "endedAt" => nil,
      "endedBy" => nil,
      "verificationId" => "agv_0123456789abcdef0123456789abcdef",
      "subjectErased" => false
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

  # Answers in order: the n-th call gets the n-th answer (the last one repeats).
  defp queue(answers) do
    {:ok, agent} = Agent.start_link(fn -> answers end)

    fn _request ->
      Agent.get_and_update(agent, fn
        [last] -> {last, [last]}
        [next | rest] -> {next, rest}
      end)
    end
  end

  defp sent do
    assert_received {:request, request}
    request
  end

  defp body(request), do: Jason.decode!(request.body)

  test "session route rows and value sets" do
    assert Regex.match?(~r/\Aags_[A-Za-z0-9_-]{43}\z/, @token)

    for {name, method, path} <- [
          {"openAgentSession", "POST", @sessions},
          {"introspectAgentSession", "POST", "#{@sessions}/introspect"},
          {"refreshAgentSession", "POST", "#{@sessions}/:sessionId/refresh"},
          {"endAgentSession", "POST", "#{@sessions}/:sessionId/end"},
          {"listAgentMandateSessions", "GET",
           "/api/v1/identity/agent-mandates/:mandateId/sessions"}
        ] do
      route = Values.route(name)
      assert {route.method, route.path, route.idempotency_key} == {method, path, "none"}, name
    end

    assert Values.route("openAgentSession").required ==
             ~w(agentProof surface mandateId subjectRef idempotencyKey)

    assert Values.route("openAgentSession").optional == ~w(ttlSeconds idleTimeoutSeconds context)
    assert Values.route("introspectAgentSession").required == ~w(sessionToken)
    assert Values.route("refreshAgentSession").optional == ~w(ttlSeconds)
    assert Values.route("endAgentSession").optional == ~w(endReason)
    assert "sessionToken" in Values.route("verifyAgent").optional
    assert "sessionId" in Values.route("listAgentVerifications").query
    assert Enum.at(Values.agent_verify_fields(), 13) == "sessionToken"

    assert Values.agent_session_open_fields() ==
             ~w(agentProof surface mandateId subjectRef idempotencyKey ttlSeconds idleTimeoutSeconds context)

    assert Values.agent_session_introspect_fields() == ~w(sessionToken agentProof)
    assert Values.agent_session_open_context_fields() == ~w(toolName)

    assert Values.agent_error_codes() |> Keyword.values() |> Enum.slice(29, 7) ==
             ~w(identity.agent_session.invalid_input identity.agent_session.invalid_payload identity.agent_session.invalid_token identity.agent_session.not_found identity.agent_session.unavailable identity.agent_session.invalid_cursor identity.agent_session.invalid_status_filter)

    assert Keyword.fetch!(Values.agent_error_codes(), :session_not_found) ==
             "identity.agent_session.not_found"

    assert Values.agent_session_refresh_fields() == ~w(idempotencyKey ttlSeconds)
    assert Values.agent_session_end_fields() == ~w(endReason)
    assert Values.agent_session_statuses() == ~w(active ended expired)
    assert Values.agent_session_lookup_statuses() == ~w(active ended expired not_found)

    assert Values.agent_session_end_reasons() ==
             ~w(logout mandate_revoked subject_erased expired idle_timeout ended_by_merchant)

    assert Values.agent_session_requested_end_reasons() == ~w(logout ended_by_merchant)

    assert Values.agent_session_bindings() ==
             ~w(matched issuer_mismatch key_mismatch proof_failed proof_missing)

    assert Enum.slice(Values.agent_consumption_skip_reasons(), 5, 4) ==
             ~w(session_not_active session_binding_mismatch session_limit catalog_version_unsupported)

    assert Enum.slice(Values.agent_recommendation_reason_codes(), 5, 2) ==
             ~w(session_not_active session_binding_mismatch)

    assert Values.agent_action_catalog_version() == 2
    assert List.last(Values.agent_action_families()) == "auth"

    assert Enum.drop(Values.agent_actions(), 70) ==
             ~w(auth.login auth.token_refresh auth.logout auth.signup auth.password_reset auth.session_list)

    assert List.last(Values.agent_action_natures()) == "access"
  end

  test "open a session: the token comes once, a replay has none, a refusal is an answer" do
    client =
      start_client(
        queue([
          {200,
           envelope(%{
             "verificationId" => "agv_0123456789abcdef0123456789abcdef",
             "replayed" => false,
             "session" => %{
               "opened" => true,
               "id" => @session_id,
               "mandateId" => @mandate_id,
               "token" => @token,
               "tokenReturned" => true,
               "expiresAt" => "2026-12-08T10:15:00.000Z",
               "idleExpiresAt" => "2026-12-08T10:05:00.000Z"
             }
           })},
          {200,
           envelope(%{
             "replayed" => true,
             "session" => %{
               "opened" => true,
               "id" => @session_id,
               "mandateId" => @mandate_id,
               "tokenReturned" => false,
               "expiresAt" => "2026-12-08T10:15:00.000Z",
               "idleExpiresAt" => nil
             }
           })},
          {200,
           envelope(%{
             "replayed" => false,
             "session" => %{"opened" => false, "reason" => "catalog_version_unsupported"}
           })}
        ])
      )

    request =
      Map.merge(@login, %{ttlSeconds: 900, idleTimeoutSeconds: 300, context: %{toolName: "login"}})

    assert {:ok, %{"session" => %{"opened" => true, "token" => @token, "tokenReturned" => true}}} =
             Agents.open_session(client, request)

    first = sent()
    assert first.method == "POST"
    assert first.path == @sessions
    refute Map.has_key?(first.headers, "idempotency-key")

    assert %{
             "agentProof" => %{"httpSignature" => %{"method" => "POST"}},
             "surface" => "mcp",
             "mandateId" => @mandate_id,
             "subjectRef" => "customer-test-42",
             "idempotencyKey" => "login-test-0001",
             "ttlSeconds" => 900,
             "idleTimeoutSeconds" => 300,
             "context" => %{"toolName" => "login"}
           } = body(first)

    assert {:ok, %{"replayed" => true, "session" => %{"tokenReturned" => false} = session}} =
             Agents.open_session(client, @login)

    refute Map.has_key?(session, "token")

    assert Map.keys(body(sent())) |> Enum.sort() ==
             ~w(agentProof idempotencyKey mandateId subjectRef surface)

    assert {:ok, %{"session" => %{"opened" => false, "reason" => "catalog_version_unsupported"}}} =
             Agents.open_session(client, Enum.to_list(@login))
  end

  test "open_session refuses a bad request before sending, naming the field" do
    client = start_client(fn _ -> {200, envelope(%{})} end)

    cases = [
      {%{surface: "web"}, "IDENTITY_VALUE", "surface"},
      {%{mandateId: nil}, "IDENTITY_REQUIRED", "mandateId"},
      {%{mandateId: "42"}, "IDENTITY_VALUE", "mandateId"},
      {%{subjectRef: nil}, "IDENTITY_REQUIRED", "subjectRef"},
      {%{subjectRef: " customer-test-42"}, "IDENTITY_VALUE", "subjectRef"},
      {%{idempotencyKey: "short"}, "IDENTITY_VALUE", "idempotencyKey"},
      {%{ttlSeconds: 59}, "IDENTITY_VALUE", "ttlSeconds"},
      {%{ttlSeconds: 86_401}, "IDENTITY_VALUE", "ttlSeconds"},
      {%{idleTimeoutSeconds: 3_601}, "IDENTITY_VALUE", "idleTimeoutSeconds"},
      {%{context: %{toolName: "log in"}}, "IDENTITY_VALUE", "context.toolName"},
      {%{context: %{productContext: "kyc"}}, "IDENTITY_FIELD", "context.productContext"},
      {%{amount: "100"}, "IDENTITY_FIELD", "amount"}
    ]

    for {change, code, field} <- cases do
      assert {:error, %Error{kind: :invalid, code: ^code, fields: [^field]}} =
               Agents.open_session(client, Map.merge(@login, change)),
             "#{code} #{field}"
    end

    assert {:error, %Error{code: "IDENTITY_REQUEST"}} = Agents.open_session(client, "x")
    refute_received {:request, _}
  end

  test "introspect a session: the token travels in the body only" do
    client =
      start_client(
        queue([
          {200,
           envelope(%{
             "session" => %{
               "status" => "active",
               "id" => @session_id,
               "mandateId" => @mandate_id,
               "expiresAt" => "2026-12-08T10:15:00.000Z",
               "idleExpiresAt" => nil,
               "binding" => "matched"
             },
             "checkedAt" => "2026-12-08T10:01:00.000Z"
           })},
          {200,
           envelope(%{
             "session" => %{"status" => "not_found"},
             "checkedAt" => "2026-12-08T10:01:00.000Z"
           })}
        ])
      )

    assert {:ok, %{"session" => %{"status" => "active", "binding" => "matched"}}} =
             Agents.introspect_session(client, %{
               sessionToken: @token,
               agentProof: %{httpSignature: @signature}
             })

    request = sent()
    assert request.path == "#{@sessions}/introspect"
    refute request.path =~ "ags_"
    assert %{"sessionToken" => @token, "agentProof" => %{"httpSignature" => _}} = body(request)

    assert {:ok, %{"session" => %{"status" => "not_found"}}} =
             Agents.introspect_session(client, sessionToken: @token)

    assert body(sent()) == %{"sessionToken" => @token}

    for token <- [
          "agt_" <> binary_part(@token, 4, 43),
          binary_part(@token, 0, 46),
          @token <> "A",
          binary_part(@token, 0, 46) <> "="
        ] do
      assert {:error,
              %Error{kind: :invalid, code: "IDENTITY_VALUE", fields: ["sessionToken"]} = error} =
               Agents.introspect_session(client, %{sessionToken: token})

      refute inspect(error) =~ token
    end

    assert {:error, %Error{code: "IDENTITY_REQUIRED", fields: ["sessionToken"]}} =
             Agents.introspect_session(client, %{})

    refute_received {:request, _}
  end

  test "refresh and end a session; a session that is not found is an API error" do
    client =
      start_client(
        queue([
          {200,
           envelope(%{"refreshed" => true, "replayed" => false, "session" => view("active")})},
          {200,
           envelope(%{
             "refreshed" => false,
             "replayed" => false,
             "reason" => "session_not_active",
             "session" => view("expired")
           })},
          {200, envelope(%{"ended" => true, "session" => view("ended")})},
          {200, envelope(%{"ended" => false, "session" => view("ended")})}
        ])
      )

    assert {:ok, %{"refreshed" => true}} =
             Agents.refresh_session(client, @session_id, %{
               idempotencyKey: "refresh-test-0001",
               ttlSeconds: 1800
             })

    request = sent()
    assert request.path == "#{@sessions}/#{@session_id}/refresh"
    assert body(request) == %{"idempotencyKey" => "refresh-test-0001", "ttlSeconds" => 1800}

    assert {:ok, %{"refreshed" => false, "reason" => "session_not_active"}} =
             Agents.refresh_session(client, @session_id, idempotencyKey: "refresh-test-0002")

    assert body(sent()) == %{"idempotencyKey" => "refresh-test-0002"}

    assert {:ok, %{"ended" => true, "session" => %{"endReason" => "logout"}}} =
             Agents.end_session(client, @session_id, %{endReason: "ended_by_merchant"})

    request = sent()
    assert request.path == "#{@sessions}/#{@session_id}/end"
    assert body(request) == %{"endReason" => "ended_by_merchant"}

    assert {:ok, %{"ended" => false}} = Agents.end_session(client, @session_id)
    assert body(sent()) == %{}

    for {call, code, field} <- [
          {fn -> Agents.refresh_session(client, "42", idempotencyKey: "refresh-test-0003") end,
           "IDENTITY_VALUE", "sessionId"},
          {fn -> Agents.refresh_session(client, @session_id, %{}) end, "IDENTITY_REQUIRED",
           "idempotencyKey"},
          {fn ->
             Agents.refresh_session(client, @session_id,
               idempotencyKey: "refresh-test-0004",
               ttlSeconds: 30
             )
           end, "IDENTITY_VALUE", "ttlSeconds"},
          {fn -> Agents.end_session(client, "42") end, "IDENTITY_VALUE", "sessionId"},
          {fn -> Agents.end_session(client, @session_id, endReason: "expired") end,
           "IDENTITY_VALUE", "endReason"}
        ] do
      assert {:error, %Error{kind: :invalid, code: ^code, fields: [^field]}} = call.(),
             "#{code} #{field}"
    end

    refute_received {:request, _}

    missing =
      start_client(fn _ ->
        {404,
         ~s({"success":false,"code":"identity.agent_session.not_found","message":"Agent session not found."})}
      end)

    assert {:error, %Error{kind: :api, status: 404, code: "identity.agent_session.not_found"}} =
             Agents.end_session(missing, @session_id)
  end

  test "list the sessions of a mandate" do
    client =
      start_client(fn _ ->
        {200,
         Jason.encode!(%{
           "success" => true,
           "data" => [view("active")],
           "pageInfo" => %{"hasMore" => true, "nextCursor" => "cur_test_9", "totalCount" => nil}
         })}
      end)

    assert {:ok,
            %Page{items: [%{"id" => @session_id}], next_cursor: "cur_test_9", has_more: true}} =
             AgentMandates.list_sessions(client, @mandate_id, limit: 10, status: "active")

    assert sent().path ==
             "/api/v1/identity/agent-mandates/#{@mandate_id}/sessions?limit=10&status=active"

    assert {:error, %Error{kind: :invalid, code: "IDENTITY_FILTER", fields: ["status"]}} =
             AgentMandates.list_sessions(client, @mandate_id, status: "not_found")

    assert {:error, %Error{kind: :invalid, code: "IDENTITY_FILTER", fields: ["limit"]}} =
             AgentMandates.list_sessions(client, @mandate_id, limit: 101)

    assert {:error, %Error{kind: :invalid, fields: ["mandateId"]}} =
             AgentMandates.list_sessions(client, "42")

    refute_received {:request, _}
  end

  test "verify carries the session token; records filter by session" do
    client =
      start_client(
        queue([
          {200,
           envelope(%{
             "verificationId" => "agv_0123456789abcdef0123456789abcdef",
             "replayed" => false,
             "session" => %{"status" => "active", "binding" => "key_mismatch"}
           })},
          {200,
           Jason.encode!(%{
             "success" => true,
             "data" => [
               %{
                 "verificationId" => "agv_0123456789abcdef0123456789abcdef",
                 "sessionId" => @session_id
               }
             ],
             "pageInfo" => %{"hasMore" => false, "nextCursor" => nil}
           })}
        ])
      )

    request = %{
      agentProof: %{httpSignature: @signature},
      surface: "mcp",
      idempotencyKey: "verify-session-0001",
      mandateId: @mandate_id,
      action: "account.balance_read",
      subjectRef: "customer-test-42",
      sessionToken: @token
    }

    assert {:ok, %{"session" => %{"status" => "active", "binding" => "key_mismatch"}}} =
             Agents.verify(client, request)

    assert %{"sessionToken" => @token} = body(sent())

    assert {:ok, %Page{items: [%{"sessionId" => @session_id}]}} =
             Agents.list_verifications(client, sessionId: @session_id)

    assert sent().path == "/api/v1/identity/agents/verifications?sessionId=#{@session_id}"

    assert {:error,
            %Error{kind: :invalid, code: "IDENTITY_VALUE", fields: ["sessionToken"]} = error} =
             Agents.verify(client, %{request | sessionToken: "ags_short"})

    refute inspect(error) =~ "ags_short"

    assert {:error, %Error{kind: :invalid, code: "IDENTITY_FILTER", fields: ["sessionId"]}} =
             Agents.list_verifications(client, sessionId: "42")

    refute_received {:request, _}
  end
end
