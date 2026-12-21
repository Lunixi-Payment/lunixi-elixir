defmodule Lunixi.Client do
  @moduledoc """
  Supervised per-merchant client. Token refresh and signing are serialized;
  protected API calls execute concurrently in their caller processes.
  Use a separate named child for each merchant key. State is never persisted.
  """
  use GenServer
  alias Lunixi.{Config, Error, Guards, JSON, Signing, Transport}
  @methods [:get, :post, :put, :patch, :delete]
  @accepts [
    "application/json",
    "application/pdf, application/json",
    "image/svg+xml, application/json",
    "image/png, application/json",
    "text/csv, application/json"
  ]
  @payment_links "/api/v1/payments/links"
  @physical_pos "/api/v1/physical-pos"
  @wallet "/api/v1/wallet"
  @wallet_portal "/api/portal/v1/wallet"
  @long_key_bases ["/api/v1/insurance", "/api/v1/bank-connect"]
  @field_path ~r/\A[A-Za-z0-9_.\[\]]{1,200}\z/
  @route_key_bases [
    "/api/v1/subscriptions",
    "/api/panel/v1/subscriptions",
    "/api/v1/kyc",
    "/api/v1/marketplace"
  ]
  @doc "Starts a client with `config: %Lunixi.Config{}` and an optional supervisor name."
  def start_link(opts) do
    with {:ok, config} <- Config.validate(Keyword.get(opts, :config)) do
      GenServer.start_link(__MODULE__, config, Keyword.take(opts, [:name]))
    end
  end

  @doc false
  def child_spec(opts),
    do: %{id: Keyword.get(opts, :name, make_ref()), start: {__MODULE__, :start_link, [opts]}}

  @doc false
  # Transport limits without credentials, for requests that must not be signed
  # (the presigned storage upload of a payment-link image).
  def settings(client), do: call(client, :settings, 125_000)

  @doc "Clears only the matching cached token; key rotation requires a new supervised client."
  def invalidate_token(client), do: call(client, {:invalidate, :all}, 5_000)

  @doc """
  Sends a documented merchant API request through shared signing and bounded transport.

  Options: `:body`, `:query`, `:idempotency_key`, `:actor_id` (sent as `X-Actor-Id`),
  `:bearer` (sent as `Authorization: Bearer` instead of the merchant access token:
  the wallet customer session of the portal routes; a 401 is then returned, never
  answered by minting a merchant token), `:reauth` (`false`: a 401 is returned at
  once), `:end_user_ip` (sent as `X-Lunixi-End-User-Ip`, an IPv4 or IPv6 address;
  a signal only, not signed) and `:accept`
  (`"application/json"` by default; `"application/pdf, application/json"` for a
  document download and `"image/svg+xml, application/json"` or
  `"image/png, application/json"` for an image and `"text/csv, application/json"`
  for a CSV report, whose 2xx bytes are returned in `Lunixi.Response.bytes`
  while errors stay JSON).
  """
  def request(client, method, path, opts \\ []),
    do: send_request(client, method, path, opts, false)

  @doc false
  # Like request/4, but every HTTP answer comes back as `{:ok, %Lunixi.Response{}}`
  # (non-2xx included) so the caller can read its envelope and headers. An
  # error after the request was sent (no answer, unreadable answer) is
  # `{:error, {:no_answer, %Lunixi.Error{}}}`; any other `{:error, %Lunixi.Error{}}`
  # means nothing was sent. `retry: false` turns off the transient retries.
  def answer(client, method, path, opts \\ []), do: send_request(client, method, path, opts, true)

  defp send_request(client, method, path, opts, answer) do
    body = Keyword.get(opts, :body)
    key = Keyword.get(opts, :idempotency_key)
    actor = Keyword.get(opts, :actor_id)
    query = Keyword.get(opts, :query, [])
    accept = Keyword.get(opts, :accept, "application/json")
    bearer = Keyword.get(opts, :bearer)

    with :ok <- validate(method, path, body, key),
         true <- (is_nil(bearer) or Guards.header?(bearer, 8192)) || Error.invalid("BEARER"),
         {:ok, end_user_ip} <- Lunixi.Wallet.Rules.end_user_ip(Keyword.get(opts, :end_user_ip)),
         true <-
           (is_nil(actor) or
              (is_binary(actor) and Regex.match?(~r/^[A-Za-z0-9._@+-]{1,64}$/, actor))) ||
             Error.invalid("ACTOR_ID"),
         true <- accept in @accepts || Error.invalid("ACCEPT"),
         true <-
           (not Lunixi.Money.fiat_route?(path) or Lunixi.Money.fields?(body)) ||
             Error.invalid("MONEY_STRING"),
         {:ok, encoded} <- encode_body(body),
         {:ok, target} <- target(path, query),
         {:ok, settings} <- call(client, :settings, 125_000) do
      request = %{
        method: method,
        target: target,
        path: path,
        body: encoded,
        key: key,
        actor: actor,
        accept: accept,
        answer: answer,
        retry: Keyword.get(opts, :retry, true) != false,
        reauth: Keyword.get(opts, :reauth, true) != false and is_nil(bearer),
        bearer: bearer,
        end_user_ip: end_user_ip
      }

      loop(client, settings, request, 0, false)
    end
  rescue
    _ -> Error.invalid("REQUEST")
  end

  defp validate(method, path, body, key) do
    cond do
      method not in @methods or not Guards.path?(path) ->
        Error.invalid("METHOD_OR_PATH")

      not is_nil(key) and not key?(path, key) ->
        Error.invalid("IDEMPOTENCY_KEY")

      method == :get and not is_nil(body) ->
        Error.invalid("GET_BODY")

      method == :post and financial?(path) and not Guards.key?(key) ->
        Error.invalid("IDEMPOTENCY_KEY_REQUIRED")

      true ->
        validate_payment(path, body)
    end
  end

  defp validate_payment(path, body)
       when path in [
              "/api/v1/payments/intents",
              "/api/v1/payments/marketplace/intents",
              "/api/v1/payments/direct/payment"
            ] do
    cond do
      not is_map(body) ->
        Error.invalid("PAYMENT_OBJECT")

      Enum.any?(
        ["price", :price, "paidPrice", :paidPrice, "autoCapture", :autoCapture],
        &Map.has_key?(body, &1)
      ) ->
        Error.invalid("REMOVED_PAYMENT_FIELD")

      not Guards.money?(Map.get(body, "amount", Map.get(body, :amount))) ->
        Error.invalid("INTEGER_MINOR_AMOUNT")

      path == "/api/v1/payments/intents" and
          (Map.has_key?(body, "installment") or Map.has_key?(body, :installment)) ->
        Error.invalid("INTENT_INSTALLMENT")

      true ->
        :ok
    end
  end

  defp validate_payment(path, body) do
    operation = Regex.match?(~r{\A/api/v1/payments/(?:split/)?[^/]+/(?:capture|refund)\z}, path)

    if operation and is_map(body) and
         Enum.any?(["amount", :amount], fn key ->
           Map.has_key?(body, key) and not Guards.money?(Map.get(body, key))
         end), do: Error.invalid("INTEGER_MINOR_AMOUNT"), else: :ok
  end

  defp key?(path, key) do
    cond do
      under?(path, @wallet) or under?(path, @wallet_portal) ->
        Guards.wallet_key?(key)

      Enum.any?(@route_key_bases, &under?(path, &1)) ->
        Guards.route_key?(key)

      Enum.any?([@payment_links, @physical_pos | @long_key_bases], &under?(path, &1)) ->
        Guards.link_key?(key)

      true ->
        Guards.key?(key)
    end
  end

  defp under?(path, base), do: path == base or String.starts_with?(path, base <> "/")

  defp financial?(path),
    do:
      path in [
        "/api/v1/payments/intents",
        "/api/v1/payments/marketplace/intents",
        "/api/v1/payments/direct/payment",
        "/api/v1/payments/split"
      ] or
        (String.starts_with?(path, "/api/v1/payments/") and
           String.ends_with?(path, ["/capture", "/refund", "/refund-to-wallet", "/void"]))

  defp encode_body(nil), do: {:ok, nil}

  defp encode_body(body) do
    with {:ok, encoded} <- JSON.encode(body) do
      if byte_size(encoded) <= 8_388_608, do: {:ok, encoded}, else: Error.invalid("BODY_SIZE")
    end
  end

  defp target(path, query) do
    encoded = if query in [[], %{}], do: "", else: "?" <> URI.encode_query(query)
    value = path <> encoded
    if byte_size(value) <= 16_384, do: {:ok, value}, else: Error.invalid("QUERY_SIZE")
  end

  defp loop(client, settings, request, retries, refreshed) do
    %{method: method, target: target, path: path, body: body, key: key} = request
    safe = method == :get or not is_nil(key)
    max_retries = if request.retry, do: settings.max_retries, else: 0

    with {:ok, token} <- bearer_or_token(client, request.bearer, settings),
         {:ok, headers} <- call(client, {:sign, method, target, body}, settings.timeout + 1_000) do
      ip = if request.end_user_ip, do: [{"x-lunixi-end-user-ip", request.end_user_ip}], else: []

      result =
        Transport.exchange(
          settings,
          method,
          target,
          body,
          headers ++ [{"accept", request.accept}] ++ ip,
          token,
          key,
          request.actor
        )

      cond do
        match?({:ok, %{status: status}} when status in 200..299, result) ->
          validate_money_result(path, result)

        pending_split?(path, result) ->
          validate_money_result(path, result)

        match?({:ok, %{status: 401}}, result) and safe and not refreshed and request.reauth ->
          call(client, {:invalidate, token}, 5_000)
          loop(client, settings, request, retries, true)

        safe and retries < max_retries and retry?(result) ->
          Process.sleep(100 * Integer.pow(2, retries))
          loop(client, settings, request, retries + 1, refreshed)

        request.answer ->
          answered(result)

        true ->
          as_result(result)
      end
    end
  end

  defp bearer_or_token(client, nil, settings), do: call(client, :token, settings.timeout + 1_000)
  defp bearer_or_token(_client, bearer, _settings), do: {:ok, bearer}

  defp validate_money_result(path, {:ok, response} = result) do
    if not Lunixi.Money.fiat_route?(path) or Lunixi.Money.fields?(response.envelope, true),
      do: result,
      else: Error.invalid("MONEY_STRING")
  end

  defp retry?({:error, %Error{kind: kind}}), do: kind in [:transport, :response]
  defp retry?({:ok, %{status: status}}), do: status in [429, 500, 502, 503, 504]

  defp as_result({:ok, response}) do
    code = if is_map(response.envelope), do: Map.get(response.envelope, "code")

    code =
      if is_binary(code) and Regex.match?(~r/^[A-Za-z0-9_.:-]{1,128}$/, code),
        do: code,
        else: "HTTP_ERROR"

    {:error,
     %Error{
       kind: :api,
       status: response.status,
       code: code,
       request_id: response.request_id,
       fields: field_paths(code, response.envelope),
       reason: api_reason(code, response.envelope),
       details: api_details(code, response.envelope)
     }}
  end

  defp as_result(error), do: error

  # The message is read only to classify this one refusal; it is not kept.
  defp api_reason("WALLET_VALIDATION", %{"message" => message}) when is_binary(message) do
    if Regex.match?(~r/quote expired:.*re-quote required/iu, message),
      do: "fee_requote_required"
  end

  defp api_reason(_, _), do: nil

  defp api_details("WALLET_BULK_INSUFFICIENT_FUNDS", %{"details" => %{} = details}),
    do: safe_details(details, Lunixi.Wallet.Values.bulk_insufficient_funds_detail_fields())

  # The end user a 409 of end user create / reopen found (a CLOSED one can be reopened).
  defp api_details("WALLET_ENDUSER_EXISTS", %{"details" => %{} = details}),
    do: safe_details(details, ~w(endUserId status matchedBy))

  defp api_details(_, _), do: nil

  defp safe_details(details, keys) do
    kept =
      for key <- keys,
          value = Map.get(details, key),
          is_binary(value) and Regex.match?(~r/\A[A-Za-z0-9_.:-]{1,64}\z/, value),
          into: %{},
          do: {key, value}

    if kept == %{}, do: nil, else: kept
  end

  # `details.fields` of an order / subscription customer field error: field
  # paths only, never values.
  defp field_paths(code, %{"details" => %{"fields" => [_ | _] = fields}})
       when code in [
              "payment.order.field_required",
              "payment.order.field_invalid",
              "subscription.customer.field_required",
              "subscription.customer.field_invalid"
            ] do
    paths = Enum.filter(fields, &(is_binary(&1) and Regex.match?(@field_path, &1)))
    if paths == [], do: nil, else: Enum.take(paths, 100)
  end

  defp field_paths(_, _), do: nil

  defp answered({:ok, _} = result), do: result
  defp answered({:error, error}), do: {:error, {:no_answer, error}}

  defp pending_split?("/api/v1/payments/split", {:ok, %{status: 400, data: data}})
       when is_map(data),
       do:
         is_binary(data["splitPaymentId"]) and
           data["status"] in [
             "COMPOSING",
             "AUTHORIZING",
             "AWAITING_3DS",
             "AWAITING_ACTION",
             "AWAITING_CREDIT_APPROVAL",
             "AWAITING_REPLACEMENT_CARD",
             "AUTHORIZED",
             "CAPTURING"
           ]

  defp pending_split?(_, _), do: false

  defp call(client, message, timeout) do
    GenServer.call(client, message, timeout)
  catch
    :exit, _ -> {:error, %Error{kind: :transport, code: "CLIENT_UNAVAILABLE"}}
  end

  @impl true
  def init(config), do: {:ok, %{config: config, token: nil, expiry: 0, wallet_refresh: %{}}}
  @impl true
  def handle_call(:settings, _from, state),
    do: {:reply, {:ok, %{state.config | private_key: nil, key_id: nil}}, state}

  def handle_call({:invalidate, token}, _from, state) do
    state =
      if token == :all or token == state.token, do: %{state | token: nil, expiry: 0}, else: state

    {:reply, :ok, state}
  end

  def handle_call({:sign, method, path, body}, _from, state),
    do: {:reply, {:ok, Signing.headers(state.config, method, path, body)}, state}

  # Wallet customer session refresh, one at a time per customer key across every
  # portal of this client: the first caller leads (and is monitored), the others
  # wait for its result.
  def handle_call({:wallet_refresh_join, customer_key}, {pid, _} = from, state) do
    case Map.fetch(state.wallet_refresh, customer_key) do
      {:ok, flight} ->
        flight = %{flight | waiters: [from | flight.waiters]}
        {:noreply, %{state | wallet_refresh: Map.put(state.wallet_refresh, customer_key, flight)}}

      :error ->
        ref = Process.monitor(pid)
        flight = %{leader: pid, ref: ref, waiters: []}

        {:reply, :leader,
         %{state | wallet_refresh: Map.put(state.wallet_refresh, customer_key, flight)}}
    end
  end

  def handle_call({:wallet_refresh_done, customer_key, result}, {pid, _}, state) do
    case Map.fetch(state.wallet_refresh, customer_key) do
      {:ok, %{leader: ^pid} = flight} ->
        Process.demonitor(flight.ref, [:flush])
        Enum.each(flight.waiters, &GenServer.reply(&1, result))
        {:reply, :ok, %{state | wallet_refresh: Map.delete(state.wallet_refresh, customer_key)}}

      _ ->
        {:reply, :ok, state}
    end
  end

  def handle_call(:token, _from, state) do
    if state.token && System.monotonic_time(:millisecond) < state.expiry do
      {:reply, {:ok, state.token}, state}
    else
      case authenticate(state.config) do
        {:ok, token, lifetime} ->
          {:reply, {:ok, token},
           %{state | token: token, expiry: System.monotonic_time(:millisecond) + lifetime}}

        error ->
          {:reply, error, state}
      end
    end
  end

  defp authenticate(config) do
    headers = Signing.headers(config, :post, "/api/v1/auth/token", nil)

    case Transport.exchange(config, :post, "/api/v1/auth/token", nil, headers, nil, nil) do
      {:ok, %{status: status, data: data}} when status in 200..299 and is_map(data) ->
        token = data["access_token"]
        ttl = data["expires_in"]

        if Guards.header?(token, 8192) and is_integer(ttl) and ttl in 1..86_400 do
          {:ok, token, ttl * 1_000 - min(30_000, div(ttl * 1_000, 2))}
        else
          {:error, %Error{kind: :response, code: "AUTH_RESPONSE"}}
        end

      {:ok, _} = response ->
        as_result(response)

      error ->
        error
    end
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Enum.find(state.wallet_refresh, fn {_, flight} -> flight.ref == ref end) do
      {customer_key, flight} ->
        error = {:error, %Error{kind: :wallet_customer_session, code: "REFRESH_INTERRUPTED"}}
        Enum.each(flight.waiters, &GenServer.reply(&1, error))
        {:noreply, %{state | wallet_refresh: Map.delete(state.wallet_refresh, customer_key)}}

      nil ->
        {:noreply, state}
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def format_status(status),
    do:
      Map.new(status, fn {key, value} ->
        {key,
         if(key in [:state, :message, :reason],
           do: :redacted,
           else: if(key == :log, do: [], else: value)
         )}
      end)
end
