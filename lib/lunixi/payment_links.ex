defmodule Lunixi.PaymentLinks do
  @moduledoc """
  Payment links (`/api/v1/payments/links`) on one supervised client.

  Every call to the gateway is signed, reads included; the merchant and the
  environment come from the signing key (a TEST key sees only TEST links).
  The key needs the matching scope (`payment-link:create`, `:view`, `:manage`,
  `:send`); a missing scope is 403 `API_INSUFFICIENT_SCOPE`.

  Bodies are string-keyed maps with the fields of
  `Lunixi.Payment.PaymentLink.spec_fields/0`; value sets, amount strings and
  nested objects are checked before any request. Idempotency keys here are
  8–200 printable ASCII characters without spaces.

  The one request that is not signed is the image PUT of `upload_image/4`: it
  goes to the storage host behind a presigned URL with only the returned
  `uploadHeaders`, never the access token or the signature.
  """
  alias Lunixi.{Client, Error, Guards, Response, Transport}
  alias Lunixi.Payment.PaymentLink

  @base "/api/v1/payments/links"
  @images @base <> "/images"
  @link_filters ~w(limit cursor includeTotal state usage amountMode environment tag branchCode createdById query createdFrom createdTo)
  @attempt_filters ~w(limit cursor includeTotal state)
  @payment_filters ~w(limit cursor includeTotal)
  @actions ~w(pause resume deactivate)
  @send_options %{
    recipient_email: "recipientEmail",
    recipient_phone: "recipientPhone",
    locale: "locale"
  }

  @doc """
  Creates a link (`POST /api/v1/payments/links`). The idempotency key is
  required: the same key with the same body returns the stored link with
  `replayed: true`; with a different body it is 409
  `payment_link.idempotency.conflict`.
  """
  def create(client, body, key) do
    with {:ok, body} <- PaymentLink.create_body(body),
         :ok <- required_key(key),
         do: Client.request(client, :post, @base, body: body, idempotency_key: key)
  end

  @doc """
  One page of links, newest first (`GET /api/v1/payments/links`). Filters
  (keyword list or map): `limit`, `cursor`, `includeTotal`, `state`, `usage`,
  `amountMode` (a value or a list, sent as a comma list), `environment`, `tag`,
  `branchCode`, `createdById`, `query`, `createdFrom`, `createdTo`
  (`DateTime` or ISO 8601). Paging is in `Lunixi.Response.page_info`
  (`hasMore`, `nextCursor`, `totalCount`). Unknown filters return code
  `PAYMENT_LINK_FILTER`.
  """
  def list(client, filters \\ []), do: list_at(client, @base, filters, @link_filters)

  @doc "One link (`GET /api/v1/payments/links/{linkId}`)."
  def get(client, link_id), do: with_link(link_id, &Client.request(client, :get, &1))

  @doc """
  Changes a link and creates a new version of it (`PATCH /api/v1/payments/links/{linkId}`).
  Only the keys in `changes` change; `nil` clears a field and a nested object
  is replaced as a whole. `expected_row_version` is the link's current
  `rowVersion` (409 `payment_link.link.version_conflict` if it changed in
  between). `usage`, `amountMode` and `currency` cannot change (code
  `IMMUTABLE_FIELD`).
  """
  def update(client, link_id, expected_row_version, changes, key \\ nil) do
    with :ok <- row_version(expected_row_version),
         {:ok, body} <- PaymentLink.update_body(changes),
         :ok <- optional_key(key) do
      body = Map.put(body, "expectedRowVersion", expected_row_version)

      with_link(link_id, fn path ->
        Client.request(client, :patch, path, body: body, idempotency_key: key)
      end)
    end
  end

  @doc "Stops accepting payments until `resume/3`. Options as in `action/4`."
  def pause(client, link_id, opts \\ []), do: action(client, link_id, "pause", opts)

  @doc "Accepts payments again after `pause/3`. Options as in `action/4`."
  def resume(client, link_id, opts \\ []), do: action(client, link_id, "resume", opts)

  @doc "Closes the link permanently; it cannot be reopened. Options as in `action/4`."
  def deactivate(client, link_id, opts \\ []), do: action(client, link_id, "deactivate", opts)

  @doc """
  `"pause"`, `"resume"` or `"deactivate"` (`POST /api/v1/payments/links/{linkId}/{action}`).
  Options: `:expected_row_version` (omitted = no version check), `:reason` and
  `:idempotency_key`. Without fields the request has no body.
  """
  def action(client, link_id, action, opts \\ []) do
    action = to_string(action)
    version = Keyword.get(opts, :expected_row_version)
    reason = Keyword.get(opts, :reason)
    key = Keyword.get(opts, :idempotency_key)

    cond do
      action not in @actions ->
        Error.invalid("PAYMENT_LINK_ACTION")

      not is_nil(version) and row_version(version) != :ok ->
        Error.invalid("ROW_VERSION")

      not is_nil(reason) and not is_binary(reason) ->
        Error.invalid("PAYMENT_LINK_REASON")

      true ->
        body =
          %{"expectedRowVersion" => version, "reason" => reason}
          |> Enum.reject(fn {_, value} -> value in [nil, ""] end)
          |> Map.new()

        with :ok <- optional_key(key),
             do:
               with_link(link_id, fn path ->
                 Client.request(client, :post, path <> "/" <> action,
                   body: if(body == %{}, do: nil, else: body),
                   idempotency_key: key
                 )
               end)
    end
  end

  @doc """
  Sends the link by `"EMAIL"` or `"SMS"` (`POST /api/v1/payments/links/{linkId}/send`).
  Options: `:recipient_email`, `:recipient_phone`, `:locale` (`"tr"`/`"en"`);
  without a recipient the link's own `recipient` is used. The idempotency key
  is required so a retry cannot message twice. A send can be accepted and
  still fail: check `data.delivery.state` and `data.delivery.failureReason`.
  """
  def send(client, link_id, channel, key, opts \\ []) do
    with true <- channel in PaymentLink.delivery_channels() || Error.invalid("DELIVERY_CHANNEL"),
         {:ok, body} <- send_body(channel, opts),
         :ok <- required_key(key),
         do:
           with_link(link_id, fn path ->
             Client.request(client, :post, path <> "/send", body: body, idempotency_key: key)
           end)
  end

  @doc """
  The link's QR code image (`GET /api/v1/payments/links/{linkId}/qr`).
  Options: `:format` (`"svg"` by default or `"png"`) and `:size` (pixels,
  128–2048). Returns `{:ok, %Lunixi.Response{bytes: image, content_type: type}}`;
  errors are read from the JSON envelope.
  """
  def qr(client, link_id, opts \\ []) do
    format = Keyword.get(opts, :format, "svg")
    size = Keyword.get(opts, :size)

    cond do
      format not in PaymentLink.qr_formats() ->
        Error.invalid("QR_FORMAT")

      not is_nil(size) and not (is_integer(size) and size in 128..2048) ->
        Error.invalid("QR_SIZE")

      true ->
        query =
          [{"format", format}] ++ if(size, do: [{"size", Integer.to_string(size)}], else: [])

        accept = if format == "png", do: "image/png", else: "image/svg+xml"

        with_link(link_id, fn path ->
          client
          |> Client.request(:get, path <> "/qr",
            query: query,
            accept: accept <> ", application/json"
          )
          |> image()
        end)
    end
  end

  @doc "Payment attempts on the link, newest first. Filters: `limit`, `cursor`, `includeTotal`, `state` (a value or a list)."
  def list_attempts(client, link_id, filters \\ []),
    do: with_link(link_id, &list_at(client, &1 <> "/attempts", filters, @attempt_filters))

  @doc "Successful payments on the link, with refund totals. Filters: `limit`, `cursor`, `includeTotal`."
  def list_payments(client, link_id, filters \\ []),
    do: with_link(link_id, &list_at(client, &1 <> "/payments", filters, @payment_filters))

  @doc """
  Link image, step 1 of 3 (`POST /api/v1/payments/links/images`): an upload
  target for a `"image/png"`, `"image/jpeg"` or `"image/webp"` file.
  `data` is `%{"assetId", "uploadUrl", "uploadMethod" => "PUT", "uploadHeaders", "expiresAt"}`.
  Step 2 is a PUT of the bytes to `uploadUrl` with exactly `uploadHeaders`
  before `expiresAt` (storage host, not the gateway: no access token, no
  signature); step 3 is `confirm_image_upload/2`. `upload_image/4` runs all
  three. A declared size over the image limit (2 MiB) is refused by the
  gateway before anything is uploaded. A target the SDK cannot use returns
  code `UPLOAD_TARGET`.
  """
  def create_image_upload(client, file_name, content_type, size_bytes) do
    cond do
      not (is_binary(file_name) and String.trim(file_name) != "" and
               String.length(file_name) <= 255) ->
        Error.invalid("IMAGE_FILE_NAME")

      content_type not in PaymentLink.image_content_types() ->
        Error.invalid("IMAGE_CONTENT_TYPE")

      not (is_integer(size_bytes) and size_bytes >= 1) ->
        Error.invalid("IMAGE_SIZE")

      true ->
        body = %{
          "fileName" => file_name,
          "contentType" => content_type,
          "sizeBytes" => size_bytes
        }

        client
        |> Client.request(:post, @images, body: body)
        |> upload_target()
    end
  end

  @doc """
  Link image, step 3 of 3 (`POST /api/v1/payments/links/images/{assetId}/confirm`):
  the gateway checks the stored bytes (declared type, at most 2 MiB and
  4096×4096 px) and publishes the image. `data` is
  `%{"assetId", "url", "state" => "PUBLISHED"}`; use `assetId` as the
  `imageAssetId` of a link or an item. Confirming before the PUT has landed is
  400 `media.confirm.object_missing` and can be retried.
  """
  def confirm_image_upload(client, asset_id) do
    if PaymentLink.asset_id?(asset_id) do
      client
      |> Client.request(:post, @images <> "/" <> asset_id <> "/confirm", body: %{})
      |> published()
    else
      Error.invalid("ASSET_ID")
    end
  end

  @doc """
  Uploads a link image in one call: `create_image_upload/4`, the PUT of
  `content` (a non-empty binary) to the presigned `uploadUrl`, then
  `confirm_image_upload/2`. The PUT does not go through the signed client and
  carries only `uploadHeaders`. A failed PUT is not retried: it returns
  `{:error, %Lunixi.Error{kind: :api, status: ..., code: ...}}` with the
  storage host's status and error code (for example `AccessDenied` once the
  URL has expired); call `upload_image/4` again for a new URL.
  """
  def upload_image(client, file_name, content_type, content) do
    if is_binary(content) and byte_size(content) > 0 do
      with {:ok, %Response{data: target}} <-
             create_image_upload(client, file_name, content_type, byte_size(content)),
           {:ok, settings} <- Client.settings(client),
           :ok <-
             Transport.upload(
               settings,
               target["uploadUrl"],
               Map.to_list(target["uploadHeaders"]),
               content
             ),
           do: confirm_image_upload(client, target["assetId"])
    else
      Error.invalid("IMAGE_CONTENT")
    end
  end

  defp list_at(client, path, filters, allowed) do
    with {:ok, query} <- list_query(filters, allowed),
         do: Client.request(client, :get, path, query: query)
  end

  defp list_query(filters, allowed) when is_list(filters) or is_map(filters) do
    filters
    |> Enum.map(fn {key, value} -> {to_string(key), value} end)
    |> Enum.reject(fn {_, value} -> value in [nil, "", []] end)
    |> Enum.reduce_while({:ok, []}, fn {key, value}, {:ok, query} ->
      case filter_value(value) do
        {:ok, text} when is_binary(text) ->
          if key in allowed,
            do: {:cont, {:ok, query ++ [{key, text}]}},
            else: {:halt, filter_error()}

        _ ->
          {:halt, filter_error()}
      end
    end)
  rescue
    _ -> filter_error()
  end

  defp list_query(_, _), do: filter_error()

  defp filter_value(values) when is_list(values) do
    texts = Enum.map(values, &filter_value/1)

    if Enum.all?(texts, &match?({:ok, _}, &1)),
      do: {:ok, Enum.map_join(texts, ",", fn {:ok, text} -> text end)},
      else: :error
  end

  defp filter_value(value) when is_binary(value) and byte_size(value) <= 2048, do: {:ok, value}
  defp filter_value(value) when is_integer(value), do: {:ok, Integer.to_string(value)}
  defp filter_value(value) when is_boolean(value), do: {:ok, to_string(value)}
  defp filter_value(%DateTime{} = value), do: {:ok, DateTime.to_iso8601(value)}
  defp filter_value(_), do: :error

  defp filter_error, do: Error.invalid("PAYMENT_LINK_FILTER")

  defp send_body(channel, opts) when is_list(opts) do
    Enum.reduce_while(opts, {:ok, %{"channel" => channel}}, fn {option, value}, {:ok, body} ->
      field = Map.get(@send_options, option)

      cond do
        is_nil(field) ->
          {:halt, Error.invalid("SEND_OPTION")}

        value in [nil, ""] ->
          {:cont, {:ok, body}}

        not is_binary(value) ->
          {:halt, Error.invalid("SEND_OPTION")}

        field == "locale" and value not in PaymentLink.locales() ->
          {:halt, Error.invalid("LOCALE")}

        true ->
          {:cont, {:ok, Map.put(body, field, value)}}
      end
    end)
  end

  defp send_body(_, _), do: Error.invalid("SEND_OPTION")

  defp image({:ok, %Response{content_type: type, bytes: bytes}} = result)
       when is_binary(type) and byte_size(bytes) > 0 do
    if String.starts_with?(String.downcase(type), "image/"),
      do: result,
      else: {:error, %Error{kind: :response, code: "QR_CONTENT_TYPE"}}
  end

  defp image({:ok, _}), do: {:error, %Error{kind: :response, code: "QR_CONTENT_TYPE"}}
  defp image(error), do: error

  # The SDK PUTs only to a target it can use as the contract describes: an
  # asset id, an http(s) URL with a host, the PUT method and string headers.
  defp upload_target({:ok, %Response{data: target}} = result) do
    headers = if is_map(target), do: target["uploadHeaders"]

    if is_map(target) and PaymentLink.asset_id?(target["assetId"]) and
         upload_url?(target["uploadUrl"]) and target["uploadMethod"] == "PUT" and
         is_map(headers) and Enum.all?(headers, &header?/1),
       do: result,
       else: {:error, %Error{kind: :response, code: "UPLOAD_TARGET"}}
  end

  defp upload_target(error), do: error

  defp upload_url?(url) when is_binary(url) do
    uri = URI.parse(url)

    uri.scheme in ["https", "http"] and is_binary(uri.host) and uri.host != "" and
      is_nil(uri.userinfo)
  rescue
    _ -> false
  end

  defp upload_url?(_), do: false

  defp header?({name, value}),
    do:
      is_binary(name) and Regex.match?(~r/\A[A-Za-z0-9!#$%&'*+.^_`|~-]{1,128}\z/, name) and
        is_binary(value) and byte_size(value) <= 8192 and
        not String.contains?(value, ["\r", "\n", <<0>>])

  defp published({:ok, %Response{data: image}} = result) do
    if is_map(image) and is_binary(image["assetId"]) and image["state"] == "PUBLISHED",
      do: result,
      else: {:error, %Error{kind: :response, code: "IMAGE_NOT_PUBLISHED"}}
  end

  defp published(error), do: error

  defp row_version(version) when is_integer(version) and version >= 0, do: :ok
  defp row_version(_), do: Error.invalid("ROW_VERSION")

  defp required_key(key),
    do: if(Guards.link_key?(key), do: :ok, else: Error.invalid("IDEMPOTENCY_KEY_REQUIRED"))

  defp optional_key(nil), do: :ok

  defp optional_key(key),
    do: if(Guards.link_key?(key), do: :ok, else: Error.invalid("IDEMPOTENCY_KEY"))

  defp with_link(link_id, fun),
    do:
      if(Guards.id?(link_id),
        do: fun.(@base <> "/" <> link_id),
        else: Error.invalid("RESOURCE_ID")
      )
end
