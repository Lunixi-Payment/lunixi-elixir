defmodule Lunixi.BankConnect.Values do
  @moduledoc """
  Bank-connect value sets, read filters and the transfer / FX route table
  (`/api/v1/bank-connect`).

  `filters/1` lists the query filters each read accepts and
  `transfer_routes/0` describes the transfer and exchange routes (method,
  path, `Idempotency-Key` rule, body and query fields); both are the same
  as in the other Lunixi SDKs and the shared catalog, and every call is
  checked against them before anything is sent (the gateway rejects an
  unknown field with 400).
  """

  @filters %{
    "listBanks" => ~w(limit cursor),
    "listConnections" => ~w(limit cursor status bankId),
    "listAccounts" => ~w(limit cursor connectionId bankId currency status),
    "listBalances" => ~w(limit cursor accountId currency),
    "listTransactions" =>
      ~w(limit cursor accountId bookedFrom bookedTo direction minAmountMinor maxAmountMinor canonicalType)
  }

  @transfer_routes %{
    "listTransferPurposes" => %{
      method: "GET",
      path: "/api/v1/bank-connect/transfer-purposes",
      idempotency_key: false,
      query: ~w(connectionId)
    },
    "createTransfer" => %{
      method: "POST",
      path: "/api/v1/bank-connect/transfers",
      idempotency_key: true,
      required: ~w(accountId receiverIban receiverName amountMinor),
      optional: ~w(currency paymentPurpose description)
    },
    "listTransfers" => %{
      method: "GET",
      path: "/api/v1/bank-connect/transfers",
      idempotency_key: false,
      query: ~w(limit cursor accountId status createdFrom createdTo)
    },
    "getTransfer" => %{
      method: "GET",
      path: "/api/v1/bank-connect/transfers/:transferId",
      idempotency_key: false
    },
    "listFxRates" => %{
      method: "GET",
      path: "/api/v1/bank-connect/fx/rates",
      idempotency_key: false,
      query: ~w(connectionId)
    },
    "createFxQuote" => %{
      method: "POST",
      path: "/api/v1/bank-connect/fx/quotes",
      idempotency_key: false,
      required: ~w(sourceAccountId targetAccountId),
      optional: ~w(sourceAmountMinor targetAmountMinor)
    },
    "createFxOrder" => %{
      method: "POST",
      path: "/api/v1/bank-connect/fx/orders",
      idempotency_key: true,
      required: ~w(quoteId),
      optional: ~w(description)
    },
    "listFxOrders" => %{
      method: "GET",
      path: "/api/v1/bank-connect/fx/orders",
      idempotency_key: false,
      query: ~w(limit cursor status)
    },
    "getFxOrder" => %{
      method: "GET",
      path: "/api/v1/bank-connect/fx/orders/:orderId",
      idempotency_key: false
    }
  }

  @doc "Query filters of each read: `listBanks`, `listConnections`, `listAccounts`, `listBalances`, `listTransactions`."
  @spec filters() :: %{String.t() => [String.t()]}
  def filters, do: @filters

  @doc "The filters of one read."
  @spec filters(String.t()) :: [String.t()]
  def filters(route), do: Map.fetch!(@filters, route)

  @doc """
  Transfer and exchange routes by name: `listTransferPurposes`,
  `createTransfer`, `listTransfers`, `getTransfer`, `listFxRates`,
  `createFxQuote`, `createFxOrder`, `listFxOrders`, `getFxOrder`.
  Every route needs the `bank-connect:transfer` scope and a key with an IP
  allowlist.
  """
  @spec transfer_routes() :: %{String.t() => map()}
  def transfer_routes, do: @transfer_routes

  @doc "One route of `transfer_routes/0`."
  @spec transfer_route(String.t()) :: map()
  def transfer_route(name), do: Map.fetch!(@transfer_routes, name)

  @doc "Largest page: `limit` 1–100 (the gateway's default is 25)."
  @spec max_limit() :: pos_integer()
  def max_limit, do: 100

  @doc "Most account ids one `accountId` filter may carry."
  @spec max_account_filter() :: pos_integer()
  def max_account_filter, do: 100

  @doc "Widest `bookedFrom` … `bookedTo` window of one transaction request, in days."
  @spec booked_range_max_days() :: pos_integer()
  def booked_range_max_days, do: 92

  @doc "`Idempotency-Key` of a transfer or an exchange order: 8–200 printable ASCII characters."
  @spec idempotency_key_pattern() :: String.t()
  def idempotency_key_pattern, do: "^[\\x21-\\x7E]{8,200}$"

  @doc "`paymentPurpose` of a transfer: a code from `Lunixi.BankConnect.Transfers.list_purposes/2`."
  @spec payment_purpose_pattern() :: String.t()
  def payment_purpose_pattern, do: "^[A-Za-z0-9_]{1,64}$"

  @doc "Longest `description` of a transfer or an exchange order (characters)."
  @spec description_max() :: pos_integer()
  def description_max, do: 140

  @doc "`receiverName` length range (characters)."
  @spec receiver_name_length() :: Range.t()
  def receiver_name_length, do: 2..140

  @doc "Longest `receiverIban` (spaces included); the service checks the TR IBAN checksum."
  @spec iban_max() :: pos_integer()
  def iban_max, do: 42

  @doc """
  Connection statuses. Data is read only while a connection is `ACTIVE` or
  `DEGRADED` (the last reads from the bank failed; see the account's
  `freshness`).
  """
  @spec connection_statuses() :: [String.t()]
  def connection_statuses,
    do: ~w(PENDING_DOCUMENTS UNDER_REVIEW PENDING_SETUP ACTIVE DEGRADED SUSPENDED DISCONNECTED)

  @doc "Account statuses: `ACTIVE`, `INACTIVE`."
  @spec account_statuses() :: [String.t()]
  def account_statuses, do: ~w(ACTIVE INACTIVE)

  @doc "Money in (`CREDIT`) or out (`DEBIT`); `amountMinor` is always positive."
  @spec transaction_directions() :: [String.t()]
  def transaction_directions, do: ~w(CREDIT DEBIT)

  @doc "The bank-independent transaction type (`canonicalType`)."
  @spec transaction_types() :: [String.t()]
  def transaction_types,
    do:
      ~w(TRANSFER_IN TRANSFER_OUT INTERNAL_IN INTERNAL_OUT POS_SETTLEMENT POS_SETTLEMENT_REFUND FEE TAX CASH_IN CASH_OUT CARD LOAN FX INTEREST OTHER)

  @doc "Bank availability: `AVAILABLE` (connections are started in the Lunixi dashboard), `COMING_SOON`."
  @spec availabilities() :: [String.t()]
  def availabilities, do: ~w(AVAILABLE COMING_SOON)

  @doc "What a bank or a connection offers; `OUTGOING_TRANSFER` and `FX_EXCHANGE` open transfers and exchange."
  @spec capabilities() :: [String.t()]
  def capabilities, do: ~w(ACCOUNT_LIST BALANCE TRANSACTIONS OUTGOING_TRANSFER FX_EXCHANGE)

  @doc "`request_sync/2` answers: `QUEUED` (now or already waiting), `SCHEDULED` (at `scheduledAt`)."
  @spec sync_statuses() :: [String.t()]
  def sync_statuses, do: ~w(QUEUED SCHEDULED)

  @doc """
  Transfer statuses. An API-key transfer starts `SUBMITTED` (`PENDING_OTP`
  is a dashboard transfer waiting for its e-mail code). `COMPLETED` can still
  become `RETURNED`; `FAILED`, `RETURNED` and `CANCELED` are final.
  """
  @spec transfer_statuses() :: [String.t()]
  def transfer_statuses,
    do: ~w(PENDING_OTP SUBMITTED PROCESSING COMPLETED FAILED RETURNED CANCELED)

  @doc "The rail the bank chose; `UNKNOWN` until it says."
  @spec transfer_rails() :: [String.t()]
  def transfer_rails, do: ~w(INTERNAL INTRABANK FAST EFT UNKNOWN)

  @doc "Where a transfer or exchange order was started: `PANEL`, `API`."
  @spec initiated_via() :: [String.t()]
  def initiated_via, do: ~w(PANEL API)

  @doc "Exchange order statuses; an order is created `SUBMITTED`."
  @spec fx_order_statuses() :: [String.t()]
  def fx_order_statuses, do: ~w(SUBMITTED COMPLETED FAILED)

  @doc "Which amount of a quote you fixed: `SOURCE` (sell) or `TARGET` (buy)."
  @spec fx_requested_sides() :: [String.t()]
  def fx_requested_sides, do: ~w(SOURCE TARGET)
end
