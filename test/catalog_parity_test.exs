defmodule Lunixi.CatalogParityTest do
  @moduledoc """
  Every `required` operation of the shared SDK catalog (`contracts/products`
  at the repository root) exists as an exported function, and the route
  tables, filter lists, field lists, value sets and event names match the
  catalog field by field. Names that differ on purpose come from
  `contracts/sdk-names.json`. Skipped in a checkout without the catalog.
  """
  use ExUnit.Case, async: true

  @contracts Path.expand("../../contracts", __DIR__)
  @products ~w(payments fraud payment-links reference physical-pos wallet bank-connect sanction insurance subscriptions kyc identity marketplace)

  # An operation `a.b.name` is looked up in the module of `a.b`, then of `a`.
  @modules %{
    "payments" => Lunixi.Payments,
    "payments.connections" => Lunixi.Payments.Connections,
    "fraud" => Lunixi.Fraud,
    "fraud.ukClaims" => Lunixi.Fraud.UkClaims,
    "fraud.namedLists" => Lunixi.Fraud.NamedLists,
    "fraud.historyImports" => Lunixi.Fraud.HistoryImports,
    "paymentLinks" => Lunixi.PaymentLinks,
    "reference" => Lunixi.Reference,
    "physicalPos" => Lunixi.PhysicalPos,
    "physicalPosManagement" => Lunixi.PhysicalPosManagement,
    "wallet" => Lunixi.Wallet,
    "wallet.programs" => Lunixi.Wallet.Programs,
    "wallet.endUsers" => Lunixi.Wallet.EndUsers,
    "wallet.wallets" => Lunixi.Wallet.Wallets,
    "wallet.deposits" => Lunixi.Wallet.Deposits,
    "wallet.corporate" => Lunixi.Wallet.Corporate,
    "wallet.fees" => Lunixi.Wallet.Fees,
    "wallet.transfers" => Lunixi.Wallet.Transfers,
    "wallet.withdrawals" => Lunixi.Wallet.Withdrawals,
    "wallet.operations" => Lunixi.Wallet.Operations,
    "wallet.topups" => Lunixi.Wallet.Topups,
    "wallet.payments" => Lunixi.Wallet.Payments,
    "wallet.qr" => Lunixi.Wallet.Qr,
    "wallet.bulkPayouts" => Lunixi.Wallet.BulkPayouts,
    "wallet.rewards" => Lunixi.Wallet.Rewards,
    "wallet.promoCredits" => Lunixi.Wallet.PromoCredits,
    "wallet.segments" => Lunixi.Wallet.Segments,
    "wallet.loyalty" => Lunixi.Wallet.Loyalty,
    "wallet.referrals" => Lunixi.Wallet.Referrals,
    "wallet.coupons" => Lunixi.Wallet.Coupons,
    "wallet.quests" => Lunixi.Wallet.Quests,
    "wallet.leaderboards" => Lunixi.Wallet.Leaderboards,
    "wallet.campaigns" => Lunixi.Wallet.Campaigns,
    "wallet.customerSessions" => Lunixi.Wallet.CustomerSessions,
    "bankConnect" => Lunixi.BankConnect,
    "bankConnect.transfers" => Lunixi.BankConnect.Transfers,
    "bankConnect.fx" => Lunixi.BankConnect.Fx,
    "bankConnect.transferRecipients" => Lunixi.BankConnect.TransferRecipients,
    "bankConnect.posAccounts" => Lunixi.BankConnect.PosAccounts,
    "sanction" => Lunixi.Sanction,
    "insurance" => Lunixi.Insurance,
    "subscriptions" => Lunixi.Subscriptions,
    "subscriptions.plans" => Lunixi.Subscriptions.Plans,
    "subscriptions.customers" => Lunixi.Subscriptions.Customers,
    "subscriptions.cards" => Lunixi.Subscriptions.Cards,
    "subscriptions.invoices" => Lunixi.Subscriptions.Invoices,
    "subscriptions.portal" => Lunixi.Subscriptions.Portal,
    "subscriptions.products" => Lunixi.Subscriptions.Products,
    "subscriptions.features" => Lunixi.Subscriptions.Features,
    "subscriptions.addons" => Lunixi.Subscriptions.Addons,
    "subscriptions.usage" => Lunixi.Subscriptions.Usage,
    "kyc" => Lunixi.Kyc,
    "identity" => Lunixi.Identity,
    "identity.agents" => Lunixi.Identity.Agents,
    "identity.agentMandates" => Lunixi.Identity.AgentMandates,
    "identity.agentConfirmationKeys" => Lunixi.Identity.AgentConfirmationKeys,
    "marketplace" => Lunixi.Marketplace
  }

  @missing Enum.reject(
             @products,
             &File.exists?(Path.join([@contracts, "products", &1 <> ".json"]))
           )
  @skip "shared catalog not in this checkout"

  # Catalog route keys → the keys of the Elixir route maps.
  @route_keys %{
    "method" => :method,
    "path" => :path,
    "idempotencyKey" => :idempotency_key,
    "actorId" => :actor_id,
    "required" => :required,
    "optional" => :optional,
    "anyOf" => :any_of,
    "query" => :query,
    "binary" => :binary,
    "screening" => :screening,
    "stepUp" => :step_up,
    "free" => :free,
    "optionalBody" => :optional_body,
    "anyQuery" => :any_query,
    "idempotencyKeyOptional" => :idempotency_key_optional,
    "requiredQuery" => :required_query
  }

  defp read_json(path), do: path |> File.read!() |> Jason.decode!()

  defp catalog(product), do: read_json(Path.join([@contracts, "products", product <> ".json"]))

  defp group(product, name), do: catalog(product)["groups"][name]["values"]

  # "_" between a lowercase and an uppercase letter, and before an
  # uppercase + lowercase pair that follows an uppercase letter or a digit:
  # quoteW2W → quote_w2w, quoteW2Iban → quote_w2_iban.
  defp snake(name) do
    name
    |> String.replace(~r/([a-z])([A-Z])/, "\\1_\\2")
    |> String.replace(~r/([A-Z0-9])([A-Z][a-z])/, "\\1_\\2")
    |> String.downcase()
  end

  defp exported?(module, name) do
    Code.ensure_loaded!(module)
    function = String.to_atom(name)
    Enum.any?(0..10, &function_exported?(module, function, &1))
  end

  defp module_for(operation) do
    segments = String.split(operation, ".")
    prefix = segments |> Enum.drop(-1) |> Enum.join(".")
    Map.get(@modules, prefix) || Map.fetch!(@modules, hd(segments))
  end

  # A catalog enum (`{"NAME" => value}`) as its values, sorted.
  defp enum_values(product, name), do: group(product, name) |> Map.values() |> Enum.sort()

  # Every `{"NAME" => type}` of an events enum is `module.name()`.
  defp assert_events(module, product, name) do
    for {constant, type} <- group(product, name) do
      function = constant |> String.downcase() |> String.to_atom()
      assert apply(module, function, []) == type, "#{name}.#{constant}"
    end
  end

  defp assert_routes(ours, theirs) do
    assert Enum.sort(Map.keys(ours)) == Enum.sort(Map.keys(theirs))

    for {name, route} <- theirs do
      # rules hold regular expressions (the catalog keeps them as {"$pattern"}
      # objects); the customer session rules are tested in
      # wallet_customer_session_test.exs.
      expected =
        route
        |> Map.delete("rules")
        |> Map.new(fn {key, value} -> {Map.fetch!(@route_keys, key), value} end)

      assert Map.fetch!(ours, name) == expected, "route #{name}"
    end
  end

  for product <- @products do
    if product in @missing, do: @tag(skip: @skip)

    test "#{product}: every required catalog operation is exported" do
      catalog = catalog(unquote(product))

      names_path = Path.join(@contracts, "sdk-names.json")
      names = if File.exists?(names_path), do: read_json(names_path)["elixir"] || %{}, else: %{}

      missing =
        for {operation, %{"status" => "required"}} <- catalog["operations"],
            Map.get(names, operation, "") != nil,
            name =
              Map.get(names, operation) || snake(operation |> String.split(".") |> List.last()),
            module = module_for(operation),
            not exported?(module, name),
            do: "#{operation} (#{inspect(module)}.#{name})"

      assert missing == [], "missing operations: " <> Enum.join(missing, ", ")
    end
  end

  # ── Fraud ───────────────────────────────────────────────────────────────

  if "fraud" in @missing, do: @tag(skip: @skip)

  test "fraud: UK claim value sets and events" do
    alias Lunixi.Fraud.{Events, UkClaimValues}

    for {name, ours} <- [
          {"UK_CLAIM_FIELDS", UkClaimValues.fields()},
          {"UK_CLAIM_PAYMENT_FIELDS", UkClaimValues.payment_fields()},
          {"UK_CLAIM_ROLES", UkClaimValues.roles()},
          {"UK_CLAIM_PAYER_TYPES", UkClaimValues.payer_types()},
          {"UK_CLAIM_REPORTED_BY", UkClaimValues.reported_by()},
          {"UK_CLAIM_SCAM_TYPES", UkClaimValues.scam_types()},
          {"UK_CLAIM_SCHEMES", UkClaimValues.schemes()},
          {"UK_CLAIM_DEADLINE_KINDS", UkClaimValues.deadline_kinds()}
        ] do
      assert ours == group("fraud", name), name
    end

    alias Lunixi.Fraud.NamedListValues

    for {name, ours} <- [
          {"NAMED_LIST_VALUE_KINDS", NamedListValues.value_kinds()},
          {"NAMED_LIST_PERSONAL_DATA_KINDS", NamedListValues.personal_data_kinds()},
          {"NAMED_LIST_ITEM_VERDICTS", NamedListValues.item_verdicts()},
          {"NAMED_LIST_ITEM_REASONS", NamedListValues.item_reasons()},
          {"NAMED_LIST_SCOPES", NamedListValues.scopes()},
          {"NAMED_LIST_STATUSES", NamedListValues.statuses()},
          {"NAMED_LIST_CREATE_FIELDS", NamedListValues.create_fields()},
          {"NAMED_LIST_UPDATE_FIELDS", NamedListValues.update_fields()},
          {"NAMED_LIST_ITEM_FIELDS", NamedListValues.item_fields()},
          {"NAMED_LIST_REMOVE_FIELDS", NamedListValues.remove_fields()}
        ] do
      assert ours == group("fraud", name), name
    end

    alias Lunixi.Fraud.{DecisionWarningValues, HistoryImportValues}

    for {name, ours} <- [
          {"HISTORY_IMPORT_KINDS", HistoryImportValues.kinds()},
          {"HISTORY_IMPORT_STATUSES", HistoryImportValues.statuses()},
          {"HISTORY_IMPORT_LABEL_OUTCOMES", HistoryImportValues.label_outcomes()},
          {"HISTORY_IMPORT_LIST_TYPES", HistoryImportValues.list_types()},
          {"HISTORY_IMPORT_CREATE_FIELDS", HistoryImportValues.create_fields()},
          {"HISTORY_IMPORT_LABEL_FIELDS", HistoryImportValues.label_fields()},
          {"HISTORY_IMPORT_LIST_ENTRY_FIELDS", HistoryImportValues.list_entry_fields()},
          {"HISTORY_IMPORT_CUSTOMER_PROFILE_FIELDS",
           HistoryImportValues.customer_profile_fields()},
          {"FRAUD_DECISION_WARNING_CODES", DecisionWarningValues.codes()},
          {"FRAUD_DECISION_WARNING_AFFECTS", DecisionWarningValues.affects()}
        ] do
      assert ours == group("fraud", name), name
    end

    assert Events.all() == group("fraud", "FRAUD_EVENT_TYPES")
    assert_events(Events, "fraud", "FraudEvents")
  end

  # ── Wallet ──────────────────────────────────────────────────────────────

  if "wallet" in @missing, do: @tag(skip: @skip)

  test "wallet: route table, amount fields and value sets" do
    alias Lunixi.Wallet.Values
    assert_routes(Values.routes(), group("wallet", "WALLET_ROUTES"))
    assert Values.amount_fields() == group("wallet", "WALLET_AMOUNT_FIELDS")
    assert group("wallet", "AMOUNT_PATTERN")["$pattern"] == "^\\d{1,18}$"
    assert Values.amount_digits() == 18

    for {name, ours} <- [
          {"WalletAccountType", Values.account_types()},
          {"WalletEndUserStatus", Values.end_user_statuses()},
          {"WalletKycLevel", Values.kyc_levels()},
          {"WalletOtpChannel", Values.otp_channels()},
          {"WalletQrType", Values.qr_types()},
          {"WalletQrImageFormat", Values.qr_image_formats()},
          {"WalletBulkTargetType", Values.bulk_target_types()},
          {"WalletCorporateAccountStatus", Values.corporate_account_statuses()},
          {"WalletFeeOperationType", Values.fee_operation_types()},
          {"WalletOperationType", Values.operation_types()},
          {"WalletFeeResultKind", Values.fee_result_kinds()},
          {"WalletFeeReason", Values.fee_reasons()},
          {"WalletFeeRail", Values.fee_rails()},
          {"WalletFeeRecipientType", Values.fee_recipient_types()},
          {"WalletFeeSpendRegion", Values.fee_spend_regions()},
          {"WalletFeeCardEntryMode", Values.fee_card_entry_modes()},
          {"WalletFeeClamp", Values.fee_clamps()},
          {"WalletFeeAllowanceUnit", Values.fee_allowance_units()},
          {"WalletFeeAllowancePeriod", Values.fee_allowance_periods()},
          {"WalletInitiationChannel", Values.initiation_channels()},
          {"WalletCardFeeStatus", Values.card_fee_statuses()}
        ] do
      assert ours == group("wallet", name <> ".ALL"), name
    end
  end

  # ── Bank connect ────────────────────────────────────────────────────────

  if "bank-connect" in @missing, do: @tag(skip: @skip)

  test "bank-connect: transfer routes, filters, patterns, value sets and events" do
    alias Lunixi.BankConnect.{ConnectionEvents, Events, PosEvents, TransferEvents, Values}
    assert_routes(Values.transfer_routes(), group("bank-connect", "BANK_TRANSFER_ROUTES"))

    for {route, filters} <- Values.filters(),
        do: assert(filters == group("bank-connect", "BANK_CONNECT_FILTERS." <> route), route)

    assert Enum.sort(Map.keys(Values.filters())) ==
             catalog("bank-connect")["groups"]
             |> Map.keys()
             |> Enum.filter(&String.starts_with?(&1, "BANK_CONNECT_FILTERS."))
             |> Enum.map(&String.replace_prefix(&1, "BANK_CONNECT_FILTERS.", ""))
             |> Enum.sort()

    assert Values.idempotency_key_pattern() ==
             group("bank-connect", "BANK_TRANSFER_IDEMPOTENCY_KEY_PATTERN")["$pattern"]

    assert Values.payment_purpose_pattern() ==
             group("bank-connect", "BANK_TRANSFER_PAYMENT_PURPOSE_PATTERN")["$pattern"]

    assert Values.pos_card_brand_pattern() ==
             group("bank-connect", "BANK_POS_CARD_BRAND_PATTERN")["$pattern"]

    for {route, filters} <- Values.pos_filters(),
        do: assert(filters == group("bank-connect", "BANK_POS_FILTERS." <> route), route)

    assert Values.receiver_fields() == group("bank-connect", "BANK_TRANSFER_RECEIVER_FIELDS")

    for {name, ours} <- [
          {"BankPosTransactionType", Values.pos_transaction_types()},
          {"BankPosChannel", Values.pos_channels()},
          {"BankPosTransactionSource", Values.pos_transaction_sources()},
          {"BankPosRecordStatus", Values.pos_record_statuses()},
          {"BankPosDayStatus", Values.pos_day_statuses()},
          {"BankTransferArrival", Values.transfer_arrivals()},
          {"BankFastStatus", Values.fast_statuses()},
          {"BankTransferPreviewNote", Values.transfer_preview_notes()},
          {"BankProviderKind", Values.provider_kinds()},
          {"BankOnboardingMode", Values.onboarding_modes()},
          {"BankCapabilityStatus", Values.capability_statuses()},
          {"BankCapabilityStatusReason", Values.capability_status_reasons()}
        ] do
      assert Enum.sort(ours) == enum_values("bank-connect", name), name
    end

    for {name, ours} <- [
          {"BankConnectionStatus", Values.connection_statuses()},
          {"BankAccountStatus", Values.account_statuses()},
          {"BankTransactionDirection", Values.transaction_directions()},
          {"BankTransactionType", Values.transaction_types()},
          {"BankAvailability", Values.availabilities()},
          {"BankCapability", Values.capabilities()},
          {"BankSyncStatus", Values.sync_statuses()},
          {"BankTransferStatus", Values.transfer_statuses()},
          {"BankTransferRail", Values.transfer_rails()},
          {"BankTransferInitiatedVia", Values.initiated_via()},
          {"BankFxOrderStatus", Values.fx_order_statuses()},
          {"BankFxRequestedSide", Values.fx_requested_sides()}
        ] do
      assert ours == group("bank-connect", name <> ".ALL"), name
    end

    assert Events.all() == group("bank-connect", "BANK_CONNECT_EVENT_TYPES")
    assert Events.pattern() == group("bank-connect", "BankConnectEvents")["ALL_EVENTS"]
    assert TransferEvents.all() == group("bank-connect", "BANK_TRANSFER_EVENT_TYPES")
    assert TransferEvents.pattern() == group("bank-connect", "BankTransferEvents")["ALL_EVENTS"]
    assert PosEvents.all() == group("bank-connect", "BANK_POS_EVENT_TYPES")
    assert PosEvents.pattern() == group("bank-connect", "BankPosEvents")["ALL_EVENTS"]
    assert PosEvents.day_closed() == group("bank-connect", "BankPosEvents")["DAY_CLOSED"]
    assert ConnectionEvents.all() == group("bank-connect", "BANK_CONNECTION_EVENT_TYPES")

    assert ConnectionEvents.pattern() ==
             group("bank-connect", "BankConnectionEvents")["ALL_EVENTS"]

    assert ConnectionEvents.provider_changed() ==
             group("bank-connect", "BankConnectionEvents")["PROVIDER_CHANGED"]
  end

  # ── Sanction ────────────────────────────────────────────────────────────

  if "sanction" in @missing, do: @tag(skip: @skip)

  test "sanction: route table and value sets" do
    alias Lunixi.Sanction.Values
    assert_routes(Values.routes(), group("sanction", "SANCTION_ROUTES"))

    sets =
      for {name, %{"values" => values}} <- catalog("sanction")["groups"],
          String.starts_with?(name, "SANCTION_VALUE_SETS."),
          into: %{},
          do: {String.replace_prefix(name, "SANCTION_VALUE_SETS.", ""), values}

    assert Values.value_sets() == sets
    assert Values.risk_domains() == group("sanction", "RiskDomain.ALL")
    assert Values.screen_modes() == group("sanction", "ScreenMode.ALL")
    assert Values.wallet_screen_modes() == group("sanction", "WalletScreenMode.ALL")
    assert Values.subject_types() == group("sanction", "SubjectType.ALL")
    assert Values.coverage_statuses() == group("sanction", "CoverageStatus.ALL")
    assert Values.hit_types() == group("sanction", "HitType.ALL")
  end

  # ── Insurance ───────────────────────────────────────────────────────────

  if "insurance" in @missing, do: @tag(skip: @skip)

  test "insurance: field lists, filters, key pattern, value sets and events" do
    alias Lunixi.Insurance.{Events, Values}

    for {name, ours} <- [
          {"INSURANCE_QUOTE_FIELDS", Values.quote_fields()},
          {"INSURANCE_LEAD_FIELDS", Values.lead_fields()},
          {"INSURANCE_PRODUCT_SEARCH_FIELDS", Values.product_search_fields()},
          {"INSURANCE_ORDER_FIELDS", Values.order_fields()},
          {"INSURANCE_CONSENT_FIELDS", Values.consent_fields()},
          {"INSURANCE_EXTERNAL_PAYMENT_FIELDS", Values.external_payment_fields()},
          {"INSURANCE_EXTERNAL_REFUND_FIELDS", Values.external_refund_fields()}
        ] do
      assert ours == group("insurance", name), name
    end

    for {route, filters} <- Values.filters(),
        do: assert(filters == group("insurance", "INSURANCE_FILTERS." <> route), route)

    assert map_size(Values.filters()) ==
             catalog("insurance")["groups"]
             |> Map.keys()
             |> Enum.count(&String.starts_with?(&1, "INSURANCE_FILTERS."))

    assert Values.idempotency_key_pattern() ==
             group("insurance", "INSURANCE_IDEMPOTENCY_KEY_PATTERN")["$pattern"]

    for {name, ours} <- [
          {"InsurancePremiumCollectedBy", Values.premium_collected_by()},
          {"InsuranceQuoteStatus", Values.quote_statuses()},
          {"InsuranceOrderStatus", Values.order_statuses()},
          {"InsuranceCollectionStatus", Values.collection_statuses()},
          {"InsurancePolicyStatus", Values.policy_statuses()},
          {"InsuranceRefundStatus", Values.refund_statuses()},
          {"InsuranceDocumentStatus", Values.document_statuses()},
          {"InsurancePaymentMode", Values.payment_modes()},
          {"InsuranceOrderSurface", Values.order_surfaces()},
          {"InsuranceLeadStatus", Values.lead_statuses()},
          {"InsuranceReferenceKind", Values.reference_kinds()}
        ] do
      assert ours == group("insurance", name <> ".ALL"), name
    end

    assert Events.all() == group("insurance", "INSURANCE_EVENT_TYPES")
    assert Events.order_events() == group("insurance", "InsuranceEvents.ORDER_EVENTS")
    assert Events.lead_events() == group("insurance", "InsuranceEvents.LEAD_EVENTS")
    assert Events.pattern() == group("insurance", "InsuranceEvents")["ALL_EVENTS"]
  end

  # ── Subscriptions ───────────────────────────────────────────────────────

  if "subscriptions" in @missing, do: @tag(skip: @skip)

  test "subscriptions: route table, billing rule fields, value sets and events" do
    alias Lunixi.Subscriptions.{Events, Values}
    assert_routes(Values.routes(), group("subscriptions", "SUBSCRIPTION_ROUTES"))

    assert Values.billing_rule_fields() ==
             group("subscriptions", "SUBSCRIPTION_BILLING_RULE_FIELDS")

    assert Values.active_states() == group("subscriptions", "SUBSCRIPTION_ACTIVE_STATES")
    assert Values.terminal_states() == group("subscriptions", "SUBSCRIPTION_TERMINAL_STATES")
    assert Values.collection_methods() == group("subscriptions", "CollectionMethod.ALL")
    assert Values.routing_fields() == group("subscriptions", "SUBSCRIPTION_ROUTING_FIELDS")

    assert Values.routing_block_fields() ==
             group("subscriptions", "SUBSCRIPTION_ROUTING_BLOCK_FIELDS")

    assert Values.routing_pin_blocked_fields() ==
             group("subscriptions", "SUBSCRIPTION_ROUTING_PIN_BLOCKED_FIELDS")

    for {name, ours} <- [
          {"SubscriptionStatus", Values.statuses()},
          {"SubscriptionInvoiceStatus", Values.invoice_statuses()},
          {"SubscriptionCollectionMethod", Values.collection_methods()},
          {"SubscriptionBillingFrequency", Values.billing_frequencies()},
          {"SubscriptionCardVerificationMode", Values.card_verification_modes()},
          {"SubscriptionPlanChangeBehavior", Values.plan_change_behaviors()},
          {"SubscriptionPortalSdkMode", Values.portal_sdk_modes()}
        ] do
      assert Enum.sort(ours) == enum_values("subscriptions", name), name
    end

    assert Values.portal_hosted_base() ==
             group("subscriptions", "PortalLink")["DEFAULT_HOSTED_BASE"]

    assert Events.all() == group("subscriptions", "SUBSCRIPTION_EVENT_TYPES")
    assert_events(Events, "subscriptions", "SubscriptionEvents")
  end

  # ── KYC ─────────────────────────────────────────────────────────────────

  if "kyc" in @missing, do: @tag(skip: @skip)

  test "kyc: route table, value sets and events" do
    alias Lunixi.Kyc.{Events, Values}
    assert_routes(Values.routes(), group("kyc", "KYC_ROUTES"))
    assert Values.session_types() == group("kyc", "SessionType.ALL")
    assert Values.session_terminal_states() == group("kyc", "KYC_SESSION_TERMINAL_STATES")
    assert Values.evidence_purposes() == group("kyc", "EvidencePurpose.ALL")
    assert Keyword.values(Values.assurance_domains()) == group("kyc", "AchievedAssurance.DOMAINS")

    for {constant, domain} <- group("kyc", "KycAssuranceDomain") do
      key = constant |> String.downcase() |> String.to_atom()
      assert Keyword.fetch!(Values.assurance_domains(), key) == domain, constant
    end

    for {name, ours} <- [
          {"KycSessionType", Values.session_types()},
          {"KycSessionStatus", Values.session_statuses()},
          {"KycEvidencePurpose", Values.evidence_purposes()},
          {"KycAssuranceLevel", Values.assurance_levels()}
        ] do
      assert Enum.sort(ours) == enum_values("kyc", name), name
    end

    assert Events.all() == group("kyc", "KYC_EVENT_TYPES")
    assert_events(Events, "kyc", "KycEvents")
  end

  # ── Identity ────────────────────────────────────────────────────────────

  if "identity" in @missing, do: @tag(skip: @skip)

  test "identity: route table and analyze fields" do
    alias Lunixi.Identity.Values
    assert_routes(Values.routes(), group("identity", "IDENTITY_ROUTES"))
    assert Values.analyze_fields() == group("identity", "IDENTITY_ANALYZE_FIELDS")

    for {name, ours} <- [
          {"IDENTITY_AGENT_VERIFY_FIELDS", Values.agent_verify_fields()},
          {"IDENTITY_AGENT_MANDATE_CREATE_FIELDS", Values.agent_mandate_create_fields()},
          {"IDENTITY_AGENT_SURFACES", Values.agent_surfaces()},
          {"IDENTITY_AGENT_PRODUCT_CONTEXTS", Values.agent_product_contexts()},
          {"IDENTITY_AGENT_CLASSIFICATIONS", Values.agent_classifications()},
          {"IDENTITY_AGENT_MANDATE_EVIDENCE_STATUSES", Values.agent_mandate_evidence_statuses()},
          {"IDENTITY_AGENT_MANDATE_STATUSES", Values.agent_mandate_statuses()},
          {"IDENTITY_AGENT_MANDATE_REASON_CODES", Values.agent_mandate_reason_codes()},
          {"IDENTITY_AGENT_CONSUMPTION_SKIP_REASONS", Values.agent_consumption_skip_reasons()},
          {"IDENTITY_AGENT_ACTION_FAMILIES", Values.agent_action_families()},
          {"IDENTITY_AGENT_ACTIONS", Values.agent_actions()},
          {"IDENTITY_AGENT_ACTION_NATURES", Values.agent_action_natures()},
          {"IDENTITY_AGENT_ACTION_LIMIT_FORMS", Values.agent_action_limit_forms()},
          {"IDENTITY_AGENT_ACTION_RISKS", Values.agent_action_risks()},
          {"IDENTITY_AGENT_RESERVATION_OUTCOMES", Values.agent_reservation_outcomes()},
          {"IDENTITY_AGENT_RESERVATION_STATUSES", Values.agent_reservation_statuses()},
          {"IDENTITY_AGENT_VERIFY_CONTEXT_FIELDS", Values.agent_verify_context_fields()},
          {"IDENTITY_AGENT_RESERVATION_COMMIT_FIELDS", Values.agent_reservation_commit_fields()},
          {"IDENTITY_AGENT_RESERVATION_CONFIRM_FIELDS",
           Values.agent_reservation_confirm_fields()},
          {"IDENTITY_AGENT_RESERVATION_CHALLENGE_FIELDS",
           Values.agent_reservation_challenge_fields()},
          {"IDENTITY_AGENT_MANDATE_INTEGRITY_FIELDS", Values.agent_mandate_integrity_fields()},
          {"IDENTITY_AGENT_MANDATE_ACTION_FIELDS", Values.agent_mandate_action_fields()},
          {"IDENTITY_AGENT_CONFIRMATION_CONTEXT_FIELDS",
           Values.agent_confirmation_context_fields()},
          {"IDENTITY_AGENT_CONFIRMATION_STATEMENT_FIELDS",
           Values.agent_confirmation_statement_fields()},
          {"IDENTITY_AGENT_RESERVATION_RELEASE_FIELDS",
           Values.agent_reservation_release_fields()},
          {"IDENTITY_AGENT_RECOMMENDATION_DECISIONS", Values.agent_recommendation_decisions()},
          {"IDENTITY_AGENT_POLICY_PRESETS", Values.agent_policy_presets()},
          {"IDENTITY_AGENT_RECOMMENDATION_REASON_CODES",
           Values.agent_recommendation_reason_codes()},
          {"IDENTITY_AGENT_CONFIRMATION_REASON_CODES", Values.agent_confirmation_reason_codes()},
          {"IDENTITY_AGENT_CONFIRMATION_ALGORITHMS", Values.agent_confirmation_algorithms()},
          {"IDENTITY_AGENT_CONFIRMATION_KEY_STATUSES", Values.agent_confirmation_key_statuses()},
          {"IDENTITY_AGENT_CONTENT_DIGEST_ALGORITHMS", Values.agent_content_digest_algorithms()},
          {"IDENTITY_AGENT_CONTENT_DIGEST_REASON_CODES",
           Values.agent_content_digest_reason_codes()},
          {"IDENTITY_AGENT_HTTP_SIGNATURE_FIELDS", Values.agent_http_signature_fields()},
          {"IDENTITY_AGENT_CONFIRMATION_FIELDS", Values.agent_confirmation_fields()},
          {"IDENTITY_AGENT_CONFIRMATION_KEY_REGISTER_FIELDS",
           Values.agent_confirmation_key_register_fields()},
          {"IDENTITY_AGENT_CONFIRMATION_KEY_PUBLIC_KEY_FIELDS",
           Values.agent_confirmation_key_public_key_fields()},
          {"IDENTITY_AGENT_SESSION_OPEN_FIELDS", Values.agent_session_open_fields()},
          {"IDENTITY_AGENT_SESSION_OPEN_CONTEXT_FIELDS",
           Values.agent_session_open_context_fields()},
          {"IDENTITY_AGENT_SESSION_INTROSPECT_FIELDS", Values.agent_session_introspect_fields()},
          {"IDENTITY_AGENT_SESSION_REFRESH_FIELDS", Values.agent_session_refresh_fields()},
          {"IDENTITY_AGENT_SESSION_END_FIELDS", Values.agent_session_end_fields()},
          {"IDENTITY_AGENT_SESSION_STATUSES", Values.agent_session_statuses()},
          {"IDENTITY_AGENT_SESSION_LOOKUP_STATUSES", Values.agent_session_lookup_statuses()},
          {"IDENTITY_AGENT_SESSION_END_REASONS", Values.agent_session_end_reasons()},
          {"IDENTITY_AGENT_SESSION_REQUESTED_END_REASONS",
           Values.agent_session_requested_end_reasons()},
          {"IDENTITY_AGENT_SESSION_BINDINGS", Values.agent_session_bindings()},
          {"IDENTITY_AGENT_VERIFY_INCLUDE_VALUES", Values.agent_verify_include_values()},
          {"IDENTITY_AGENT_TRUST_PUBLISHER_STATES", Values.agent_trust_publisher_states()},
          {"IDENTITY_AGENT_REVOKE_ALL_FIELDS", Values.agent_revoke_all_fields()},
          {"IDENTITY_AGENT_MANDATE_SEARCH_FIELDS", Values.agent_mandate_search_fields()},
          {"IDENTITY_AGENT_REVOKE_ALL_SELECTORS", Values.agent_revoke_all_selectors()},
          {"IDENTITY_AGENT_MANDATE_DELEGATION_FIELDS", Values.agent_mandate_delegation_fields()},
          {"IDENTITY_AGENT_DELEGATION_CREATE_FIELDS", Values.agent_delegation_create_fields()},
          {"IDENTITY_AGENT_DELEGATION_REFUSAL_REASONS",
           Values.agent_delegation_refusal_reasons()},
          {"IDENTITY_AGENT_EMERGENCY_STOP_FIELDS", Values.agent_emergency_stop_fields()},
          {"IDENTITY_AGENT_ENDPOINT_DOMAIN_FIELDS", Values.agent_endpoint_domain_fields()},
          {"IDENTITY_AGENT_ENDPOINT_DOMAIN_REJECTIONS",
           Values.agent_endpoint_domain_rejections()},
          {"IDENTITY_AGENT_PUBLISHER_DIRECTORY_STATUSES",
           Values.agent_publisher_directory_statuses()},
          {"IDENTITY_AGENT_RESERVATION_RELEASE_REASONS",
           Values.agent_reservation_release_reasons()},
          {"IDENTITY_AGENT_TRUST_FIELDS", Values.agent_trust_fields()},
          {"IDENTITY_AGENT_TRUST_SESSION_STATUSES", Values.agent_trust_session_statuses()},
          {"IDENTITY_AGENT_HISTORY_FIELDS", Values.agent_history_fields()},
          {"IDENTITY_AGENT_ISSUER_HISTORY_FIELDS", Values.agent_issuer_history_fields()},
          {"IDENTITY_AGENT_MANDATE_LIMITS_FIELDS", Values.agent_mandate_limits_fields()},
          {"IDENTITY_AGENT_MANDATE_CHAIN_LINK_FIELDS", Values.agent_mandate_chain_link_fields()},
          {"IDENTITY_AGENT_REVOKE_ALL_RESULT_FIELDS", Values.agent_revoke_all_result_fields()},
          {"IDENTITY_AGENT_PUBLISHER_DIRECTORY_ENTRY_FIELDS",
           Values.agent_publisher_directory_entry_fields()}
        ] do
      assert ours == group("identity", name), name
    end

    for {constant, code} <- group("identity", "IdentityAgentErrorCode") do
      key = constant |> String.downcase() |> String.to_atom()
      assert Keyword.fetch!(Values.agent_error_codes(), key) == code, constant
    end

    assert Enum.sort(Keyword.values(Values.agent_error_codes())) ==
             enum_values("identity", "IdentityAgentErrorCode")
  end

  # ── Marketplace ─────────────────────────────────────────────────────────

  if "marketplace" in @missing, do: @tag(skip: @skip)

  test "marketplace: route table, field lists and value sets" do
    alias Lunixi.Marketplace.Values
    assert_routes(Values.routes(), group("marketplace", "MARKETPLACE_ROUTES"))
    assert Values.seller_fields() == group("marketplace", "MARKETPLACE_SELLER_FIELDS")

    assert Values.charge_required_fields() ==
             group("marketplace", "MARKETPLACE_CHARGE_REQUIRED_FIELDS")

    for {name, ours} <- [
          {"MarketplaceDealerStatus", Values.dealer_statuses()},
          {"MarketplaceDealerType", Values.dealer_types()},
          {"MarketplaceMultiSellerPolicy", Values.multi_seller_policies()}
        ] do
      assert Enum.sort(ours) == enum_values("marketplace", name), name
    end

    assert Values.dealer_onboarding_hosted_base() ==
             group("marketplace", "DealerOnboardingLink")["DEFAULT_HOSTED_BASE"]
  end
end
