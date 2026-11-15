defmodule Lunixi.KycTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Kyc, Page, TestTLS}

  @key "kyc-key-0001"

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

  defp ok(_), do: {200, ~s({"success":true,"data":{"session":{"id":"ks1"}}})}

  test "create_session maps person and metadata and sends the key twice" do
    client = start_client(&ok/1)

    request = %{
      subjectId: "u1",
      sessionType: "kyc",
      externalCustomerId: "user-42",
      person: %{firstName: "Ada"},
      metadata: %{orderId: "o1"}
    }

    assert {:ok, %{"session" => %{"id" => "ks1"}}} = Kyc.create_session(client, request, @key)
    request_sent = sent()
    assert request_sent.method == "POST"
    assert request_sent.path == "/api/v1/kyc/sessions"
    assert request_sent.headers["idempotency-key"] == @key

    assert Jason.decode!(request_sent.body) == %{
             "subjectId" => "u1",
             "sessionType" => "KYC",
             "externalCustomerId" => "user-42",
             "customer" => %{"customerType" => "PERSON", "firstName" => "Ada"},
             "evidenceContextJson" => ~s({"orderId":"o1"}),
             "idempotencyKey" => @key
           }

    assert {:ok, _} =
             Kyc.evidence_request(client, %{
               subjectId: "u1",
               sessionType: "EVIDENCE",
               company: %{name: "Acme"}
             })

    request_sent = sent()
    assert request_sent.path == "/api/v1/kyc/evidence-requests"
    assert request_sent.headers["idempotency-key"] == nil
    assert Jason.decode!(request_sent.body)["customer"]["customerType"] == "COMPANY"
  end

  test "session bodies are checked before sending" do
    client = start_client(&ok/1)
    base = %{subjectId: "u1", sessionType: "KYC"}

    assert {:error, %Error{code: "KYC_VALUE"}} =
             Kyc.create_session(client, %{base | sessionType: "AML"})

    assert {:error, %Error{code: "KYC_FIELD"}} =
             Kyc.create_session(client, Map.merge(base, %{person: %{}, customer: %{}}))

    assert {:error, %Error{code: "KYC_FIELD"}} =
             Kyc.create_session(
               client,
               Map.merge(base, %{metadata: %{a: 1}, evidenceContextJson: "{}"})
             )

    for ttl <- [0, 1441, "60"] do
      assert {:error, %Error{code: "KYC_VALUE"}} =
               Kyc.create_session(client, Map.put(base, :ttlMinutes, ttl)),
             inspect(ttl)
    end

    assert {:error, %Error{code: "KYC_VALUE"}} =
             Kyc.create_session(client, Map.put(base, :requiredDocumentTypes, "PASSPORT"))

    assert {:error, %Error{code: "KYC_REQUIRED"}} =
             Kyc.create_session(client, Map.delete(base, :subjectId))

    assert {:error, %Error{code: "KYC_FIELD"}} =
             Kyc.create_session(client, Map.put(base, :status, "APPROVED"))

    assert {:error, %Error{code: "IDEMPOTENCY_KEY_MISMATCH"}} =
             Kyc.create_session(client, Map.put(base, :idempotencyKey, "a-key"), @key)

    assert {:error, %Error{code: "IDEMPOTENCY_KEY_NOT_ACCEPTED"}} =
             Kyc.Values.route("submit")
             |> then(
               &Lunixi.Routes.dispatch(client, %{code: "KYC"}, &1,
                 params: %{"sessionId" => "s1"},
                 idempotency_key: @key
               )
             )

    refute_received {:request, _}
  end

  test "list_sessions takes limit and cursor only" do
    client =
      start_client(fn _ ->
        {200,
         ~s({"success":true,"data":{"items":[{"id":"ks1"}],"pageInfo":{"nextCursor":"c2","hasMore":true}}})}
      end)

    assert {:ok, %Page{items: [%{"id" => "ks1"}], next_cursor: "c2", has_more: true}} =
             Kyc.list_sessions(client, pageSize: 5, pageToken: "c1")

    assert sent().path == "/api/v1/kyc/sessions?limit=5&cursor=c1"

    assert {:error, %Error{code: "KYC_FILTER"}} = Kyc.list_sessions(client, status: "APPROVED")
    refute_received {:request, _}

    assert {:ok, %Page{}} = Kyc.webhook_outbox(client, %{status: "FAILED", limit: 10})
    assert sent().path == "/api/v1/kyc/admin/webhook-outbox?limit=10&status=FAILED"
  end

  test "session steps go to their routes" do
    client = start_client(&ok/1)

    assert {:ok, _} = Kyc.set_jurisdiction(client, "ks1", " TR ")
    request = sent()
    assert request.path == "/api/v1/kyc/sessions/ks1/jurisdiction"
    assert Jason.decode!(request.body) == %{"jurisdiction" => "TR"}

    assert {:ok, _} = Kyc.set_primary_document(client, "ks1", "PASSPORT")
    assert Jason.decode!(sent().body) == %{"documentType" => "PASSPORT"}

    assert {:ok, _} = Kyc.manual_review(client, "ks1")
    assert %{path: "/api/v1/kyc/sessions/ks1/manual-review", body: ""} = sent()

    assert {:ok, _} = Kyc.manual_review(client, "ks1", reasonCode: "DOC_BLUR")
    assert Jason.decode!(sent().body) == %{"reasonCode" => "DOC_BLUR"}

    assert {:ok, _} = Kyc.submit(client, "ks1")
    assert %{method: "POST", path: "/api/v1/kyc/sessions/ks1/submit", body: ""} = sent()

    assert {:ok, _} = Kyc.retry_webhook_event(client, "ev1")
    assert sent().path == "/api/v1/kyc/admin/webhook-outbox/ev1/retry"

    assert {:error, %Error{code: "KYC_REQUIRED"}} = Kyc.set_jurisdiction(client, "ks1", "")
    assert {:error, %Error{code: "KYC_FIELD"}} = Kyc.manual_review(client, "ks1", note: "x")
    refute_received {:request, _}
  end

  test "a document upload error never carries the image" do
    client = start_client(&ok/1)
    image = Base.encode64("synthetic-image-bytes")

    assert {:error, %Error{code: "KYC_REQUIRED"} = error} =
             Kyc.upload_document(client, "ks1", %{documentType: "PASSPORT", fileBase64: image})

    refute inspect(error) =~ image
    refute Exception.message(error) =~ image
    refute_received {:request, _}

    document = %{documentType: "PASSPORT", fileBase64: image, mimeType: "image/jpeg"}
    assert {:ok, _} = Kyc.upload_document(client, "ks1", document)
    assert sent().path == "/api/v1/kyc/sessions/ks1/documents"
  end

  test "assurance and status helpers" do
    assert Kyc.session_terminal?("approved")
    refute Kyc.session_terminal?("PROCESSING")
    refute Kyc.session_terminal?(nil)
    assert Kyc.assurance_rank("high") == 3
    assert Kyc.assurance_rank("NOT_PERFORMED") == 0
    assert Kyc.assurance_meets?("HIGH", "SUBSTANTIAL")
    refute Kyc.assurance_meets?("LOW", "HIGH")
    assert Kyc.assurance_meets?(nil, "NONE")
  end
end
