defmodule Lunixi.PaymentLinksTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, PaymentLinks, TestTLS}
  alias Lunixi.Payment.PaymentLink

  @key "link-create-0001"
  @link_id "6a1f0c2e-1b2d-4c3e-8f4a-5b6c7d8e9f01"
  @asset_id "0b9d3c4e-5f60-4a71-8b92-a3b4c5d6e7f8"
  @credential_headers ~w(authorization x-key-id x-date x-nonce x-signature digest idempotency-key)

  defp token, do: ~s({"access_token":"at_TEST_fixture","expires_in":1800})

  defp start_client(reply \\ fn _ -> {200, ~s({"data":{}})} end) do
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

  defp assert_signed(request) do
    canonical =
      request.method <>
        "\n" <>
        request.path <>
        "\nX-Date:" <> request.headers["x-date"] <> "\nX-Nonce:" <> request.headers["x-nonce"]

    canonical =
      if request.body == "" do
        refute Map.has_key?(request.headers, "digest")
        canonical
      else
        expected = "SHA-256=" <> Base.encode64(:crypto.hash(:sha256, request.body))
        assert request.headers["digest"] == expected
        canonical <> "\nDigest:" <> expected
      end

    seed = Base.decode64!("AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=")
    {public, _} = :crypto.generate_key(:eddsa, :ed25519, seed)
    assert request.headers["x-key-id"] == "mk_test_fixture"
    assert request.headers["authorization"] == "Bearer at_TEST_fixture"

    assert :crypto.verify(
             :eddsa,
             :none,
             canonical,
             Base.decode64!(request.headers["x-signature"]),
             [public, :ed25519]
           )
  end

  defp invalid(code), do: {:error, %Error{kind: :invalid, code: code}}

  defp fixed_link(extra \\ %{}) do
    Map.merge(
      %{
        "usage" => "SINGLE_USE",
        "amountMode" => "FIXED",
        "currency" => "TRY",
        "title" => "Invoice 1001",
        "amountMinor" => "150000"
      },
      extra
    )
  end

  test "value sets and field lists match the gateway" do
    assert PaymentLink.usages() == ~w(SINGLE_USE MULTI_USE)
    assert PaymentLink.amount_modes() == ~w(FIXED OPEN ITEMIZED)

    assert PaymentLink.states() ==
             ~w(ACTIVE PAUSED COMPLETED EXPIRED DEACTIVATED TAKEN_DOWN)

    assert PaymentLink.attempt_states() ==
             ~w(OPEN BOUND SUCCEEDED FAILED EXPIRED ABANDONED NEEDS_REVIEW)

    assert PaymentLink.environments() == ~w(TEST LIVE)
    assert PaymentLink.buyer_field_requirements() == ~w(REQUIRED)

    assert PaymentLink.custom_field_types() ==
             ~w(TEXT NUMBER EMAIL PHONE DATE SELECT CHECKBOX TCKN VKN)

    assert PaymentLink.button_labels() == ~w(PAY DONATE BUY BOOK)
    assert PaymentLink.delivery_channels() == ~w(EMAIL SMS)
    assert PaymentLink.qr_formats() == ~w(svg png)
    assert PaymentLink.locales() == ~w(tr en)
    assert PaymentLink.image_content_types() == ~w(image/png image/jpeg image/webp)
    assert PaymentLink.immutable_fields() == ~w(usage amountMode currency)
    assert PaymentLink.time_fields() == ~w(startsAt expiresAt eventAt)

    assert PaymentLink.spec_fields() ==
             ~w(usage amountMode currency amountMinor minAmountMinor maxAmountMinor suggestedAmountsMinor quantityEnabled minQuantity maxQuantity items capacity title description imageAssetId successMessage successRedirectUrl taxNote locale startsAt expiresAt eventAt buttonLabelKey requireTermsAcceptance buyerFields customFields recipient prefill verification reminders checkout reference tags branchCode salesChannel campaign agentCode merchantNotifyEmails metadata)

    assert PaymentLink.object_fields() ==
             ~w(buyerFields recipient prefill verification reminders checkout metadata)

    assert PaymentLink.buyer_fields() == ~w(name email phone address identityNumber)
  end

  test "create goes signed with the required key and the checked body" do
    client = start_client(fn _ -> {201, ~s({"data":{"id":"#{@link_id}","replayed":false}})} end)

    body =
      fixed_link(%{
        "expiresAt" => ~U[2027-01-31 21:00:00Z],
        "checkout" => %{"requireThreeDs" => true, "enabledInstallments" => [3, 1]},
        "buyerFields" => %{"email" => "REQUIRED"}
      })

    assert {:ok, response} = PaymentLinks.create(client, body, @key)
    assert response.status == 201
    assert_receive {:request, sent}
    assert sent.method == "POST"
    assert sent.path == "/api/v1/payments/links"
    assert sent.headers["idempotency-key"] == @key
    assert_signed(sent)

    assert Jason.decode!(sent.body) == %{
             "usage" => "SINGLE_USE",
             "amountMode" => "FIXED",
             "currency" => "TRY",
             "title" => "Invoice 1001",
             "amountMinor" => "150000",
             "expiresAt" => "2027-01-31T21:00:00Z",
             "checkout" => %{"requireThreeDs" => true, "enabledInstallments" => [1, 3]},
             "buyerFields" => %{"email" => "REQUIRED"}
           }
  end

  test "an 8-character key is accepted on link routes" do
    client = start_client()
    assert {:ok, _} = PaymentLinks.create(client, fixed_link(), "lnk-0001")
    assert_receive {:request, sent}
    assert sent.headers["idempotency-key"] == "lnk-0001"
  end

  test "invalid link bodies and keys fail before any request" do
    client = start_client()

    cases = [
      {fixed_link(%{"tenantId" => "t"}), "PAYMENT_LINK_FIELD"},
      {Map.delete(fixed_link(), "title"), "PAYMENT_LINK_REQUIRED"},
      {fixed_link(%{"usage" => "ONCE"}), "PAYMENT_LINK_VALUE"},
      {fixed_link(%{"environment" => "PROD"}), "PAYMENT_LINK_VALUE"},
      {fixed_link(%{"locale" => "de"}), "PAYMENT_LINK_VALUE"},
      {fixed_link(%{"amountMinor" => 150_000}), "PAYMENT_LINK_AMOUNT"},
      {fixed_link(%{"amountMinor" => "1500.00"}), "PAYMENT_LINK_AMOUNT"},
      {fixed_link(%{"suggestedAmountsMinor" => ["100", 200]}), "PAYMENT_LINK_AMOUNT"},
      {fixed_link(%{"buyerFields" => %{"email" => "MAYBE"}}), "PAYMENT_LINK_OBJECT_FIELD"},
      {fixed_link(%{"buyerFields" => %{"email" => "OPTIONAL"}}), "PAYMENT_LINK_OBJECT_FIELD"},
      {fixed_link(%{"buyerFields" => %{"phone" => "HIDDEN"}}), "PAYMENT_LINK_OBJECT_FIELD"},
      {fixed_link(%{"recipient" => %{"fax" => "1"}}), "PAYMENT_LINK_OBJECT_FIELD"},
      {fixed_link(%{"metadata" => %{"n" => 1}}), "PAYMENT_LINK_OBJECT_FIELD"},
      {fixed_link(%{"imageAssetId" => "not-a-uuid"}), "IMAGE_ASSET_ID"},
      {fixed_link(%{"checkout" => %{"enabledInstallments" => [2, 3]}}), "ENABLED_INSTALLMENTS"},
      {fixed_link(%{"startsAt" => 1}), "PAYMENT_LINK_TIME"}
    ]

    for {body, code} <- cases do
      assert PaymentLinks.create(client, body, @key) == invalid(code)
    end

    assert PaymentLinks.create(client, fixed_link(), nil) == invalid("IDEMPOTENCY_KEY_REQUIRED")

    assert PaymentLinks.create(client, fixed_link(), "short") ==
             invalid("IDEMPOTENCY_KEY_REQUIRED")

    assert PaymentLinks.update(client, @link_id, 3, %{"currency" => "USD"}) ==
             invalid("IMMUTABLE_FIELD")

    assert PaymentLinks.update(client, @link_id, 3, %{}) == invalid("PAYMENT_LINK_CHANGES")
    assert PaymentLinks.update(client, @link_id, -1, %{"title" => "x"}) == invalid("ROW_VERSION")
    assert PaymentLinks.get(client, "../x") == invalid("RESOURCE_ID")
    assert PaymentLinks.action(client, @link_id, "archive") == invalid("PAYMENT_LINK_ACTION")
    assert PaymentLinks.send(client, @link_id, "FAX", @key) == invalid("DELIVERY_CHANNEL")

    assert PaymentLinks.send(client, @link_id, "EMAIL", nil) ==
             invalid("IDEMPOTENCY_KEY_REQUIRED")

    assert PaymentLinks.send(client, @link_id, "EMAIL", @key, locale: "de") == invalid("LOCALE")
    assert PaymentLinks.qr(client, @link_id, format: "gif") == invalid("QR_FORMAT")
    assert PaymentLinks.qr(client, @link_id, size: 64) == invalid("QR_SIZE")
    assert PaymentLinks.list(client, unknown: "x") == invalid("PAYMENT_LINK_FILTER")
    refute_received {:request, _}
  end

  test "update, actions, send and lists use the documented paths" do
    client = start_client()

    assert {:ok, _} = PaymentLinks.update(client, @link_id, 4, %{"title" => "New"}, @key)
    assert_receive {:request, update}
    assert update.method == "PATCH"
    assert update.path == "/api/v1/payments/links/#{@link_id}"
    assert Jason.decode!(update.body) == %{"expectedRowVersion" => 4, "title" => "New"}
    assert_signed(update)

    assert {:ok, _} = PaymentLinks.pause(client, @link_id)
    assert_receive {:request, pause}
    assert pause.path == "/api/v1/payments/links/#{@link_id}/pause"
    assert pause.body == ""
    assert_signed(pause)

    assert {:ok, _} =
             PaymentLinks.deactivate(client, @link_id,
               expected_row_version: 5,
               reason: "sold out"
             )

    assert_receive {:request, deactivate}
    assert deactivate.path == "/api/v1/payments/links/#{@link_id}/deactivate"
    assert Jason.decode!(deactivate.body) == %{"expectedRowVersion" => 5, "reason" => "sold out"}

    assert {:ok, _} = PaymentLinks.resume(client, @link_id)
    assert_receive {:request, %{path: "/api/v1/payments/links/" <> _}}

    assert {:ok, _} =
             PaymentLinks.send(client, @link_id, "EMAIL", @key,
               recipient_email: "buyer@example.com",
               locale: "en"
             )

    assert_receive {:request, sent}
    assert sent.path == "/api/v1/payments/links/#{@link_id}/send"
    assert sent.headers["idempotency-key"] == @key

    assert Jason.decode!(sent.body) == %{
             "channel" => "EMAIL",
             "recipientEmail" => "buyer@example.com",
             "locale" => "en"
           }

    assert {:ok, _} = PaymentLinks.list(client, state: ["ACTIVE", "PAUSED"], limit: 20)
    assert_receive {:request, list}
    assert list.method == "GET"
    assert list.path == "/api/v1/payments/links?state=ACTIVE%2CPAUSED&limit=20"
    assert_signed(list)

    assert {:ok, _} = PaymentLinks.get(client, @link_id)
    assert_receive {:request, get}
    assert get.path == "/api/v1/payments/links/#{@link_id}"
    assert_signed(get)

    assert {:ok, _} = PaymentLinks.list_attempts(client, @link_id, state: "FAILED")
    assert_receive {:request, attempts}
    assert attempts.path == "/api/v1/payments/links/#{@link_id}/attempts?state=FAILED"

    assert {:ok, _} = PaymentLinks.list_payments(client, @link_id, includeTotal: true)
    assert_receive {:request, payments}
    assert payments.path == "/api/v1/payments/links/#{@link_id}/payments?includeTotal=true"
  end

  test "qr returns the image bytes" do
    client =
      start_client(fn _ ->
        {200, "<svg xmlns=\"http://www.w3.org/2000/svg\"/>", [{"content-type", "image/svg+xml"}]}
      end)

    assert {:ok, response} = PaymentLinks.qr(client, @link_id, size: 256)
    assert response.content_type == "image/svg+xml"
    assert String.starts_with?(response.bytes, "<svg")
    assert_receive {:request, sent}
    assert sent.path == "/api/v1/payments/links/#{@link_id}/qr?format=svg&size=256"
    assert sent.headers["accept"] == "image/svg+xml, application/json"
    assert_signed(sent)
  end

  test "upload_image puts only the upload headers to storage, never credentials" do
    parent = self()

    client =
      start_client(fn request ->
        case {request.method, request.path} do
          {"POST", "/api/v1/payments/links/images"} ->
            url = "https://#{request.headers["host"]}/storage/#{@asset_id}?X-Amz-Signature=abc"

            {201,
             Jason.encode!(%{
               "data" => %{
                 "assetId" => @asset_id,
                 "uploadUrl" => url,
                 "uploadMethod" => "PUT",
                 "uploadHeaders" => %{"Content-Type" => "image/png"},
                 "expiresAt" => "2027-01-01T00:15:00Z"
               }
             })}

          {"PUT", "/storage/" <> _} ->
            send(parent, {:storage, request})
            {200, ""}

          {"POST", "/api/v1/payments/links/images/" <> _} ->
            {200,
             Jason.encode!(%{
               "data" => %{"assetId" => @asset_id, "url" => nil, "state" => "PUBLISHED"}
             })}
        end
      end)

    content = <<0x89, "PNG", 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3>>
    assert {:ok, response} = PaymentLinks.upload_image(client, "logo.png", "image/png", content)
    assert response.data["state"] == "PUBLISHED"

    assert_receive {:request, %{path: "/api/v1/payments/links/images"} = create}

    assert Jason.decode!(create.body) == %{
             "fileName" => "logo.png",
             "contentType" => "image/png",
             "sizeBytes" => byte_size(content)
           }

    assert_signed(create)

    assert_receive {:storage, put}
    assert put.path == "/storage/#{@asset_id}?X-Amz-Signature=abc"
    assert put.body == content
    assert put.headers["content-type"] == "image/png"

    for header <- @credential_headers do
      refute Map.has_key?(put.headers, header)
    end

    assert_receive {:request, %{path: "/api/v1/payments/links/images/" <> _} = confirm}
    assert confirm.path == "/api/v1/payments/links/images/#{@asset_id}/confirm"
    assert confirm.body == "{}"
    assert_signed(confirm)
  end

  test "a failed storage PUT returns the storage code and does not confirm" do
    client =
      start_client(fn request ->
        case request.method do
          "POST" ->
            url = "https://#{request.headers["host"]}/storage/#{@asset_id}"

            {201,
             Jason.encode!(%{
               "data" => %{
                 "assetId" => @asset_id,
                 "uploadUrl" => url,
                 "uploadMethod" => "PUT",
                 "uploadHeaders" => %{"Content-Type" => "image/webp"}
               }
             })}

          "PUT" ->
            {403, "<Error><Code>AccessDenied</Code></Error>",
             [{"content-type", "application/xml"}]}
        end
      end)

    assert PaymentLinks.upload_image(client, "a.webp", "image/webp", "RIFF0000WEBP") ==
             {:error, %Error{kind: :api, status: 403, code: "AccessDenied"}}

    assert_receive {:request, %{method: "POST"}}
    assert_receive {:request, %{method: "PUT"}}
    refute_received {:request, _}
  end

  test "image declarations and unusable upload targets fail safely" do
    client =
      start_client(fn _ ->
        {201,
         ~s({"data":{"assetId":"#{@asset_id}","uploadUrl":"ftp://storage/x","uploadMethod":"PUT","uploadHeaders":{}}})}
      end)

    assert PaymentLinks.create_image_upload(client, "a.svg", "image/svg+xml", 10) ==
             invalid("IMAGE_CONTENT_TYPE")

    assert PaymentLinks.create_image_upload(client, "", "image/png", 10) ==
             invalid("IMAGE_FILE_NAME")

    assert PaymentLinks.create_image_upload(client, "a.png", "image/png", 0) ==
             invalid("IMAGE_SIZE")

    assert PaymentLinks.upload_image(client, "a.png", "image/png", "") == invalid("IMAGE_CONTENT")
    assert PaymentLinks.confirm_image_upload(client, "asset-1") == invalid("ASSET_ID")
    refute_received {:request, _}

    assert PaymentLinks.upload_image(client, "a.png", "image/png", "png") ==
             {:error, %Error{kind: :response, code: "UPLOAD_TARGET"}}

    assert_receive {:request, %{method: "POST"}}
    refute_received {:request, _}
  end
end
