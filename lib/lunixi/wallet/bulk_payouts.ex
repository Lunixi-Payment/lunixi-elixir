defmodule Lunixi.Wallet.BulkPayouts do
  @moduledoc """
  Bulk payouts (`/api/v1/wallet/bulk-payouts`), maker-checker: the approver
  must be a different key than the creator (the principal is the signing key
  id). Creating needs `wallet:bulk:create`; submit, approve, process and
  retry-failed need `wallet:bulk:approve`.
  """
  alias Lunixi.Wallet

  @doc """
  Creates a batch: `programId`, `sourceWalletAccountId`, `currency`, `items`
  (each `targetType` `WALLET` or `IBAN`, `targetRef`, `amount` and optional
  `beneficiaryName`) and optional `reason`. The key is required.
  """
  @spec create(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def create(client, request, key),
    do: Wallet.invoke(client, "createBulkPayout", body: request, idempotency_key: key)

  @doc "Batches. Filters: `programId`, `status`, `limit`."
  @spec list(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list(client, filters \\ %{}), do: Wallet.page(client, "listBulkPayouts", query: filters)

  @doc "One batch."
  @spec get(Wallet.client(), String.t()) :: Wallet.result()
  def get(client, batch_id), do: invoke(client, "getBulkPayout", batch_id)

  @doc "The items of a batch. Filters: `status`, `limit`."
  @spec list_items(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.page()
  def list_items(client, batch_id, filters \\ %{}),
    do:
      Wallet.page(client, "listBulkPayoutItems", params: %{"batchId" => batch_id}, query: filters)

  @doc "Submits a batch for approval."
  @spec submit(Wallet.client(), String.t()) :: Wallet.result()
  def submit(client, batch_id), do: invoke(client, "submitBulkPayout", batch_id)

  @doc "Approves a batch; `approve: false` declines it with `reason`. `approve` defaults to `true`."
  @spec approve(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def approve(client, batch_id, request \\ %{}) do
    with {:ok, body} <-
           Lunixi.Routes.checked(fn ->
             Map.put_new(Lunixi.Routes.fields(request, "WALLET_REQUEST"), "approve", true)
           end),
         do: invoke(client, "approveBulkPayout", batch_id, body: body)
  end

  @doc "Rejects a batch, optional `reason`."
  @spec reject(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def reject(client, batch_id, request \\ %{}),
    do: invoke(client, "rejectBulkPayout", batch_id, body: request)

  @doc "Starts paying out an approved batch."
  @spec process(Wallet.client(), String.t()) :: Wallet.result()
  def process(client, batch_id), do: invoke(client, "processBulkPayout", batch_id)

  @doc "Retries the failed items of a batch."
  @spec retry_failed(Wallet.client(), String.t()) :: Wallet.result()
  def retry_failed(client, batch_id), do: invoke(client, "retryFailedBulkPayout", batch_id)

  defp invoke(client, name, batch_id, opts \\ []),
    do: Wallet.invoke(client, name, [params: %{"batchId" => batch_id}] ++ opts)
end
