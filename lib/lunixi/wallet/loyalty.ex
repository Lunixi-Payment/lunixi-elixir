defmodule Lunixi.Wallet.Loyalty do
  @moduledoc """
  Loyalty of an end user: points, points about to expire, tier and distance
  to the next tier, badges, the points ledger, and converting points into
  balance on the customer's own wallet account (`/api/v1/wallet`).
  Permissions `wallet:loyalty:read` / `wallet:loyalty:redeem`.
  """
  alias Lunixi.Wallet

  @doc """
  Points balance per loyalty program with the points expiring soon, tier with
  `nextTier`, and badges (`GET /end-users/:endUserId/loyalty`). Filters:
  `loyaltyProgramId`, `expiringWithinDays` (1-366, default 30).
  """
  @spec get_summary(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def get_summary(client, end_user_id, filters \\ %{}),
    do:
      Wallet.invoke(client, "getLoyaltySummary",
        params: %{"endUserId" => end_user_id},
        query: filters
      )

  @doc """
  Points movements, newest first (`GET /end-users/:endUserId/loyalty/ledger`).
  Filters: `loyaltyProgramId` (required when there are several loyalty
  programs), `limit` (1-200), `cursor`.
  """
  @spec list_ledger(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.page()
  def list_ledger(client, end_user_id, filters \\ %{}),
    do:
      Wallet.page(client, "listLoyaltyLedger",
        params: %{"endUserId" => end_user_id},
        query: filters
      )

  @doc """
  Converts points into balance on the customer's own wallet account, at the
  program's rate (`POST /end-users/:endUserId/loyalty/redeem`). Body:
  `loyaltyProgramId`, `walletAccountId`, `points` (positive integer string).
  The key is required.
  """
  @spec redeem(Wallet.client(), String.t(), Wallet.fields(), String.t()) :: Wallet.result()
  def redeem(client, end_user_id, request, key),
    do:
      Wallet.invoke(client, "redeemLoyaltyPoints",
        params: %{"endUserId" => end_user_id},
        body: request,
        idempotency_key: key
      )
end
