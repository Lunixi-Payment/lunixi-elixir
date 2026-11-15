defmodule Lunixi.Wallet.Topups do
  @moduledoc "Card and agent top-ups (`/api/v1/wallet/topups`, `/api/v1/wallet/agent-topups`)."
  alias Lunixi.Wallet

  @doc """
  Starts a card top-up: `creditWalletAccountId`, `amount`, `currency` and
  optional `fundingMerchantId`, saved-card fields and `returnUrl`. Render
  `checkoutFormContent` (or follow `redirectUrl` / `threeDsHtml`); the wallet
  is credited when the payment completes (`wallet.topup.completed`). The key
  is required.
  """
  @spec start_card(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def start_card(client, request, key),
    do: Wallet.invoke(client, "startCardTopup", body: request, idempotency_key: key)

  @doc "`%{\"operation\", \"history\"}` of a top-up."
  @spec get(Wallet.client(), String.t()) :: Wallet.result()
  def get(client, operation_id),
    do: Wallet.invoke(client, "getTopup", params: %{"operationId" => operation_id})

  @doc """
  Refunds a card top-up to the card: `reason`, `requesterPrincipal`,
  `approverPrincipal`. Four eyes: the approver must differ from the
  requester; binding them to two real people is your approval flow's job.
  """
  @spec refund(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def refund(client, operation_id, request),
    do:
      Wallet.invoke(client, "refundTopup",
        params: %{"operationId" => operation_id},
        body: request
      )

  @doc "Cash top-up through an agent of the program: `agentId`, `creditWalletAccountId`, `amount`, `currency`. The key is required."
  @spec agent(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def agent(client, request, key),
    do: Wallet.invoke(client, "agentTopup", body: request, idempotency_key: key)
end
