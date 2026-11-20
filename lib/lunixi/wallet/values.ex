defmodule Lunixi.Wallet.Values do
  @moduledoc """
  Wallet route table and value sets (`/api/v1/wallet`).

  `routes/0` is the single description of every wallet route the SDK calls:
  the HTTP method, the path template (`:name` segments are filled from the
  arguments), whether the gateway requires an `Idempotency-Key`, the body
  fields it accepts (`required`, `optional`), the query parameters (`query`)
  and whether the 2xx answer is an image (`binary`). It is the same table as
  the other Lunixi SDKs and the shared catalog; `Lunixi.Wallet` checks every
  call against it before anything is sent (the gateway rejects an unknown
  body field with 400).

  Amounts are minor units as a digit string (`"12550"` is 125.50 TRY).
  """

  @routes %{
    "ping" => %{method: "GET", path: "/api/v1/wallet/ping", idempotency_key: false},
    "listMyPrograms" => %{
      method: "GET",
      path: "/api/v1/wallet/programs/me",
      idempotency_key: false
    },
    "setCollectionAnchor" => %{
      method: "PUT",
      path: "/api/v1/wallet/programs/:programId/collection-anchor",
      idempotency_key: false,
      optional: ~w(collectionEndUserId reason expectedVersion)
    },
    "createEndUser" => %{
      method: "POST",
      path: "/api/v1/wallet/end-users",
      idempotency_key: true,
      required: ~w(programId accountType phone),
      optional:
        ~w(externalCustomerId kycRef kycLevelCache displayName corporateAccountId defaultCurrency)
    },
    "listEndUsers" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users",
      idempotency_key: false,
      query:
        ~w(programId accountType status corporateAccountId merchantCategoryState limit cursor)
    },
    "getEndUserByExternalId" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/by-external/:externalCustomerId",
      idempotency_key: false,
      query: ~w(programId)
    },
    "getEndUser" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId",
      idempotency_key: false
    },
    "freezeEndUser" => %{
      method: "POST",
      path: "/api/v1/wallet/end-users/:endUserId/freeze",
      idempotency_key: true,
      optional: ~w(reason)
    },
    "getBalances" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/balances",
      idempotency_key: false
    },
    "getKycLevel" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/kyc-level",
      idempotency_key: false
    },
    "updateKycLevel" => %{
      method: "PUT",
      path: "/api/v1/wallet/end-users/:endUserId/kyc-level",
      idempotency_key: true,
      required: ~w(kycLevel sourceRef),
      optional: ~w(externalCustomerId programId reason effectiveAt expectedCurrentLevel)
    },
    "getLimits" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/limits",
      idempotency_key: false,
      query: ~w(operationType currency)
    },
    "createWallet" => %{
      method: "POST",
      path: "/api/v1/wallet/end-users/:endUserId/wallets",
      idempotency_key: true,
      optional: ~w(name currencies)
    },
    "createWalletAccount" => %{
      method: "POST",
      path: "/api/v1/wallet/wallets/:walletId/accounts",
      idempotency_key: true,
      required: ~w(currency)
    },
    "lookupWallet" => %{
      method: "POST",
      path: "/api/v1/wallet/wallets/lookup",
      idempotency_key: false,
      optional: ~w(programId phone walletNo)
    },
    "listDepositInstructions" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/deposit-instructions",
      idempotency_key: false
    },
    "createDepositInstruction" => %{
      method: "POST",
      path: "/api/v1/wallet/end-users/:endUserId/deposit-instructions",
      idempotency_key: false,
      required: ~w(walletAccountId),
      optional: ~w(currency)
    },
    "simulateInboundCredit" => %{
      method: "POST",
      path: "/api/v1/wallet/bank-integrations/inbound-credits",
      idempotency_key: false,
      required: ~w(programId railId amount currency rawReference),
      optional: ~w(senderName senderIban creditedIban receiptNumber)
    },
    "createCorporateAccount" => %{
      method: "POST",
      path: "/api/v1/wallet/corporate-accounts",
      idempotency_key: true,
      required: ~w(programId code name ownerEndUserId),
      optional: ~w(fundingCurrency)
    },
    "listCorporateAccounts" => %{
      method: "GET",
      path: "/api/v1/wallet/corporate-accounts",
      idempotency_key: false,
      query: ~w(programId status limit cursor)
    },
    "importCorporateEmployees" => %{
      method: "POST",
      path: "/api/v1/wallet/corporate-accounts/:corporateAccountId/employees/import",
      idempotency_key: true,
      required: ~w(rows)
    },
    "offboardCorporateEmployees" => %{
      method: "POST",
      path: "/api/v1/wallet/corporate-accounts/:corporateAccountId/employees/offboard",
      idempotency_key: true,
      required: ~w(rows),
      optional: ~w(reason)
    },
    "quoteFees" => %{
      method: "POST",
      path: "/api/v1/wallet/fees/quote",
      idempotency_key: false,
      required: ~w(programId operationType currency amount),
      optional: ~w(at)
    },
    "quoteW2W" => %{
      method: "POST",
      path: "/api/v1/wallet/transfers/w2w/quote",
      idempotency_key: false,
      required: ~w(endUserId sourceWalletAccountId amount currency),
      optional: ~w(destinationWalletNo destinationPhone paymentPurpose)
    },
    "initiateW2W" => %{
      method: "POST",
      path: "/api/v1/wallet/transfers/w2w",
      idempotency_key: true,
      required: ~w(endUserId sourceWalletAccountId amount currency),
      optional:
        ~w(destinationWalletNo destinationPhone paymentPurpose scheduleVersionId otpDestination otpChannel locale)
    },
    "completeW2W" => %{
      method: "POST",
      path: "/api/v1/wallet/transfers/w2w/:operationId/complete",
      idempotency_key: true,
      required: ~w(endUserId operationId integrityHash nonce),
      optional: ~w(otpCode trustedActionToken)
    },
    "quoteW2Iban" => %{
      method: "POST",
      path: "/api/v1/wallet/transfers/w2iban/quote",
      idempotency_key: false,
      required: ~w(endUserId sourceWalletAccountId beneficiaryName iban amount currency),
      optional: ~w(bankCode paymentPurpose)
    },
    "initiateW2Iban" => %{
      method: "POST",
      path: "/api/v1/wallet/transfers/w2iban",
      idempotency_key: true,
      required: ~w(endUserId sourceWalletAccountId beneficiaryName iban amount currency),
      optional: ~w(bankCode paymentPurpose scheduleVersionId otpDestination otpChannel locale)
    },
    "completeW2Iban" => %{
      method: "POST",
      path: "/api/v1/wallet/transfers/w2iban/:operationId/complete",
      idempotency_key: true,
      required: ~w(endUserId operationId integrityHash nonce),
      optional: ~w(otpCode trustedActionToken)
    },
    "quoteBankWithdrawal" => %{
      method: "POST",
      path: "/api/v1/wallet/withdrawals/bank/quote",
      idempotency_key: false,
      required: ~w(endUserId sourceWalletAccountId beneficiaryName iban amount currency),
      optional: ~w(bankCode paymentPurpose)
    },
    "initiateBankWithdrawal" => %{
      method: "POST",
      path: "/api/v1/wallet/withdrawals/bank",
      idempotency_key: true,
      required: ~w(endUserId sourceWalletAccountId beneficiaryName iban amount currency),
      optional: ~w(bankCode paymentPurpose scheduleVersionId otpDestination otpChannel locale)
    },
    "completeBankWithdrawal" => %{
      method: "POST",
      path: "/api/v1/wallet/withdrawals/bank/:operationId/complete",
      idempotency_key: true,
      required: ~w(endUserId operationId integrityHash nonce),
      optional: ~w(otpCode trustedActionToken)
    },
    "getWithdrawal" => %{
      method: "GET",
      path: "/api/v1/wallet/withdrawals/:operationId",
      idempotency_key: false
    },
    "listOperations" => %{
      method: "GET",
      path: "/api/v1/wallet/operations",
      idempotency_key: false,
      query:
        ~w(endUserId walletAccountId status operationType destinationWalletAccountId limit cursor)
    },
    "getOperation" => %{
      method: "GET",
      path: "/api/v1/wallet/operations/:operationId",
      idempotency_key: false
    },
    "getOperationReceipt" => %{
      method: "GET",
      path: "/api/v1/wallet/operations/:operationId/receipt",
      idempotency_key: false
    },
    "startCardTopup" => %{
      method: "POST",
      path: "/api/v1/wallet/topups/card",
      idempotency_key: true,
      # The payment provider requires the buyer and the billing address.
      required: ~w(creditWalletAccountId amount currency buyer billingAddress),
      optional:
        ~w(fundingMerchantId savedCardUserKey savedCardToken savedConsumerToken savedPublicCardStorageToken returnUrl shippingAddress)
    },
    "getTopup" => %{
      method: "GET",
      path: "/api/v1/wallet/topups/:operationId",
      idempotency_key: false
    },
    "refundTopup" => %{
      method: "POST",
      path: "/api/v1/wallet/topups/:operationId/refund",
      idempotency_key: false,
      required: ~w(reason requesterPrincipal approverPrincipal)
    },
    "agentTopup" => %{
      method: "POST",
      path: "/api/v1/wallet/agent-topups",
      idempotency_key: true,
      required: ~w(agentId creditWalletAccountId amount currency)
    },
    "requestPayment" => %{
      method: "POST",
      path: "/api/v1/wallet/payments/buy",
      idempotency_key: true,
      required: ~w(amount currency paymentPurpose),
      optional: ~w(buyerWalletNo buyerPhone orderRef cashierRef otpDestination otpChannel locale)
    },
    "approvePayment" => %{
      method: "POST",
      path: "/api/v1/wallet/payments/:operationId/approve",
      idempotency_key: true,
      required: ~w(buyerEndUserId integrityHash nonce),
      optional: ~w(otpCode trustedActionToken)
    },
    "collectByCode" => %{
      method: "POST",
      path: "/api/v1/wallet/collect",
      idempotency_key: true,
      required: ~w(code amount currency),
      optional: ~w(orderRef paymentPurpose locale)
    },
    "getPayment" => %{
      method: "GET",
      path: "/api/v1/wallet/payments/:operationId",
      idempotency_key: false
    },
    "getBusinessCommission" => %{
      method: "GET",
      path: "/api/v1/wallet/business-accounts/:businessAccountId/commission",
      idempotency_key: false
    },
    "createQr" => %{
      method: "POST",
      path: "/api/v1/wallet/qr",
      idempotency_key: true,
      required: ~w(qrType currency),
      optional:
        ~w(targetEndUserId targetExternalCustomerId programId amount expiresInSeconds metadata)
    },
    "listQr" => %{
      method: "GET",
      path: "/api/v1/wallet/qr",
      idempotency_key: false,
      query: ~w(programId qrType status targetEndUserId limit cursor)
    },
    "getQr" => %{method: "GET", path: "/api/v1/wallet/qr/:qrId", idempotency_key: false},
    "getQrImage" => %{
      method: "GET",
      path: "/api/v1/wallet/qr/:qrId/image",
      idempotency_key: false,
      binary: true,
      query: ~w(format scale)
    },
    "revokeQr" => %{
      method: "POST",
      path: "/api/v1/wallet/qr/:qrId/revoke",
      idempotency_key: false
    },
    "parseQr" => %{
      method: "POST",
      path: "/api/v1/wallet/qr/parse",
      idempotency_key: false,
      required: ~w(payload)
    },
    "createBulkPayout" => %{
      method: "POST",
      path: "/api/v1/wallet/bulk-payouts",
      idempotency_key: true,
      required: ~w(programId sourceWalletAccountId currency items),
      optional: ~w(reason)
    },
    "listBulkPayouts" => %{
      method: "GET",
      path: "/api/v1/wallet/bulk-payouts",
      idempotency_key: false,
      query: ~w(programId status limit)
    },
    "getBulkPayout" => %{
      method: "GET",
      path: "/api/v1/wallet/bulk-payouts/:batchId",
      idempotency_key: false
    },
    "listBulkPayoutItems" => %{
      method: "GET",
      path: "/api/v1/wallet/bulk-payouts/:batchId/items",
      idempotency_key: false,
      query: ~w(status limit)
    },
    "submitBulkPayout" => %{
      method: "POST",
      path: "/api/v1/wallet/bulk-payouts/:batchId/submit",
      idempotency_key: false
    },
    "approveBulkPayout" => %{
      method: "POST",
      path: "/api/v1/wallet/bulk-payouts/:batchId/approve",
      idempotency_key: false,
      required: ~w(approve),
      optional: ~w(reason)
    },
    "rejectBulkPayout" => %{
      method: "POST",
      path: "/api/v1/wallet/bulk-payouts/:batchId/reject",
      idempotency_key: false,
      optional: ~w(reason)
    },
    "processBulkPayout" => %{
      method: "POST",
      path: "/api/v1/wallet/bulk-payouts/:batchId/process",
      idempotency_key: false
    },
    "retryFailedBulkPayout" => %{
      method: "POST",
      path: "/api/v1/wallet/bulk-payouts/:batchId/retry-failed",
      idempotency_key: false
    }
  }

  @nested %{
    "importCorporateEmployees.rows" => %{
      required: ~w(phone),
      optional: ~w(displayName externalCustomerId kycRef),
      non_empty: true
    },
    "offboardCorporateEmployees.rows" => %{
      required: [],
      optional: ~w(endUserId externalCustomerId),
      non_empty: true
    },
    "createBulkPayout.items" => %{
      required: ~w(targetType targetRef amount),
      optional: ~w(beneficiaryName),
      non_empty: true
    }
  }

  @doc """
  Every wallet route by name: `%{method:, path:, idempotency_key:}` plus
  `required`, `optional`, `query` and `binary` where they apply.
  """
  @spec routes() :: %{String.t() => map()}
  def routes, do: @routes

  @doc "One route of `routes/0`."
  @spec route(String.t()) :: map()
  def route(name), do: Map.fetch!(@routes, name)

  @doc "Body fields that carry a minor-unit amount string."
  @spec amount_fields() :: [String.t()]
  def amount_fields, do: ~w(amount)

  @doc """
  Fields of the rows the gateway checks element by element, by
  `"route.field"` (`rows` of the corporate employee import and offboarding,
  `items` of a bulk payout). The list must not be empty.
  """
  @spec nested_fields() :: %{String.t() => map()}
  def nested_fields, do: @nested

  @doc "Longest amount: 18 digits."
  @spec amount_digits() :: pos_integer()
  def amount_digits, do: 18

  @doc "Longest `Idempotency-Key` the gateway accepts (1–128 characters)."
  @spec idempotency_key_max() :: pos_integer()
  def idempotency_key_max, do: 128

  @doc "`PERSONAL`, `BUSINESS`."
  @spec account_types() :: [String.t()]
  def account_types, do: ~w(PERSONAL BUSINESS)

  @doc "`ACTIVE`, `FROZEN`, `CLOSED`."
  @spec end_user_statuses() :: [String.t()]
  def end_user_statuses, do: ~w(ACTIVE FROZEN CLOSED)

  @doc "`NONE`, `LOW`, `SUBSTANTIAL`, `HIGH`."
  @spec kyc_levels() :: [String.t()]
  def kyc_levels, do: ~w(NONE LOW SUBSTANTIAL HIGH)

  @doc "`EMAIL`, `SMS`, `PUSH`."
  @spec otp_channels() :: [String.t()]
  def otp_channels, do: ~w(EMAIL SMS PUSH)

  @doc "`P2P_STATIC`, `P2P_DYNAMIC`, `MERCHANT_STATIC`, `MERCHANT_DYNAMIC`. Static codes carry no amount."
  @spec qr_types() :: [String.t()]
  def qr_types, do: ~w(P2P_STATIC P2P_DYNAMIC MERCHANT_STATIC MERCHANT_DYNAMIC)

  @doc "`svg` (default), `png`."
  @spec qr_image_formats() :: [String.t()]
  def qr_image_formats, do: ~w(svg png)

  @doc "Bulk payout targets: `WALLET`, `IBAN`."
  @spec bulk_target_types() :: [String.t()]
  def bulk_target_types, do: ~w(WALLET IBAN)

  @doc "`ACTIVE`, `ARCHIVED`."
  @spec corporate_account_statuses() :: [String.t()]
  def corporate_account_statuses, do: ~w(ACTIVE ARCHIVED)
end
