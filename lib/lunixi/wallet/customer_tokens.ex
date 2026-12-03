defmodule Lunixi.Wallet.CustomerTokens do
  @moduledoc false
  # Customer session tokens of the merchant-vouched wallet session: the token
  # store calls, typed session errors, the stored record and the single-flight
  # refresh (per customer key across every portal of one Lunixi.Client; the
  # client process holds the flights).

  alias Lunixi.{Error, Response}

  @session_ended ~w(AUTH_SESSION_EXPIRED AUTH_REFRESH_INVALID AUTH_CUSTOMER_REAUTH_REQUIRED AUTH_DEVICE_REVERIFY_REQUIRED)
  @binding ~w(AUTH_SESSION_BINDING_MISMATCH AUTH_SESSION_BINDING_REQUIRED)
  # How long to wait for another process's refresh (gateway lock: 5 s).
  @waits [250, 500, 1_000, 1_500]

  @doc false
  def waits, do: @waits

  @doc false
  def now, do: System.os_time(:second)

  # ── Errors ────────────────────────────────────────────────────────────────

  @doc false
  # A non-2xx answer of a customer session route or portal call as an error:
  # the typed session kinds, otherwise kind :api. `session_ended` turns any
  # other code into an ended session.
  def typed_error(%Response{} = response, customer_key, session_ended) do
    code = if is_map(response.envelope), do: Map.get(response.envelope, "code")

    code =
      if is_binary(code) and Regex.match?(~r/^[A-Za-z0-9_.:-]{1,128}$/, code),
        do: code,
        else: "HTTP_ERROR"

    base = %Error{
      kind: :api,
      status: response.status,
      code: code,
      request_id: response.request_id,
      retry_after: response.retry_after,
      customer_key: customer_key
    }

    classify(base, session_ended)
  end

  @doc false
  # An error of the refresh call (already typed or kind :api) naming the customer.
  def with_customer(%Error{} = error, customer_key) do
    error = if is_nil(error.customer_key), do: %{error | customer_key: customer_key}, else: error
    if error.kind == :api, do: classify(error, false), else: error
  end

  def with_customer(error, _customer_key), do: error

  defp classify(%Error{code: code} = error, session_ended) do
    cond do
      code == "WALLET_CUSTOMER_SESSION_NOT_ISSUED" ->
        %{error | kind: :wallet_customer_session_not_issued, customer_key: nil}

      code == "WALLET_CUSTOMER_REVOKE_INCOMPLETE" ->
        %{error | kind: :wallet_customer_revoke_incomplete, customer_key: nil}

      code in @binding ->
        %{error | kind: :wallet_customer_session_binding, session_ended: false}

      code == "AUTH_REFRESH_REUSED" ->
        %{error | kind: :wallet_customer_refresh_reused, session_ended: true}

      code in @session_ended or session_ended ->
        %{error | kind: :wallet_customer_session_expired, session_ended: true}

      true ->
        %{error | customer_key: nil}
    end
  end

  @doc false
  def session_ended?({:error, %Error{session_ended: true}}), do: true
  def session_ended?(%Error{session_ended: true}), do: true
  def session_ended?(_), do: false

  @doc false
  # No session stored (or its refresh token expired): status 0, no code.
  def missing(customer_key),
    do:
      {:error,
       %Error{
         kind: :wallet_customer_session_expired,
         status: 0,
         customer_key: customer_key,
         session_ended: true
       }}

  # ── Store ─────────────────────────────────────────────────────────────────

  @doc false
  def store_get(store, key) do
    {module, state} = split(store)

    case module.get(state, key) do
      {:ok, record} when is_nil(record) or is_map(record) -> {:ok, record}
      _ -> store_error()
    end
  rescue
    _ -> store_error()
  end

  @doc false
  def store_set(store, key, record), do: store_write(store, :set, [key, record])

  @doc false
  def store_delete(store, key), do: store_write(store, :delete, [key])

  defp store_write(store, name, args) do
    {module, state} = split(store)
    if apply(module, name, [state | args]) == :ok, do: :ok, else: store_error()
  rescue
    _ -> store_error()
  end

  defp locked(store, key, fun) do
    {module, state} = split(store)

    if function_exported?(module, :with_lock, 3),
      do: module.with_lock(state, key, fun),
      else: fun.()
  end

  @doc false
  def valid_store?(store) do
    {module, _} = split(store)

    is_atom(module) and Code.ensure_loaded?(module) and
      Enum.all?([get: 2, set: 3, delete: 2], fn {name, arity} ->
        function_exported?(module, name, arity)
      end)
  rescue
    _ -> false
  end

  defp split({module, state}), do: {module, state}
  defp split(module), do: {module, nil}

  defp store_error, do: {:error, %Error{kind: :token_store, code: "TOKEN_STORE"}}

  # ── Records ───────────────────────────────────────────────────────────────

  @doc false
  # The stored record of a complete / refresh answer (its data).
  def session_record(issued, previous, now) do
    data = if is_map(issued), do: Lunixi.Routes.fields(issued, "SESSION"), else: %{}
    access = data["accessToken"]
    refresh = data["refreshToken"]
    expires_in = data["expiresIn"]
    refresh_expires_at = data["refreshExpiresAt"]

    if is_binary(access) and String.starts_with?(access, "at_cust_") and is_binary(refresh) and
         String.starts_with?(refresh, "at_custr_") and is_number(expires_in) and expires_in > 0 and
         is_number(refresh_expires_at) do
      {:ok,
       %{
         "accessToken" => access,
         "refreshToken" => refresh,
         "sessionId" =>
           if(is_binary(data["sessionId"]),
             do: data["sessionId"],
             else: previous && previous["sessionId"]
           ),
         "expiresAt" => now + floor(expires_in),
         "refreshExpiresAt" => floor(refresh_expires_at)
       }}
    else
      {:error, %Error{kind: :response, code: "CUSTOMER_SESSION_TOKENS"}}
    end
  catch
    {Lunixi.Routes, _} -> {:error, %Error{kind: :response, code: "CUSTOMER_SESSION_TOKENS"}}
  end

  @doc false
  # The stored record; a missing one is an ended session (status 0).
  def read(store, key) do
    case store_get(store, key) do
      {:ok, nil} ->
        missing(key)

      {:ok,
       %{"accessToken" => a, "refreshToken" => r, "expiresAt" => e, "refreshExpiresAt" => x} =
           record}
      when is_binary(a) and is_binary(r) and is_integer(e) and is_integer(x) ->
        {:ok, record}

      {:ok, _} ->
        Error.invalid("TOKEN_STORE_RECORD")

      error ->
        error
    end
  end

  # ── Refresh ───────────────────────────────────────────────────────────────

  @doc false
  # An access token valid for at least `skew` more seconds; refreshed first otherwise.
  def access_token(client, store, key, skew, opts \\ []) do
    with {:ok, record} <- read(store, key) do
      if record["expiresAt"] - skew > now() do
        {:ok, record["accessToken"]}
      else
        with {:ok, fresh} <- refresh(client, store, key, record["accessToken"], opts),
             do: {:ok, fresh["accessToken"]}
      end
    end
  end

  @doc false
  # Refreshes the customer's session once, however many callers ask at the
  # same time. `stale` is the access token the caller found unusable: when the
  # store already holds another, unexpired one, it is used and no refresh is
  # sent. opts: :refresher (fn refresh_token -> {:ok, data} | {:error, error}),
  # :sleep (fn milliseconds).
  def refresh(client, store, key, stale, opts \\ []) do
    case GenServer.call(client, {:wallet_refresh_join, key}, :infinity) do
      :leader ->
        result =
          try do
            locked(store, key, fn -> rotate(client, store, key, stale, opts) end)
          rescue
            _ -> {:error, %Error{kind: :wallet_customer_session, code: "REFRESH_FAILED"}}
          end

        GenServer.call(client, {:wallet_refresh_done, key, result}, :infinity)
        result

      result ->
        result
    end
  catch
    :exit, _ -> {:error, %Error{kind: :transport, code: "CLIENT_UNAVAILABLE"}}
  end

  defp rotate(client, store, key, stale, opts) do
    with {:ok, current} <- read(store, key) do
      now = now()

      cond do
        current["accessToken"] != stale and current["expiresAt"] > now ->
          {:ok, current}

        current["refreshExpiresAt"] <= now ->
          with :ok <- store_delete(store, key), do: missing(key)

        true ->
          send_refresh(client, store, key, current, opts)
      end
    end
  end

  defp send_refresh(client, store, key, current, opts) do
    refresher =
      Keyword.get(opts, :refresher, fn token ->
        Lunixi.Wallet.CustomerSessions.refresh(client, token)
      end)

    case refresher.(current["refreshToken"]) do
      {:ok, issued} ->
        with {:ok, record} <- session_record(issued, current, now()),
             :ok <- store_set(store, key, record),
             do: {:ok, record}

      {:error, %Error{code: "AUTH_REFRESH_IN_PROGRESS"} = error} ->
        await_other_refresh(store, key, current["refreshToken"], error, opts)

      {:error, error} ->
        typed = with_customer(error, key)

        if session_ended?(typed) do
          with :ok <- store_delete(store, key), do: {:error, typed}
        else
          {:error, typed}
        end
    end
  end

  # Another process holds the gateway's refresh lock for this session. The
  # same refresh token is never sent again (it may already be rotated, which
  # would revoke the session): wait for the other process to store the new
  # tokens.
  defp await_other_refresh(store, key, old_refresh_token, %Error{} = error, opts) do
    sleep = Keyword.get(opts, :sleep, &Process.sleep/1)

    Enum.reduce_while(@waits, nil, fn wait, _ ->
      sleep.(wait)

      case store_get(store, key) do
        {:ok, %{"refreshToken" => token, "expiresAt" => expires} = record}
        when token != old_refresh_token and is_integer(expires) ->
          if expires > now(), do: {:halt, {:ok, record}}, else: {:cont, nil}

        _ ->
          {:cont, nil}
      end
    end) ||
      {:error,
       %Error{
         error
         | kind: :wallet_customer_session,
           code: "AUTH_REFRESH_IN_PROGRESS",
           customer_key: key,
           session_ended: false
       }}
  end
end
