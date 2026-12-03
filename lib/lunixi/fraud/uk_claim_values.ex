defmodule Lunixi.Fraud.UkClaimValues do
  @moduledoc """
  UK APP reimbursement claim: wire values of `POST /api/v1/fraud/uk-claims`.

  The gateway rejects an unknown body key with 400; `Lunixi.Fraud.UkClaims.open/3`
  checks these lists first and names the offending key.
  """

  @fields [
    "role",
    "reportedAt",
    "externalClaimRef",
    "linkedClaimIds",
    "subMerchantRef",
    "victimRef",
    "payerType",
    "payerStaffCount",
    "payerTurnoverOrBalanceEurMinor",
    "payerAnnualIncomeGbpMinor",
    "reportedBy",
    "scamType",
    "currency",
    "counterpartyPspCode",
    "payments"
  ]

  @payment_fields [
    "paymentRef",
    "fraudDecisionLogId",
    "traceId",
    "scheme",
    "executedAt",
    "amountMinor",
    "receivingPspCode",
    "payeeIban",
    "payeeSortCode",
    "payeeAccountNumber",
    "warningRecord",
    "delayRecord"
  ]

  @roles ["sending", "receiving"]

  @payer_types ["individual", "micro_enterprise", "charity", "business_other"]

  @reported_by ["victim", "agent"]

  @scam_types [
    "impersonation_bank_police",
    "impersonation_other",
    "investment",
    "romance",
    "purchase",
    "advance_fee",
    "invoice_mandate",
    "ceo_fraud",
    "other"
  ]

  @schemes ["faster_payments", "chaps", "bacs", "sepa", "swift", "on_us", "card", "other"]

  @deadline_kinds ["receiving_notify", "reimburse", "hard_close"]

  @doc "Body fields of a claim; any other key is rejected (`merchantId` and `tenantId` included)."
  @spec fields() :: [String.t()]
  def fields, do: @fields

  @doc "Fields of one entry of `payments`."
  @spec payment_fields() :: [String.t()]
  def payment_fields, do: @payment_fields

  @doc "`role`: the side of the payment you are on."
  @spec roles() :: [String.t()]
  def roles, do: @roles

  @doc "`payerType`."
  @spec payer_types() :: [String.t()]
  def payer_types, do: @payer_types

  @doc "`reportedBy`."
  @spec reported_by() :: [String.t()]
  def reported_by, do: @reported_by

  @doc "`scamType`."
  @spec scam_types() :: [String.t()]
  def scam_types, do: @scam_types

  @doc "`payments[].scheme`."
  @spec schemes() :: [String.t()]
  def schemes, do: @schemes

  @doc "Deadline kinds carried by the `fraud.uk_claim.deadline` webhook event."
  @spec deadline_kinds() :: [String.t()]
  def deadline_kinds, do: @deadline_kinds
end
