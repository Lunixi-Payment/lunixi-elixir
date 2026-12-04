defmodule Lunixi.BankConnect.PosAccounts do
  @moduledoc """
  POS accounts: your merchant (acquiring) records at a connected bank
  (`/api/v1/bank-connect/pos-accounts`, product BANK_CONNECT) — merchant
  accounts, terminals, POS transactions, the value date calendar and the
  end-of-day summary.

  These are the bank's records: every terminal of yours at the bank is
  included (other devices, virtual POS, e-commerce). They are read only
  while the connection's `capabilities` has `POS_ACQUIRING` (it can be turned
  off in the Lunixi dashboard; records already read stay readable). Card
  numbers are masked; amounts are minor-unit strings; a field without a
  value is nil.

  Scopes: `bank-connect:view` for accounts, terminals and `request_sync/2`;
  `bank-connect:transactions:view` for transactions, the statement and the
  day summary. Every call is signed, reads included. 404
  `bank_connect.acquiring_account.not_found` for an unknown POS account; 400
  `bank_connect.acquiring.range_invalid` for a range the service rejects.

  Filters are checked against `Lunixi.BankConnect.Values.pos_filters/1`
  before anything is sent: an unknown filter is `BANK_CONNECT_FILTER`, a
  value outside its set or malformed `BANK_CONNECT_FILTER_VALUE`, an amount
  that is not a non-negative minor-unit string `MONEY_STRING`,
  `minAmountMinor` above `maxAmountMinor` `BANK_CONNECT_AMOUNT_RANGE`, a
  reversed transaction window or one wider than 92 days `BANK_POS_RANGE`.
  POS account events: `Lunixi.BankConnect.PosEvents` (`bank_pos.*`).
  """

  alias Lunixi.{BankConnect, Client, Routes}
  alias Lunixi.BankConnect.{Filters, Values}

  @base "/api/v1/bank-connect/pos-accounts"

  @doc "Your POS accounts. Filters: `limit`, `cursor`, `connectionId`."
  @spec list_accounts(BankConnect.client(), BankConnect.fields()) :: BankConnect.page()
  def list_accounts(client, filters \\ %{}), do: list(client, "", filters, "listPosAccounts")

  @doc "Every POS account of `list_accounts/2` (a lazy `Stream`; a failed page raises its error)."
  @spec iterate_accounts(BankConnect.client(), BankConnect.fields()) :: Enumerable.t()
  def iterate_accounts(client, filters \\ %{}), do: stream(&list_accounts(client, &1), filters)

  @doc "One POS account; 404 `bank_connect.acquiring_account.not_found` for an unknown one."
  @spec get_account(BankConnect.client(), String.t()) :: BankConnect.result()
  def get_account(client, pos_account_id), do: read(client, pos_account_id, "")

  @doc "The terminals of one POS account. Filters: `limit`, `cursor`."
  @spec list_terminals(BankConnect.client(), String.t(), BankConnect.fields()) ::
          BankConnect.page()
  def list_terminals(client, pos_account_id, filters \\ %{}),
    do: scoped(client, pos_account_id, "/terminals", filters, "listPosTerminals")

  @doc "Every terminal of `list_terminals/3` (a lazy `Stream`)."
  @spec iterate_terminals(BankConnect.client(), String.t(), BankConnect.fields()) ::
          Enumerable.t()
  def iterate_terminals(client, pos_account_id, filters \\ %{}),
    do: stream(&list_terminals(client, pos_account_id, &1), filters)

  @doc """
  POS transactions (`bank-connect:transactions:view`). Filters: `limit`,
  `cursor`, `terminalId`, `from` (inclusive) / `to` (exclusive) on the
  transaction time as a `DateTime` or ISO 8601 text with a time zone, at most
  92 days apart (without them the last 30 days), `type` (one or a list of
  `Lunixi.BankConnect.Values.pos_transaction_types/0`), `cardBrand` (1–16
  letters), `minAmountMinor` / `maxAmountMinor` (non-negative minor-unit
  strings), `provisional` (`true`: only intraday rows, `false`: only final
  ones; an intraday row is updated in place by the bank's end-of-day record).
  """
  @spec list_transactions(BankConnect.client(), String.t(), BankConnect.fields()) ::
          BankConnect.page()
  def list_transactions(client, pos_account_id, filters \\ %{}),
    do: scoped(client, pos_account_id, "/transactions", filters, "listPosTransactions")

  @doc "Every transaction of `list_transactions/3` (a lazy `Stream`)."
  @spec iterate_transactions(BankConnect.client(), String.t(), BankConnect.fields()) ::
          Enumerable.t()
  def iterate_transactions(client, pos_account_id, filters \\ %{}),
    do: stream(&list_transactions(client, pos_account_id, &1), filters)

  @doc """
  The value date calendar: amounts to be credited per value date (gross,
  commission, service fee, net), oldest value date first. Filters: `limit`,
  `cursor`, `terminalId`, `from` / `to` as `YYYY-MM-DD` value dates (or
  `Date`), both inclusive; without `from` today, without `to` 60 days after
  today.
  """
  @spec list_statement(BankConnect.client(), String.t(), BankConnect.fields()) ::
          BankConnect.page()
  def list_statement(client, pos_account_id, filters \\ %{}),
    do: scoped(client, pos_account_id, "/statement", filters, "listPosStatement")

  @doc "Every value date of `list_statement/3` (a lazy `Stream`)."
  @spec iterate_statement(BankConnect.client(), String.t(), BankConnect.fields()) ::
          Enumerable.t()
  def iterate_statement(client, pos_account_id, filters \\ %{}),
    do: stream(&list_statement(client, pos_account_id, &1), filters)

  @doc """
  End-of-day status and totals of one day (`YYYY-MM-DD` or a `Date`, Turkey
  time); a malformed date is `BANK_CONNECT_FILTER_VALUE`.
  """
  @spec get_day_summary(BankConnect.client(), String.t(), String.t() | Date.t()) ::
          BankConnect.result()
  def get_day_summary(client, pos_account_id, business_date) do
    with {:ok, day} <- Routes.checked(fn -> Filters.day(business_date) end),
         do: read(client, pos_account_id, "/days/" <> day)
  end

  @doc """
  Brings the intraday read forward (no body, no `Idempotency-Key`).
  `SCHEDULED` with `scheduledAt` when the bank's read interval has not
  passed; a request while one is waiting joins it (`coalesced: true`). 409
  `bank_connect.capability.disabled` when `POS_ACQUIRING` is turned off on
  the connection.
  """
  @spec request_sync(BankConnect.client(), String.t()) :: BankConnect.result()
  def request_sync(client, pos_account_id) do
    with {:ok, id} <- Routes.checked(fn -> Routes.segment(pos_account_id) end),
         do:
           client
           |> Client.request(:post, @base <> "/" <> id <> "/sync")
           |> Routes.data()
  end

  defp scoped(client, pos_account_id, suffix, filters, route) do
    with {:ok, id} <- Routes.checked(fn -> Routes.segment(pos_account_id) end),
         do: list(client, "/" <> id <> suffix, filters, route)
  end

  defp list(client, path, filters, route) do
    with {:ok, query} <- Filters.query(filters, route, Values.pos_filters(route)) do
      client |> Client.request(:get, @base <> path, query: query) |> Routes.page(:cursor)
    end
  end

  defp read(client, pos_account_id, suffix) do
    with {:ok, id} <- Routes.checked(fn -> Routes.segment(pos_account_id) end),
         do: client |> Client.request(:get, @base <> "/" <> id <> suffix) |> Routes.data()
  end

  defp stream(fetch, filters), do: Routes.stream(fetch, filters, "BANK_CONNECT_FILTER")
end
