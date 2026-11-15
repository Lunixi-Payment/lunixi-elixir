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
end
