defmodule Lunixi.Marketplace.Values do
  @moduledoc """
  Marketplace route table and value sets: the split charges under
  `/api/v1/payments/marketplace` (`step_up: true`: signed per request, an
  optional `Idempotency-Key`) and the sub-dealer, commission, payout and
  audit routes under `/api/v1/marketplace`. The same table as the other
  Lunixi SDKs and the shared catalog.
  """

  mp = "/api/v1/marketplace"
  pay = "/api/v1/payments/marketplace"

  route = fn method, path, extra ->
    Map.merge(%{method: method, path: path, step_up: false, idempotency_key: "none"}, extra)
  end

  charge = %{step_up: true, idempotency_key: "optional", free: true}

  @routes %{
    "createCheckoutIntent" => route.("POST", "#{pay}/intents", charge),
    "chargeMarketplaceCard2d" => route.("POST", "#{pay}/2d", charge),
    "chargeMarketplaceCard3d" => route.("POST", "#{pay}/3d", charge),
    "createDealer" =>
      route.("POST", "#{mp}/dealers", %{
        required: ~w(legalName),
        optional: ~w(taxId dealerType categoryCode email externalRef)
      }),
    "bulkCreateDealers" => route.("POST", "#{mp}/dealers/bulk", %{required: ~w(dealers)}),
    "listDealers" => route.("GET", "#{mp}/dealers", %{query: ~w(status search limit offset)}),
    "getDealer" => route.("GET", "#{mp}/dealers/:dealerId", %{}),
    "updateDealerStatus" =>
      route.("PUT", "#{mp}/dealers/:dealerId/status", %{required: ~w(status)}),
    "onboardingToken" => route.("POST", "#{mp}/dealers/:dealerId/onboarding-token", %{}),
    "dealerApplication" => route.("GET", "#{mp}/dealers/:dealerId/application", %{}),
    "submitDealerApplication" => route.("POST", "#{mp}/dealers/:dealerId/submit", %{free: true}),
    "setDealerTerms" => route.("POST", "#{mp}/dealers/:dealerId/terms", %{free: true}),
    "signDealerContract" => route.("POST", "#{mp}/dealers/:dealerId/sign", %{free: true}),
    "activateDealer" => route.("POST", "#{mp}/dealers/:dealerId/activate", %{}),
    "recordDealerKycResult" =>
      route.("POST", "#{mp}/dealers/:dealerId/kyc-result", %{free: true}),
    "payoutLedger" =>
      route.("GET", "#{mp}/payout-ledger", %{query: ~w(status subDealerId days limit)}),
    "transactions" => route.("GET", "#{mp}/transactions", %{query: ~w(status subDealerId limit)}),
    "commissionRules" => route.("GET", "#{mp}/commission-rules", %{query: ~w(limit)}),
    "upsertCommissionRule" => route.("POST", "#{mp}/commission-rules", %{free: true}),
    "previewCommissionRule" => route.("POST", "#{mp}/commission-rules/preview", %{free: true}),
    "resolveCommission" =>
      route.("GET", "#{mp}/commission/resolve", %{
        query: ~w(subDealerId categoryCode mtdVolumeMinor)
      }),
    "createPayout" => route.("POST", "#{mp}/payouts", %{free: true}),
    "markPayoutPaid" => route.("POST", "#{mp}/payouts/:payoutId/mark-paid", %{free: true}),
    "bulkMarkPayoutsPaid" => route.("POST", "#{mp}/payouts/bulk-mark-paid", %{free: true}),
    "auditLog" => route.("GET", "#{mp}/audit-log", %{query: ~w(limit type)}),
    "verifyAuditLog" => route.("GET", "#{mp}/audit-log/verify", %{})
  }

  @doc "Every marketplace route, keyed by operation name."
  @spec routes() :: %{String.t() => map()}
  def routes, do: @routes

  @doc "One route of `routes/0`."
  @spec route(String.t()) :: map()
  def route(name), do: Map.fetch!(@routes, name)

  @doc "Sub-dealer lifecycle. Only `ACTIVE` dealers can receive a split."
  @spec dealer_statuses() :: [String.t()]
  def dealer_statuses, do: ~w(DRAFT PENDING_KYC ACTIVE SUSPENDED HOLD CLOSED)

  @doc "`dealerType` of a sub-dealer."
  @spec dealer_types() :: [String.t()]
  def dealer_types, do: ~w(LEGAL_ENTITY INDIVIDUAL)

  @doc """
  `multiSellerPolicy` of a split charge: every seller leg must be eligible
  (`ALL_OR_NOTHING`, the default), or the eligible legs may go through
  without the others (`PARTIAL_ALLOWED`).
  """
  @spec multi_seller_policies() :: [String.t()]
  def multi_seller_policies, do: ~w(ALL_OR_NOTHING PARTIAL_ALLOWED)

  @doc "The fields of a seller leg: the aggregate amount of one sub-dealer."
  @spec seller_fields() :: [String.t()]
  def seller_fields, do: ~w(subDealerId amountMinor scenario)

  @doc "The fields a split card charge needs besides the seller legs."
  @spec charge_required_fields() :: [String.t()]
  def charge_required_fields,
    do: ~w(amount currency orderId card buyer billingAddress basketItems)

  @doc "The hosted dealer onboarding wizard (`Lunixi.Marketplace.onboarding_url/2` when the answer carries no `url`)."
  @spec dealer_onboarding_hosted_base() :: String.t()
  def dealer_onboarding_hosted_base, do: "https://altbayi.lunixi.com"
end
