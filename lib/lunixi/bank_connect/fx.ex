defmodule Lunixi.BankConnect.Fx do
  @moduledoc """
  Currency exchange between two of your accounts on one connection
  (`/api/v1/bank-connect/fx`, product BANK_CONNECT).

  Available on a connection whose `capabilities` include `FX_EXCHANGE`; the
  two accounts are active accounts of the same connection in different
  currencies. Same scope and IP allowlist rule as
  `Lunixi.BankConnect.Transfers`; 409 `bank_connect.capability.disabled`
  when `FX_EXCHANGE` is turned off on the connection.

  Flow: `list_rates/2` (optional) → `create_quote/2` → `create_order/3` with
  the quote id before `quote.expiresAt` (the bank sets the validity, see
  `validForSeconds`). The order is `SUBMITTED` and queued; follow it with
  `get_order/2`. There is no webhook for exchange orders.
  """
  alias Lunixi.BankConnect
  alias Lunixi.BankConnect.TransferRequest
  alias Lunixi.Routes

  @doc "Current rates on the connection: `%{\"items\", \"refreshSeconds\", \"fetchedAt\"}`; rates are decimal strings."
  @spec list_rates(BankConnect.client(), String.t()) :: BankConnect.result()
  def list_rates(client, connection_id),
    do: TransferRequest.by_connection(client, "listFxRates", connection_id)

  @doc """
  Quotes an exchange (HTTP 201): `sourceAccountId` (you sell from it),
  `targetAccountId` (you buy into it) and exactly one of `sourceAmountMinor`
  / `targetAmountMinor` (a positive minor-unit string of that account's
  currency). Both or neither is `BANK_FX_AMOUNT_SIDE`, the same account twice
  `BANK_FX_SAME_ACCOUNT`. Nothing is booked; a quote is used by one order.
  """
  @spec create_quote(BankConnect.client(), BankConnect.fields()) :: BankConnect.result()
  def create_quote(client, request),
    do: TransferRequest.write(client, "createFxQuote", request, nil, &check_quote/1)

  @doc """
  Executes a quote (HTTP 201): `%{"order", "replayed"}`. `request`:
  `quoteId`, optional `description` (at most 140 characters). `key` follows
  the rule of `Lunixi.BankConnect.Transfers.create/3` and is a new UUID v4
  when nil. 409 `bank_connect.fx.quote_expired` / `bank_connect.fx.quote_used`:
  ask for a new quote.
  """
  @spec create_order(BankConnect.client(), BankConnect.fields(), String.t() | nil) ::
          BankConnect.result()
  def create_order(client, request, key \\ nil),
    do:
      TransferRequest.write(client, "createFxOrder", request, key, &TransferRequest.description/1)

  @doc "Exchange orders, newest first. Filters: `status` (one or a list of `Lunixi.BankConnect.Values.fx_order_statuses/0`), `limit`, `cursor`."
  @spec list_orders(BankConnect.client(), BankConnect.fields()) :: BankConnect.page()
  def list_orders(client, filters \\ %{}),
    do: TransferRequest.list(client, "listFxOrders", filters)

  @doc "Every order of `list_orders/2` (a lazy `Stream`; a failed page raises its error)."
  @spec iterate_orders(BankConnect.client(), BankConnect.fields()) :: Enumerable.t()
  def iterate_orders(client, filters \\ %{}),
    do: Routes.stream(&list_orders(client, &1), filters, "BANK_CONNECT_FILTER")

  @doc "One exchange order; 404 `bank_connect.fx.order_not_found` for an unknown one."
  @spec get_order(BankConnect.client(), String.t()) :: BankConnect.result()
  def get_order(client, order_id),
    do: TransferRequest.get(client, "getFxOrder", "orderId", order_id)

  defp check_quote(body) do
    if Map.has_key?(body, "sourceAmountMinor") == Map.has_key?(body, "targetAmountMinor"),
      do: Routes.fail!("BANK_FX_AMOUNT_SIDE")

    if body["sourceAccountId"] == body["targetAccountId"],
      do: Routes.fail!("BANK_FX_SAME_ACCOUNT")

    body
  end
end
