defmodule Lunixi.Subscriptions.Events do
  @moduledoc """
  Subscription webhook events (`subscription.*`, `invoice.*`, `card.*`),
  delivered in the same signed envelope as every Lunixi webhook; amounts in
  `data` are minor-unit strings. Deduplicate on the event id.

      with {:ok, event} <- Lunixi.Webhook.verify(raw, headers, secrets: [secret]) do
        if event.type == Lunixi.Subscriptions.Events.invoice_payment_failed(),
          do: notify_customer(event.data)
      end
  """

  @events [
    created: "subscription.created",
    activated: "subscription.activated",
    trial_will_end: "subscription.trial_will_end",
    paused: "subscription.paused",
    resumed: "subscription.resumed",
    cancel_scheduled: "subscription.cancel_scheduled",
    canceled: "subscription.canceled",
    upgraded: "subscription.upgraded",
    downgraded: "subscription.downgraded",
    plan_change_scheduled: "subscription.plan_change_scheduled",
    pending_change_applied: "subscription.pending_change_applied",
    payment_card_swapped: "subscription.payment_card_swapped",
    payment_method_lost: "subscription.payment_method_lost",
    routing_pin_blocked: "subscription.routing_pin_blocked",
    invoice_created: "invoice.created",
    invoice_paid: "invoice.paid",
    invoice_payment_failed: "invoice.payment_failed",
    invoice_voided: "invoice.voided",
    card_added: "card.added",
    card_set_default: "card.set_default",
    card_updated: "card.updated",
    card_deactivated: "card.deactivated",
    card_expiring_soon: "card.expiring_soon",
    card_expired: "card.expired"
  ]

  for {name, type} <- @events do
    @doc "`#{type}`."
    @spec unquote(name)() :: String.t()
    def unquote(name)(), do: unquote(type)
  end

  @doc "Every subscription event type, in catalog order."
  @spec all() :: [String.t()]
  def all, do: Keyword.values(@events)

  @doc """
  The data of a verified `subscription.routing_pin_blocked` event: a charge
  stopped because of the subscription's routing pin (a `STRICT` target cannot
  take it). `{:ok, %{subscription_id:, invoice_id:, routing:, code:, reason:,
  blocked_at:, raw:}}` (`routing` the given fields of the pin; `code` the
  `payment.routing.*` error code; `reason` and `blocked_at` may be `nil`).
  The subscription waits in `PAST_DUE` (not canceled, not `UNPAID`) and the
  invoice is not retried automatically: change the pin with
  `Lunixi.Subscriptions.update_routing/4` (the open invoice is charged again
  in the next retry round) or, once the connection is fixed, retry the
  invoice. `invoice.payment_failed` carries `retryable: false` for the same
  charge. Another event type returns code `EVENT_TYPE`.
  """
  @spec routing_pin_blocked(String.t(), map()) :: {:ok, map()} | {:error, Lunixi.Error.t()}
  def routing_pin_blocked("subscription.routing_pin_blocked", data) when is_map(data) do
    {:ok,
     %{
       subscription_id: to_string(data["subscriptionId"] || ""),
       invoice_id: to_string(data["invoiceId"] || ""),
       routing: Lunixi.Subscriptions.routing_pin_of(data["routing"]),
       code: to_string(data["code"] || ""),
       reason: text(data["reason"]),
       blocked_at: text(data["blockedAt"]),
       raw: data
     }}
  end

  def routing_pin_blocked(_type, _data), do: Lunixi.Error.invalid("EVENT_TYPE")

  defp text(value) when is_binary(value) and value != "", do: value
  defp text(_), do: nil
end
