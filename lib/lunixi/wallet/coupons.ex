defmodule Lunixi.Wallet.Coupons do
  @moduledoc """
  Coupons: redeem, the end user's coupons, campaign coupon codes and
  redemptions (`/api/v1/wallet`).
  """
  alias Lunixi.Wallet

  @doc """
  Redeems a coupon code (or coupon QR) for an end user
  (`POST /coupons/redeem`). Body: `programId`, `endUserId`; optional
  `couponCode`, `qrPayload`, `channel`, `requestRef`. The key is required.
  """
  @spec redeem(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def redeem(client, request, key),
    do: Wallet.invoke(client, "redeemCoupon", body: request, idempotency_key: key)

  @doc """
  The end user's coupons (`GET /end-users/:endUserId/coupons`). Filters:
  `programId`, `language` (`programId` required).
  """
  @spec list_for_end_user(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.page()
  def list_for_end_user(client, end_user_id, filters),
    do:
      Wallet.page(
        client,
        "listEndUserCoupons",
        params: %{"endUserId" => end_user_id},
        query: filters
      )

  @doc """
  Adds a coupon code to a coupon campaign
  (`POST /campaigns/:campaignId/coupon-codes`). Body: `code`; optional
  `maxRedemptions`, `validFrom`, `validUntil`.
  """
  @spec create_code(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def create_code(client, campaign_id, request),
    do:
      Wallet.invoke(
        client,
        "createCouponCode",
        params: %{"campaignId" => campaign_id},
        body: request
      )

  @doc """
  Generates a batch of coupon codes. The same key never generates a second
  batch (`POST /campaigns/:campaignId/coupon-codes/generate`). Body: `count`;
  optional `length`, `prefix`, `validFrom`, `validUntil`. The key is required.
  """
  @spec generate_codes(Wallet.client(), String.t(), Wallet.fields(), String.t()) ::
          Wallet.result()
  def generate_codes(client, campaign_id, request, key),
    do:
      Wallet.invoke(
        client,
        "generateCouponCodes",
        params: %{"campaignId" => campaign_id},
        body: request,
        idempotency_key: key
      )

  @doc """
  The coupon codes of a campaign (`GET /campaigns/:campaignId/coupon-codes`).
  Filters: `status`, `batchId`, `beforeId`, `limit`.
  """
  @spec list_codes(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.page()
  def list_codes(client, campaign_id, filters \\ %{}),
    do:
      Wallet.page(
        client,
        "listCouponCodes",
        params: %{"campaignId" => campaign_id},
        query: filters
      )

  @doc """
  Activates or deactivates a coupon code
  (`POST /coupon-codes/:couponCodeId/status`). Body: `status`.
  """
  @spec set_code_status(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def set_code_status(client, coupon_code_id, request),
    do:
      Wallet.invoke(
        client,
        "setCouponCodeStatus",
        params: %{"couponCodeId" => coupon_code_id},
        body: request
      )

  @doc "The QR payload of a coupon code (`GET /coupon-codes/:couponCodeId/qr`)."
  @spec get_code_qr(Wallet.client(), String.t()) :: Wallet.result()
  def get_code_qr(client, coupon_code_id),
    do: Wallet.invoke(client, "getCouponCodeQr", params: %{"couponCodeId" => coupon_code_id})

  @doc """
  Coupon redemptions (`GET /coupon-redemptions`). Filters: `campaignId`,
  `endUserId`, `status`, `limit`.
  """
  @spec list_redemptions(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list_redemptions(client, filters \\ %{}),
    do: Wallet.page(client, "listCouponRedemptions", query: filters)
end
