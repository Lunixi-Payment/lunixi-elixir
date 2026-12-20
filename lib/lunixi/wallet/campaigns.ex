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
  `displayMetadata`, `refereeRewardQuantity`, `bonusQuantity`, `tierEveryN`.
  """
  @spec create_from_template(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def create_from_template(client, request),
    do: Wallet.invoke(client, "createCampaignFromTemplate", body: request)

  @doc "Campaigns (`GET /campaigns`). Filters: `programId`, `kind`."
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
  `variants`.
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
  Optional: `ruleSet`, `calculatorType`, `calculatorParams`, `rewardConfig`.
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
  `ruleSet`, `calculatorType`, `calculatorParams`, `rewardConfig`.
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
  Replaces what the customer sees (displayMetadata)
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
end
