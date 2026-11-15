defmodule Lunixi.Insurance.Events do
  @moduledoc """
  Insurance webhook events (`insurance.*`, product INSURANCE_SERVICE),
  delivered in the same signed envelope as every Lunixi webhook. Deduplicate
  on the event id (`data.eventId` is the same value). Decide an order from
  the webhook; `Lunixi.Insurance.get_order/2` shows its state.

  Order events carry an order summary (`order_data/1`); the lead event
  `insurance.lead.submitted` carries a lead summary (`lead_data/1`).
  """

  @order_events [
    policy_issued: "insurance.policy.issued",
    policy_failed: "insurance.policy.failed",
    refund_required: "insurance.refund.required",
    policy_document_ready: "insurance.policy.document_ready",
    policy_cancelled: "insurance.policy.cancelled",
    refund_completed: "insurance.refund.completed"
  ]
  @lead_events [lead_submitted: "insurance.lead.submitted"]

  @order_fields ~w(eventId eventType merchantId insuranceOrderId paymentIntentId merchantOrderId insuranceType premiumCollectedBy provider status collectionStatus policyStatus refundStatus documentStatus premiumAmount currency policies errorCode createdAt)
  @lead_fields ~w(eventId eventType merchantId lead createdAt)

  for {name, type} <- @order_events ++ @lead_events do
    @doc "`#{type}`."
    @spec unquote(name)() :: String.t()
    def unquote(name)(), do: unquote(type)
  end

  @doc "Every insurance event type, in catalog order."
  @spec all() :: [String.t()]
  def all, do: order_events() ++ lead_events()

  @doc "The events whose `data` is an order summary."
  @spec order_events() :: [String.t()]
  def order_events, do: Keyword.values(@order_events)

  @doc "The events whose `data` is a lead summary."
  @spec lead_events() :: [String.t()]
  def lead_events, do: Keyword.values(@lead_events)

  @doc "`insurance.*`: the subscription pattern for every insurance event."
  @spec pattern() :: String.t()
  def pattern, do: "insurance.*"

  @doc "The `data` fields of an order event."
  @spec order_fields() :: [String.t()]
  def order_fields, do: @order_fields

  @doc "The `data` fields of a lead event."
  @spec lead_fields() :: [String.t()]
  def lead_fields, do: @lead_fields

  @doc """
  The `data` of a verified order event (`%Lunixi.Webhook.Event{}` from
  `Lunixi.Webhook.verify/3`) with exactly the delivered fields. `policies`
  is `[%{"policyId", "basketItemId", "policyNumber", "policyStatus",
  "documentStatus", "documentUrl"}]` (`documentUrl` is the signed API
  address of the policy document, empty while the policy is not in force);
  `errorCode` is set only on `insurance.policy.failed` and
  `insurance.refund.required`. Another event type is `INSURANCE_EVENT`, a
  non-map `data` `INSURANCE_EVENT_DATA`, a non-string premium `MONEY_STRING`.
  """
  @spec order_data(Lunixi.Webhook.Event.t()) :: {:ok, map()} | {:error, Lunixi.Error.t()}
  def order_data(event),
    do:
      Lunixi.WebhookData.read(
        event,
        order_events(),
        @order_fields,
        ~w(premiumAmount),
        "INSURANCE"
      )

  @doc """
  The `data` of a verified `insurance.lead.submitted` event: `eventId`,
  `eventType`, `merchantId`, `lead` (`%{"leadId", "insuranceType",
  "schemaVersion", "status", "submittedAt", "createdAt"}`) and `createdAt`.
  It carries no personal data.
  """
  @spec lead_data(Lunixi.Webhook.Event.t()) :: {:ok, map()} | {:error, Lunixi.Error.t()}
  def lead_data(event),
    do: Lunixi.WebhookData.read(event, lead_events(), @lead_fields, [], "INSURANCE")
end
