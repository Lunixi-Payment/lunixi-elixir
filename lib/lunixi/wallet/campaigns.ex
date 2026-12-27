defmodule Lunixi.Wallet.Campaigns do
  @moduledoc """
  Campaigns (wallet:campaign:api): templates, versions, status, display,
  business-funded budget and reports (`/api/v1/wallet`).
  """
  alias Lunixi.Wallet

  @doc "Ready campaign templates (`GET /campaign-templates`)."
  @spec list_templates(Wallet.client()) :: Wallet.page()
  def list_templates(client), do: Wallet.page(client, "listCampaignTemplates")

  @doc """
  Creates a campaign (and its first DRAFT version) from a template
  (`POST /campaign-templates/campaigns`). Body: `templateKey`, `programId`,
  `name`, `asset`, `rewardQuantity`; optional `eventTypeCode`,
  `minAmountMinor`, `rewardType`, `rewardOptions`, `payerType`,
  `payerAccountRef`, `totalBudgetMinor`, `startsAt`, `endsAt`,
  `displayMetadata`, `refereeRewardQuantity`, `bonusQuantity`, `tierEveryN`,
  `basketMatch` (NTH_ITEM_DISCOUNT, FIXED_PRICE, BUNDLE), `rewardBasketMatch`
  (the BUNDLE reward item). `rewardQuantity` `"0"` is accepted for BUNDLE
  only (the reward item is free).
  """
  @spec create_from_template(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def create_from_template(client, request),
    do: Wallet.invoke(client, "createCampaignFromTemplate", body: request)

  @doc "Campaigns (`GET /campaigns`). Filters: `programId`, `kind`, `merchantId` (campaigns at this business)."
  @spec list(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list(client, filters \\ %{}), do: Wallet.page(client, "listCampaigns", query: filters)

  @doc """
  Creates a campaign with its first DRAFT version (`POST /campaigns`). Body:
  `programId`, `name`, `asset`; optional `payerType`, `payerAccountRef`,
  `accrualTiming`, `accrualDelayDays`, `startsAt`, `endsAt`, `stackable`,
  `priority`, `exclusiveGroup`, `perOperationCapMinor`,
  `minTransactionAmountMinor`, `totalBudgetMinor`, `perUserCapMinor`,
  `displayMetadata`, `ruleSet`, `calculatorType`, `calculatorParams`, `kind`,
  `rewardForm`, `rewardTransferable`, `rewardExpiryDays`, `rewardConfig`,
  `rewardLimits`, `reviewTimeoutHours`, `reviewTimeoutAction`,
  `budgetAlertPercent`, `paidRewardOnReversal`, `rewardType`, `rewardOptions`,
  `variants`, `ownerMerchantId`, `rewardSpendScope` (`categories`,
  `merchants`, `storeCodes`; SPENDABLE rewards only), `applyMode`
  (`Lunixi.Wallet.Values.campaign_apply_modes/0`; INSTANT discounts at the
  till through `Lunixi.Wallet.Payments.price_basket/2`), `redemptionChannel`
  (`Lunixi.Wallet.Values.coupon_redemption_channels/0`, COUPON only, fixed at
  creation), `partnerName` (required with PARTNER, at most 80).
  `calculatorType`: `Lunixi.Wallet.Values.campaign_calculator_types/0`.
  Campaign reads carry `redemptionChannel` and `partnerName`.
  """
  @spec create(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def create(client, request), do: Wallet.invoke(client, "createCampaign", body: request)

  @doc "One campaign with its versions (`GET /campaigns/:campaignId`)."
  @spec get(Wallet.client(), String.t()) :: Wallet.result()
  def get(client, campaign_id),
    do: Wallet.invoke(client, "getCampaign", params: %{"campaignId" => campaign_id})

  @doc """
  Copies a campaign as a new DRAFT (`POST /campaigns/:campaignId/copy`).
  Optional: `name`, `startsAt`, `endsAt`.
  """
  @spec copy(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def copy(client, campaign_id, request \\ %{}),
    do:
      Wallet.invoke(
        client,
        "copyCampaign",
        params: %{"campaignId" => campaign_id},
        body: request
      )

  @doc """
  Adds a DRAFT version to a campaign (`POST /campaigns/:campaignId/versions`).
  Optional: `ruleSet`, `calculatorType`, `calculatorParams`, `rewardConfig`,
  `rewardSpendScope`, `applyMode` (nothing is taken over from the previous
  version).
  """
  @spec create_version(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def create_version(client, campaign_id, request \\ %{}),
    do:
      Wallet.invoke(
        client,
        "createCampaignVersion",
        params: %{"campaignId" => campaign_id},
        body: request
      )

  @doc """
  Changes a DRAFT version (`PATCH /campaign-versions/:versionId`). Optional:
  `ruleSet`, `calculatorType`, `calculatorParams`, `rewardConfig`,
  `rewardSpendScope` (left out: kept; `%{}`: removed), `applyMode`.
  """
  @spec update_version(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def update_version(client, version_id, request \\ %{}),
    do:
      Wallet.invoke(
        client,
        "updateCampaignVersion",
        params: %{"versionId" => version_id},
        body: request
      )

  @doc """
  Submits a DRAFT version for approval (a different person approves it in the
  panel) (`POST /campaign-versions/:versionId/submit`).
  """
  @spec submit_version(Wallet.client(), String.t()) :: Wallet.result()
  def submit_version(client, version_id),
    do: Wallet.invoke(client, "submitCampaignVersion", params: %{"versionId" => version_id})

  @doc """
  Pauses or ends a campaign (targetStatus PAUSED or ENDED)
  (`POST /campaigns/:campaignId/status`). Body: `targetStatus`.
  """
  @spec set_status(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def set_status(client, campaign_id, request),
    do:
      Wallet.invoke(
        client,
        "setCampaignStatus",
        params: %{"campaignId" => campaign_id},
        body: request
      )

  @doc """
  Resumes a paused campaign on its approved version
  (`POST /campaigns/:campaignId/resume`); not a new go-live. 409
  `WALLET_CAMPAIGN_ENDS_AT_PASSED` / `WALLET_CAMPAIGN_BUDGET_EXHAUSTED`.
  """
  @spec resume(Wallet.client(), String.t()) :: Wallet.result()
  def resume(client, campaign_id),
    do: Wallet.invoke(client, "resumeCampaign", params: %{"campaignId" => campaign_id})

  @doc """
  Replaces what the customer sees (displayMetadata: `i18n.<language>.terms`,
  `banner`, `actions`, `locations`; at most 16 KB)
  (`PUT /campaigns/:campaignId/display`). Body: `displayMetadata`.
  """
  @spec update_display(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def update_display(client, campaign_id, request),
    do:
      Wallet.invoke(
        client,
        "updateCampaignDisplay",
        params: %{"campaignId" => campaign_id},
        body: request
      )

  @doc """
  Changes the reward type, reward options and variants
  (`PUT /campaigns/:campaignId/engagement-settings`). Optional: `rewardType`,
  `rewardOptions`, `variants`.
  """
  @spec update_engagement_settings(Wallet.client(), String.t(), Wallet.fields()) ::
          Wallet.result()
  def update_engagement_settings(client, campaign_id, request \\ %{}),
    do:
      Wallet.invoke(
        client,
        "updateCampaignEngagementSettings",
        params: %{"campaignId" => campaign_id},
        body: request
      )

  @doc """
  Payment-time use of a coupon campaign's coupons, also on a live campaign
  (`PUT /campaigns/:campaignId/coupon-payment`). Body: `usableAtPayment`
  (boolean); optional `minPaymentAmountMinor` (positive integer string, only
  when on). Turning it on needs a cash reward and a named payer account.
  """
  @spec update_coupon_payment_settings(Wallet.client(), String.t(), Wallet.fields()) ::
          Wallet.result()
  def update_coupon_payment_settings(client, campaign_id, request),
    do:
      Wallet.invoke(
        client,
        "updateCampaignCouponPaymentSettings",
        params: %{"campaignId" => campaign_id},
        body: request
      )

  @doc """
  Asks the funding business to approve a business-funded campaign with a
  one-time code (answer: masked target)
  (`POST /campaign-versions/:versionId/sponsor-activation`).
  """
  @spec request_sponsor_activation(Wallet.client(), String.t()) :: Wallet.result()
  def request_sponsor_activation(client, version_id),
    do: Wallet.invoke(client, "requestSponsorActivation", params: %{"versionId" => version_id})

  @doc """
  Resends the business approval code
  (`POST /sponsor-requests/:requestId/resend`).
  """
  @spec resend_sponsor_code(Wallet.client(), String.t()) :: Wallet.result()
  def resend_sponsor_code(client, request_id),
    do: Wallet.invoke(client, "resendSponsorCode", params: %{"requestId" => request_id})

  @doc """
  Confirms with the code the business received; the budget is held and the
  campaign goes live (`POST /sponsor-requests/:requestId/confirm`). Body:
  `code`.
  """
  @spec confirm_sponsor_code(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def confirm_sponsor_code(client, request_id, request),
    do:
      Wallet.invoke(
        client,
        "confirmSponsorCode",
        params: %{"requestId" => request_id},
        body: request
      )

  @doc """
  Cancels a pending business approval
  (`POST /sponsor-requests/:requestId/cancel`).
  """
  @spec cancel_sponsor_request(Wallet.client(), String.t()) :: Wallet.result()
  def cancel_sponsor_request(client, request_id),
    do: Wallet.invoke(client, "cancelSponsorRequest", params: %{"requestId" => request_id})

  @doc """
  The budget held from the business wallet and its usage
  (`GET /campaigns/:campaignId/sponsor-budget`).
  """
  @spec get_sponsor_budget(Wallet.client(), String.t()) :: Wallet.result()
  def get_sponsor_budget(client, campaign_id),
    do: Wallet.invoke(client, "getSponsorBudget", params: %{"campaignId" => campaign_id})

  @doc """
  Raises the business-funded budget to newTotalBudgetMinor
  (`POST /campaigns/:campaignId/sponsor-budget/increase`). Body:
  `newTotalBudgetMinor`.
  """
  @spec increase_sponsor_budget(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def increase_sponsor_budget(client, campaign_id, request),
    do:
      Wallet.invoke(
        client,
        "increaseSponsorBudget",
        params: %{"campaignId" => campaign_id},
        body: request
      )

  @doc """
  Lowers the business-funded budget to newTotalBudgetMinor
  (`POST /campaigns/:campaignId/sponsor-budget/decrease`). Body:
  `newTotalBudgetMinor`.
  """
  @spec decrease_sponsor_budget(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def decrease_sponsor_budget(client, campaign_id, request),
    do:
      Wallet.invoke(
        client,
        "decreaseSponsorBudget",
        params: %{"campaignId" => campaign_id},
        body: request
      )

  @doc """
  Engagement report of a campaign
  (`GET /campaigns/:campaignId/engagement-report`). Filters: `from`, `to`.
  """
  @spec get_engagement_report(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def get_engagement_report(client, campaign_id, filters \\ %{}),
    do:
      Wallet.invoke(
        client,
        "getCampaignEngagementReport",
        params: %{"campaignId" => campaign_id},
        query: filters
      )

  @doc """
  Requests a new total budget for a live campaign you fund yourself (not
  business-funded); another authorised person approves it in the panel
  (`POST /campaigns/:campaignId/budget-changes`). Body: `newBudgetMinor`
  (positive integer string, not below spent + reserved), `reason` (3-400
  characters). Returns `change`.
  """
  @spec request_budget_change(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def request_budget_change(client, campaign_id, request),
    do:
      Wallet.invoke(
        client,
        "requestCampaignBudgetChange",
        params: %{"campaignId" => campaign_id},
        body: request
      )

  @doc """
  Budget change requests of a campaign and their decisions, newest first, as
  `changes` (`GET /campaigns/:campaignId/budget-changes`). Filters: `status`
  (`PENDING`, `APPLIED`, `REJECTED`, `CANCELLED`), `limit` (1-100, default 20).
  """
  @spec list_budget_changes(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def list_budget_changes(client, campaign_id, filters \\ %{}),
    do:
      Wallet.invoke(
        client,
        "listCampaignBudgetChanges",
        params: %{"campaignId" => campaign_id},
        query: filters
      )

  @doc """
  The campaign announcement: `announcement` (nil without one) and `editable`
  (`GET /campaigns/:campaignId/announcement`).
  """
  @spec get_announcement(Wallet.client(), String.t()) :: Wallet.result()
  def get_announcement(client, campaign_id),
    do: Wallet.invoke(client, "getCampaignAnnouncement", params: %{"campaignId" => campaign_id})

  @doc """
  Saves the announcement sent once when the campaign first goes live; only
  before that (`PUT /campaigns/:campaignId/announcement`). Body: `channels`
  (1-3 of `IN_APP`, `EMAIL`, `SMS`), `audience` (`CAMPAIGN_ELIGIBLE` or
  `SEGMENT`), `segmentId` (required with `SEGMENT`), `title` (1-160, one
  line), `body` (1-4000; at most 320 with `SMS`), optional `sendAt` (ISO 8601
  with a time zone; sent at the later of first go-live and `sendAt`).
  """
  @spec set_announcement(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def set_announcement(client, campaign_id, request),
    do:
      Wallet.invoke(
        client,
        "setCampaignAnnouncement",
        params: %{"campaignId" => campaign_id},
        body: request
      )

  @doc """
  Removes the announcement; only before the campaign first goes live
  (`DELETE /campaigns/:campaignId/announcement`).
  """
  @spec remove_announcement(Wallet.client(), String.t()) :: Wallet.result()
  def remove_announcement(client, campaign_id),
    do:
      Wallet.invoke(client, "removeCampaignAnnouncement", params: %{"campaignId" => campaign_id})

  @doc """
  How many consenting customers the announcement would reach now:
  `recipients`, `byChannel`, `scanned`, `capped`. Same body as
  `set_announcement/3`; saves nothing
  (`POST /campaigns/:campaignId/announcement/preview`).
  """
  @spec preview_announcement(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def preview_announcement(client, campaign_id, request),
    do:
      Wallet.invoke(
        client,
        "previewCampaignAnnouncement",
        params: %{"campaignId" => campaign_id},
        body: request
      )
end
