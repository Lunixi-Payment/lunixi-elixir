defmodule Lunixi.BankConnect do
  @moduledoc """
  Bank accounts: your connected bank accounts, balances and transactions
  (`/api/v1/bank-connect`, product BANK_CONNECT).

  Every call is signed, reads included. Scopes: `bank-connect:view` for
  banks, connections, accounts and `request_sync/2`;
  `bank-connect:transactions:view` for balances and transactions (403
  `API_INSUFFICIENT_SCOPE` otherwise). The key decides the environment: a
  TEST key reads only test-environment accounts, a LIVE key only live ones.
  Connecting a bank and entering bank credentials happen in the Lunixi
  dashboard only; another organisation's or environment's record is 404.

  Money movement lives in `Lunixi.BankConnect.Transfers`,
  `Lunixi.BankConnect.TransferRecipients` (saved recipients) and
  `Lunixi.BankConnect.Fx` (scope `bank-connect:transfer`, a key with an IP
  allowlist, a connection whose `capabilities` include `OUTGOING_TRANSFER` /
  `FX_EXCHANGE`). The bank's merchant (POS) records are read with
  `Lunixi.BankConnect.PosAccounts` on a connection with `POS_ACQUIRING`.

  Filters are maps or keyword lists with the gateway's camelCase names and
  are checked before anything is sent (`Lunixi.BankConnect.Values.filters/1`):
  an unknown filter (`BANK_CONNECT_FILTER`), a value outside its set, a
  `limit` outside 1–100, more than 100 account ids or a malformed value
  (`BANK_CONNECT_FILTER_VALUE`), an amount that is not a minor-unit string
  (`MONEY_STRING`), `minAmountMinor` above `maxAmountMinor`
  (`BANK_CONNECT_AMOUNT_RANGE`), or `bookedTo` without `bookedFrom`, a
  reversed window or one wider than 92 days (`BANK_CONNECT_BOOKED_RANGE`).
  `status`, `canonicalType` and `accountId` take one value or a list.

  Answers are the envelope's `data`; lists return `{:ok, %Lunixi.Page{}}`
  (these lists never count rows) and the `iterate_*` functions stream every
  page. Webhooks: `Lunixi.BankConnect.Events` (`bank_account.*`),
  `Lunixi.BankConnect.TransferEvents` (`bank_transfer.*`),
  `Lunixi.BankConnect.PosEvents` (`bank_pos.*`) and
  `Lunixi.BankConnect.ConnectionEvents` (`bank_connection.*`).
  """

  alias Lunixi.{Client, Page, Routes}
  alias Lunixi.BankConnect.{Filters, Values}

  @base "/api/v1/bank-connect"

  @type client :: GenServer.server()
  @typedoc "A body or filter map (string or atom keys) or keyword list."
  @type fields :: map() | keyword()
  @type result :: {:ok, term()} | {:error, Lunixi.Error.t()}
  @type page :: {:ok, Page.t()} | {:error, Lunixi.Error.t()}

  @doc """
  The bank catalogue: whether each bank can be connected and what is read
  from it. Filters: `limit`, `cursor`.

  Each bank's `providers` lists the providers it can be connected through
  (`providerCode`, `displayName`, `kind` — `Values.provider_kinds/0`,
  `capabilities`, `onboardingMode` — `Values.onboarding_modes/0`,
  `recommended`), the recommended one first; empty for a `COMING_SOON` bank.
  The bank's `capabilities` are those of the recommended provider. The
  provider is chosen in the Lunixi dashboard.
  """
  @spec list_banks(client(), fields()) :: page()
  def list_banks(client, filters \\ %{}), do: list(client, "/banks", filters, "listBanks")

  @doc "Every bank of `list_banks/2` (a lazy `Stream`; a failed page raises its error)."
  @spec iterate_banks(client(), fields()) :: Enumerable.t()
  def iterate_banks(client, filters \\ %{}), do: stream(&list_banks(client, &1), filters)

  @doc """
  Your bank connections, newest first. Filters: `limit`, `cursor`, `status`
  (one or a list), `bankId`.

  A connection carries its provider (`providerCode`, `providerDisplayName`),
  `capabilities` (only the `ENABLED` features) and `capabilityStatus` —
  `%{"capability", "status", "reason"?, "since"?}` per feature
  (`Values.capability_statuses/0`, `Values.capability_status_reasons/0`).
  Changing the provider and turning features on or off happen in the Lunixi
  dashboard only.
  """
  @spec list_connections(client(), fields()) :: page()
  def list_connections(client, filters \\ %{}),
    do: list(client, "/connections", filters, "listConnections")

  @doc "Every connection of `list_connections/2` (a lazy `Stream`)."
  @spec iterate_connections(client(), fields()) :: Enumerable.t()
  def iterate_connections(client, filters \\ %{}),
    do: stream(&list_connections(client, &1), filters)

  @doc "One connection; 404 `bank_connect.connection.not_found` for an unknown one."
  @spec get_connection(client(), String.t()) :: result()
  def get_connection(client, connection_id), do: read(client, "/connections/", connection_id)

  @doc "Your connected accounts, newest first, each with its data `freshness`. Filters: `limit`, `cursor`, `connectionId`, `bankId`, `currency`, `status`."
  @spec list_accounts(client(), fields()) :: page()
  def list_accounts(client, filters \\ %{}),
    do: list(client, "/accounts", filters, "listAccounts")

  @doc "Every account of `list_accounts/2` (a lazy `Stream`)."
  @spec iterate_accounts(client(), fields()) :: Enumerable.t()
  def iterate_accounts(client, filters \\ %{}), do: stream(&list_accounts(client, &1), filters)

  @doc "One account; 404 `bank_connect.account.not_found` for an unknown one."
  @spec get_account(client(), String.t()) :: result()
  def get_account(client, account_id), do: read(client, "/accounts/", account_id)

  @doc """
  Asks for a fresh read of the account from the bank (HTTP 202,
  `POST /accounts/{accountId}/sync`). It never reads earlier than the bank's
  minimum interval: the answer is then `SCHEDULED` with `scheduledAt`, and a
  request while one is waiting joins it. Nothing is written, so no key is
  needed. New transactions arrive by the `bank_account.transaction.received`
  webhook. 409 `bank_connect.connection.not_active` when the connection is
  not `ACTIVE` or `DEGRADED`; 429 `RATE_LIMITED` (`Retry-After`) after too
  many sync requests in a minute.
  """
  @spec request_sync(client(), String.t()) :: result()
  def request_sync(client, account_id) do
    with {:ok, id} <- Routes.checked(fn -> Routes.segment(account_id) end),
         do:
           client
           |> Client.request(:post, @base <> "/accounts/" <> id <> "/sync")
           |> Routes.data()
  end

  @doc "The latest balance of each account (`bank-connect:transactions:view`). Filters: `limit`, `cursor`, `accountId` (≤ 100), `currency`."
  @spec list_balances(client(), fields()) :: page()
  def list_balances(client, filters \\ %{}),
    do: list(client, "/balances", filters, "listBalances")

  @doc "Every balance of `list_balances/2` (a lazy `Stream`)."
  @spec iterate_balances(client(), fields()) :: Enumerable.t()
  def iterate_balances(client, filters \\ %{}), do: stream(&list_balances(client, &1), filters)

  @doc """
  Transactions, newest recorded first (`bank-connect:transactions:view`).
  The order is `receivedAt`, which never changes, so paging forward never
  skips a transaction that arrives late with an older bank date. Filters:
  `limit`, `cursor`, `accountId` (≤ 100), `bookedFrom` (inclusive) /
  `bookedTo` (exclusive) as a `DateTime` or ISO 8601 text with a time zone,
  at most 92 days apart (`bookedTo` needs `bookedFrom`), `direction`,
  `minAmountMinor` / `maxAmountMinor` (inclusive minor-unit strings),
  `canonicalType` (one or a list).
  """
  @spec list_transactions(client(), fields()) :: page()
  def list_transactions(client, filters \\ %{}),
    do: list(client, "/transactions", filters, "listTransactions")

  @doc "Every transaction of `list_transactions/2` (a lazy `Stream`)."
  @spec iterate_transactions(client(), fields()) :: Enumerable.t()
  def iterate_transactions(client, filters \\ %{}),
    do: stream(&list_transactions(client, &1), filters)

  @doc "One transaction with its detail fields (`balanceAfterMinor`, `documentNo`, `bank`)."
  @spec get_transaction(client(), String.t()) :: result()
  def get_transaction(client, transaction_id), do: read(client, "/transactions/", transaction_id)

  defp list(client, path, filters, route) do
    with {:ok, query} <- Filters.query(filters, route, Values.filters(route)) do
      client |> Client.request(:get, @base <> path, query: query) |> Routes.page(:cursor)
    end
  end

  defp read(client, path, id) do
    with {:ok, id} <- Routes.checked(fn -> Routes.segment(id) end),
         do: client |> Client.request(:get, @base <> path <> id) |> Routes.data()
  end

  defp stream(fetch, filters), do: Routes.stream(fetch, filters, "BANK_CONNECT_FILTER")
end
