defmodule Lunixi.Wallet.Withdrawals do
  @moduledoc "Withdrawals to the end user's own bank account (`/api/v1/wallet/withdrawals`), in the same two steps as transfers."
  alias Lunixi.Wallet
  alias Lunixi.Wallet.Transfers

  @doc "Quotes a withdrawal: `endUserId`, `sourceWalletAccountId`, `beneficiaryName`, `iban`, `amount`, `currency` and optional `bankCode`, `paymentPurpose`."
  @spec quote(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def quote(client, request), do: Wallet.invoke(client, "quoteBankWithdrawal", body: request)

  @doc "Starts a withdrawal. The key is required."
  @spec initiate(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def initiate(client, request, key),
    do: Wallet.invoke(client, "initiateBankWithdrawal", body: request, idempotency_key: key)

  @doc "Commits a withdrawal: `endUserId`, `integrityHash`, `nonce` and optional `otpCode`, `trustedActionToken`. The key is required."
  @spec complete(Wallet.client(), String.t(), Wallet.fields(), String.t()) :: Wallet.result()
  def complete(client, operation_id, request, key),
    do: Transfers.complete(client, "completeBankWithdrawal", operation_id, request, key)

  @doc "`%{\"operation\", \"history\"}` of a withdrawal."
  @spec get(Wallet.client(), String.t()) :: Wallet.result()
  def get(client, operation_id),
    do: Wallet.invoke(client, "getWithdrawal", params: %{"operationId" => operation_id})
end
