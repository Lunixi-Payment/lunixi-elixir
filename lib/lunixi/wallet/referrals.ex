defmodule Lunixi.Wallet.Referrals do
  @moduledoc """
  Referrals (invite and earn): referral codes, invites, attaching a referee,
  funnel and lists (`/api/v1/wallet`).
  """
  alias Lunixi.Wallet

  @doc """
  The end user's referral code; created on first call
  (`POST /end-users/:endUserId/referral-code`).
  """
  @spec get_or_create_code(Wallet.client(), String.t()) :: Wallet.result()
  def get_or_create_code(client, end_user_id),
    do: Wallet.invoke(client, "getOrCreateReferralCode", params: %{"endUserId" => end_user_id})

  @doc """
  Sets a custom referral code for the end user
  (`PUT /end-users/:endUserId/referral-code`). Body: `referralCode`; optional
  `campaignId`.
  """
  @spec set_custom_code(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def set_custom_code(client, end_user_id, request),
    do:
      Wallet.invoke(
        client,
        "setCustomReferralCode",
        params: %{"endUserId" => end_user_id},
        body: request
      )

  @doc """
  The end user's referral summary (code, invites, rewards)
  (`GET /end-users/:endUserId/referral`). `rewardAvailable`: the referral
  campaign is live and its budget is not used up. Filters: `language`.
  """
  @spec get_summary(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def get_summary(client, end_user_id, filters \\ %{}),
    do:
      Wallet.invoke(
        client,
        "getEndUserReferral",
        params: %{"endUserId" => end_user_id},
        query: filters
      )

  @doc """
  Invites a phone number on behalf of the end user
  (`POST /end-users/:endUserId/referral-invites`). Body: `phone`; optional
  `sendSms` (`true`: Lunixi sends the invite SMS with the SMS provider your
  business set up in the panel; without one, 422 and no invite is recorded)
  and `language`. The answer carries `invite` and `smsStatus` (`nil` without
  `sendSms`, else `QUEUED`).
  """
  @spec create_invite(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def create_invite(client, end_user_id, request),
    do:
      Wallet.invoke(
        client,
        "createReferralInvite",
        params: %{"endUserId" => end_user_id},
        body: request
      )

  @doc """
  The end user's invites (`GET /end-users/:endUserId/referral-invites`).
  Filters: `limit`.
  """
  @spec list_invites(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.page()
  def list_invites(client, end_user_id, filters \\ %{}),
    do:
      Wallet.page(
        client,
        "listReferralInvites",
        params: %{"endUserId" => end_user_id},
        query: filters
      )

  @doc """
  Checks a referral code before sign-up (an invalid code says only valid:
  false) (`GET /referral-codes/:code`). Filters: `programId`, `language`
  (`programId` required).
  """
  @spec validate_code(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def validate_code(client, code, filters),
    do: Wallet.invoke(client, "validateReferralCode", params: %{"code" => code}, query: filters)

  @doc """
  Attaches a new end user (referee) to the referrer, by code or by referrer id
  (`POST /referrals/attach`). Body: `refereeEndUserId`; optional
  `referralCode`, `referrerEndUserId`, `deviceRef`.
  """
  @spec attach(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def attach(client, request), do: Wallet.invoke(client, "attachReferral", body: request)

  @doc """
  Referral funnel counts (`GET /referrals/funnel`). Filters: `programId`,
  `campaignId`, `from`, `to`.
  """
  @spec get_funnel(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def get_funnel(client, filters \\ %{}),
    do: Wallet.invoke(client, "getReferralFunnel", query: filters)

  @doc """
  Referrers ranked by referral count (`GET /referrals/top-referrers`).
  Filters: `programId`, `campaignId`, `from`, `to`, `limit` (`programId`
  required).
  """
  @spec list_top_referrers(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list_top_referrers(client, filters),
    do: Wallet.page(client, "listTopReferrers", query: filters)

  @doc """
  Referrals (`GET /referrals`). Filters: `programId`, `campaignId`, `status`,
  `reason`, `referrerEndUserId`, `refereeEndUserId`, `from`, `to`, `cursor`,
  `limit`.
  """
  @spec list(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list(client, filters \\ %{}), do: Wallet.page(client, "listReferrals", query: filters)

  @doc "One referral (`GET /referrals/:referralId`)."
  @spec get(Wallet.client(), String.t()) :: Wallet.result()
  def get(client, referral_id),
    do: Wallet.invoke(client, "getReferral", params: %{"referralId" => referral_id})
end
