defmodule Lunixi.Wallet.Quests do
  @moduledoc """
  Quests: an end user's quests and quest progress (`/api/v1/wallet`).
  """
  alias Lunixi.Wallet

  @doc """
  The end user's quests and their progress
  (`GET /end-users/:endUserId/quests`). Filters: `programId`, `language`
  (`programId` required).
  """
  @spec list_for_end_user(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.page()
  def list_for_end_user(client, end_user_id, filters),
    do:
      Wallet.page(
        client,
        "listEndUserQuests",
        params: %{"endUserId" => end_user_id},
        query: filters
      )

  @doc """
  Quest progress across end users (`GET /quest-progress`). Filters:
  `campaignId`, `endUserId`, `status`, `limit`.
  """
  @spec list_progress(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list_progress(client, filters \\ %{}),
    do: Wallet.page(client, "listQuestProgress", query: filters)
end
