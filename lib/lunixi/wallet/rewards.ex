defmodule Lunixi.Wallet.Rewards do
  @moduledoc """
  Event rewards: report customer events, read the rewards they earned, export
  grants (`/api/v1/wallet`).
  """
  alias Lunixi.Wallet

  @doc """
  Reward event types defined for your program (`GET /reward-event-types`).
  Filters: `programId`.
  """
  @spec list_event_types(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list_event_types(client, filters \\ %{}),
    do: Wallet.page(client, "listRewardEventTypes", query: filters)

  @doc """
  Reports a customer event that may earn a reward. The same eventId again
  earns nothing new (replayed: true) (`POST /reward-events`). Body:
  `programId`, `eventTypeCode`, `eventId`, `endUserId`, `occurredAt`; optional
  `attributes`, `triggeringOperationId`, `deviceRef`, `attestation`.
  """
  @spec submit_event(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def submit_event(client, request), do: Wallet.invoke(client, "submitRewardEvent", body: request)

  @doc """
  Previews which rewards an event would earn; nothing is written
  (`POST /reward-events/dry-run`). Body: `programId`, `eventTypeCode`,
  `eventId`, `endUserId`, `occurredAt`; optional `attributes`,
  `triggeringOperationId`, `deviceRef`, `attestation`.
  """
  @spec dry_run_event(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def dry_run_event(client, request),
    do: Wallet.invoke(client, "dryRunRewardEvent", body: request)

  @doc """
  Sends the verifier attestation of an event whose type is verified by a
  signed attestation (written once)
  (`POST /reward-events/:rewardEventId/attestation`). Body: `attestation`.
  """
  @spec attest_event(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def attest_event(client, reward_event_id, request),
    do:
      Wallet.invoke(
        client,
        "attestRewardEvent",
        params: %{"rewardEventId" => reward_event_id},
        body: request
      )

  @doc """
  Reported reward events (`GET /reward-events`). Filters: `programId`,
  `endUserId`, `status`, `eventTypeCode`, `limit`.
  """
  @spec list_events(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list_events(client, filters \\ %{}),
    do: Wallet.page(client, "listRewardEvents", query: filters)

  @doc "One reward event (`GET /reward-events/:rewardEventId`)."
  @spec get_event(Wallet.client(), String.t()) :: Wallet.result()
  def get_event(client, reward_event_id),
    do: Wallet.invoke(client, "getRewardEvent", params: %{"rewardEventId" => reward_event_id})

  @doc """
  Cancels a reward event (its pending rewards are not paid)
  (`POST /reward-events/:rewardEventId/cancel`). Optional: `reason`.
  """
  @spec cancel_event(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def cancel_event(client, reward_event_id, request \\ %{}),
    do:
      Wallet.invoke(
        client,
        "cancelRewardEvent",
        params: %{"rewardEventId" => reward_event_id},
        body: request
      )

  @doc """
  Rewards earned from events (`GET /reward-awards`). Filters: `campaignId`,
  `status`, `endUserId`, `beneficiaryRole`, `limit`.
  """
  @spec list_awards(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list_awards(client, filters \\ %{}),
    do: Wallet.page(client, "listRewardAwards", query: filters)

  @doc """
  Rewards granted to end users (every source) (`GET /reward-grants`). Filters:
  `campaignId`, `endUserId`, `status`, `sourceKind`, `limit`.
  """
  @spec list_grants(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list_grants(client, filters \\ %{}),
    do: Wallet.page(client, "listRewardGrants", query: filters)

  @doc """
  Granted rewards as export rows (rows, nextCursor)
  (`GET /reward-grants/export`). Filters: `from`, `to`, `campaignId`, `limit`,
  `cursor`.
  """
  @spec export_grants(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def export_grants(client, filters \\ %{}),
    do: Wallet.invoke(client, "exportRewardGrants", query: filters)

  @doc """
  What the end user can earn now (campaigns open to them)
  (`GET /end-users/:endUserId/earn-opportunities`). Filters: `programId`,
  `language` (`programId` required).
  """
  @spec get_earn_opportunities(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def get_earn_opportunities(client, end_user_id, filters),
    do:
      Wallet.invoke(
        client,
        "getEarnOpportunities",
        params: %{"endUserId" => end_user_id},
        query: filters
      )
end
