defmodule Lunixi.Wallet.Wallets do
  @moduledoc "Wallets and their currency accounts (`/api/v1/wallet/wallets`)."
  alias Lunixi.Wallet

  @doc "Adds a currency account to a wallet (`POST /wallets/{walletId}/accounts`). The key is required."
  @spec create_account(Wallet.client(), String.t(), String.t(), String.t()) :: Wallet.result()
  def create_account(client, wallet_id, currency, key),
    do:
      Wallet.invoke(client, "createWalletAccount",
        params: %{"walletId" => wallet_id},
        body: %{"currency" => currency},
        idempotency_key: key
      )

  @doc """
  Resolves a wallet number or phone before a transfer (`POST /wallets/lookup`):
  optional `programId`, `phone`, `walletNo`. Answers
  `%{"exists", "walletNo", "maskedName"}`.
  """
  @spec lookup(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def lookup(client, request), do: Wallet.invoke(client, "lookupWallet", body: request)
end
