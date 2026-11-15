defmodule Lunixi.Subscriptions.Cards do
  @moduledoc """
  Saved cards for automatic charges (`/api/v1/subscriptions/cards`). A card
  is added from the checkout SDK's `paymentMethodToken`; a card number or
  security code is never sent (the fields are refused with
  `SUBSCRIPTION_FIELD`, and the error carries only the code).
  """
  alias Lunixi.{Routes, Subscriptions}
  alias Lunixi.Subscriptions.Values

  @doc """
  Adds a card: `customerId`, `paymentMethodToken` and optional `brand`,
  `last4`, `bin`, `expireMonth`, `expireYear`, `cardholderName`, `isDefault`,
  `nickname`, `verificationMode` (`NONE`, `ON_ADD`, `FIRST_CHARGE`),
  `supportedCurrencies`. The key is optional.
  """
  @spec add(Subscriptions.client(), Subscriptions.fields(), String.t() | nil) ::
          Subscriptions.result()
  def add(client, request, key \\ nil) do
    with {:ok, body} <- Routes.checked(fn -> card_body(request) end),
         do: Subscriptions.invoke(client, "cards.add", body: body, idempotency_key: key)
  end

  @doc "One card."
  @spec get(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def get(client, card_id), do: Subscriptions.invoke(client, "cards.get", params: params(card_id))

  @doc "The cards of a customer. Filters: `includeInactive` (default `false`), `pageSize`, `pageToken`."
  @spec list(Subscriptions.client(), String.t(), Subscriptions.fields()) :: Subscriptions.page()
  def list(client, customer_id, filters \\ %{}) do
    with {:ok, query} <- Routes.checked(fn -> list_query(customer_id, filters) end),
         do: Subscriptions.cursor_page(client, "cards.list", query: query)
  end

  @doc "Makes a card the customer's default."
  @spec set_default(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def set_default(client, card_id),
    do: Subscriptions.invoke(client, "cards.setDefault", params: params(card_id))

  @doc "Deactivates a card, optional `reason`."
  @spec deactivate(Subscriptions.client(), String.t(), String.t() | nil) ::
          Subscriptions.result()
  def deactivate(client, card_id, reason \\ nil) do
    with {:ok, body} <-
           Routes.checked(fn -> %{"reason" => Subscriptions.optional_text(reason)} end),
         do: Subscriptions.invoke(client, "cards.deactivate", params: params(card_id), body: body)
  end

  @doc "Verifies a saved card (a small authorisation or a 3-D check); `options` as the gateway documents them."
  @spec verify(Subscriptions.client(), String.t(), Subscriptions.fields()) ::
          Subscriptions.result()
  def verify(client, card_id, options \\ %{}),
    do: Subscriptions.changes(client, "cards.verify", params(card_id), options)

  @doc "Changes card metadata (label, expiry, billing …); never a card number."
  @spec update(Subscriptions.client(), String.t(), Subscriptions.fields()) ::
          Subscriptions.result()
  def update(client, card_id, changes),
    do: Subscriptions.changes(client, "cards.update", params(card_id), changes)

  defp params(card_id), do: %{"cardId" => card_id}

  defp card_body(request) do
    body = Subscriptions.request_map(request)

    if not is_nil(body["verificationMode"]),
      do:
        Routes.value!(
          Values.card_verification_modes(),
          body["verificationMode"],
          Subscriptions.code("VALUE")
        )

    Enum.each(~w(expireMonth expireYear), &Subscriptions.count!(body, &1, 1))
    Subscriptions.boolean!(body, "isDefault")

    case body["supportedCurrencies"] do
      nil ->
        body

      currencies when is_list(currencies) ->
        Map.put(
          body,
          "supportedCurrencies",
          Enum.map(currencies, &(Lunixi.Money.supported_currency(&1) || Routes.fail!("CURRENCY")))
        )

      _ ->
        Routes.fail!(Subscriptions.code("VALUE"))
    end
  end

  defp list_query(customer_id, filters) do
    filters
    |> Routes.fields(Subscriptions.code("FILTER"))
    |> Map.put_new("includeInactive", false)
    |> Map.put("customerId", Routes.text!(customer_id, Subscriptions.code("REQUIRED")))
  end
end
