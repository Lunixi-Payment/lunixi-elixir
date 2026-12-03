defmodule Lunixi.Transport do
  @moduledoc false
  alias Lunixi.{Error, JSON, Response}

  def exchange(settings, method, path, body, signed_headers, token, key, actor \\ nil) do
    headers =
      if List.keymember?(signed_headers, "accept", 0),
        do: signed_headers,
        else: signed_headers ++ [{"accept", "application/json"}]

    headers = headers ++ [{"user-agent", "lunixi-elixir/1.0.1"}]

    headers = if token, do: headers ++ [{"authorization", "Bearer " <> token}], else: headers
    headers = if key, do: headers ++ [{"idempotency-key", key}], else: headers
    headers = if actor, do: headers ++ [{"x-actor-id", actor}], else: headers

    options = options(settings, settings.base_url <> path, method, headers, body, :tls)

    case Req.request(options) do
      {:ok, %{body: :lunixi_too_large}} -> {:error, %Error{kind: :response, code: "SIZE_LIMIT"}}
      {:ok, response} -> parse(response)
      {:error, _} -> {:error, %Error{kind: :transport, code: "REQUEST_FAILED"}}
    end
  rescue
    _ -> {:error, %Error{kind: :transport, code: "REQUEST_FAILED"}}
  catch
    _, _ -> {:error, %Error{kind: :transport, code: "REQUEST_FAILED"}}
  end

  # PUT of a file to a presigned storage URL. Only the given headers are sent:
  # no access token, signature, digest or idempotency key, and the request
  # never goes to the gateway. Not retried; the URL itself is never reported.
  def upload(settings, url, headers, bytes) do
    scheme = if String.starts_with?(url, "http://"), do: :plain, else: :tls
    options = options(settings, url, :put, headers, bytes, scheme)

    case Req.request(options) do
      {:ok, %{status: status}} when status in 200..299 ->
        :ok

      {:ok, %{body: :lunixi_too_large, status: status}} ->
        {:error, %Error{kind: :api, status: status, code: "STORAGE_UPLOAD"}}

      {:ok, %{status: status, body: body}} ->
        {:error, %Error{kind: :api, status: status, code: storage_code(body)}}

      {:error, _} ->
        {:error, %Error{kind: :transport, code: "STORAGE_UPLOAD_FAILED"}}
    end
  rescue
    _ -> {:error, %Error{kind: :transport, code: "STORAGE_UPLOAD_FAILED"}}
  catch
    _, _ -> {:error, %Error{kind: :transport, code: "STORAGE_UPLOAD_FAILED"}}
  end

  # PUT of one bulk screening file part to its signed storage URL: only the
  # body and its content-length, never the access token, signature or key.
  # Answers the part's ETag, verbatim. Not retried.
  def upload_part(settings, url, bytes) do
    scheme = if String.starts_with?(url, "http://"), do: :plain, else: :tls
    headers = [{"content-length", Integer.to_string(byte_size(bytes))}]

    case Req.request(options(settings, url, :put, headers, bytes, scheme)) do
      {:ok, %{status: status} = response} when status in 200..299 ->
        case List.first(Req.Response.get_header(response, "etag")) do
          etag when is_binary(etag) and etag != "" -> {:ok, etag}
          _ -> {:error, %Error{kind: :api, status: status, code: "STORAGE_ETAG_MISSING"}}
        end

      {:ok, %{body: :lunixi_too_large, status: status}} ->
        {:error, %Error{kind: :api, status: status, code: "STORAGE_UPLOAD"}}

      {:ok, %{status: status, body: body}} ->
        {:error, %Error{kind: :api, status: status, code: storage_code(body)}}

      {:error, _} ->
        {:error, %Error{kind: :transport, code: "STORAGE_UPLOAD_FAILED"}}
    end
  rescue
    _ -> {:error, %Error{kind: :transport, code: "STORAGE_UPLOAD_FAILED"}}
  catch
    _, _ -> {:error, %Error{kind: :transport, code: "STORAGE_UPLOAD_FAILED"}}
  end

  # S3-compatible storage answers errors as XML: `<Error><Code>AccessDenied</Code>…`.
  defp storage_code(body) when is_binary(body) do
    case Regex.run(~r/<Code>([A-Za-z0-9.]{1,64})<\/Code>/, body) do
      [_, code] -> code
      _ -> "STORAGE_UPLOAD"
    end
  end

  defp storage_code(_), do: "STORAGE_UPLOAD"

  defp options(settings, url, method, headers, body, scheme) do
    roots =
      if settings.additional_ca_certificates == [],
        do: :public_key.cacerts_get(),
        else: :public_key.cacerts_get() ++ settings.additional_ca_certificates

    into = fn {:data, chunk}, {request, response} ->
      case response.body do
        :lunixi_too_large ->
          {:halt, {request, response}}

        acc when byte_size(acc) + byte_size(chunk) > settings.max_response_bytes ->
          {:halt, {request, %{response | body: :lunixi_too_large}}}

        acc ->
          {:cont, {request, %{response | body: acc <> chunk}}}
      end
    end

    [
      url: url,
      method: method,
      headers: headers,
      body: body,
      retry: false,
      retry_log_level: false,
      redirect: false,
      raw: true,
      compressed: false,
      receive_timeout: settings.timeout,
      request_timeout: settings.timeout,
      connect_options: connect_options(scheme, settings.timeout, roots),
      into: into
    ]
  end

  # A plain-http storage URL (a local object store) carries no TLS settings.
  defp connect_options(:plain, timeout, _roots),
    do: [timeout: min(timeout, 10_000), protocols: [:http1]]

  defp connect_options(:tls, timeout, roots),
    do: [
      timeout: min(timeout, 10_000),
      protocols: [:http1],
      transport_opts: [verify: :verify_peer, cacerts: roots]
    ]

  defp parse(response) do
    content_type = List.first(Req.Response.get_header(response, "content-type"))
    request_id = List.first(Req.Response.get_header(response, "x-request-id"))
    request_id = if Lunixi.Guards.header?(request_id, 200), do: request_id

    result = %Response{
      status: response.status,
      request_id: request_id,
      content_type: content_type,
      retry_after: retry_after(List.first(Req.Response.get_header(response, "retry-after")))
    }

    if (is_binary(content_type) and String.contains?(String.downcase(content_type), "json")) or
         String.starts_with?(String.trim_leading(response.body), ["{", "["]) do
      case JSON.decode(response.body) do
        {:ok, envelope} ->
          {:ok,
           %{
             result
             | envelope: envelope,
               data:
                 if(is_map(envelope), do: Map.get(envelope, "data", envelope), else: envelope),
               page_info: if(is_map(envelope), do: Map.get(envelope, "pageInfo"))
           }}

        _ ->
          {:error, %Error{kind: :response, code: "INVALID_JSON"}}
      end
    else
      {:ok, %{result | bytes: response.body}}
    end
  end

  defp retry_after(value) when is_binary(value) and byte_size(value) <= 16 do
    case Integer.parse(String.trim(value)) do
      {seconds, ""} when seconds >= 0 -> seconds
      _ -> nil
    end
  end

  defp retry_after(_), do: nil
end
