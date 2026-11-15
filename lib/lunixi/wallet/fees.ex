defmodule Lunixi.Wallet.Fees do
  @moduledoc "Fee quotes (`/api/v1/wallet/fees`)."
  alias Lunixi.Wallet

  @doc "The fee, tax and total charge an operation would cost: `programId`, `operationType`, `currency`, `amount` and optional `at`."
  @spec quote(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def quote(client, request), do: Wallet.invoke(client, "quoteFees", body: request)
end
