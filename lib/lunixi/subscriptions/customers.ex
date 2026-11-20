defmodule Lunixi.Subscriptions.Customers do
  @moduledoc """
  Subscription customers (`/api/v1/subscriptions/customers`), upserted by your
  own `externalId`: one stable customer per user.
  """
  alias Lunixi.Subscriptions

  @doc """
  Creates or updates a customer. Renewals take the buyer from this record, so
  `externalId`, `name`, `surname`, `email`, `gsmNumber`, `identityNumber`,
  `billingAddress`, `billingCity`, `billingCountry` and `billingZipCode` are
  required; `billingContactName`, `shippingContactName`, `shippingAddress`,
  `shippingCity`, `shippingCountry` and `shippingZipCode` are optional. The
  gateway answers a missing or invalid field with
  `Lunixi.Subscriptions.Values.customer_error_codes/0`. The key is optional.
  """
  @spec upsert(Subscriptions.client(), Subscriptions.fields(), String.t() | nil) ::
          Subscriptions.result()
  def upsert(client, request, key \\ nil),
    do: Subscriptions.invoke(client, "customers.upsert", body: request, idempotency_key: key)

  @doc "One customer."
  @spec get(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def get(client, customer_id),
    do: Subscriptions.invoke(client, "customers.get", params: params(customer_id))

  @doc "The customer with your `externalId`."
  @spec get_by_external_id(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def get_by_external_id(client, external_id),
    do:
      Subscriptions.invoke(client, "customers.getByExternalId",
        params: %{"externalId" => external_id}
      )

  @doc "Customers. Filters: `search`, `includeArchived`, `pageSize`, `pageToken`."
  @spec list(Subscriptions.client(), Subscriptions.fields()) :: Subscriptions.page()
  def list(client, filters \\ %{}),
    do: Subscriptions.cursor_page(client, "customers.list", query: filters)

  @doc "The credit balance of a customer."
  @spec credit_balance(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def credit_balance(client, customer_id),
    do: Subscriptions.invoke(client, "customers.creditBalance", params: params(customer_id))

  @doc "Grants or deducts credit: `amountMinor` (a minor-unit string), `currency`, `reason`, `type` …"
  @spec adjust_credit(Subscriptions.client(), String.t(), Subscriptions.fields()) ::
          Subscriptions.result()
  def adjust_credit(client, customer_id, adjustment),
    do: Subscriptions.changes(client, "customers.adjustCredit", params(customer_id), adjustment)

  @doc "Archives a customer."
  @spec archive(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def archive(client, customer_id),
    do: Subscriptions.invoke(client, "customers.archive", params: params(customer_id))

  defp params(customer_id), do: %{"customerId" => customer_id}
end
