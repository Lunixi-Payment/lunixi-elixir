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
      # phone: required for PERSONAL; a BUSINESS end user without it needs
      # externalCustomerId (it cannot be found by phone).
      required: ~w(programId accountType),
      # customerContact: %{"email" => ...} pins the code address of the customer
      # session (requires externalCustomerId and accountType PERSONAL). referralCode:
      # the code the customer signed up with; deviceRef: your device reference for
      # referral abuse checks.
      optional:
        ~w(phone externalCustomerId kycRef kycLevelCache displayName corporateAccountId defaultCurrency customerContact referralCode deviceRef)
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
    "closeEndUser" => %{
      method: "POST",
      path: "/api/v1/wallet/end-users/:endUserId/close",
      idempotency_key: true,
      optional: ~w(reason)
    },
    "reopenEndUser" => %{
      method: "POST",
      path: "/api/v1/wallet/end-users/:endUserId/reopen",
      idempotency_key: true,
      optional: ~w(reason externalCustomerId)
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
    # Saved funding cards: a hosted card-save page (setup, 30 minutes), its
    # state, the saved cards and removal. buyer and billingAddress as on the card
    # top-up; the result also arrives as wallet.funding_card.added /
    # wallet.funding_card.failed.
    "startFundingCardSetup" => %{
      method: "POST",
      path: "/api/v1/wallet/end-users/:endUserId/funding-cards/setup",
      idempotency_key: true,
      required: ~w(buyer billingAddress),
      optional: ~w(returnUrl shippingAddress)
    },
    "getFundingCardSetup" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/funding-cards/setups/:setupId",
      idempotency_key: false
    },
    "listFundingCards" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/funding-cards",
      idempotency_key: false
    },
    "deleteFundingCard" => %{
      method: "DELETE",
      path: "/api/v1/wallet/end-users/:endUserId/funding-cards/:cardId",
      idempotency_key: false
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
      # endUserId: fee rules for this customer + a signed feeQuoteToken in the
      # answer. rail, recipientType, merchantEndUserId: context of the fee rules.
      # merchantCode (4 digits), spendRegion, cardEntryMode: card spending
      # (operationType CARD_AUTH) only; the gateway refuses them otherwise.
      optional:
        ~w(at endUserId rail recipientType merchantEndUserId merchantCode spendRegion cardEntryMode)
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
        ~w(destinationWalletNo destinationPhone paymentPurpose scheduleVersionId feeQuoteToken otpDestination otpChannel locale)
    },
    "completeW2W" => %{
      method: "POST",
      path: "/api/v1/wallet/transfers/w2w/:operationId/complete",
      idempotency_key: true,
      required: ~w(endUserId operationId integrityHash nonce),
      optional: ~w(otpCode trustedActionToken)
    },
    # Sends the code again: merchant-API transfers waiting for the code only;
    # no key.
    "resendW2WOtp" => %{
      method: "POST",
      path: "/api/v1/wallet/transfers/w2w/:operationId/otp/resend",
      idempotency_key: false,
      required: ~w(endUserId),
      optional: ~w(otpDestination locale)
    },
    # Cancels a merchant-API transfer that is not completed (FAILED,
    # WALLET_TRANSFER_CANCELLED); no key, a repeat returns the same answer.
    "cancelW2W" => %{
      method: "POST",
      path: "/api/v1/wallet/transfers/w2w/:operationId/cancel",
      idempotency_key: false,
      required: ~w(endUserId)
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
      optional:
        ~w(bankCode paymentPurpose scheduleVersionId feeQuoteToken otpDestination otpChannel locale)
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
      optional:
        ~w(bankCode paymentPurpose scheduleVersionId feeQuoteToken otpDestination otpChannel locale)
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
        ~w(endUserId walletAccountId status operationType destinationWalletAccountId participantWalletAccountId
           createdFrom createdTo orderRefPrefix idempotencyKey limit cursor)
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
        ~w(fundingMerchantId savedCardUserKey savedCardToken savedConsumerToken savedPublicCardStorageToken returnUrl shippingAddress paymentMethods fundingCardId endUserId force3D)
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
      required: ~w(amount currency paymentPurpose basketItems),
      optional:
        ~w(buyerWalletNo buyerPhone orderRef cashierRef otpDestination otpChannel locale orderDescription couponCode pointsToUse priceQuoteId)
    },
    # Platform payment (wallet:payment:platform): no cashierRef, no
    # businessAccountId.
    "requestPlatformPayment" => %{
      method: "POST",
      path: "/api/v1/wallet/payments/platform/buy",
      idempotency_key: true,
      required: ~w(amount currency paymentPurpose basketItems businessExternalCustomerId),
      optional:
        ~w(buyerWalletNo buyerPhone buyerExternalCustomerId orderRef otpDestination otpChannel locale orderDescription couponCode pointsToUse priceQuoteId)
    },
    # Coupon / points preview at payment: reserves nothing; fees and tax are
    # not part of it.
    "quotePaymentDiscount" => %{
      method: "POST",
      path: "/api/v1/wallet/payments/quote",
      idempotency_key: false,
      required: ~w(amount currency),
      optional: ~w(buyerWalletNo buyerPhone couponCode pointsToUse)
    },
    # Instant discount at the till: prices the basket with the INSTANT
    # campaigns; the quoteId (2 minutes, single use, nil without a campaign)
    # goes to the payment as priceQuoteId. No businessAccountId; a paymentCode
    # is only read.
    "priceBasket" => %{
      method: "POST",
      path: "/api/v1/wallet/baskets/price",
      idempotency_key: false,
      required: ~w(amount currency basketItems),
      optional: ~w(buyerWalletNo buyerPhone paymentCode orderDescription)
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
      required: ~w(code amount currency basketItems),
      # No pointsToUse: the customer attaches points to the payment code in the
      # app (400 WALLET_POINTS_NOT_ACCEPTED).
      optional: ~w(orderRef paymentPurpose locale orderDescription couponCode priceQuoteId)
    },
    "getPayment" => %{
      method: "GET",
      path: "/api/v1/wallet/payments/:operationId",
      idempotency_key: false
    },
    "refundPayment" => %{
      method: "POST",
      path: "/api/v1/wallet/payments/:operationId/refund",
      idempotency_key: true,
      optional: ~w(amount currency orderRef reason items)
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
      # basketItems / orderDescription: MERCHANT_DYNAMIC only, where basketItems is required.
      optional:
        ~w(targetEndUserId targetExternalCustomerId programId amount expiresInSeconds metadata basketItems orderDescription)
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
    },
    # Event rewards (reads and event reports).
    "listRewardEventTypes" => %{
      method: "GET",
      path: "/api/v1/wallet/reward-event-types",
      idempotency_key: false,
      query: ~w(programId status)
    },
    "submitRewardEvent" => %{
      method: "POST",
      path: "/api/v1/wallet/reward-events",
      idempotency_key: false,
      required: ~w(programId eventTypeCode eventId endUserId occurredAt),
      optional: ~w(attributes triggeringOperationId deviceRef attestation)
    },
    "dryRunRewardEvent" => %{
      method: "POST",
      path: "/api/v1/wallet/reward-events/dry-run",
      idempotency_key: false,
      required: ~w(programId eventTypeCode eventId endUserId occurredAt),
      optional: ~w(attributes triggeringOperationId deviceRef attestation)
    },
    "attestRewardEvent" => %{
      method: "POST",
      path: "/api/v1/wallet/reward-events/:rewardEventId/attestation",
      idempotency_key: false,
      required: ~w(attestation)
    },
    "listRewardEvents" => %{
      method: "GET",
      path: "/api/v1/wallet/reward-events",
      idempotency_key: false,
      query: ~w(programId endUserId status eventTypeCode limit)
    },
    "getRewardEvent" => %{
      method: "GET",
      path: "/api/v1/wallet/reward-events/:rewardEventId",
      idempotency_key: false
    },
    "cancelRewardEvent" => %{
      method: "POST",
      path: "/api/v1/wallet/reward-events/:rewardEventId/cancel",
      idempotency_key: false,
      optional: ~w(reason)
    },
    "listRewardAwards" => %{
      method: "GET",
      path: "/api/v1/wallet/reward-awards",
      idempotency_key: false,
      query: ~w(campaignId status endUserId beneficiaryRole limit)
    },
    "listRewardGrants" => %{
      method: "GET",
      path: "/api/v1/wallet/reward-grants",
      idempotency_key: false,
      query: ~w(campaignId endUserId status sourceKind limit)
    },
    "exportRewardGrants" => %{
      method: "GET",
      path: "/api/v1/wallet/reward-grants/export",
      idempotency_key: false,
      query: ~w(from to campaignId limit cursor)
    },
    "getEarnOpportunities" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/earn-opportunities",
      idempotency_key: false,
      query: ~w(programId language merchantId),
      required_query: ~w(programId)
    },
    "listEndUserRewardHistory" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/reward-history",
      idempotency_key: false,
      query: ~w(language limit cursor kinds)
    },
    # Promo credit, granted from a campaign budget.
    "grantPromoCredit" => %{
      method: "POST",
      path: "/api/v1/wallet/promo-credits",
      idempotency_key: true,
      required: ~w(programId campaignId endUserId amountMinor reasonCode externalRef),
      optional: ~w(reasonText)
    },
    "listPromoCredits" => %{
      method: "GET",
      path: "/api/v1/wallet/promo-credits",
      idempotency_key: false,
      query: ~w(campaignId endUserId status limit)
    },
    "reversePromoCredit" => %{
      method: "POST",
      path: "/api/v1/wallet/promo-credits/:promoCreditId/reverse",
      idempotency_key: false,
      optional: ~w(reason)
    },
    # Unified reward ledger: every reward type in one stream; types comma-separated.
    "exportRewardLedger" => %{
      method: "GET",
      path: "/api/v1/wallet/reward-ledger/export",
      idempotency_key: false,
      query: ~w(from to campaignId endUserId types limit cursor)
    },
    # Customer groups (segments): lists, members, bulk add / remove on a manual group.
    "listSegments" => %{
      method: "GET",
      path: "/api/v1/wallet/segments",
      idempotency_key: false,
      query: ~w(programId)
    },
    "listSegmentMembers" => %{
      method: "GET",
      path: "/api/v1/wallet/segments/:segmentId/members",
      idempotency_key: false,
      query: ~w(limit cursor)
    },
    "addSegmentMembers" => %{
      method: "POST",
      path: "/api/v1/wallet/segments/:segmentId/members",
      idempotency_key: true,
      required: ~w(endUserIds reason)
    },
    "removeSegmentMembers" => %{
      method: "POST",
      path: "/api/v1/wallet/segments/:segmentId/members/remove",
      idempotency_key: true,
      required: ~w(endUserIds reason)
    },
    # Loyalty: summary (points, expiring points, tier, badges), points ledger, redeem.
    "getLoyaltySummary" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/loyalty",
      idempotency_key: false,
      query: ~w(loyaltyProgramId expiringWithinDays)
    },
    "listLoyaltyLedger" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/loyalty/ledger",
      idempotency_key: false,
      query: ~w(loyaltyProgramId limit cursor)
    },
    "redeemLoyaltyPoints" => %{
      method: "POST",
      path: "/api/v1/wallet/end-users/:endUserId/loyalty/redeem",
      idempotency_key: true,
      required: ~w(loyaltyProgramId walletAccountId points)
    },
    # Referrals (invite and earn).
    "getOrCreateReferralCode" => %{
      method: "POST",
      path: "/api/v1/wallet/end-users/:endUserId/referral-code",
      idempotency_key: false
    },
    "setCustomReferralCode" => %{
      method: "PUT",
      path: "/api/v1/wallet/end-users/:endUserId/referral-code",
      idempotency_key: false,
      required: ~w(referralCode),
      optional: ~w(campaignId)
    },
    "getEndUserReferral" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/referral",
      idempotency_key: false,
      query: ~w(language)
    },
    "createReferralInvite" => %{
      method: "POST",
      path: "/api/v1/wallet/end-users/:endUserId/referral-invites",
      idempotency_key: false,
      required: ~w(phone),
      optional: ~w(sendSms language)
    },
    "listReferralInvites" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/referral-invites",
      idempotency_key: false,
      query: ~w(limit)
    },
    "validateReferralCode" => %{
      method: "GET",
      path: "/api/v1/wallet/referral-codes/:code",
      idempotency_key: false,
      query: ~w(programId language),
      required_query: ~w(programId)
    },
    "attachReferral" => %{
      method: "POST",
      path: "/api/v1/wallet/referrals/attach",
      idempotency_key: false,
      required: ~w(refereeEndUserId),
      optional: ~w(referralCode referrerEndUserId deviceRef)
    },
    "getReferralFunnel" => %{
      method: "GET",
      path: "/api/v1/wallet/referrals/funnel",
      idempotency_key: false,
      query: ~w(programId campaignId from to)
    },
    "listTopReferrers" => %{
      method: "GET",
      path: "/api/v1/wallet/referrals/top-referrers",
      idempotency_key: false,
      query: ~w(programId campaignId from to limit),
      required_query: ~w(programId)
    },
    "listReferrals" => %{
      method: "GET",
      path: "/api/v1/wallet/referrals",
      idempotency_key: false,
      query:
        ~w(programId campaignId status reason referrerEndUserId refereeEndUserId from to cursor limit)
    },
    "getReferral" => %{
      method: "GET",
      path: "/api/v1/wallet/referrals/:referralId",
      idempotency_key: false
    },
    # Coupons.
    "redeemCoupon" => %{
      method: "POST",
      path: "/api/v1/wallet/coupons/redeem",
      idempotency_key: true,
      required: ~w(programId endUserId),
      optional: ~w(couponCode qrPayload channel requestRef)
    },
    "listEndUserCoupons" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/coupons",
      idempotency_key: false,
      query: ~w(programId language),
      required_query: ~w(programId)
    },
    "createCouponCode" => %{
      method: "POST",
      path: "/api/v1/wallet/campaigns/:campaignId/coupon-codes",
      idempotency_key: false,
      required: ~w(code),
      optional: ~w(maxRedemptions validFrom validUntil)
    },
    "generateCouponCodes" => %{
      method: "POST",
      path: "/api/v1/wallet/campaigns/:campaignId/coupon-codes/generate",
      idempotency_key: true,
      required: ~w(count),
      optional: ~w(length prefix validFrom validUntil)
    },
    "listCouponCodes" => %{
      method: "GET",
      path: "/api/v1/wallet/campaigns/:campaignId/coupon-codes",
      idempotency_key: false,
      query: ~w(status batchId beforeId limit)
    },
    "setCouponCodeStatus" => %{
      method: "POST",
      path: "/api/v1/wallet/coupon-codes/:couponCodeId/status",
      idempotency_key: false,
      required: ~w(status)
    },
    "getCouponCodeQr" => %{
      method: "GET",
      path: "/api/v1/wallet/coupon-codes/:couponCodeId/qr",
      idempotency_key: false
    },
    "listCouponRedemptions" => %{
      method: "GET",
      path: "/api/v1/wallet/coupon-redemptions",
      idempotency_key: false,
      query: ~w(campaignId endUserId status limit channel)
    },
    # "Get the code" of a coupon campaign (wallet:reward:event): the same
    # requestRef returns the same code.
    "claimCouponCode" => %{
      method: "POST",
      path: "/api/v1/wallet/campaigns/:campaignId/claim-code",
      idempotency_key: false,
      required: ~w(programId endUserId),
      optional: ~w(requestRef language)
    },
    # Partner coupons (wallet:coupon:partner, a key bound to the partner): check
    # and use a code at the partner.
    "verifyPartnerCoupon" => %{
      method: "POST",
      path: "/api/v1/wallet/coupons/partner/verify",
      idempotency_key: false,
      required: ~w(programId couponCode)
    },
    "redeemPartnerCoupon" => %{
      method: "POST",
      path: "/api/v1/wallet/coupons/partner/redeem",
      idempotency_key: true,
      required: ~w(programId couponCode),
      optional: ~w(partnerReference)
    },
    # Quests.
    "listEndUserQuests" => %{
      method: "GET",
      path: "/api/v1/wallet/end-users/:endUserId/quests",
      idempotency_key: false,
      query: ~w(programId language),
      required_query: ~w(programId)
    },
    "listQuestProgress" => %{
      method: "GET",
      path: "/api/v1/wallet/quest-progress",
      idempotency_key: false,
      query: ~w(campaignId endUserId status limit)
    },
    # Leaderboards.
    "getLeaderboard" => %{
      method: "GET",
      path: "/api/v1/wallet/leaderboards/:campaignId",
      idempotency_key: false,
      query: ~w(periodId endUserId)
    },
    "listLeaderboardPeriods" => %{
      method: "GET",
      path: "/api/v1/wallet/campaigns/:campaignId/leaderboard-periods",
      idempotency_key: false,
      query: ~w(limit)
    },
    "listLeaderboardStandings" => %{
      method: "GET",
      path: "/api/v1/wallet/leaderboard-periods/:periodId/standings",
      idempotency_key: false,
      query: ~w(afterRank limit)
    },
    # Campaigns through the API (permission wallet:campaign:api). Approval stays
    # in the panel (four eyes); a business-funded budget is confirmed with the
    # business's one-time code.
    "listCampaignTemplates" => %{
      method: "GET",
      path: "/api/v1/wallet/campaign-templates",
      idempotency_key: false
    },
    "createCampaignFromTemplate" => %{
      method: "POST",
      path: "/api/v1/wallet/campaign-templates/campaigns",
      idempotency_key: false,
      required: ~w(templateKey programId name asset rewardQuantity),
      optional:
        ~w(eventTypeCode minAmountMinor rewardType rewardOptions payerType payerAccountRef totalBudgetMinor startsAt endsAt displayMetadata refereeRewardQuantity bonusQuantity tierEveryN basketMatch rewardBasketMatch)
    },
    "listCampaigns" => %{
      method: "GET",
      path: "/api/v1/wallet/campaigns",
      idempotency_key: false,
      query: ~w(programId kind merchantId)
    },
    "createCampaign" => %{
      method: "POST",
      path: "/api/v1/wallet/campaigns",
      idempotency_key: false,
      required: ~w(programId name asset),
      optional:
        ~w(payerType payerAccountRef accrualTiming accrualDelayDays startsAt endsAt stackable priority exclusiveGroup perOperationCapMinor minTransactionAmountMinor totalBudgetMinor perUserCapMinor displayMetadata ruleSet calculatorType calculatorParams kind rewardForm rewardTransferable rewardExpiryDays rewardConfig rewardLimits reviewTimeoutHours reviewTimeoutAction budgetAlertPercent paidRewardOnReversal rewardType rewardOptions variants ownerMerchantId rewardSpendScope applyMode redemptionChannel partnerName)
    },
    "getCampaign" => %{
      method: "GET",
      path: "/api/v1/wallet/campaigns/:campaignId",
      idempotency_key: false
    },
    "copyCampaign" => %{
      method: "POST",
      path: "/api/v1/wallet/campaigns/:campaignId/copy",
      idempotency_key: false,
      optional: ~w(name startsAt endsAt)
    },
    "createCampaignVersion" => %{
      method: "POST",
      path: "/api/v1/wallet/campaigns/:campaignId/versions",
      idempotency_key: false,
      optional:
        ~w(ruleSet calculatorType calculatorParams rewardConfig rewardSpendScope applyMode)
    },
    "updateCampaignVersion" => %{
      method: "PATCH",
      path: "/api/v1/wallet/campaign-versions/:versionId",
      idempotency_key: false,
      optional:
        ~w(ruleSet calculatorType calculatorParams rewardConfig rewardSpendScope applyMode)
    },
    "submitCampaignVersion" => %{
      method: "POST",
      path: "/api/v1/wallet/campaign-versions/:versionId/submit",
      idempotency_key: false
    },
    "setCampaignStatus" => %{
      method: "POST",
      path: "/api/v1/wallet/campaigns/:campaignId/status",
      idempotency_key: false,
      required: ~w(targetStatus)
    },
    "resumeCampaign" => %{
      method: "POST",
      path: "/api/v1/wallet/campaigns/:campaignId/resume",
      idempotency_key: false
    },
    "updateCampaignDisplay" => %{
      method: "PUT",
      path: "/api/v1/wallet/campaigns/:campaignId/display",
      idempotency_key: false,
      required: ~w(displayMetadata)
    },
    "updateCampaignEngagementSettings" => %{
      method: "PUT",
      path: "/api/v1/wallet/campaigns/:campaignId/engagement-settings",
      idempotency_key: false,
      optional: ~w(rewardType rewardOptions variants)
    },
    "updateCampaignCouponPaymentSettings" => %{
      method: "PUT",
      path: "/api/v1/wallet/campaigns/:campaignId/coupon-payment",
      idempotency_key: false,
      required: ~w(usableAtPayment),
      optional: ~w(minPaymentAmountMinor)
    },
    "requestSponsorActivation" => %{
      method: "POST",
      path: "/api/v1/wallet/campaign-versions/:versionId/sponsor-activation",
      idempotency_key: false
    },
    "resendSponsorCode" => %{
      method: "POST",
      path: "/api/v1/wallet/sponsor-requests/:requestId/resend",
      idempotency_key: false
    },
    "confirmSponsorCode" => %{
      method: "POST",
      path: "/api/v1/wallet/sponsor-requests/:requestId/confirm",
      idempotency_key: false,
      required: ~w(code)
    },
    "cancelSponsorRequest" => %{
      method: "POST",
      path: "/api/v1/wallet/sponsor-requests/:requestId/cancel",
      idempotency_key: false
    },
    "getSponsorBudget" => %{
      method: "GET",
      path: "/api/v1/wallet/campaigns/:campaignId/sponsor-budget",
      idempotency_key: false
    },
    "increaseSponsorBudget" => %{
      method: "POST",
      path: "/api/v1/wallet/campaigns/:campaignId/sponsor-budget/increase",
      idempotency_key: false,
      required: ~w(newTotalBudgetMinor)
    },
    "decreaseSponsorBudget" => %{
      method: "POST",
      path: "/api/v1/wallet/campaigns/:campaignId/sponsor-budget/decrease",
      idempotency_key: false,
      required: ~w(newTotalBudgetMinor)
    },
    "getCampaignEngagementReport" => %{
      method: "GET",
      path: "/api/v1/wallet/campaigns/:campaignId/engagement-report",
      idempotency_key: false,
      query: ~w(from to)
    },
    # Budget change of a live campaign you fund yourself (not business-funded);
    # another person approves it in the panel.
    "requestCampaignBudgetChange" => %{
      method: "POST",
      path: "/api/v1/wallet/campaigns/:campaignId/budget-changes",
      idempotency_key: false,
      required: ~w(newBudgetMinor reason)
    },
    "listCampaignBudgetChanges" => %{
      method: "GET",
      path: "/api/v1/wallet/campaigns/:campaignId/budget-changes",
      idempotency_key: false,
      query: ~w(status limit)
    },
    # Campaign announcement: sent once when the campaign first goes live;
    # changeable only before that.
    "getCampaignAnnouncement" => %{
      method: "GET",
      path: "/api/v1/wallet/campaigns/:campaignId/announcement",
      idempotency_key: false
    },
    "setCampaignAnnouncement" => %{
      method: "PUT",
      path: "/api/v1/wallet/campaigns/:campaignId/announcement",
      idempotency_key: false,
      required: ~w(channels audience title body),
      optional: ~w(segmentId sendAt)
    },
    "removeCampaignAnnouncement" => %{
      method: "DELETE",
      path: "/api/v1/wallet/campaigns/:campaignId/announcement",
      idempotency_key: false
    },
    "previewCampaignAnnouncement" => %{
      method: "POST",
      path: "/api/v1/wallet/campaigns/:campaignId/announcement/preview",
      idempotency_key: false,
      required: ~w(channels audience title body),
      optional: ~w(segmentId sendAt)
    },
    # Top-up by open banking / request-to-pay / shopping loan (method); the loan
    # steps follow the operation the method top-up returned.
    "getProgramTopupMethods" => %{
      method: "GET",
      path: "/api/v1/wallet/programs/:programId/topup-methods",
      idempotency_key: false
    },
    "listMethodTopupBanks" => %{
      method: "GET",
      path: "/api/v1/wallet/topups/method/banks",
      idempotency_key: false,
      query: ~w(programId method),
      required_query: ~w(programId method)
    },
    "startMethodTopup" => %{
      method: "POST",
      path: "/api/v1/wallet/topups/method",
      idempotency_key: true,
      required: ~w(method creditWalletAccountId amount currency),
      optional: ~w(returnUrl bankCode iban accountHolderName buyer billingAddress shippingAddress)
    },
    "startLoanTopupVerification" => %{
      method: "POST",
      path: "/api/v1/wallet/topups/:operationId/loan/verification",
      idempotency_key: false,
      required: ~w(identityNumber birthDate phone)
    },
    # A new code for the started verification (no body).
    "resendLoanTopupVerification" => %{
      method: "POST",
      path: "/api/v1/wallet/topups/:operationId/loan/verification/resend",
      idempotency_key: false
    },
    "getLoanTopupOffers" => %{
      method: "POST",
      path: "/api/v1/wallet/topups/:operationId/loan/offers",
      idempotency_key: false,
      required: ~w(verificationId code)
    },
    "startLoanTopupOffer" => %{
      method: "POST",
      path: "/api/v1/wallet/topups/:operationId/loan/start",
      idempotency_key: true,
      required: ~w(offerId),
      # consent: %{textId, version, acceptedAt} of the accepted loan consent text.
      optional: ~w(consent)
    },
    # Merchant-vouched customer session (permission wallet:customer-session:create).
    # No end-user id, identity id, tenant, channel or shop name in the body.
    "startCustomerSession" => %{
      method: "POST",
      path: "/api/v1/wallet/customer-sessions",
      idempotency_key: true,
      required: ~w(programId externalCustomerId clientInstanceId clientLabel locale),
      optional: ~w(password)
    },
    "resendCustomerSession" => %{
      method: "POST",
      path: "/api/v1/wallet/customer-sessions/resend",
      idempotency_key: false,
      idempotency_key_optional: true,
      required: ~w(programId externalCustomerId clientInstanceId challengeId),
      optional: ~w(locale)
    },
    "completeCustomerSession" => %{
      method: "POST",
      path: "/api/v1/wallet/customer-sessions/complete",
      idempotency_key: false,
      idempotency_key_optional: true,
      required: ~w(programId externalCustomerId clientInstanceId challengeId code),
      optional: ~w(newPassword locale)
    },
    "refreshCustomerSession" => %{
      method: "POST",
      path: "/api/v1/wallet/customer-sessions/refresh",
      idempotency_key: false,
      required: ~w(refreshToken)
    },
    "revokeCustomerSession" => %{
      method: "DELETE",
      path: "/api/v1/wallet/customer-sessions",
      idempotency_key: false,
      query: ~w(programId externalCustomerId clientInstanceId reason),
      required_query: ~w(programId externalCustomerId clientInstanceId)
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
  `required`, `optional`, `query`, `binary`, `idempotency_key_optional` (the
  gateway also takes a key; sent only when given) and `required_query` where
  they apply. The per-field checks of the customer session routes are
  `customer_session_rules/0`.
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

  # ── Fee rules ───────────────────────────────────────────────────────────

  @doc "Movements a fee can be defined for (`operationType` of `Lunixi.Wallet.Fees.quote/2`). Card spending (`CARD_AUTH`) is charged on the authorisation."
  @spec fee_operation_types() :: [String.t()]
  def fee_operation_types,
    do:
      ~w(W2W_TRANSFER W2IBAN_WITHDRAW WITHDRAW_BANK TOPUP_CARD TOPUP_AGENT PAYMENT_BUY BILL_PAY CASHOUT_ATM CASHOUT_QR TOPUP_TRANSFER BULK_PAYOUT_WALLET BULK_PAYOUT_IBAN CRYPTO_SWAP CRYPTO_TRANSFER CARD_AUTH)

  @doc "`operationType` of an operation."
  @spec operation_types() :: [String.t()]
  def operation_types,
    do:
      ~w(W2W_TRANSFER W2IBAN_WITHDRAW WITHDRAW_BANK TOPUP_CARD TOPUP_TRANSFER TOPUP_AGENT TOPUP_REFUND PAYMENT_BUY REFUND_CREDIT CASHOUT_ATM CASHOUT_QR BILL_PAY CRYPTO_SWAP CARD_AUTH FEE_GOODWILL_CREDIT)

  @doc "`resultKind` of a fee quote and `feeResultKind` of an operation."
  @spec fee_result_kinds() :: [String.t()]
  def fee_result_kinds, do: ~w(NO_TARIFF TARIFF OWN_FEE DISCOUNT FREE ALLOWANCE)

  @doc "`feeReason` the customer portal returns (no internal rule key)."
  @spec fee_reasons() :: [String.t()]
  def fee_reasons, do: ~w(NO_FEE TARIFF OWN_FEE DISCOUNT FREE ALLOWANCE)

  @doc "`rail` of a fee quote (IBAN transfer / bank withdrawal)."
  @spec fee_rails() :: [String.t()]
  def fee_rails, do: ~w(FAST EFT HAVALE)

  @doc "`recipientType` of a fee quote (wallet-to-wallet transfer)."
  @spec fee_recipient_types() :: [String.t()]
  def fee_recipient_types, do: ~w(PERSONAL BUSINESS)

  @doc "`spendRegion` of a card spending (`CARD_AUTH`) fee quote."
  @spec fee_spend_regions() :: [String.t()]
  def fee_spend_regions, do: ~w(DOMESTIC INTERNATIONAL)

  @doc "`cardEntryMode` of a card spending (`CARD_AUTH`) fee quote: how the card was used."
  @spec fee_card_entry_modes() :: [String.t()]
  def fee_card_entry_modes, do: ~w(CONTACTLESS CHIP ECOMMERCE OTHER)

  @doc "`clamp` of a fee quote: raised to the minimum or cut to the maximum."
  @spec fee_clamps() :: [String.t()]
  def fee_clamps, do: ~w(MIN MAX)

  @doc "Unit of a free allowance: movements or a minor-unit amount."
  @spec fee_allowance_units() :: [String.t()]
  def fee_allowance_units, do: ~w(COUNT AMOUNT)

  @doc "Period of a free allowance."
  @spec fee_allowance_periods() :: [String.t()]
  def fee_allowance_periods, do: ~w(DAY WEEK MONTH YEAR LIFETIME)

  @doc "`initiationChannel` of an operation: where it was started (set by the gateway)."
  @spec initiation_channels() :: [String.t()]
  def initiation_channels,
    do:
      ~w(APP API PANEL QR_MERCHANT QR_P2P TERMINAL CPM INVOICE AGENT ATM CARD_NETWORK BANK_INBOUND BULK SYSTEM)

  @doc """
  `feeStatus` of a card spend (portal card movements): `NONE` no fee;
  `RESERVED` the authorisation is open, the reserved fee is shown; `CHARGED`
  the spend cleared, the fee taken is shown; `RETURNED` declined, reversed or
  expired — the reserved fee is shown and `totalCharge` is `"0"`.
  """
  @spec card_fee_statuses() :: [String.t()]
  def card_fee_statuses, do: ~w(NONE RESERVED CHARGED RETURNED)

  @doc "`unit` of a basket item (how `quantity` is counted); the gateway default is `PIECE`."
  @spec basket_units() :: [String.t()]
  def basket_units, do: ~w(PIECE KG G L ML M HOUR DAY MONTH SERVICE)

  @doc """
  400 basket errors of the wallet payment, collect and QR routes (nothing is
  booked): `WALLET_BASKET_REQUIRED` (`basketItems` is missing),
  `WALLET_BASKET_INVALID` (an item or `orderDescription` is not valid, or a
  basket was sent where none is taken), `WALLET_BASKET_TOTAL_MISMATCH` (the
  item prices do not add up to `amount`), `WALLET_BASKET_TOO_LARGE` (more than
  200 items, or larger than 128 KB).
  """
  @spec basket_error_codes() :: [String.t()]
  def basket_error_codes,
    do:
      ~w(WALLET_BASKET_REQUIRED WALLET_BASKET_INVALID WALLET_BASKET_TOTAL_MISMATCH WALLET_BASKET_TOO_LARGE)

  @doc """
  Required fields of a basket item (the card basket item). `price` is the line
  total in minor units and the prices add up to `amount`.
  """
  @spec basket_item_required() :: [String.t()]
  def basket_item_required, do: ~w(id name price category1 itemType)

  @doc """
  Optional fields of a basket item. With `unitPrice`, `price` = `unitPrice` ×
  `quantity` − `discountAmount`.
  """
  @spec basket_item_optional() :: [String.t()]
  def basket_item_optional,
    do:
      ~w(category2 productCategory quantity unit unitPrice discountAmount vatRate vatAmount sku barcode description imageUrl productUrl)

  @doc "Basket item fields that carry a minor-unit amount string (`\"0\"` allowed)."
  @spec basket_amount_fields() :: [String.t()]
  def basket_amount_fields, do: ~w(price unitPrice discountAmount vatAmount)

  @doc "Basket fields of a payment / operation detail (`operation`); all `nil` without a basket."
  @spec basket_detail_fields() :: [String.t()]
  def basket_detail_fields, do: ~w(basketItems orderDescription basketItemCount basketDigest)

  @doc "The most items a basket takes."
  @spec basket_max_items() :: pos_integer()
  def basket_max_items, do: 200

  @doc "The longest `orderDescription`, in characters."
  @spec order_description_max() :: pos_integer()
  def order_description_max, do: 140

  @doc "`quantity`: a decimal string with at most 3 fraction digits, greater than 0."
  @spec basket_quantity_pattern() :: Regex.t()
  def basket_quantity_pattern, do: ~r/\A(0|[1-9][0-9]{0,6})(\.[0-9]{1,3})?\z/

  @doc "`vatRate`: a percentage string between 0 and 100, at most 2 fraction digits."
  @spec basket_vat_rate_pattern() :: Regex.t()
  def basket_vat_rate_pattern, do: ~r/\A(0|[1-9][0-9]?|100)(\.[0-9]{1,2})?\z/

  # ── Instant discount, campaigns, partner coupons, funding cards ─────────

  @doc """
  4xx refusals of a payment that carries `priceQuoteId` (the `quoteId` of
  `Lunixi.Wallet.Payments.price_basket/2`); nothing is booked: `invalid` (422,
  not valid for this payment), `expired` (410, older than 2 minutes; price the
  basket again), `used` (409, a quote is single use), `mismatch` (409, another
  customer, terminal, basket or amount), `not_found` (404).
  """
  @spec price_quote_error_codes() :: %{atom() => String.t()}
  def price_quote_error_codes,
    do: %{
      invalid: "WALLET_PRICE_QUOTE_INVALID",
      expired: "WALLET_PRICE_QUOTE_EXPIRED",
      used: "WALLET_PRICE_QUOTE_USED",
      mismatch: "WALLET_PRICE_QUOTE_MISMATCH",
      not_found: "WALLET_PRICE_QUOTE_NOT_FOUND"
    }

  @doc """
  `calculatorType` of a campaign (and its versions). `nth_item_discount`:
  `{nth 2-100, bps 1-10000, repeat?, pick? CHEAPEST | MOST_EXPENSIVE,
  capMinor?}`; `fixed_price`: `{priceMinor, quantity 1-100, repeat?,
  capMinor?}`; `bundle`: `{trigger, reward, rewardPriceMinor, maxPerBasket
  1-100, capMinor?}` (CASHBACK only).
  """
  @spec campaign_calculator_types() :: [String.t()]
  def campaign_calculator_types,
    do: [
      "fixed_amount",
      "percentage",
      "tiered",
      "multiplier",
      "fee_based",
      "progressive",
      "nth_item_discount",
      "fixed_price",
      "bundle"
    ]

  @doc """
  `applyMode` of a campaign: `CASHBACK` after the payment (default) or
  `INSTANT` at the till before it (`Lunixi.Wallet.Payments.price_basket/2` ->
  `priceQuoteId`; cash CASHBACK campaigns with an amount or basket calculator,
  wallet payments only).
  """
  @spec campaign_apply_modes() :: [String.t()]
  def campaign_apply_modes, do: ["CASHBACK", "INSTANT"]

  @doc "`redemptionChannel` of a coupon campaign, fixed at creation: in the wallet (`WALLET`, default) or at a partner (`PARTNER`, with `partnerName`)."
  @spec coupon_redemption_channels() :: [String.t()]
  def coupon_redemption_channels, do: ["WALLET", "PARTNER"]

  @doc "`status` of a partner coupon (`Lunixi.Wallet.Coupons.verify_partner/2`, `redeem_partner/3`)."
  @spec partner_coupon_statuses() :: [String.t()]
  def partner_coupon_statuses, do: ["VALID", "REDEEMED", "EXPIRED", "INACTIVE", "NOT_CLAIMED"]

  @doc "`status` of a funding card setup."
  @spec funding_card_setup_statuses() :: [String.t()]
  def funding_card_setup_statuses, do: ["PENDING", "COMPLETED", "FAILED"]

  @doc "`failureReason` of a FAILED funding card setup (and `reason` of `wallet.funding_card.failed`)."
  @spec funding_card_failure_reasons() :: [String.t()]
  def funding_card_failure_reasons,
    do: ["CARD_VERIFICATION_FAILED", "EXPIRED", "CARD_NOT_SAVED", "CARD_STORAGE_DISABLED"]

  @doc "`paymentMethods` of a card top-up: narrows the program's top-up form."
  @spec topup_form_methods() :: [String.t()]
  def topup_form_methods, do: ["CARD", "BANK_TRANSFER", "OPEN_BANKING", "SHOPPING_LOAN"]

  @doc """
  Error codes of the shopping-loan top-up steps (`loan/verification`,
  `loan/verification/resend`, `loan/offers`, `loan/start`): `code_invalid`
  (422, wrong one-time code; `details.attemptsRemaining`), `otp_max_attempts`
  (429), `otp_expired` (410), `otp_not_found` (404), `otp_cooldown` (429,
  `details.retryAfterSeconds`), `otp_resend_limit` (429), `applicant_invalid`
  (422, `details.field`), `not_eligible` (422), `operation_state_invalid`
  (409), `payment_unavailable` (503, retry later).
  """
  @spec loan_topup_error_codes() :: %{atom() => String.t()}
  def loan_topup_error_codes,
    do: %{
      code_invalid: "WALLET_LOAN_CODE_INVALID",
      otp_max_attempts: "WALLET_OTP_MAX_ATTEMPTS",
      otp_expired: "WALLET_OTP_EXPIRED",
      otp_not_found: "WALLET_OTP_NOT_FOUND",
      otp_cooldown: "WALLET_OTP_COOLDOWN",
      otp_resend_limit: "WALLET_OTP_RESEND_LIMIT",
      applicant_invalid: "WALLET_LOAN_APPLICANT_INVALID",
      not_eligible: "WALLET_LOAN_NOT_ELIGIBLE",
      operation_state_invalid: "WALLET_OPERATION_STATE_INVALID",
      payment_unavailable: "WALLET_PAYMENT_UNAVAILABLE"
    }

  @doc """
  `details` of 422 `WALLET_BULK_INSUFFICIENT_FUNDS` (`Lunixi.Error.details`):
  minor-unit amounts in the batch currency; `requiredMinor` = amounts + fees +
  taxes, `shortfallMinor` = what is missing.
  """
  @spec bulk_insufficient_funds_detail_fields() :: [String.t()]
  def bulk_insufficient_funds_detail_fields,
    do:
      ~w(requiredMinor availableMinor shortfallMinor amountMinor feeTotalMinor taxTotalMinor currency)

  @doc "`paymentPurpose` prefix of a fee refund credit (`FEE_GOODWILL_CREDIT`)."
  @spec fee_refund_purpose_prefix() :: String.t()
  def fee_refund_purpose_prefix, do: "FEE_REFUND:"

  @doc """
  The movement whose fee a fee refund credit returned
  (`"FEE_REFUND:CASHOUT_ATM"` → `"CASHOUT_ATM"`); `nil` for any other purpose.
  The credit's `destinationRef` is the record the fee was taken on.
  """
  @spec fee_refund_movement(String.t() | nil) :: String.t() | nil
  def fee_refund_movement("FEE_REFUND:" <> movement) do
    if Regex.match?(~r/\A[A-Z0-9_]{1,48}\z/, movement), do: movement
  end

  def fee_refund_movement(_purpose), do: nil

  @doc """
  Fee related error codes: `"WALLET_VALIDATION"` (with a `quote expired: …
  re-quote required` message the fee changed since the quote),
  `"WALLET_INTEGRITY_INVALID"` (the `feeQuoteToken` sent back was altered),
  `"WALLET_BULK_INSUFFICIENT_FUNDS"` (422, a bulk payout's balance does not
  cover amounts + fees + taxes), `"WALLET_TOPUP_AMOUNT_TOO_LOW"` (422, a card
  top-up whose fee + tax is not less than the amount: the card is not charged;
  the fee quote flags it with `amountTooLow`),
  `"WALLET_FEE_ALLOWANCE_EXHAUSTED"`.
  """
  @spec fee_error_codes() :: %{atom() => String.t()}
  def fee_error_codes,
    do: %{
      validation: "WALLET_VALIDATION",
      quote_invalid: "WALLET_INTEGRITY_INVALID",
      bulk_insufficient_funds: "WALLET_BULK_INSUFFICIENT_FUNDS",
      topup_amount_too_low: "WALLET_TOPUP_AMOUNT_TOO_LOW",
      allowance_exhausted: "WALLET_FEE_ALLOWANCE_EXHAUSTED"
    }

  @doc """
  True when an `initiate_*` call was refused because the fee shown to the
  customer is no longer the fee that would be charged (the fee changed, the
  `feeQuoteToken` expired after 10 minutes, or it belongs to another request).
  Quote again, show the new fee and ask the customer to confirm again; do not
  retry silently.

  `Lunixi.Error` carries no gateway message (by design): use
  `fee_requote_required?/1` on a returned error.
  """
  @spec fee_requote_required?(String.t() | nil, String.t() | nil) :: boolean()
  def fee_requote_required?("WALLET_INTEGRITY_INVALID", _message), do: true

  def fee_requote_required?("WALLET_VALIDATION", message) when is_binary(message),
    do: Regex.match?(~r/quote expired:.*re-quote required/iu, message)

  def fee_requote_required?(_code, _message), do: false

  @doc """
  The same check on a returned error: `"WALLET_INTEGRITY_INVALID"`, or
  `"WALLET_VALIDATION"` with `reason: "fee_requote_required"` (set by the SDK
  from the answer; the gateway message itself is not kept).
  """
  @spec fee_requote_required?(Lunixi.Error.t()) :: boolean()
  def fee_requote_required?(%Lunixi.Error{kind: :api, code: "WALLET_INTEGRITY_INVALID"}), do: true

  def fee_requote_required?(%Lunixi.Error{
        kind: :api,
        code: "WALLET_VALIDATION",
        reason: "fee_requote_required"
      }),
      do: true

  def fee_requote_required?(_error), do: false

  # ── Customer session ────────────────────────────────────────────────────

  @doc "Revoke reasons of `Lunixi.Wallet.CustomerSessions.revoke/3`: `USER_DELETED`, `WALLET_DETACHED` (the gateway's default), `CREDENTIALS_CHANGED`."
  @spec customer_session_revoke_reasons() :: [String.t()]
  def customer_session_revoke_reasons, do: ~w(USER_DELETED WALLET_DETACHED CREDENTIALS_CHANGED)

  @doc "Where the code was sent (information only): `EMAIL`, `SMS`."
  @spec customer_session_delivery_channels() :: [String.t()]
  def customer_session_delivery_channels, do: ~w(EMAIL SMS)

  @doc "`otpPurpose` of a start: `MERCHANT_LOGIN` (first activation), `LOGIN`, `DEVICE_VERIFY`."
  @spec customer_session_otp_purposes() :: [String.t()]
  def customer_session_otp_purposes, do: ~w(MERCHANT_LOGIN LOGIN DEVICE_VERIFY)

  @doc "`enrollment` of a create-end-user answer with `customerContact`: `CREATED`, `ALREADY_ENROLLED`, `LINKED_EXISTING`."
  @spec customer_enrollment_statuses() :: [String.t()]
  def customer_enrollment_statuses, do: ~w(CREATED ALREADY_ENROLLED LINKED_EXISTING)

  @doc "`PENDING_ACTIVATION`, `ACTIVE`."
  @spec customer_identity_statuses() :: [String.t()]
  def customer_identity_statuses, do: ~w(PENDING_ACTIVATION ACTIVE)

  @doc "`ATTACHED`, `ALREADY_ATTACHED`."
  @spec customer_attach_statuses() :: [String.t()]
  def customer_attach_statuses, do: ~w(ATTACHED ALREADY_ATTACHED)

  @doc """
  Error codes of the customer session routes and of the portal calls made with
  its tokens, by name: only the codes the gateway returns. A missing key
  permission is always 403 `auth.permission.forbidden` on these routes.
  """
  @spec customer_session_error_codes() :: %{String.t() => String.t()}
  def customer_session_error_codes,
    do: %{
      "PERMISSION_FORBIDDEN" => "auth.permission.forbidden",
      "RATE_LIMIT_EXCEEDED" => "RATE_LIMIT_EXCEEDED",
      "NOT_FOUND" => "WALLET_NOT_FOUND",
      "CONTACT_PINNED" => "WALLET_CUSTOMER_CONTACT_PINNED",
      "CONTACT_CONFLICT" => "WALLET_CUSTOMER_CONTACT_CONFLICT",
      "ENDUSER_ATTACH_MISMATCH" => "WALLET_ENDUSER_ATTACH_MISMATCH",
      "ATTACH_UNCONFIRMED" => "WALLET_CUSTOMER_ATTACH_UNCONFIRMED",
      "NOT_ENROLLED" => "WALLET_CUSTOMER_NOT_ENROLLED",
      "STATE_INVALID" => "WALLET_STATE_INVALID",
      "STORE_NAME_UNAVAILABLE" => "WALLET_STORE_NAME_UNAVAILABLE",
      "SESSION_NOT_ISSUED" => "WALLET_CUSTOMER_SESSION_NOT_ISSUED",
      "REVOKE_INCOMPLETE" => "WALLET_CUSTOMER_REVOKE_INCOMPLETE",
      "SESSION_BINDING_MISMATCH" => "AUTH_SESSION_BINDING_MISMATCH",
      "SESSION_BINDING_REQUIRED" => "AUTH_SESSION_BINDING_REQUIRED",
      "REFRESH_REUSED" => "AUTH_REFRESH_REUSED",
      "REFRESH_INVALID" => "AUTH_REFRESH_INVALID",
      "REFRESH_IN_PROGRESS" => "AUTH_REFRESH_IN_PROGRESS",
      "SESSION_EXPIRED" => "AUTH_SESSION_EXPIRED",
      "CUSTOMER_SESSION_INVALID" => "AUTH_CUSTOMER_SESSION_INVALID",
      "CUSTOMER_REAUTH_REQUIRED" => "AUTH_CUSTOMER_REAUTH_REQUIRED",
      "DEVICE_REVERIFY_REQUIRED" => "AUTH_DEVICE_REVERIFY_REQUIRED",
      "MERCHANT_SESSION_INPUT_INVALID" => "AUTH_MERCHANT_SESSION_INPUT_INVALID",
      "MERCHANT_SESSION_UNAVAILABLE" => "AUTH_MERCHANT_SESSION_UNAVAILABLE",
      "MERCHANT_SESSION_RATE_LIMITED" => "AUTH_MERCHANT_SESSION_RATE_LIMITED",
      "MERCHANT_SESSION_PASSWORD_NOT_EXPECTED" => "AUTH_MERCHANT_SESSION_PASSWORD_NOT_EXPECTED",
      "MERCHANT_REVOKE_REASON_INVALID" => "AUTH_MERCHANT_REVOKE_REASON_INVALID",
      "CUSTOMER_PHONE_INVALID" => "AUTH_CUSTOMER_PHONE_INVALID",
      "CUSTOMER_EMAIL_REQUIRED" => "AUTH_CUSTOMER_EMAIL_REQUIRED",
      "CUSTOMER_PASSWORD_REQUIRED" => "AUTH_CUSTOMER_PASSWORD_REQUIRED",
      "CUSTOMER_PASSWORD_EXPIRED" => "AUTH_CUSTOMER_PASSWORD_EXPIRED",
      "CUSTOMER_OTP_DESTINATION_NOT_VERIFIED" => "AUTH_CUSTOMER_OTP_DESTINATION_NOT_VERIFIED",
      "INVALID_CREDENTIALS" => "AUTH_INVALID_CREDENTIALS",
      "CREDENTIAL_BINDING_MISMATCH" => "AUTH_CREDENTIAL_BINDING_MISMATCH",
      "ACCOUNT_NOT_ACTIVE" => "AUTH_ACCOUNT_NOT_ACTIVE",
      "ACCOUNT_LOCKED" => "AUTH_ACCOUNT_LOCKED",
      "CONTACT_SYNC_PENDING" => "AUTH_CONTACT_SYNC_PENDING",
      "OTP_INVALID" => "AUTH_OTP_INVALID",
      "OTP_INVALID_INPUT" => "AUTH_OTP_INVALID_INPUT",
      "OTP_VERIFY_FAILED" => "AUTH_OTP_VERIFY_FAILED",
      "OTP_EXPIRED" => "AUTH_OTP_EXPIRED",
      "OTP_NOT_PENDING" => "AUTH_OTP_NOT_PENDING",
      "OTP_FRESH_START_REQUIRED" => "AUTH_OTP_FRESH_START_REQUIRED",
      "OTP_RESEND_THROTTLED" => "AUTH_OTP_RESEND_THROTTLED",
      "OTP_ACCOUNT_LOCKED" => "AUTH_OTP_ACCOUNT_LOCKED",
      "OTP_ACCOUNT_UNAVAILABLE" => "AUTH_OTP_ACCOUNT_UNAVAILABLE",
      "OTP_DEVICE_UNAVAILABLE" => "AUTH_OTP_DEVICE_UNAVAILABLE",
      "OTP_CHANNEL_UNAVAILABLE" => "AUTH_OTP_CHANNEL_UNAVAILABLE",
      "SERVICE_UNAVAILABLE" => "AUTH_SERVICE_UNAVAILABLE",
      "INTERNAL_ERROR" => "AUTH_INTERNAL_ERROR",
      "UPSTREAM_ERROR" => "AUTH_UPSTREAM_ERROR",
      "CONTACT_CHANGE_IN_PROGRESS" => "AUTH_CONTACT_CHANGE_IN_PROGRESS",
      "CUSTOMER_IDENTITY_NOT_FOUND" => "AUTH_CUSTOMER_IDENTITY_NOT_FOUND",
      "PHONE_VERIFICATION_BINDING_INVALID" => "AUTH_CUSTOMER_PHONE_VERIFICATION_BINDING_INVALID",
      "PHONE_VERIFICATION_REJECTED" => "AUTH_CUSTOMER_PHONE_VERIFICATION_REJECTED",
      "PHONE_VERIFICATION_UNAVAILABLE" => "AUTH_CUSTOMER_PHONE_VERIFICATION_UNAVAILABLE"
    }

  @doc """
  422 password policy refusals of `complete` (`newPassword`). The code is not
  consumed: ask for another password and complete again with the same code.
  """
  @spec customer_password_policy_codes() :: [String.t()]
  def customer_password_policy_codes,
    do: ~w(AUTH_CUSTOMER_PASSWORD_TOO_SHORT AUTH_CUSTOMER_PASSWORD_TOO_LONG
           AUTH_CUSTOMER_PASSWORD_SEQUENTIAL AUTH_CUSTOMER_PASSWORD_REPEATED
           AUTH_CUSTOMER_PASSWORD_DATE_PATTERN AUTH_CUSTOMER_PASSWORD_CONTAINS_PHONE
           AUTH_CUSTOMER_PASSWORD_TOO_COMMON AUTH_CUSTOMER_PASSWORD_INVALID
           AUTH_CUSTOMER_PASSWORD_REUSED)

  @doc "`customerContact` of create end user: only `email` (at most 160 characters), pinned for good."
  @spec customer_contact_fields() :: [String.t()]
  def customer_contact_fields, do: ~w(email)

  @doc "The plugin installation id: `^[A-Za-z0-9][A-Za-z0-9._:-]{7,127}$`."
  @spec client_instance_id_pattern() :: Regex.t()
  def client_instance_id_pattern, do: ~r/\A[A-Za-z0-9][A-Za-z0-9._:-]{7,127}\z/

  @doc "The device name the customer sees (trimmed): a letter or digit first, 2–64 characters, no `< > { } \"` or control character."
  @spec client_label_pattern() :: Regex.t()
  def client_label_pattern, do: ~r/\A[\p{L}\p{N}][^<>{}"\x{0}-\x{1f}\x{7f}]{1,63}\z/u

  @doc "`locale`: `^[a-z]{2,3}(-[A-Za-z]{2,4})?$`."
  @spec locale_pattern() :: Regex.t()
  def locale_pattern, do: ~r/\A[a-z]{2,3}(?:-[A-Za-z]{2,4})?\z/

  @doc "The customer session code: 4–10 digits, as text."
  @spec session_code_pattern() :: Regex.t()
  def session_code_pattern, do: ~r/\A\d{4,10}\z/

  @doc "A UUID."
  @spec uuid_pattern() :: Regex.t()
  def uuid_pattern,
    do: ~r/\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z/

  @doc """
  Per-field checks of the customer session routes, run before sending (the
  gateway DTO rules): `pattern`, `min` / `max` (UTF-16 code units, as the
  gateway counts), `trim` (checked and sent trimmed), `one_of`.
  """
  @spec customer_session_rules() :: %{String.t() => map()}
  def customer_session_rules,
    do: %{
      "programId" => %{pattern: uuid_pattern()},
      "externalCustomerId" => %{trim: true, min: 1, max: 128},
      "clientInstanceId" => %{pattern: client_instance_id_pattern()},
      "clientLabel" => %{trim: true, pattern: client_label_pattern()},
      "locale" => %{pattern: locale_pattern()},
      "password" => %{min: 1, max: 256},
      "challengeId" => %{pattern: uuid_pattern()},
      "code" => %{pattern: session_code_pattern()},
      "newPassword" => %{min: 8, max: 256},
      "refreshToken" => %{pattern: ~r/\Aat_custr_/, max: 200},
      "reason" => %{one_of: customer_session_revoke_reasons()}
    }
end
