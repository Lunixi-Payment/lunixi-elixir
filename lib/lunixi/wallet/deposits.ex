defmodule Lunixi.Wallet.Deposits do
  @moduledoc "Top-up by bank transfer: deposit instructions (`/api/v1/wallet/end-users/{endUserId}/deposit-instructions`)."
  alias Lunixi.Wallet

  @doc "Bank transfer details the end user pays into to top up."
  @spec list_instructions(Wallet.client(), String.t()) :: Wallet.result()
  def list_instructions(client, end_user_id),
    do: Wallet.invoke(client, "listDepositInstructions", params: %{"endUserId" => end_user_id})

  @doc "Creates deposit instructions: `walletAccountId` and optional `currency`."
  @spec create_instruction(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def create_instruction(client, end_user_id, request),
    do:
      Wallet.invoke(client, "createDepositInstruction",
        params: %{"endUserId" => end_user_id},
        body: request
      )

  @doc """
  Test only: books an incoming bank transfer as the bank rail would
  (`POST /bank-integrations/inbound-credits`): `programId`, `railId`,
  `amount`, `currency`, `rawReference` and optional `senderName`,
  `senderIban`, `creditedIban`, `receiptNumber`.
  """
  @spec simulate_inbound_credit(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def simulate_inbound_credit(client, request),
    do: Wallet.invoke(client, "simulateInboundCredit", body: request)
end
