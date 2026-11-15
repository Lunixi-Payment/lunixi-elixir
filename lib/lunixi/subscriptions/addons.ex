defmodule Lunixi.Subscriptions.Addons do
  @moduledoc "Add-ons (`/api/v1/subscriptions/addons`)."
  alias Lunixi.Subscriptions

  @doc "Creates an add-on."
  @spec create(Subscriptions.client(), Subscriptions.fields()) :: Subscriptions.result()
  def create(client, request),
    do: Subscriptions.changes(client, "addons.create", %{}, request)

  @doc "Add-ons. Any scalar filter is passed on."
  @spec list(Subscriptions.client(), Subscriptions.fields()) :: Subscriptions.page()
  def list(client, filters \\ %{}), do: Subscriptions.page(client, "addons.list", query: filters)

  @doc "Changes an add-on."
  @spec update(Subscriptions.client(), String.t(), Subscriptions.fields()) ::
          Subscriptions.result()
  def update(client, id, changes),
    do: Subscriptions.changes(client, "addons.update", params(id), changes)

  @doc "Deactivates an add-on."
  @spec deactivate(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def deactivate(client, id),
    do: Subscriptions.invoke(client, "addons.deactivate", params: params(id))

  defp params(id), do: %{"addonId" => id}
end
