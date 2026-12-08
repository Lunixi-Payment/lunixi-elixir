defmodule Lunixi.IdentityAgentControlsTest do
  # Agent controls: emergency stop and bulk revoke (P18), delegation chains
  # (P20), trust layers and history (P19), endpoint domains (K11), the shared
  # publisher directory (P21) and mandates that move no money.
  #
  # Contract source: api-gateway `identity-agent-mandate.controller.ts`
  # (revoke-all, :id/chain, :id/delegations), `identity-agent.controller.ts`
  # (policy/emergency-stop, issuers/:issuerId/history, endpoint-domains,
  # publisher-directory), `dtos/create-agent-mandate.dto.ts`,
  # `agent-policy.dto.ts`, `agent-registry.dto.ts`, `verify-agent.dto.ts`
  # (include); identity-service `agent-endpoint-domain.policy.ts`. Every id,
  # reference and domain here is made up.
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, TestTLS}
  alias Lunixi.Identity.{AgentMandates, AgentRequest, Agents, Values}

  @mandate_id "3b2e8f4a-1c5d-4e7f-9a0b-c1d2e3f4a5b6"
  @child_id "9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d"
  @domain_id "1f2e3d4c-5b6a-4978-8a9b-0c1d2e3f4a5b"
  @agents "/api/v1/identity/agents"
  @mandates "/api/v1/identity/agent-mandates"

  @signature %{
    signature: "sig1=:ZmFrZS1zaWduYXR1cmU=:",
    signatureInput: ~s|sig1=("@method" "@authority" "@path");created=1765180800;nonce="n-test-1"|,
    signatureAgent: ~s("https://agent.example"),
    method: "post",
    authority: "shop.example.com",
    path: "/mcp"
  }

  @mandate %{
    subject: %{type: "account", id: "customer-test-42"},
    agent: %{issuerId: "agent.example"},
    limits: %{perTransactionMax: "50000", totalMax: "200000", currency: "TRY"},
    validUntil: "2027-01-08T00:00:00Z"
  }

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

  defp refused(result, code, fields) do
    assert {:error, %Error{kind: :invalid, code: ^code, fields: ^fields}} = result
  end

  test "control route rows and value sets" do
    for {name, method, path} <- [
          {"revokeAllAgentMandates", "POST", "#{@mandates}/revoke-all"},
          {"searchAgentMandates", "POST", "#{@mandates}/search"},
          {"createAgentMandateDelegation", "POST", "#{@mandates}/:mandateId/delegations"},
          {"getAgentMandateChain", "GET", "#{@mandates}/:mandateId/chain"},
          {"getAgentEmergencyStop", "GET", "#{@agents}/policy/emergency-stop"},
          {"setAgentEmergencyStop", "PUT", "#{@agents}/policy/emergency-stop"},
          {"getAgentIssuerHistory", "GET", "#{@agents}/issuers/:issuerId/history"},
          {"listAgentEndpointDomains", "GET", "#{@agents}/endpoint-domains"},
          {"addAgentEndpointDomain", "POST", "#{@agents}/endpoint-domains"},
          {"removeAgentEndpointDomain", "DELETE", "#{@agents}/endpoint-domains/:domainId"},
          {"listAgentPublisherDirectory", "GET", "#{@agents}/publisher-directory"},
          {"enableAgentPublisherDirectoryEntry", "POST",
           "#{@agents}/publisher-directory/:directoryId/enable"},
          {"disableAgentPublisherDirectoryEntry", "DELETE",
           "#{@agents}/publisher-directory/:directoryId"}
        ] do
      route = Values.route(name)
      assert {route.method, route.path, route.idempotency_key} == {method, path, "none"}, name
    end

    refute "limits" in Values.route("createAgentMandate").required
    assert "delegation" in Values.route("createAgentMandate").optional
    assert "parentMandateId" in Values.route("listAgentMandates").query
    assert Enum.at(Values.agent_verify_fields(), 14) == "include"

    assert Enum.drop(Values.agent_mandate_create_fields(), 11) ==
             ~w(integrity delegation confirmation)

    refute "confirmation" in Values.agent_delegation_create_fields()

    assert Enum.drop(Values.agent_mandate_reason_codes(), 27) ==
             ~w(agent_operations_suspended issuer_inactive parent_not_active amount_not_allowed)

    assert Enum.drop(Values.agent_reservation_outcomes(), 14) ==
             ~w(agent_operations_suspended issuer_inactive parent_not_active)

    assert Enum.at(Values.agent_consumption_skip_reasons(), 9) == "agent_operations_suspended"
    assert Enum.at(Values.agent_recommendation_reason_codes(), 8) == "agent_operations_suspended"
    assert Enum.at(Values.agent_reservation_release_reasons(), 3) == "mandate_revoked"
    assert Values.agent_verify_include_values() == ~w(trust agentHistory)
    assert Values.agent_trust_publisher_states() == ~w(verified unverified failed)
    assert length(Values.agent_endpoint_domain_rejections()) == 10
    assert Values.agent_revoke_all_batch_limit() == 500

    assert Values.agent_error_codes() |> Keyword.values() |> Enum.drop(36) ==
             ~w(identity.agent_mandate.delegation_refused identity.agent_policy.invalid_input identity.agent_history.invalid_input identity.agent_history.issuer_not_found) ++
               ~w(identity.agent_registry.invalid_input) ++
               ~w(identity.agent_endpoint_domain.invalid_input identity.agent_endpoint_domain.limit_reached identity.agent_endpoint_domain.not_found) ++
               ~w(identity.agent_publisher_directory.invalid_input identity.agent_publisher_directory.not_found identity.agent_publisher_directory.not_enabled) ++
               ~w(identity.agent_publisher_directory.entry_suspended identity.agent_publisher_directory.issuer_conflict)
  end

  test "revoke_all repeats while hasMore" do
    client =
      start_client(
        queue([
          {200,
           envelope(%{
             "selector" => "subject",
             "mandatesRevoked" => 500,
             "hasMore" => true,
             "batchLimit" => 500
           })},
          {200,
           envelope(%{
             "selector" => "subject",
             "mandatesRevoked" => 4,
             "hasMore" => false,
             "batchLimit" => 500
           })}
        ])
      )

    request = %{subjectRef: "customer-test-42", reason: "customer_request"}

    assert {:ok, %{"hasMore" => true, "mandatesRevoked" => 500}} =
             AgentMandates.revoke_all(client, request)

    first = sent()
    assert {:ok, %{"hasMore" => false}} = AgentMandates.revoke_all(client, request)
    second = sent()
    assert first.path == "#{@mandates}/revoke-all"
    assert body(first) == %{"subjectRef" => "customer-test-42", "reason" => "customer_request"}
    assert first.body == second.body

    refused(AgentMandates.revoke_all(client, %{}), "IDENTITY_REQUIRED", ["subjectRef", "issuerId"])

    refused(
      AgentMandates.revoke_all(client, %{
        subjectRef: "customer-test-42",
        issuerId: "agent.example"
      }),
      "IDENTITY_VALUE",
      ["subjectRef", "issuerId"]
    )

    refused(
      AgentMandates.revoke_all(client, %{subjectRef: " customer-test-42"}),
      "IDENTITY_VALUE",
      ["subjectRef"]
    )

    refused(AgentMandates.revoke_all(client, %{issuerId: "bad issuer"}), "IDENTITY_VALUE", [
      "issuerId"
    ])

    refute_received {:request, _}
  end

  test "search posts the customer id in the body and returns a page" do
    client =
      start_client(
        queue([
          {200,
           Jason.encode!(%{
             "success" => true,
             "data" => [%{"id" => @mandate_id, "status" => "active"}],
             "pageInfo" => %{"hasMore" => true, "nextCursor" => "cur_test_2"}
           })},
          {200,
           Jason.encode!(%{"success" => true, "data" => [], "pageInfo" => %{"hasMore" => false}})}
        ])
      )

    request = %{
      subjectRef: "customer-test-42",
      status: "active",
      issuerId: "agent.example",
      limit: 20,
      cursor: "cur_test_1"
    }

    assert {:ok,
            %Lunixi.Page{
              items: [%{"id" => @mandate_id}],
              has_more: true,
              next_cursor: "cur_test_2"
            }} =
             AgentMandates.search(client, request)

    first = sent()
    assert first.method == "POST"
    assert first.path == "#{@mandates}/search"
    refute String.contains?(first.path, "customer-test-42")

    assert body(first) == %{
             "subjectRef" => "customer-test-42",
             "status" => "active",
             "issuerId" => "agent.example",
             "limit" => 20,
             "cursor" => "cur_test_1"
           }

    assert {:ok, %Lunixi.Page{}} = AgentMandates.search(client, %{subjectRef: "customer-test-42"})
    assert body(sent()) == %{"subjectRef" => "customer-test-42"}
    assert Values.agent_mandate_search_fields() == ~w(subjectRef status issuerId limit cursor)

    refused(AgentMandates.search(client, %{}), "IDENTITY_REQUIRED", ["subjectRef"])

    refused(AgentMandates.search(client, %{subjectRef: " customer-test-42"}), "IDENTITY_VALUE", [
      "subjectRef"
    ])

    refused(
      AgentMandates.search(client, %{subjectRef: "customer-test-42", status: "paused"}),
      "IDENTITY_VALUE",
      [
        "status"
      ]
    )

    refused(
      AgentMandates.search(client, %{subjectRef: "customer-test-42", issuerId: "bad issuer"}),
      "IDENTITY_VALUE",
      ["issuerId"]
    )

    refused(
      AgentMandates.search(client, %{subjectRef: "customer-test-42", limit: 101}),
      "IDENTITY_VALUE",
      ["limit"]
    )

    refused(
      AgentMandates.search(client, %{subjectRef: "customer-test-42", parentMandateId: @mandate_id}),
      "IDENTITY_FIELD",
      ["parentMandateId"]
    )

    refute_received {:request, _}
  end

  test "emergency stop needs a reason to turn on" do
    client =
      start_client(
        queue([
          {200,
           envelope(%{"changed" => true, "suspended" => true, "version" => 4, "history" => []})},
          {200,
           envelope(%{
             "suspended" => false,
             "version" => nil,
             "changedBy" => nil,
             "changedAt" => nil,
             "reason" => nil,
             "history" => []
           })},
          {200,
           envelope(%{"changed" => true, "suspended" => false, "version" => 5, "history" => []})}
        ])
      )

    assert {:ok, %{"changed" => true}} =
             Agents.set_emergency_stop(client, %{suspended: true, reason: "suspected agent abuse"})

    put = sent()
    assert {put.method, put.path} == {"PUT", "#{@agents}/policy/emergency-stop"}
    assert body(put) == %{"suspended" => true, "reason" => "suspected agent abuse"}
    assert {:ok, %{"version" => nil}} = Agents.get_emergency_stop(client)
    assert sent().method == "GET"
    # A blank reason is dropped when turning the stop off.
    assert {:ok, _} = Agents.set_emergency_stop(client, suspended: false, reason: "   ")
    assert body(sent()) == %{"suspended" => false}

    refused(Agents.set_emergency_stop(client, %{suspended: true}), "IDENTITY_REQUIRED", ["reason"])

    refused(
      Agents.set_emergency_stop(client, %{suspended: true, reason: "   "}),
      "IDENTITY_REQUIRED",
      ["reason"]
    )

    refused(
      Agents.set_emergency_stop(client, %{suspended: true, reason: String.duplicate("r", 257)}),
      "IDENTITY_VALUE",
      ["reason"]
    )

    refused(Agents.set_emergency_stop(client, %{reason: "x"}), "IDENTITY_REQUIRED", ["suspended"])
    refute_received {:request, _}
  end

  test "delegation, chain and the parent filter" do
    client =
      start_client(
        queue([
          {200,
           envelope(%{"id" => @mandate_id, "delegation" => %{"allowed" => true, "maxDepth" => 2}})},
          {200,
           envelope(%{
             "id" => @child_id,
             "parentMandateId" => @mandate_id,
             "depth" => 1,
             "replayed" => false
           })},
          {200,
           envelope(%{
             "mandateId" => @child_id,
             "depth" => 1,
             "ancestors" => [%{"id" => @mandate_id, "depth" => 0, "delegatedByIssuerId" => nil}],
             "children" => [],
             "childrenHasMore" => false
           })},
          {200,
           Jason.encode!(%{
             "success" => true,
             "data" => [],
             "pageInfo" => %{"hasMore" => false, "nextCursor" => nil}
           })},
          {200, envelope(%{"id" => @child_id, "replayed" => true})}
        ])
      )

    assert {:ok, _} =
             AgentMandates.create(
               client,
               Map.put(@mandate, :delegation, %{allowed: true, maxDepth: 2})
             )

    assert body(sent())["delegation"] == %{"allowed" => true, "maxDepth" => 2}

    child =
      @mandate
      |> Map.put(:agent, %{issuerId: "partner-agent.example"})
      |> Map.put(:agentProof, %{httpSignature: @signature})
      |> Map.put(:idempotencyKey, "deleg-test-0001")

    assert {:ok, %{"depth" => 1}} = AgentMandates.create_delegation(client, @mandate_id, child)
    request = sent()
    assert request.path == "#{@mandates}/#{@mandate_id}/delegations"
    assert %{"agentProof" => _, "idempotencyKey" => "deleg-test-0001"} = body(request)
    refute Map.has_key?(body(request), "confirmation")

    assert {:ok, %{"ancestors" => [_]}} = AgentMandates.get_chain(client, @child_id)
    assert sent().path == "#{@mandates}/#{@child_id}/chain"
    assert {:ok, _page} = AgentMandates.list(client, %{parentMandateId: @mandate_id})
    assert sent().path == "#{@mandates}?parentMandateId=#{@mandate_id}"

    reads =
      child |> Map.delete(:limits) |> Map.put(:actions, [%{code: "account.balance_read"}])

    assert {:ok, _} = AgentMandates.create_delegation(client, @mandate_id, reads)

    refute Map.has_key?(body(sent()), "limits")

    # The no-money rule applies to a delegation as to a create.
    refused(
      AgentMandates.create_delegation(client, @mandate_id, Map.delete(child, :limits)),
      "IDENTITY_REQUIRED",
      ["limits"]
    )

    refused(
      AgentMandates.create_delegation(client, @mandate_id, Map.put(child, :agentProof, %{})),
      "IDENTITY_REQUIRED",
      ["agentProof.httpSignature"]
    )

    refused(
      AgentMandates.create_delegation(client, @mandate_id, Map.delete(child, :agentProof)),
      "IDENTITY_REQUIRED",
      ["agentProof"]
    )

    refused(
      AgentMandates.create_delegation(client, @mandate_id, Map.put(child, :confirmation, %{})),
      "IDENTITY_FIELD",
      ["confirmation"]
    )

    for {delegation, code, fields} <- [
          {%{allowed: true, maxDepth: 4}, "IDENTITY_VALUE", ["delegation.maxDepth"]},
          {%{allowed: true}, "IDENTITY_REQUIRED", ["delegation.maxDepth"]},
          {%{allowed: false, maxDepth: 1}, "IDENTITY_VALUE", ["delegation.maxDepth"]}
        ] do
      refused(
        AgentMandates.create(client, Map.put(@mandate, :delegation, delegation)),
        code,
        fields
      )
    end

    refute_received {:request, _}
  end

  test "a mandate without money needs actions" do
    client =
      start_client(fn _ ->
        {200,
         envelope(%{
           "id" => @mandate_id,
           "limits" => %{"perTransactionMax" => nil, "totalMax" => nil, "currency" => nil}
         })}
      end)

    reads =
      @mandate |> Map.delete(:limits) |> Map.put(:actions, [%{code: "account.balance_read"}])

    assert {:ok, %{"limits" => %{"currency" => nil}}} = AgentMandates.create(client, reads)
    refute Map.has_key?(body(sent()), "limits")

    refused(AgentMandates.create(client, Map.delete(@mandate, :limits)), "IDENTITY_REQUIRED", [
      "limits"
    ])

    refused(
      AgentMandates.create(client, Map.put(@mandate, :limits, %{maxCount: 5})),
      "IDENTITY_REQUIRED",
      ["limits.perTransactionMax"]
    )

    for code <- ["custom:read_points", "account.unknown_read"] do
      refused(
        AgentMandates.create(client, %{reads | actions: [%{code: code}]}),
        "IDENTITY_REQUIRED",
        ["limits"]
      )
    end

    refused(
      AgentMandates.create(client, Map.put(reads, :confirmationAbove, "0")),
      "IDENTITY_VALUE",
      ["confirmationAbove"]
    )

    refused(
      AgentMandates.create(
        client,
        Map.put(reads, :velocity, [%{windowSeconds: 3600, maxAmount: "1000"}])
      ),
      "IDENTITY_VALUE",
      ["velocity[0].maxAmount"]
    )

    refute_received {:request, _}
  end

  test "verify include and issuer history" do
    client =
      start_client(fn request ->
        if String.contains?(request.path, "unknown.example") do
          {404,
           ~s({"success":false,"code":"identity.agent_history.issuer_not_found","message":"Agent issuer not found."})}
        else
          {200,
           envelope(%{
             "trust" => %{"publisher" => "verified", "session" => %{"status" => "not_presented"}},
             "agentHistory" => nil
           })}
        end
      end)

    request = %{
      agentProof: %{httpSignature: @signature},
      surface: "mcp",
      idempotencyKey: "verify-test-0001",
      include: ["trust", "agentHistory"]
    }

    assert {:ok, %{"trust" => %{"publisher" => "verified"}}} = Agents.verify(client, request)
    assert body(sent())["include"] == ["trust", "agentHistory"]

    assert {:ok, _} =
             Agents.get_issuer_history(client, "agent.example/v1:bot@x", %{keyId: "kid-test"})

    assert sent().path ==
             "#{@agents}/issuers/agent.example%2Fv1%3Abot%40x/history?keyId=kid-test"

    assert {:error,
            %Error{kind: :api, status: 404, code: "identity.agent_history.issuer_not_found"}} =
             Agents.get_issuer_history(client, "unknown.example")

    sent()

    refused(Agents.verify(client, %{request | include: ["score"]}), "IDENTITY_VALUE", [
      "include[0]"
    ])

    refused(
      Agents.verify(client, %{request | include: ~w(trust agentHistory trust)}),
      "IDENTITY_VALUE",
      ["include"]
    )

    refused(Agents.verify(client, %{request | include: ~w(trust trust)}), "IDENTITY_VALUE", [
      "include[1]"
    ])

    refused(Agents.get_issuer_history(client, "bad issuer"), "IDENTITY_VALUE", ["issuerId"])

    refused(
      Agents.get_issuer_history(client, "agent.example", keyId: "bad key"),
      "IDENTITY_VALUE",
      ["keyId"]
    )

    refute_received {:request, _}
  end

  test "endpoint domains follow the server rules" do
    domain = %{"id" => @domain_id, "domain" => "mcp.shop.example"}

    client =
      start_client(
        queue([
          {200, envelope(%{"items" => [domain], "maxItems" => 50})},
          {200, envelope(%{"added" => true, "domain" => domain})},
          {200, envelope(%{"removed" => true, "domain" => domain})}
        ])
      )

    assert {:ok, %{"maxItems" => 50}} = Agents.list_endpoint_domains(client)
    sent()

    assert {:ok, %{"added" => true}} =
             Agents.add_endpoint_domain(client, %{domain: "MCP.Shop.Example"})

    assert body(sent()) == %{"domain" => "MCP.Shop.Example"}
    assert {:ok, %{"removed" => true}} = Agents.remove_endpoint_domain(client, @domain_id)
    removed = sent()

    assert {removed.method, removed.path} ==
             {"DELETE", "#{@agents}/endpoint-domains/#{@domain_id}"}

    for valid <- [
          "mcp.shop.example",
          "api.shop.example:8443",
          "shop.example.",
          " a-b.example:443 "
        ] do
      assert AgentRequest.endpoint_domain_rejection(valid) == nil, valid
    end

    for {raw, reason} <- [
          {"", "required"},
          {String.duplicate("a", 261), "too_long"},
          {"https://mcp.shop.example", "scheme_not_allowed"},
          {"mcp.shop .example", "whitespace_not_allowed"},
          {"*.shop.example", "wildcard_not_allowed"},
          {"user@shop.example", "userinfo_not_allowed"},
          {"shop.example/mcp", "path_not_allowed"},
          {"[::1]", "ip_literal_not_allowed"},
          {"shop.example:0", "invalid_port"},
          {"shop.example:65536", "invalid_port"},
          {"10.0.0.1", "ip_literal_not_allowed"},
          {"::1", "ip_literal_not_allowed"},
          {"localhost", "invalid_hostname"},
          {"-shop.example", "invalid_hostname"},
          {"shop.123", "invalid_hostname"},
          {"sh_op.example", "invalid_hostname"}
        ] do
      assert AgentRequest.endpoint_domain_rejection(raw) == reason, raw
    end

    refused(Agents.add_endpoint_domain(client, %{domain: "*.shop.example"}), "IDENTITY_VALUE", [
      "domain"
    ])

    for {raw, reason} <- [
          {"*.shop.example", "wildcard_not_allowed"},
          {"https://mcp.shop.example", "scheme_not_allowed"},
          {"shop.example/mcp", "path_not_allowed"}
        ] do
      assert {:error, %Error{code: "IDENTITY_VALUE", fields: ["domain"], reason: ^reason} = error} =
               Agents.add_endpoint_domain(client, %{domain: raw})

      assert Exception.message(error) =~ "(#{reason})"
    end

    assert {:error, %Error{code: "IDENTITY_REQUIRED", reason: nil}} =
             Agents.add_endpoint_domain(client, %{domain: ""})

    refused(Agents.remove_endpoint_domain(client, "domain-1"), "IDENTITY_VALUE", ["domainId"])
    refute_received {:request, _}
  end

  test "publisher directory" do
    entry = %{"directoryId" => "example-agent", "status" => "listed", "enabled" => true}

    client =
      start_client(
        queue([
          {200, envelope(%{"items" => [entry]})},
          {200, envelope(%{"changed" => true, "entry" => entry})},
          {200, envelope(%{"changed" => false, "directoryId" => "example-agent"})},
          {409,
           ~s({"success":false,"code":"identity.agent_publisher_directory.entry_suspended","message":"Suspended."})}
        ])
      )

    assert {:ok, %{"items" => [_]}} = Agents.list_publisher_directory(client)
    sent()

    assert {:ok, %{"changed" => true}} =
             Agents.enable_publisher_directory_entry(client, "example-agent")

    enabled = sent()

    assert {enabled.method, enabled.path} ==
             {"POST", "#{@agents}/publisher-directory/example-agent/enable"}

    assert {:ok, %{"changed" => false}} =
             Agents.disable_publisher_directory_entry(client, "example-agent")

    disabled = sent()

    assert {disabled.method, disabled.path} ==
             {"DELETE", "#{@agents}/publisher-directory/example-agent"}

    assert {:error, %Error{kind: :api, status: 409}} =
             Agents.enable_publisher_directory_entry(client, "example-agent")

    sent()

    for id <- ["Example", "-agent", String.duplicate("a", 65), "agent/x"] do
      refused(Agents.enable_publisher_directory_entry(client, id), "IDENTITY_VALUE", [
        "directoryId"
      ])
    end

    refute_received {:request, _}
  end
end
