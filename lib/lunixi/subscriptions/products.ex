defmodule Lunixi.Subscriptions.Products do
  @moduledoc "Catalog products, the groups of plans (`/api/v1/subscriptions/products`)."
  alias Lunixi.Subscriptions

  @doc "Creates a product."
  @spec create(Subscriptions.client(), Subscriptions.fields()) :: Subscriptions.result()
  def create(client, request),
    do: Subscriptions.changes(client, "products.create", %{}, request)

  @doc "Products. Filters: `limit`, `cursor`, `active`."
  @spec list(Subscriptions.client(), Subscriptions.fields()) :: Subscriptions.page()
  def list(client, filters \\ %{}),
    do: Subscriptions.page(client, "products.list", query: filters)

  @doc "One product."
  @spec get(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def get(client, id), do: Subscriptions.invoke(client, "products.get", params: params(id))

  @doc "Changes a product."
  @spec update(Subscriptions.client(), String.t(), Subscriptions.fields()) ::
          Subscriptions.result()
  def update(client, id, changes),
    do: Subscriptions.changes(client, "products.update", params(id), changes)

  @doc "Archives a product."
  @spec archive(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def archive(client, id),
    do: Subscriptions.invoke(client, "products.archive", params: params(id))

  @doc "The translations of a product."
  @spec translations(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def translations(client, id),
    do: Subscriptions.invoke(client, "products.translations", params: params(id))

  @doc "Creates or replaces the translation of a product for `locale`."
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
        "products.upsertTranslation",
        %{"productId" => id, "locale" => locale},
        translation
      )

  defp params(id), do: %{"productId" => id}
end
