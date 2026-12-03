defmodule Lunixi.Subscriptions.Values do
  @moduledoc """
  Subscription route table and value sets (`/api/v1/subscriptions` and the
  portal-link routes under `/api/panel/v1/subscriptions/portal`).

  `routes/0` is the single description of every route `Lunixi.Subscriptions`
  calls, keyed by operation name (`"plans.create"`): the HTTP method, the
  path template, `step_up` (never here: the gateway does not ask for the
  per-request signature on this surface), the `Idempotency-Key` rule
  (`"required"`, `"optional"` or `"none"`), the body fields (`required`,
  `optional`; `free`: a map the gateway validates; `optional_body`: an empty
  body is sent as none) and the query parameters (`query`; `any_query`: any
  scalar filter). It is the same table as the other Lunixi SDKs and the
  shared catalog.
  """

  subs = "/api/v1/subscriptions"
  panel = "/api/panel/v1/subscriptions/portal"
  cursor = ~w(pageSize pageToken)

  route = fn method, path, extra ->
    Map.merge(%{method: method, path: path, step_up: false, idempotency_key: "none"}, extra)
  end

  @routes %{
    "create" =>
      route.("POST", "#{subs}/subscriptions", %{
        idempotency_key: "required",
        required: ~w(customerId planId idempotencyKey),
        optional:
          ~w(paymentCardId paymentMethodId collectionMethod priceUpdatePolicy entitlementPolicy billingTimezone startsAt chargeOnCreate billingCycleAnchorOverride skipTrial metadata routing)
      }),
    "get" => route.("GET", "#{subs}/subscriptions/:subscriptionId", %{}),
    "list" => route.("GET", "#{subs}/subscriptions", %{query: ~w(customerId status) ++ cursor}),
    "cancel" =>
      route.("POST", "#{subs}/subscriptions/:subscriptionId/cancel", %{
        required: ~w(cancelAtPeriodEnd),
        optional: ~w(reason)
      }),
    "pause" =>
      route.("POST", "#{subs}/subscriptions/:subscriptionId/pause", %{
        optional: ~w(resumeAt),
        optional_body: true
      }),
    "resume" => route.("POST", "#{subs}/subscriptions/:subscriptionId/resume", %{}),
    "changePlan" =>
      route.("POST", "#{subs}/subscriptions/:subscriptionId/change-plan", %{
        idempotency_key: "optional",
        required: ~w(newPlanId),
        optional: ~w(behavior reason idempotencyKey)
      }),
    # `routing` nil removes the pin; the key is required (an empty body is 400).
    "updateRouting" =>
      route.("POST", "#{subs}/subscriptions/:subscriptionId/routing", %{
        required: ~w(routing),
        optional: ~w(reason)
      }),
    "auditLogs" =>
      route.("GET", "#{subs}/subscriptions/:subscriptionId/audit-logs", %{
        query: ~w(limit pageToken)
      }),
    "plans.create" =>
      route.("POST", "#{subs}/plans", %{
        idempotency_key: "optional",
        required: ~w(productId code name price currency billing),
        optional:
          ~w(description trialPeriodDays maxDunningAttempts dunningScheduleDays gracePeriodDays metadata)
      }),
    "plans.get" => route.("GET", "#{subs}/plans/:planId", %{}),
    "plans.list" =>
      route.("GET", "#{subs}/plans", %{query: ~w(productId includeArchived) ++ cursor}),
    "plans.update" => route.("PATCH", "#{subs}/plans/:planId", %{free: true}),
    "plans.archive" => route.("DELETE", "#{subs}/plans/:planId", %{}),
    "plans.translations" => route.("GET", "#{subs}/plans/:planId/translations", %{}),
    "plans.upsertTranslation" =>
      route.("PATCH", "#{subs}/plans/:planId/translations/:locale", %{free: true}),
    # Renewals take the buyer from this record: the identity and billing
    # details are required (400 `subscription.customer.field_required`).
    "customers.upsert" =>
      route.("PUT", "#{subs}/customers", %{
        idempotency_key: "optional",
        required:
          ~w(externalId name surname email gsmNumber identityNumber billingAddress billingCity billingCountry billingZipCode),
        optional:
          ~w(billingContactName shippingContactName shippingAddress shippingCity shippingCountry shippingZipCode)
      }),
    "customers.get" => route.("GET", "#{subs}/customers/:customerId", %{}),
    "customers.getByExternalId" =>
      route.("GET", "#{subs}/customers/by-external/:externalId", %{}),
    "customers.list" =>
      route.("GET", "#{subs}/customers", %{query: ~w(search includeArchived) ++ cursor}),
    "customers.creditBalance" =>
      route.("GET", "#{subs}/customers/:customerId/credit-balance", %{}),
    "customers.adjustCredit" =>
      route.("POST", "#{subs}/customers/:customerId/credit-balance/adjust", %{free: true}),
    "customers.archive" => route.("DELETE", "#{subs}/customers/:customerId", %{}),
    "cards.add" =>
      route.("POST", "#{subs}/cards", %{
        idempotency_key: "optional",
        required: ~w(customerId paymentMethodToken),
        optional:
          ~w(brand last4 bin expireMonth expireYear cardholderName isDefault nickname verificationMode supportedCurrencies)
      }),
    "cards.get" => route.("GET", "#{subs}/cards/:cardId", %{}),
    "cards.list" =>
      route.("GET", "#{subs}/cards", %{query: ~w(customerId includeInactive) ++ cursor}),
    "cards.setDefault" => route.("POST", "#{subs}/cards/:cardId/set-default", %{}),
    "cards.deactivate" =>
      route.("DELETE", "#{subs}/cards/:cardId", %{optional: ~w(reason), optional_body: true}),
    "cards.verify" =>
      route.("POST", "#{subs}/cards/:cardId/verify", %{free: true, optional_body: true}),
    "cards.update" => route.("PATCH", "#{subs}/cards/:cardId", %{free: true}),
    "invoices.list" =>
      route.("GET", "#{subs}/invoices", %{query: ~w(subscriptionId status) ++ cursor}),
    "invoices.get" => route.("GET", "#{subs}/invoices/:invoiceId", %{}),
    "invoices.void" =>
      route.("POST", "#{subs}/invoices/:invoiceId/void", %{
        optional: ~w(reason),
        optional_body: true
      }),
    "invoices.retryCharge" =>
      route.("POST", "#{subs}/invoices/:invoiceId/retry-charge", %{idempotency_key: "optional"}),
    "portal.createSdkSession" =>
      route.("POST", "#{subs}/portal/sdk-session", %{
        required: ~w(customerId origin),
        optional: ~w(sdkMode portalLinkId)
      }),
    "portal.createPortalLink" => route.("POST", "#{panel}/links", %{free: true}),
    "portal.listLinks" => route.("GET", "#{panel}/links", %{query: ~w(customerId status limit)}),
    "portal.getLink" => route.("GET", "#{panel}/links/:linkId", %{}),
    "portal.updateLink" => route.("PATCH", "#{panel}/links/:linkId", %{free: true}),
    "portal.revokeLink" =>
      route.("DELETE", "#{panel}/links/:linkId", %{optional: ~w(reason), optional_body: true}),
    "portal.linkActivity" => route.("GET", "#{panel}/links/:linkId/activity", %{}),
    "portal.sendInvite" => route.("POST", "#{panel}/invite", %{free: true}),
    "portal.getSettings" => route.("GET", "#{panel}/settings", %{}),
    "portal.updateSettings" => route.("PUT", "#{panel}/settings", %{free: true}),
    "products.create" => route.("POST", "#{subs}/products", %{free: true}),
    "products.list" => route.("GET", "#{subs}/products", %{query: ~w(limit cursor active)}),
    "products.get" => route.("GET", "#{subs}/products/:productId", %{}),
    "products.update" => route.("PATCH", "#{subs}/products/:productId", %{free: true}),
    "products.archive" => route.("DELETE", "#{subs}/products/:productId", %{}),
    "products.translations" => route.("GET", "#{subs}/products/:productId/translations", %{}),
    "products.upsertTranslation" =>
      route.("PATCH", "#{subs}/products/:productId/translations/:locale", %{free: true}),
    "features.create" => route.("POST", "#{subs}/features", %{free: true}),
    "features.list" => route.("GET", "#{subs}/features", %{any_query: true}),
    "features.get" => route.("GET", "#{subs}/features/:featureId", %{}),
    "features.update" => route.("PATCH", "#{subs}/features/:featureId", %{free: true}),
    "features.delete" => route.("DELETE", "#{subs}/features/:featureId", %{}),
    "features.translations" => route.("GET", "#{subs}/features/:featureId/translations", %{}),
    "features.upsertTranslation" =>
      route.("PATCH", "#{subs}/features/:featureId/translations/:locale", %{free: true}),
    "addons.create" => route.("POST", "#{subs}/addons", %{free: true}),
    "addons.list" => route.("GET", "#{subs}/addons", %{any_query: true}),
    "addons.update" => route.("PATCH", "#{subs}/addons/:addonId", %{free: true}),
    "addons.deactivate" => route.("DELETE", "#{subs}/addons/:addonId", %{}),
    "usage.record" => route.("POST", "#{subs}/usage/record", %{free: true}),
    "usage.checkEntitlement" => route.("POST", "#{subs}/usage/check-entitlement", %{free: true})
  }

  @statuses ~w(PENDING TRIALING ACTIVE PAST_DUE UNPAID PAUSED UPGRADED DOWNGRADED CANCELED EXPIRED)

  @doc "Every subscription route, keyed by operation name."
  @spec routes() :: %{String.t() => map()}
  def routes, do: @routes

  @doc "One route of `routes/0`."
  @spec route(String.t()) :: map()
  def route(name), do: Map.fetch!(@routes, name)

  @doc """
  Subscription status: `PENDING` (`startsAt` is in the future), `TRIALING`,
  `ACTIVE`, `PAST_DUE` (a charge failed; dunning runs), `UNPAID` (dunning
  exhausted; grace period), `PAUSED`, `UPGRADED`, `DOWNGRADED`, `CANCELED`,
  `EXPIRED` (the recurrence ran out).
  """
  @spec statuses() :: [String.t()]
  def statuses, do: @statuses

  @doc "Live states: the subscription may be billed (`TRIALING`, `ACTIVE`, `PAST_DUE`)."
  @spec active_states() :: [String.t()]
  def active_states, do: ~w(TRIALING ACTIVE PAST_DUE)

  @doc "Terminal states: no further transition (`UPGRADED`, `DOWNGRADED`, `CANCELED`, `EXPIRED`)."
  @spec terminal_states() :: [String.t()]
  def terminal_states, do: ~w(UPGRADED DOWNGRADED CANCELED EXPIRED)

  @doc "Invoice status: `DRAFT` → `OPEN` → `PAID` | `UNCOLLECTIBLE` | `VOID`."
  @spec invoice_statuses() :: [String.t()]
  def invoice_statuses, do: ~w(DRAFT OPEN PAID UNCOLLECTIBLE VOID)

  @doc """
  `collectionMethod`: `AUTO_CHARGE` (the saved card is charged each cycle,
  the default), `SEND_INVOICE` (the invoice is finalised but not charged),
  `MANUAL` (collection is up to you).
  """
  @spec collection_methods() :: [String.t()]
  def collection_methods, do: ~w(AUTO_CHARGE SEND_INVOICE MANUAL)

  @doc """
  Error codes of `Lunixi.Subscriptions.Customers.upsert/3`, a missing or
  invalid customer field (`details.field`, `details.reason`,
  `details.fields`, the paths also in `Lunixi.Error.fields`):
  `:field_required` (`subscription.customer.field_required`) and
  `:field_invalid` (`subscription.customer.field_invalid`).
  """
  @spec customer_error_codes() :: %{atom() => String.t()}
  def customer_error_codes,
    do: %{
      field_required: "subscription.customer.field_required",
      field_invalid: "subscription.customer.field_invalid"
    }

  @doc "`billing.frequency` of a plan."
  @spec billing_frequencies() :: [String.t()]
  def billing_frequencies, do: ~w(DAILY WEEKLY MONTHLY YEARLY)

  @doc "`verificationMode` of a saved card."
  @spec card_verification_modes() :: [String.t()]
  def card_verification_modes, do: ~w(NONE ON_ADD FIRST_CHARGE)

  @doc "`behavior` of a plan change: now (prorated) or at the next period."
  @spec plan_change_behaviors() :: [String.t()]
  def plan_change_behaviors, do: ~w(IMMEDIATE NEXT_PERIOD)

  @doc "`sdkMode` of a portal SDK session."
  @spec portal_sdk_modes() :: [String.t()]
  def portal_sdk_modes, do: ~w(FULL HEADLESS HYBRID)

  @doc "The fields of a plan's `billing` rule."
  @spec billing_rule_fields() :: [String.t()]
  def billing_rule_fields,
    do: ~w(frequency interval byMonthDay byWeekDay timezone lastDayOfMonthFix count)

  @doc """
  Fields of a subscription's `routing` (only on a subscription with a pin):
  `requested` (the pin; a field not given is `nil`) and `blocked`.
  """
  @spec routing_fields() :: [String.t()]
  def routing_fields, do: ~w(requested blocked)

  @doc """
  Fields of `routing.blocked`: `code` (`payment.routing.*`), `reason` (a
  `Lunixi.Payment.RoutingPinReason` value or `nil`) and `at` (ISO 8601).
  """
  @spec routing_block_fields() :: [String.t()]
  def routing_block_fields, do: ~w(code reason at)

  @doc "Fields of the `subscription.routing_pin_blocked` event `data`."
  @spec routing_pin_blocked_fields() :: [String.t()]
  def routing_pin_blocked_fields,
    do: ~w(subscriptionId invoiceId routing code reason blockedAt)

  @doc "The hosted customer portal; a portal link's `token` opens it (`Lunixi.Subscriptions.portal_url/2`)."
  @spec portal_hosted_base() :: String.t()
  def portal_hosted_base, do: "https://portal.lunixi.com"
end
