defmodule Lunixi.Subscriptions.Usage do
  @moduledoc "Metered usage and entitlement checks (`/api/v1/subscriptions/usage`)."
  alias Lunixi.Subscriptions

  @doc "Records a metered-usage event: `customerId` or `subscriptionId`, `featureKey`, `quantity`, optional `timestamp`, `idempotencyKey` …"
  @spec record(Subscriptions.client(), Subscriptions.fields()) :: Subscriptions.result()
  def record(client, usage), do: Subscriptions.changes(client, "usage.record", %{}, usage)

  @doc "Whether the customer is entitled or has quota left: `customerId` or `subscriptionId`, `featureKey`, optional `requested` …"
  @spec check_entitlement(Subscriptions.client(), Subscriptions.fields()) ::
          Subscriptions.result()
  def check_entitlement(client, check),
    do: Subscriptions.changes(client, "usage.checkEntitlement", %{}, check)
end
