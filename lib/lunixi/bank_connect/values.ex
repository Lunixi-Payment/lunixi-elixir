defmodule Lunixi.BankConnect.Values do
  @moduledoc """
  Bank-connect value sets, read filters and the transfer / FX route table
  (`/api/v1/bank-connect`).

  `filters/1` lists the query filters each read accepts, `pos_filters/1`
  those of the POS account lists, and `transfer_routes/0` describes the
  transfer, saved recipient and exchange routes (method,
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

  @pos_filters %{
    "listPosAccounts" => ~w(limit cursor connectionId),
    "listPosTerminals" => ~w(limit cursor),
    "listPosTransactions" =>
      ~w(limit cursor terminalId from to type cardBrand minAmountMinor maxAmountMinor provisional),
    "listPosStatement" => ~w(limit cursor terminalId from to)
  }

  @transfer_routes %{
    "listTransferPurposes" => %{
      method: "GET",
      path: "/api/v1/bank-connect/transfer-purposes",
      idempotency_key: false,
      query: ~w(connectionId)
    },
    "previewTransfer" => %{
      method: "POST",
      path: "/api/v1/bank-connect/transfers/preview",
      idempotency_key: false,
      required: ~w(accountId amountMinor),
      optional: ~w(receiverIban recipientId receiverAccountId currency)
    },
    "createTransfer" => %{
      method: "POST",
      path: "/api/v1/bank-connect/transfers",
      idempotency_key: true,
      required: ~w(accountId amountMinor),
      optional:
        ~w(receiverIban recipientId receiverAccountId receiverName currency paymentPurpose description saveRecipient)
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
    },
    "listTransferRecipients" => %{
      method: "GET",
      path: "/api/v1/bank-connect/transfer-recipients",
      idempotency_key: false,
      query: ~w(limit cursor q)
    },
    "createTransferRecipient" => %{
      method: "POST",
      path: "/api/v1/bank-connect/transfer-recipients",
      idempotency_key: false,
      required: ~w(iban name),
      optional: ~w(nickname)
    },
    "updateTransferRecipient" => %{
      method: "PATCH",
      path: "/api/v1/bank-connect/transfer-recipients/:recipientId",
      idempotency_key: false,
      required: [],
      optional: ~w(name nickname)
    },
    "deleteTransferRecipient" => %{
      method: "DELETE",
      path: "/api/v1/bank-connect/transfer-recipients/:recipientId",
      idempotency_key: false
    }
  }

  @doc "Query filters of each read: `listBanks`, `listConnections`, `listAccounts`, `listBalances`, `listTransactions`."
  @spec filters() :: %{String.t() => [String.t()]}
  def filters, do: @filters

  @doc "The filters of one read."
  @spec filters(String.t()) :: [String.t()]
  def filters(route), do: Map.fetch!(@filters, route)

  @doc "Query filters of each POS account list: `listPosAccounts`, `listPosTerminals`, `listPosTransactions`, `listPosStatement`."
  @spec pos_filters() :: %{String.t() => [String.t()]}
  def pos_filters, do: @pos_filters

  @doc "The filters of one POS account list."
  @spec pos_filters(String.t()) :: [String.t()]
  def pos_filters(route), do: Map.fetch!(@pos_filters, route)

  @doc """
  Transfer, saved recipient and exchange routes by name:
  `listTransferPurposes`, `previewTransfer`, `createTransfer`,
  `listTransfers`, `getTransfer`, `listFxRates`, `createFxQuote`,
  `createFxOrder`, `listFxOrders`, `getFxOrder`, `listTransferRecipients`,
  `createTransferRecipient`, `updateTransferRecipient`,
  `deleteTransferRecipient`. Every route needs the `bank-connect:transfer`
  scope and a key with an IP allowlist.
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

  @doc "The receiver of a transfer or a preview: exactly one of `receiverIban`, `recipientId`, `receiverAccountId`."
  @spec receiver_fields() :: [String.t()]
  def receiver_fields, do: ~w(receiverIban recipientId receiverAccountId)

  @doc "Longest saved recipient `nickname` (characters)."
  @spec recipient_nickname_max() :: pos_integer()
  def recipient_nickname_max, do: 64

  @doc "Longest `q` of `Lunixi.BankConnect.TransferRecipients.list/2` (characters)."
  @spec recipient_search_max() :: pos_integer()
  def recipient_search_max, do: 64

  @doc "Widest `from` … `to` window of one POS transaction request, in days."
  @spec pos_transaction_range_max_days() :: pos_integer()
  def pos_transaction_range_max_days, do: 92

  @doc "Card brands the POS transaction filter takes (the gateway accepts 1–16 letters)."
  @spec pos_card_brand_pattern() :: String.t()
  def pos_card_brand_pattern, do: "^[A-Za-z]{1,16}$"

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

  @doc """
  What a bank, a provider or a connection offers; `OUTGOING_TRANSFER` and
  `FX_EXCHANGE` open transfers and exchange, `POS_ACQUIRING` the bank's
  merchant (POS) records (`Lunixi.BankConnect.PosAccounts`). A bank's
  `capabilities` are those of its recommended provider; a connection's list
  only the `ENABLED` features (see `capabilityStatus`). Every feature but
  `ACCOUNT_LIST`, `POS_ACQUIRING` included, can be turned on and off in the
  Lunixi dashboard; a call that needs a feature turned off is 409
  `bank_connect.capability.disabled` (`details.capability`).
  """
  @spec capabilities() :: [String.t()]
  def capabilities,
    do: ~w(ACCOUNT_LIST BALANCE TRANSACTIONS OUTGOING_TRANSFER FX_EXCHANGE POS_ACQUIRING)

  @doc """
  Kind of a bank's provider (`providers[].kind` of `Lunixi.BankConnect.list_banks/2`):
  `BANK_DIRECT` (the bank's own channel), `AGGREGATOR` (a service that
  connects several banks), `SIMULATOR` (the test bank). Unknown values are kept.
  """
  @spec provider_kinds() :: [String.t()]
  def provider_kinds, do: ~w(BANK_DIRECT AGGREGATOR SIMULATOR)

  @doc """
  How a provider is set up (`providers[].onboardingMode`): `MANUAL` (through
  the bank's own process: branch or bank application), `API` (set up
  online). Unknown values are kept.
  """
  @spec onboarding_modes() :: [String.t()]
  def onboarding_modes, do: ~w(MANUAL API)

  @doc """
  Status of one feature of a connection (`capabilityStatus[].status`):
  `ENABLED` (in use; only these are in `capabilities`), `DISABLED` (turned
  off in the dashboard), `SETUP_REQUIRED` (credentials or a signing
  certificate for it are missing), `BANK_DENIED` (the bank did not authorise
  it; the other features keep working), `UNAVAILABLE` (the connection's
  provider does not offer it). Unknown values are kept.
  """
  @spec capability_statuses() :: [String.t()]
  def capability_statuses, do: ~w(ENABLED DISABLED SETUP_REQUIRED BANK_DENIED UNAVAILABLE)

  @doc "Why a feature is not `ENABLED` (`capabilityStatus[].reason`). Unknown values are kept."
  @spec capability_status_reasons() :: [String.t()]
  def capability_status_reasons,
    do:
      ~w(merchant_disabled credential_fields signing_certificate provider_denied not_supported_by_provider)

  @doc """
  `provider_migrated`: a connection's `statusReasonCode` after it was moved
  to another provider (it is `DISCONNECTED`; the new connection is announced
  by `bank_connection.provider_changed`, `Lunixi.BankConnect.ConnectionEvents`).
  Other status reason codes may appear.
  """
  @spec status_reason_provider_migrated() :: String.t()
  def status_reason_provider_migrated, do: "provider_migrated"

  @doc """
  How an account of the previous connection was matched to the new one
  after a provider change (`accountLinks[].matchedBy` of
  `bank_connection.provider_changed`): `IBAN`, `ACCOUNT_NUMBER`. Unknown
  values are kept.
  """
  @spec account_link_matched_by() :: [String.t()]
  def account_link_matched_by, do: ~w(IBAN ACCOUNT_NUMBER)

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

  @doc "When a previewed transfer arrives: `INSTANT` (internal, same bank, FAST), `BANK_HOURS` (EFT), `UNKNOWN`."
  @spec transfer_arrivals() :: [String.t()]
  def transfer_arrivals, do: ~w(INSTANT BANK_HOURS UNKNOWN)

  @doc "The receiving bank's FAST status in a route preview; `UNKNOWN` means EFT is used (safe default)."
  @spec fast_statuses() :: [String.t()]
  def fast_statuses, do: ~w(ACTIVE NOT_PARTICIPANT OUT_OF_SERVICE UNKNOWN)

  @doc "Machine codes in a route preview's `notes`; they explain why a route was chosen."
  @spec transfer_preview_notes() :: [String.t()]
  def transfer_preview_notes,
    do:
      ~w(own_account_internal own_account_other_connection own_account_currency_mismatch fast_limit_exceeded fast_receiver_not_participant fast_receiver_out_of_service fast_participants_unknown fast_sender_identity_missing eft_large_amount_description_required)

  @doc "Where a transfer or exchange order was started: `PANEL`, `API`."
  @spec initiated_via() :: [String.t()]
  def initiated_via, do: ~w(PANEL API)

  @doc "Exchange order statuses; an order is created `SUBMITTED`."
  @spec fx_order_statuses() :: [String.t()]
  def fx_order_statuses, do: ~w(SUBMITTED COMPLETED FAILED)

  @doc "Which amount of a quote you fixed: `SOURCE` (sell) or `TARGET` (buy)."
  @spec fx_requested_sides() :: [String.t()]
  def fx_requested_sides, do: ~w(SOURCE TARGET)

  @doc "Type of a POS transaction in the bank's records; the amount is positive, the direction comes from the type."
  @spec pos_transaction_types() :: [String.t()]
  def pos_transaction_types,
    do: ~w(SALE INSTALLMENT_SALE REFUND VOID PREAUTH_CLOSE BONUS_SALE OTHER)

  @doc "POS channel: `CARD_PRESENT`, `ECOMMERCE`, `MOTO` (mail/telephone order), `UNKNOWN`."
  @spec pos_channels() :: [String.t()]
  def pos_channels, do: ~w(CARD_PRESENT ECOMMERCE MOTO UNKNOWN)

  @doc "`DAILY`: intraday (provisional). `END_OF_DAY`: the bank's final record. `FORWARD`: forward value date list."
  @spec pos_transaction_sources() :: [String.t()]
  def pos_transaction_sources, do: ~w(DAILY END_OF_DAY FORWARD)

  @doc "POS account and terminal status; `MISSING`: not in the bank's latest list (the record is kept)."
  @spec pos_record_statuses() :: [String.t()]
  def pos_record_statuses, do: ~w(ACTIVE MISSING)

  @doc "End-of-day read status of one POS account day: `PENDING`, `COMPLETE`, `FAILED`."
  @spec pos_day_statuses() :: [String.t()]
  def pos_day_statuses, do: ~w(PENDING COMPLETE FAILED)
end
