defmodule Lunixi.Insurance.Values do
  @moduledoc """
  Insurance value sets, request fields and query filters
  (`/api/v1/insurance`), the same as in the other Lunixi SDKs and the shared
  catalog. `Lunixi.Insurance` checks the top-level fields and filters
  against them before anything is sent (the gateway rejects an unknown field
  with 400). The field rules of an insurance type's own object (`insured`,
  `tickets` …) are not repeated here: the gateway answers a violation with
  422 `insurance.validation.invalid` and every `details.errors`.
  """

  @type_objects ~w(tickets stay device product vehicle trip rental instrument event accident procedure pet residence abroadStay)

  @filters %{
    "listProducts" => ~w(currency paymentIntentId insuranceType),
    "listReferenceValues" => ~w(parentCode limit cursor),
    "listOrders" => ~w(limit cursor paymentIntentId merchantOrderId),
    "getReconciliationSummary" => ~w(from to connectionId insuranceType currency),
    "listReconciliationOrders" => ~w(from to connectionId insuranceType currency limit cursor),
    "exportReconciliation" => ~w(from to connectionId insuranceType currency cursor),
    "listLeads" => ~w(limit cursor insuranceType status)
  }

  @doc "The type objects of a quote or lead body, one per insurance type (`typeObject` of a product)."
  @spec type_object_fields() :: [String.t()]
  def type_object_fields, do: @type_objects

  @doc "Top-level fields of `Lunixi.Insurance.create_quote/3`."
  @spec quote_fields() :: [String.t()]
  def quote_fields,
    do:
      ~w(insuranceType schemaVersion currency paymentIntentId context merchantOrderId policyholder insured) ++
        @type_objects

  @doc "Top-level fields of `Lunixi.Insurance.create_lead/3`: the type body plus `shipment`, `company` and `note`."
  @spec lead_fields() :: [String.t()]
  def lead_fields,
    do:
      ~w(insuranceType schemaVersion policyholder insured) ++
        @type_objects ++ ~w(shipment company note)

  @doc "Fields of `Lunixi.Insurance.search_products/2`."
  @spec product_search_fields() :: [String.t()]
  def product_search_fields, do: ~w(currency insuranceType context)

  @doc "Fields of `Lunixi.Insurance.create_order/3`."
  @spec order_fields() :: [String.t()]
  def order_fields, do: ~w(quoteId merchantOrderId consent)

  @doc "Fields of `consent`."
  @spec consent_fields() :: [String.t()]
  def consent_fields, do: ~w(termsVersion termsSha256 acceptedAt)

  @doc "Fields of `Lunixi.Insurance.confirm_payment/4` (a premium collected outside Lunixi)."
  @spec external_payment_fields() :: [String.t()]
  def external_payment_fields,
    do: ~w(externalPaymentId paidAmount paidCurrency paidAt paymentProvider)

  @doc "Fields of `externalRefund` (`Lunixi.Insurance.refund_premium/4`)."
  @spec external_refund_fields() :: [String.t()]
  def external_refund_fields, do: ~w(externalRefundId refundedAt)

  @doc "Query filters of each read."
  @spec filters() :: %{String.t() => [String.t()]}
  def filters, do: @filters

  @doc "The filters of one read."
  @spec filters(String.t()) :: [String.t()]
  def filters(route), do: Map.fetch!(@filters, route)

  @doc "`Idempotency-Key` of the insurance routes: 8–200 printable ASCII characters, no spaces."
  @spec idempotency_key_pattern() :: String.t()
  def idempotency_key_pattern, do: "^[\\x21-\\x7E]{8,200}$"

  @doc "Largest page (`limit` 1–100)."
  @spec max_limit() :: pos_integer()
  def max_limit, do: 100

  @doc "Most basket items one `context.items` may carry."
  @spec max_context_items() :: pos_integer()
  def max_context_items, do: 100

  @doc "Orders in one reconciliation CSV file; a longer export ends with a continuation line."
  @spec export_order_cap() :: pos_integer()
  def export_order_cap, do: 20_000

  @doc "Longest lead `note` (characters)."
  @spec lead_note_max() :: pos_integer()
  def lead_note_max, do: 1000

  @doc "Who collects the premium: `MERCHANT`, `PROVIDER` (`PROVIDER` orders cannot be completed through this API yet)."
  @spec premium_collected_by() :: [String.t()]
  def premium_collected_by, do: ~w(MERCHANT PROVIDER)

  @doc "Quote option statuses; only a `QUOTED` option that has not expired becomes an order."
  @spec quote_statuses() :: [String.t()]
  def quote_statuses, do: ~w(REQUESTED QUOTED EXPIRED REJECTED ERROR)

  @doc "The order's overall status, derived on every read from the four axes."
  @spec order_statuses() :: [String.t()]
  def order_statuses,
    do: ~w(CREATED PROCESSING ACTION_REQUIRED PARTIALLY_ACTIVE ACTIVE FAILED CANCELLED REFUNDED)

  @doc "Premium collection axis (`collectionStatus`)."
  @spec collection_statuses() :: [String.t()]
  def collection_statuses, do: ~w(NOT_STARTED PENDING ACTION_REQUIRED COLLECTED FAILED UNKNOWN)

  @doc "Policy axis (`policyStatus`) of an order and of each policy."
  @spec policy_statuses() :: [String.t()]
  def policy_statuses,
    do:
      ~w(NOT_REQUESTED PENDING PARTIALLY_ISSUED ISSUED FAILED_RETRYABLE FAILED_FINAL UNKNOWN CANCEL_PENDING CANCELLED)

  @doc "Premium refund axis (`refundStatus`)."
  @spec refund_statuses() :: [String.t()]
  def refund_statuses, do: ~w(NONE REQUIRED PENDING REFUNDED FAILED)

  @doc "Policy document axis (`documentStatus`)."
  @spec document_statuses() :: [String.t()]
  def document_statuses, do: ~w(NOT_AVAILABLE PENDING AVAILABLE FAILED)

  @doc "How the premium of an order is paid (`paymentMode`)."
  @spec payment_modes() :: [String.t()]
  def payment_modes, do: ~w(LUNIXI_PAYMENT EXTERNAL_PAYMENT NO_PAYMENT)

  @doc "Where an order was created (`surface`)."
  @spec order_surfaces() :: [String.t()]
  def order_surfaces, do: ~w(MERCHANT_API CHECKOUT_FORM PANEL)

  @doc """
  Lead statuses: `PENDING` (the provider call is running), `SUBMITTED` (the
  provider received it), `UNKNOWN` (the outcome is not known; it is never
  sent again), `FAILED` (refused or never reached the provider).
  """
  @spec lead_statuses() :: [String.t()]
  def lead_statuses, do: ~w(PENDING SUBMITTED UNKNOWN FAILED)

  @doc """
  Reference code lists (`Lunixi.Insurance.list_reference_values/3`).
  `DISTRICT`, `DEVICE_MODEL`, `VEHICLE_MODEL`, `BANK_BRANCH` and `PET_BREED`
  need `parentCode`; `COUNTRY`, `CITY` and `BANK` take none.
  """
  @spec reference_kinds() :: [String.t()]
  def reference_kinds,
    do:
      ~w(COUNTRY CITY DISTRICT DEVICE_BRAND DEVICE_MODEL VEHICLE_BRAND VEHICLE_MODEL VEHICLE_TYPE PRODUCT_CATEGORY VEHICLE_USAGE LIABILITY_LIMIT OCCUPATION PET_BREED DWELLING_TYPE DWELLING_FLOOR BANK BANK_BRANCH FINANCE_INSTITUTION MEDICAL_PROCEDURE_COVER)
end
