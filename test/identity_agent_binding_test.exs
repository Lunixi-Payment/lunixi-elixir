defmodule Lunixi.IdentityAgentBindingTest do
  # Mandate integrity, commit binding fields, the confirmation statement and
  # the transaction receipt (P16 / P17). Contract source: api-gateway
  # `dtos/create-agent-mandate.dto.ts`, `dtos/agent-mandate-reservation.dto.ts`,
  # `identity-agent.controller.ts` and identity-service
  # `agent-confirmation.policy.ts` (buildConfirmationContext,
  # confirmationContextDigest, deriveConfirmationChallenge,
  # parseRecipientDisplay). Every id, key, digest and recipient here is made up.
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, TestTLS}
  alias Lunixi.Identity.{AgentMandates, Agents, ArgumentsDigest, Values}

  @mandate_id "3b2e8f4a-1c5d-4e7f-9a0b-c1d2e3f4a5b6"
  @reservation_id "7c9d1e2f-3a4b-4c5d-8e6f-a0b1c2d3e4f5"
  @challenge_id "9a8b7c6d-5e4f-4a3b-8c2d-1e0f9a8b7c6d"
  @reservations "/api/v1/identity/agents/reservations"

  # Computed with a throw-away copy of the backend's canonicalJson /
  # confirmationContextDigest / deriveConfirmationChallenge.
  @cases [
    %{
      "name" => "transfer with recipient",
      "serverNonce" => "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8",
      "context" =>
        ~s({"typ":"agent_confirmation_context","v":1,"mandateId":"3f1c2a7e-0b4d-4e8a-9c21-5d6e7f8a9b01","reservationId":"7a2b9c4d-1e3f-4a5b-8c6d-0e1f2a3b4c5d","action":"transfer.fast","amount":"12500","currency":"TRY","recipientHash":"a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90","argumentsDigest":"sha256:9f2c0a7e5b1d4c3a8e6f0b2d4a6c8e0f1a3b5c7d9e1f3a5b7c9d1e3f5a7b9c1d","agentIssuerId":"agent.example.com","agentKeyId":"agent-key-2026-01","expiresAt":"2026-12-08T10:05:00.000Z"}),
      "contextDigest" => "27af6174e22939b98abb0f4f21e974c9d0fde7d0cdb1c2e91611038e575a56c0",
      "challenge" => "9sfNyAp2QghhByu6twblVE2W3RYCHWX2ak7NwwZxg3g"
    },
    %{
      "name" => "action without amount or recipient",
      "serverNonce" => "__________________________________________8",
      "context" =>
        ~s({"typ":"agent_confirmation_context","v":1,"mandateId":"5e4d3c2b-1a09-4f8e-8d7c-6b5a4f3e2d1c","reservationId":"0c9d8e7f-6a5b-4c3d-9e2f-1a0b9c8d7e6f","action":"account.balance_read","amount":null,"currency":null,"argumentsDigest":null,"agentIssuerId":"assistant.example.org","agentKeyId":null,"expiresAt":"2026-12-08T09:00:30.250Z"}),
      "contextDigest" => "af96debbcd57b5fed51ae9e23680857227f73193bd6eba674e025efd039ad327",
      "challenge" => "NcwtoU1OVV_2o66LVAf9ylMP7OB1PmkZbdHfM600X60"
    }
  ]

  defp answer(%{} = row, changes \\ %{}) do
    row = Map.merge(row, changes)

    %{
      "challengeId" => @challenge_id,
      "challenge" => row["challenge"],
      "purpose" => "reservation_commit",
      "expiresAt" => "2026-12-08T10:05:00.000Z",
      "serverNonce" => row["serverNonce"],
      "contextDigest" => row["contextDigest"],
      "context" => Jason.decode!(row["context"]),
      "statement" => %{
        "action" => "transfer.fast",
        "amount" => "12500",
        "currency" => "TRY",
        "recipient" => "TR** **** **** **** **** **26",
        "agentPublisher" => "agent.example.com"
      }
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

  test "derived challenges verify; a changed field, nonce or digest does not" do
    for row <- @cases do
      assert Agents.verify_confirmation_challenge(answer(row)), row["name"]
    end

    [first, second] = @cases

    tampered = [
      {"amount changed",
       answer(first, %{"context" => String.replace(first["context"], ~s("12500"), ~s("12501"))})},
      {"recipient hash dropped",
       answer(first, %{
         "context" =>
           String.replace(
             first["context"],
             ~s("recipientHash":"a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90",),
             ""
           )
       })},
      {"other nonce", answer(first, %{"serverNonce" => second["serverNonce"]})},
      {"other challenge", answer(first, %{"challenge" => second["challenge"]})},
      {"upper-case digest",
       answer(first, %{"contextDigest" => String.upcase(first["contextDigest"])})},
      {"padded nonce", answer(first, %{"serverNonce" => first["serverNonce"] <> "="})},
      {"short nonce", answer(first, %{"serverNonce" => "AAECAwQFBgcICQoLDA0ODw"})},
      {"context not a map", Map.put(answer(first), "context", "context")},
      {"context version 2", put_in(answer(first), ["context", "v"], 2)},
      {"context version text", put_in(answer(first), ["context", "v"], "1")},
      {"number member", put_in(answer(first), ["context", "amount"], 12_500)},
      {"null context digest", Map.put(answer(first), "contextDigest", nil)},
      {"mandate challenge",
       %{
         "challengeId" => @challenge_id,
         "challenge" => "Y2hhbGxlbmdl",
         "purpose" => "mandate_create",
         "expiresAt" => "2026-12-08T10:05:00.000Z"
       }},
      {"not a map", []}
    ]

    for {name, value} <- tampered do
      refute Agents.verify_confirmation_challenge(value), name
    end

    assert Agents.verify_confirmation_challenge(Map.delete(answer(first), "contextDigest")),
           "contextDigest is optional"

    for row <- @cases do
      digest = row["contextDigest"]
      challenge = row["challenge"]
      assert {:ok, ^digest} = Agents.confirmation_context_digest(Jason.decode!(row["context"]))
      assert {:ok, ^challenge} = Agents.derive_confirmation_challenge(row["serverNonce"], digest)
    end

    assert {:error, %Error{code: "IDENTITY_CONFIRMATION_CONTEXT"}} =
             Agents.confirmation_context_digest([])

    assert {:error, %Error{fields: ["serverNonce"]}} =
             Agents.derive_confirmation_challenge(
               String.slice(first["serverNonce"], 1..-1//1),
               first["contextDigest"]
             )

    assert {:error, %Error{fields: ["contextDigest"]}} =
             Agents.derive_confirmation_challenge(
               first["serverNonce"],
               String.upcase(first["contextDigest"])
             )
  end

  test "every shared vector verifies and every rejected answer does not" do
    # A byte-identical copy of the monorepo's
    # contracts/vectors/identity-confirmation-challenge.json, compared with
    # the original when that is present.
    text = File.read!(Path.join(__DIR__, "fixtures/identity-confirmation-challenge.json"))
    shared = Path.expand("../../contracts/vectors/identity-confirmation-challenge.json", __DIR__)

    case File.read(shared) do
      {:ok, original} -> assert text == original, "#{shared} differs from the copy"
      {:error, _missing} -> :ok
    end

    suite = Jason.decode!(text)
    assert length(suite["vectors"]) >= 3
    assert length(suite["rejected"]) >= 3

    for vector <- suite["vectors"] do
      canonical = vector["canonical"]
      digest = vector["contextDigest"]
      challenge = vector["challenge"]
      assert {:ok, ^canonical} = ArgumentsDigest.canonical(vector["context"]), vector["name"]

      assert {:ok, ^digest} = Agents.confirmation_context_digest(vector["context"]),
             vector["name"]

      assert {:ok, ^challenge} =
               Agents.derive_confirmation_challenge(vector["serverNonce"], digest),
             vector["name"]

      assert Agents.verify_confirmation_challenge(vector), vector["name"]

      assert Agents.verify_confirmation_challenge(Map.delete(vector, "contextDigest")),
             vector["name"]
    end

    for rejected <- suite["rejected"] do
      refute Agents.verify_confirmation_challenge(rejected), rejected["name"]
    end
  end

  test "a challenge with recipientDisplay carries the statement; a bad one is refused" do
    [first | _] = @cases
    client = start_client(fn _ -> {200, envelope(answer(first))} end)

    assert {:ok, result} =
             Agents.create_reservation_confirmation_challenge(client, @reservation_id,
               recipientDisplay: " TR** **** **** **** **** **26 "
             )

    assert Agents.verify_confirmation_challenge(result)
    assert result["statement"]["recipient"] == "TR** **** **** **** **** **26"
    request = sent()
    assert request.path == "#{@reservations}/#{@reservation_id}/confirmation-challenge"

    assert Jason.decode!(request.body) == %{
             "recipientDisplay" => " TR** **** **** **** **** **26 "
           }

    assert {:ok, _} = Agents.create_reservation_confirmation_challenge(client, @reservation_id)
    assert sent().body in [nil, ""]

    for display <- [
          " \t ",
          "",
          " " <> String.duplicate("*", 128),
          String.duplicate("*", 129),
          "A***\u0007Y****",
          "A***\u2028Y****",
          "TR33 0006 1005 1978 6457 8413 26",
          "**** **** \u0661\u0662\u0663\u0664\u0665\u0666\u0667",
          "ab" <> String.duplicate("\u{1F600}", 64),
          42
        ] do
      assert {:error,
              %Error{kind: :invalid, code: "IDENTITY_VALUE", fields: ["recipientDisplay"]}} =
               Agents.create_reservation_confirmation_challenge(client, @reservation_id,
                 recipientDisplay: display
               )
    end

    assert {:error, %Error{code: "IDENTITY_FIELD"}} =
             Agents.create_reservation_confirmation_challenge(client, @reservation_id, other: "x")

    refute_received {:request, _}

    assert {:ok, _} =
             Agents.create_reservation_confirmation_challenge(client, @reservation_id,
               recipientDisplay: String.duplicate("\u00E9", 128)
             )

    assert sent()
  end

  test "commit carries the binding fields; bad ones are refused before sending" do
    step = %{
      "mandateId" => @mandate_id,
      "reservationId" => @reservation_id,
      "outcome" => "recipient_mismatch",
      "applied" => false,
      "replayed" => false,
      "reservationStatus" => "reserved",
      "status" => "active",
      "consumedTotal" => "0",
      "consumedCount" => 0,
      "availableTotal" => "200000",
      "userConfirmed" => true
    }

    client = start_client(fn _ -> {200, envelope(step)} end)

    assert {:ok, %{"outcome" => "recipient_mismatch", "applied" => false}} =
             Agents.commit_reservation(client, @reservation_id,
               amount: "12500",
               idempotencyKey: "commit-test-0201",
               currency: "TRY",
               action: "transfer.fast",
               recipientRef: "beneficiary-42",
               agentKeyId: "agent-key-2026-01"
             )

    assert Jason.decode!(sent().body) == %{
             "amount" => "12500",
             "idempotencyKey" => "commit-test-0201",
             "currency" => "TRY",
             "action" => "transfer.fast",
             "recipientRef" => "beneficiary-42",
             "agentKeyId" => "agent-key-2026-01"
           }

    for {field, value} <- [
          {"currency", "try"},
          {"action", "Transfer.Fast"},
          {"recipientRef", " beneficiary-42"},
          {"recipientRef", String.duplicate("r", 257)},
          {"agentKeyId", "agent key"},
          {"agentKeyId", String.duplicate("k", 129)}
        ] do
      assert {:error, %Error{kind: :invalid, code: "IDENTITY_VALUE", fields: [^field]}} =
               Agents.commit_reservation(client, @reservation_id, %{
                 "idempotencyKey" => "commit-test-0202",
                 field => value
               })
    end

    refute_received {:request, _}
  end

  test "mandate create carries integrity and actions[].requireBodyBound" do
    client =
      start_client(fn _ ->
        {200, envelope(%{"id" => @mandate_id, "integrity" => %{"requireBodyBound" => true}})}
      end)

    request = %{
      subject: %{type: "account", id: "customer-test-42"},
      agent: %{issuerId: "agent.example"},
      limits: %{perTransactionMax: "50000", totalMax: "200000", currency: "TRY"},
      validUntil: "2027-01-08T00:00:00.000Z",
      integrity: %{requireBodyBound: true},
      actions: [
        %{code: "transfer.fast", requireBodyBound: false},
        %{code: "payment.card", requireBodyBound: true},
        %{code: "account.balance_read"}
      ]
    }

    assert {:ok, %{"integrity" => %{"requireBodyBound" => true}}} =
             AgentMandates.create(client, request)

    body = Jason.decode!(sent().body)
    assert body["integrity"] == %{"requireBodyBound" => true}

    assert [
             %{"requireBodyBound" => false},
             %{"requireBodyBound" => true},
             third
           ] = body["actions"]

    refute Map.has_key?(third, "requireBodyBound")

    for {integrity, code, field} <- [
          {%{}, "IDENTITY_REQUIRED", "integrity.requireBodyBound"},
          {%{requireBodyBound: "yes"}, "IDENTITY_VALUE", "integrity.requireBodyBound"},
          {%{requireBodyBound: true, other: 1}, "IDENTITY_FIELD", "integrity.other"},
          {true, "IDENTITY_VALUE", "integrity"}
        ] do
      assert {:error, %Error{kind: :invalid, code: ^code, fields: [^field]}} =
               AgentMandates.create(client, %{request | integrity: integrity}),
             "#{code} #{field}"
    end

    assert {:error, %Error{code: "IDENTITY_VALUE", fields: ["actions[0].requireBodyBound"]}} =
             AgentMandates.create(client, %{
               request
               | actions: [%{code: "transfer.fast", requireBodyBound: "no"}]
             })

    refute_received {:request, _}
  end

  test "the receipt of a committed hold, and both not-found codes" do
    receipt = %{
      "reservationId" => @reservation_id,
      "mandateId" => @mandate_id,
      "receipt" => %{
        "typ" => "agent_transaction_receipt",
        "v" => 1,
        "merchantId" => "merchant-test-1",
        "agentVerification" => %{
          "verificationId" => "agv_0123456789abcdef0123456789abcdef",
          "bodyBound" => true
        },
        "confirmation" => nil,
        "committedAt" => "2026-12-08T10:02:00.000Z"
      },
      "receiptDigest" => String.duplicate("ef", 32),
      "signingAlg" => "ES256",
      "verifiable" => true,
      "receiptJws" => "eyJhbGciOiJFUzI1NiJ9.e30.c2ln",
      "signingKid" => "kid-es-1",
      "createdAt" => "2026-12-08T10:02:00.000Z"
    }

    client = start_client(fn _ -> {200, envelope(receipt)} end)

    assert {:ok, ^receipt} = Agents.get_reservation_receipt(client, " #{@reservation_id} ")
    request = sent()
    assert request.method == "GET"
    assert request.path == "#{@reservations}/#{@reservation_id}/receipt"

    assert {:error, %Error{code: "IDENTITY_VALUE", fields: ["reservationId"]}} =
             Agents.get_reservation_receipt(client, "reservation-1")

    refute_received {:request, _}

    for code <- [
          "identity.agent_mandate.receipt_not_found",
          "identity.agent_mandate.reservation_not_found"
        ] do
      refusing =
        start_client(fn _ -> {404, Jason.encode!(%{"success" => false, "code" => code})} end)

      assert {:error, %Error{kind: :api, status: 404, code: ^code}} =
               Agents.get_reservation_receipt(refusing, @reservation_id)
    end
  end

  test "new values and routes" do
    assert Values.route("getAgentReservationReceipt").method == "GET"

    assert Values.route("getAgentReservationReceipt").path ==
             "/api/v1/identity/agents/reservations/:reservationId/receipt"

    assert Values.route("createAgentReservationConfirmationChallenge").optional_body
    assert Enum.at(Values.agent_mandate_reason_codes(), 26) == "body_not_bound"
    assert Enum.at(Values.agent_recommendation_reason_codes(), 7) == "body_not_bound"

    assert Enum.slice(Values.agent_reservation_outcomes(), 10, 4) ==
             ~w(currency_mismatch action_mismatch recipient_mismatch agent_key_mismatch)

    assert Enum.take(Values.agent_reservation_commit_fields(), -4) ==
             ~w(currency action recipientRef agentKeyId)

    assert Values.agent_reservation_challenge_fields() == ~w(recipientDisplay)
    assert Values.agent_mandate_integrity_fields() == ~w(requireBodyBound)

    assert Keyword.fetch!(Values.agent_error_codes(), :receipt_not_found) ==
             "identity.agent_mandate.receipt_not_found"
  end
end
