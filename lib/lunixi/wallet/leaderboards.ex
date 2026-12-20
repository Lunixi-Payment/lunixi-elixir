defmodule Lunixi.Wallet.Leaderboards do
  @moduledoc """
  Leaderboards: standings, periods and period standings of a campaign
  (`/api/v1/wallet`).
  """
  alias Lunixi.Wallet

  @doc """
  The leaderboard of a campaign (current period unless periodId)
  (`GET /leaderboards/:campaignId`). Filters: `periodId`, `endUserId`.
  """
  @spec get(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def get(client, campaign_id, filters \\ %{}),
    do:
      Wallet.invoke(
        client,
        "getLeaderboard",
        params: %{"campaignId" => campaign_id},
        query: filters
      )

  @doc """
  The leaderboard periods of a campaign
  (`GET /campaigns/:campaignId/leaderboard-periods`). Filters: `limit`.
  """
  @spec list_periods(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.page()
  def list_periods(client, campaign_id, filters \\ %{}),
    do:
      Wallet.page(
        client,
        "listLeaderboardPeriods",
        params: %{"campaignId" => campaign_id},
        query: filters
      )

  @doc """
  The standings of a leaderboard period (afterRank pages)
  (`GET /leaderboard-periods/:periodId/standings`). Filters: `afterRank`,
  `limit`.
  """
  @spec list_standings(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.page()
  def list_standings(client, period_id, filters \\ %{}),
    do:
      Wallet.page(
        client,
        "listLeaderboardStandings",
        params: %{"periodId" => period_id},
        query: filters
      )
end
