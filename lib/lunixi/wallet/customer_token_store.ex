defmodule Lunixi.Wallet.CustomerTokenStore do
  @moduledoc """
  Where `Lunixi.Wallet.Portal` keeps each customer's session tokens, one
  record per customer key. Pass it as `{module, state}` (or a bare module,
  whose `state` is `nil`); every callback receives that `state`.

  A record is a map with the wire names `"accessToken"`, `"refreshToken"`,
  `"sessionId"`, `"expiresAt"` and `"refreshExpiresAt"` (epoch seconds,
  integers). The tokens are secrets: encrypt the records at rest. Each portal
  call and each refresh also carries the signature of the key that opened the
  session, so a leaked token alone does not open the wallet; keep them
  encrypted all the same.

  Refresh is single-flight per customer key inside one `Lunixi.Client`.
  Implement `c:with_lock/3` when several nodes or processes outside that
  client share the store: a refresh token sent twice revokes the whole
  session (401 `AUTH_REFRESH_REUSED`). A failing callback returns
  `{:error, reason}`; the portal reports it as `%Lunixi.Error{kind:
  :token_store}`.
  """

  @type token_record :: %{optional(String.t()) => term()}

  @doc "The customer's record, `{:ok, nil}` when there is none."
  @callback get(state :: term(), customer_key :: String.t()) ::
              {:ok, token_record() | nil} | {:error, term()}

  @doc "Stores (replaces) the customer's record."
  @callback set(state :: term(), customer_key :: String.t(), token_record()) ::
              :ok | {:error, term()}

  @doc "Removes the customer's record."
  @callback delete(state :: term(), customer_key :: String.t()) :: :ok | {:error, term()}

  @doc "Runs `fun` while holding a lock that other nodes sharing the store respect; returns its result."
  @callback with_lock(state :: term(), customer_key :: String.t(), fun :: (-> term())) :: term()

  @optional_callbacks with_lock: 3
end

defmodule Lunixi.Wallet.InMemoryCustomerTokenStore do
  @moduledoc """
  In-memory `Lunixi.Wallet.CustomerTokenStore` (an `Agent`): one node only,
  for tests and single-node applications. Start it under your supervisor and
  pass `{Lunixi.Wallet.InMemoryCustomerTokenStore, pid_or_name}`.
  """
  @behaviour Lunixi.Wallet.CustomerTokenStore
  use Agent

  @doc "Starts an empty store; `:name` registers it."
  def start_link(opts \\ []), do: Agent.start_link(fn -> %{} end, Keyword.take(opts, [:name]))

  @impl true
  def get(store, customer_key), do: {:ok, Agent.get(store, &Map.get(&1, customer_key))}

  @impl true
  def set(store, customer_key, record),
    do: Agent.update(store, &Map.put(&1, customer_key, record))

  @impl true
  def delete(store, customer_key), do: Agent.update(store, &Map.delete(&1, customer_key))
end
