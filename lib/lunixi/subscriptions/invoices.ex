defmodule Lunixi.Subscriptions.Invoices do
  @moduledoc "Invoices: billing history, void and charge retry (`/api/v1/subscriptions/invoices`)."
  alias Lunixi.{Routes, Subscriptions}

  @doc "Invoices. Filters: `subscriptionId`, `status`, `pageSize`, `pageToken`."
  @spec list(Subscriptions.client(), Subscriptions.fields()) :: Subscriptions.page()
  def list(client, filters \\ %{}),
    do: Subscriptions.cursor_page(client, "invoices.list", query: filters)

  @doc "One invoice."
  @spec get(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def get(client, invoice_id),
    do: Subscriptions.invoke(client, "invoices.get", params: params(invoice_id))

  @doc "Voids an open invoice, optional `reason`."
  @spec void(Subscriptions.client(), String.t(), String.t() | nil) :: Subscriptions.result()
  def void(client, invoice_id, reason \\ nil) do
    with {:ok, body} <-
           Routes.checked(fn -> %{"reason" => Subscriptions.optional_text(reason)} end),
         do: Subscriptions.invoke(client, "invoices.void", params: params(invoice_id), body: body)
  end

  @doc "Retries the charge of an unpaid invoice. The key is optional."
  @spec retry_charge(Subscriptions.client(), String.t(), String.t() | nil) ::
          Subscriptions.result()
  def retry_charge(client, invoice_id, key \\ nil),
    do:
      Subscriptions.invoke(client, "invoices.retryCharge",
        params: params(invoice_id),
        idempotency_key: key
      )

  defp params(invoice_id), do: %{"invoiceId" => invoice_id}
end
