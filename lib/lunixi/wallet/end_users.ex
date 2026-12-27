defmodule Lunixi.Wallet.EndUsers do
  @moduledoc "End users, their KYC level, limits and wallets (`/api/v1/wallet/end-users`)."
  alias Lunixi.Wallet

  @doc """
  Creates an end user and their default wallet (`POST /end-users`):
  `programId`, `accountType`, `phone` and optional `externalCustomerId`,
  `kycRef`, `kycLevelCache`, `displayName`, `corporateAccountId`,
  `defaultCurrency`, `customerContact`. The key is required.

  `phone` is required for PERSONAL. A BUSINESS end user may be opened without
  it; then `externalCustomerId` is required, `phoneMasked` is `nil` and the
  wallet cannot be found by phone.

  `customerContact: %{"email" => ...}` pins the address the customer session
  code goes to (it cannot be changed through the API later); it requires
  `externalCustomerId` and `accountType: "PERSONAL"` and is checked before
  sending (only `email`, trimmed, at most 160 characters). The answer adds
  `customerContact` and `enrollment` (`Lunixi.Wallet.Values.customer_enrollment_statuses/0`).
  """
  @spec create(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def create(client, request, key) do
    with {:ok, body} <- Lunixi.Wallet.Rules.end_user_request(request),
         do: Wallet.invoke(client, "createEndUser", body: body, idempotency_key: key)
  end

  @doc "End users (`GET /end-users`). Filters: `programId`, `accountType`, `status`, `corporateAccountId`, `merchantCategoryState`, `limit`, `cursor`."
  @spec list(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list(client, filters \\ %{}), do: Wallet.page(client, "listEndUsers", query: filters)

  @doc "Every end user of `list/2` (a lazy `Stream`; a failed page raises its error)."
  @spec iterate(Wallet.client(), Wallet.fields()) :: Enumerable.t()
  def iterate(client, filters \\ %{}), do: Wallet.stream(&list(client, &1), filters)

  @doc "One end user (`GET /end-users/{endUserId}`)."
  @spec get(Wallet.client(), String.t()) :: Wallet.result()
  def get(client, end_user_id),
    do: Wallet.invoke(client, "getEndUser", params: %{"endUserId" => end_user_id})

  @doc "Finds an end user by your own customer id (`GET /end-users/by-external/{externalCustomerId}`)."
  @spec get_by_external_id(Wallet.client(), String.t(), String.t() | nil) :: Wallet.result()
  def get_by_external_id(client, external_customer_id, program_id \\ nil),
    do:
      Wallet.invoke(client, "getEndUserByExternalId",
        params: %{"externalCustomerId" => external_customer_id},
        query: %{"programId" => program_id}
      )

  @doc "Freezes an end user (`POST /end-users/{endUserId}/freeze`), optional `reason`. The key is required."
  @spec freeze(Wallet.client(), String.t(), String.t(), Wallet.fields()) :: Wallet.result()
  def freeze(client, end_user_id, key, request \\ %{}),
    do:
      Wallet.invoke(client, "freezeEndUser",
        params: %{"endUserId" => end_user_id},
        body: request,
        idempotency_key: key
      )

  @doc """
  Closes an end user (`POST /end-users/{endUserId}/close`), optional `reason`.
  Every balance must be zero (409 `WALLET_BALANCE_NOT_ZERO`) and nothing may
  be pending (409 `WALLET_ENDUSER_PENDING_OPERATIONS`); pending rewards are
  taken back. The key is required.
  """
  @spec close(Wallet.client(), String.t(), String.t(), Wallet.fields()) :: Wallet.result()
  def close(client, end_user_id, key, request \\ %{}),
    do:
      Wallet.invoke(client, "closeEndUser",
        params: %{"endUserId" => end_user_id},
        body: request,
        idempotency_key: key
      )

  @doc """
  Reopens a CLOSED end user, a returning customer
  (`POST /end-users/{endUserId}/reopen`), optional `reason` and
  `externalCustomerId` (the customer's new number at your business; kept when
  omitted). When another end user has it the gateway answers 409
  `WALLET_ENDUSER_EXISTS`; `Lunixi.Error.details` carries its `endUserId`,
  `status` and `matchedBy`. The key is required.
  """
  @spec reopen(Wallet.client(), String.t(), String.t(), Wallet.fields()) :: Wallet.result()
  def reopen(client, end_user_id, key, request \\ %{}),
    do:
      Wallet.invoke(client, "reopenEndUser",
        params: %{"endUserId" => end_user_id},
        body: request,
        idempotency_key: key
      )

  @doc """
  Balances of the end user's accounts (`GET /end-users/{endUserId}/balances`).
  Every balance row carries `rewardScopes` (`amountMinor`, `categories`,
  `merchantIds`, `storeCodes`, `earliestExpiresAt`): reward money usable only
  on matching payments (part of `rewardSpendableMinor`; empty: usable on every
  payment).
  """
  @spec get_balances(Wallet.client(), String.t()) :: Wallet.result()
  def get_balances(client, end_user_id),
    do: Wallet.invoke(client, "getBalances", params: %{"endUserId" => end_user_id})

  @doc "The end user's KYC level (`GET /end-users/{endUserId}/kyc-level`)."
  @spec get_kyc_level(Wallet.client(), String.t()) :: Wallet.result()
  def get_kyc_level(client, end_user_id),
    do: Wallet.invoke(client, "getKycLevel", params: %{"endUserId" => end_user_id})

  @doc """
  Records the KYC level from your own verification
  (`PUT /end-users/{endUserId}/kyc-level`): `kycLevel`, `sourceRef` (your KYC
  session id) and optional `externalCustomerId`, `programId`, `reason`,
  `effectiveAt`, `expectedCurrentLevel`. The key is required.
  """
  @spec update_kyc_level(Wallet.client(), String.t(), Wallet.fields(), String.t()) ::
          Wallet.result()
  def update_kyc_level(client, end_user_id, request, key),
    do:
      Wallet.invoke(client, "updateKycLevel",
        params: %{"endUserId" => end_user_id},
        body: request,
        idempotency_key: key
      )

  @doc "Limit usage per operation type (`GET /end-users/{endUserId}/limits`). Filters: `operationType`, `currency`."
  @spec get_limits(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def get_limits(client, end_user_id, filters \\ %{}),
    do: Wallet.invoke(client, "getLimits", params: %{"endUserId" => end_user_id}, query: filters)

  @doc "Creates another wallet for the end user (`POST /end-users/{endUserId}/wallets`), optional `name`, `currencies`. The key is required."
  @spec create_wallet(Wallet.client(), String.t(), String.t(), Wallet.fields()) ::
          Wallet.result()
  def create_wallet(client, end_user_id, key, request \\ %{}),
    do:
      Wallet.invoke(client, "createWallet",
        params: %{"endUserId" => end_user_id},
        body: request,
        idempotency_key: key
      )

  # ── Funding cards ───────────────────────────────────────────────────────

  @doc """
  Opens a hosted page where the end user saves a funding card
  (`POST /end-users/{endUserId}/funding-cards/setup`, `wallet:enduser:manage`).
  `buyer` and `billingAddress` are required as on the card top-up (checked
  before sending, `Lunixi.Payment.OrderDetails`); `returnUrl` (https, at most
  2048, no fragment) and `shippingAddress` are optional. The answer:
  `setupId`, `endUserId`, `status`
  (`Lunixi.Wallet.Values.funding_card_setup_statuses/0`), `url`, `expiresAt`
  (30 minutes), `cardId`, `card`, `alreadySaved`, `failureReason`
  (`Lunixi.Wallet.Values.funding_card_failure_reasons/0`), `createdAt`,
  `completedAt`. The result also arrives as `wallet.funding_card.added` /
  `wallet.funding_card.failed`. The key is required.
  """
  @spec start_funding_card_setup(Wallet.client(), String.t(), Wallet.fields(), String.t()) ::
          Wallet.result()
  def start_funding_card_setup(client, end_user_id, request, key) do
    with :ok <- Lunixi.Payment.OrderDetails.validate(request, basket: false),
         do:
           Wallet.invoke(client, "startFundingCardSetup",
             params: %{"endUserId" => end_user_id},
             body: request,
             idempotency_key: key
           )
  end

  @doc "The state of a funding card setup (`GET /end-users/{endUserId}/funding-cards/setups/{setupId}`); the same shape as the start answer."
  @spec get_funding_card_setup(Wallet.client(), String.t(), String.t()) :: Wallet.result()
  def get_funding_card_setup(client, end_user_id, setup_id),
    do:
      Wallet.invoke(client, "getFundingCardSetup",
        params: %{"endUserId" => end_user_id, "setupId" => setup_id}
      )

  @doc """
  The saved funding cards (`GET /end-users/{endUserId}/funding-cards`):
  `%{"items" => [%{"id", "name", "maskedNumber", "lastFour", "expireMonth",
  "expireYear", "brand", "bankName", "createdAt"}], "cardStorageEnabled"}`.
  """
  @spec list_funding_cards(Wallet.client(), String.t()) :: Wallet.result()
  def list_funding_cards(client, end_user_id),
    do: Wallet.invoke(client, "listFundingCards", params: %{"endUserId" => end_user_id})

  @doc "Removes a saved funding card (`DELETE /end-users/{endUserId}/funding-cards/{cardId}`, `wallet:enduser:manage`): `%{\"deleted\" => true}`."
  @spec delete_funding_card(Wallet.client(), String.t(), String.t()) :: Wallet.result()
  def delete_funding_card(client, end_user_id, card_id),
    do:
      Wallet.invoke(client, "deleteFundingCard",
        params: %{"endUserId" => end_user_id, "cardId" => card_id}
      )
end
