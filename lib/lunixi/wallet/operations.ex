defmodule Lunixi.Wallet.Operations do
  @moduledoc "Wallet operations and receipts (`/api/v1/wallet/operations`)."
  alias Lunixi.Wallet

  @doc "Operations. Filters: `endUserId`, `walletAccountId`, `status`, `operationType`, `destinationWalletAccountId`, `participantWalletAccountId` (source OR destination account, one cursor), `createdFrom` (inclusive) / `createdTo` (exclusive) ISO 8601, `orderRefPrefix` (case-sensitive, at most 128), `idempotencyKey` (the exact key of the request that opened the operation; an empty list: none yet, the request may still be running), `limit`, `cursor`."
  @spec list(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list(client, filters \\ %{}), do: Wallet.page(client, "listOperations", query: filters)

  @doc "Every operation of `list/2` (a lazy `Stream`)."
  @spec iterate(Wallet.client(), Wallet.fields()) :: Enumerable.t()
  def iterate(client, filters \\ %{}), do: Wallet.stream(&list(client, &1), filters)

  @doc "`%{\"operation\", \"history\"}` of one operation."
  @spec get(Wallet.client(), String.t()) :: Wallet.result()
  def get(client, operation_id),
    do: Wallet.invoke(client, "getOperation", params: %{"operationId" => operation_id})

  @doc "The receipt of an operation."
  @spec get_receipt(Wallet.client(), String.t()) :: Wallet.result()
  def get_receipt(client, operation_id),
    do: Wallet.invoke(client, "getOperationReceipt", params: %{"operationId" => operation_id})
end
