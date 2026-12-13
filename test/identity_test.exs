defmodule Lunixi.IdentityTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Identity, Page, TestTLS}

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

  test "analyze_sync sends the allowed fields" do
    client = start_client(fn _ -> {200, ~s({"success":true,"data":{"traceId":"tr1"}})} end)

    request = %{
      subjectType: "USER",
      subjectId: "u1",
      device: %{fingerprintId: "fp1"},
      paymentId: "pay1"
    }

    assert {:ok, %{"traceId" => "tr1"}} = Identity.analyze_sync(client, request)
    request_sent = sent()
    assert request_sent.method == "POST"
    assert request_sent.path == "/api/v1/identity/live-sessions/analyze-sync"

    {nonce, body} = request_sent.body |> Jason.decode!() |> Map.pop("requestNonce")
    assert nonce =~ ~r/\A[0-9a-f]{32}\z/

    assert body == %{
             "subjectType" => "USER",
             "subjectId" => "u1",
             "device" => %{"fingerprintId" => "fp1"},
             "paymentId" => "pay1"
           }

    assert {:ok, _} = Identity.analyze(client, %{})
    queued = sent()
    assert queued.path == "/api/v1/identity/live-sessions/analyze"
    queued_nonce = Jason.decode!(queued.body)["requestNonce"]
    assert queued_nonce =~ ~r/\A[0-9a-f]{32}\z/
    assert queued_nonce != nonce
  end

  test "analyze sends the caller's own requestNonce and refuses a bad one" do
    client = start_client(fn _ -> {200, ~s({"success":true,"data":{"traceId":"tr1"}})} end)

    assert {:ok, _} =
             Identity.analyze_sync(client, %{
               requestNonce: "nonce-fixture-1",
               telemetry: %{agentSignals: %{schemaVersion: 1}}
             })

    body = Jason.decode!(sent().body)
    assert body["requestNonce"] == "nonce-fixture-1"
    assert body["telemetry"] == %{"agentSignals" => %{"schemaVersion" => 1}}

    for nonce <- ["", "   ", String.duplicate("n", 201), 42] do
      assert {:error, %Error{code: "IDENTITY_VALUE", fields: ["requestNonce"]}} =
               Identity.analyze_sync(client, %{requestNonce: nonce})
    end

    refute_received {:request, _}
  end

  test "analyze bodies are checked before sending" do
    client = start_client(fn _ -> {200, ~s({"success":true,"data":{}})} end)

    assert {:error, %Error{code: "IDENTITY_REQUIRED"}} =
             Identity.analyze(client, %{subjectType: "USER"})

    assert {:error, %Error{code: "IDENTITY_VALUE"}} =
             Identity.analyze(client, %{device: "fp1"})

    assert {:error, %Error{code: "IDENTITY_FIELD"}} =
             Identity.analyze(client, %{verdict: "ALLOW"})

    assert {:error, %Error{code: "IDENTITY_REQUEST"}} = Identity.analyze(client, "x")
    assert {:error, %Error{code: "IDENTITY_FILTER"}} = Identity.list_sessions(client, ip: "1")
    refute_received {:request, _}
  end

  test "reads go to their routes" do
    client =
      start_client(fn _ ->
        {200, ~s({"success":true,"data":{"items":[{"traceId":"tr1"}],"nextCursor":"n2"}})}
      end)

    assert {:ok, %Page{items: [%{"traceId" => "tr1"}], next_cursor: "n2", has_more: true}} =
             Identity.list_sessions(client, deviceId: "d1", limit: 20)

    assert sent().path == "/api/v1/identity/live-sessions?deviceId=d1&limit=20"

    assert {:ok, _} = Identity.related_sessions(client, "tr1", 5)
    assert sent().path == "/api/v1/identity/live-sessions/tr1/related-sessions?limit=5"

    assert {:ok, _} = Identity.related_sessions(client, "tr1")
    assert sent().path == "/api/v1/identity/live-sessions/tr1/related-sessions"

    assert {:ok, _} = Identity.account_links(client, "tr1")
    assert sent().path == "/api/v1/identity/live-sessions/tr1/account-links"

    assert {:ok, _} = Identity.top_sources(client, days: 7)
    assert sent().path == "/api/v1/identity/live-sessions/top-sources?days=7"
  end

  test "account-link helpers" do
    links = %{
      "linkedAccounts" => [%{"accountKey" => "h1"}],
      "sessions" => [
        %{"linkReasons" => ["same_device_cluster", "same_fingerprint"]},
        %{"linkReasons" => ["same_fingerprint"]}
      ]
    }

    assert Identity.device_shared?(links)
    refute Identity.device_shared?(links, 3)
    refute Identity.device_shared?(%{"linkedAccounts" => []})
    assert Identity.link_reasons(links) == ["same_device_cluster", "same_fingerprint"]
    assert Identity.link_reasons(nil) == []
  end
end
