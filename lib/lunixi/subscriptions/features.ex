defmodule Lunixi.Subscriptions.Features do
  @moduledoc "Entitlement features (`/api/v1/subscriptions/features`)."
  alias Lunixi.Subscriptions

  @doc "Creates a feature."
  @spec create(Subscriptions.client(), Subscriptions.fields()) :: Subscriptions.result()
  def create(client, request),
    do: Subscriptions.changes(client, "features.create", %{}, request)

  @doc "Features. Any scalar filter is passed on."
  @spec list(Subscriptions.client(), Subscriptions.fields()) :: Subscriptions.page()
  def list(client, filters \\ %{}),
    do: Subscriptions.page(client, "features.list", query: filters)

  @doc "One feature."
  @spec get(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def get(client, id), do: Subscriptions.invoke(client, "features.get", params: params(id))

  @doc "Changes a feature."
  @spec update(Subscriptions.client(), String.t(), Subscriptions.fields()) ::
          Subscriptions.result()
  def update(client, id, changes),
    do: Subscriptions.changes(client, "features.update", params(id), changes)

  @doc "Deletes a feature."
  @spec delete(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def delete(client, id), do: Subscriptions.invoke(client, "features.delete", params: params(id))

  @doc "The translations of a feature."
  @spec translations(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def translations(client, id),
    do: Subscriptions.invoke(client, "features.translations", params: params(id))

  @doc "Creates or replaces the translation of a feature for `locale`."
  @spec upsert_translation(
          Subscriptions.client(),
          String.t(),
          String.t(),
          Subscriptions.fields()
        ) :: Subscriptions.result()
  def upsert_translation(client, id, locale, translation),
    do:
      Subscriptions.changes(
        client,
        "features.upsertTranslation",
        %{"featureId" => id, "locale" => locale},
        translation
      )

  defp params(id), do: %{"featureId" => id}
end
