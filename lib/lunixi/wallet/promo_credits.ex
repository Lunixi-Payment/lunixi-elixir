defmodule Lunixi.Wallet.PromoCredits do
  @moduledoc """
  Promo credit: grant a campaign credit to an end user, list and reverse it
  (`/api/v1/wallet`).
  """
  alias Lunixi.Wallet

  @doc """
  Grants promo credit to an end user from a campaign budget. The same
  externalRef never grants twice (`POST /promo-credits`). Body: `programId`,
  `campaignId`, `endUserId`, `amountMinor`, `reasonCode`, `externalRef`;
  optional `reasonText`. The key is required.
  """
  @spec grant(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def grant(client, request, key),
    do: Wallet.invoke(client, "grantPromoCredit", body: request, idempotency_key: key)

  @doc """
  Promo credits (`GET /promo-credits`). Filters: `campaignId`, `endUserId`,
  `status`, `limit`.
  """
  @spec list(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list(client, filters \\ %{}), do: Wallet.page(client, "listPromoCredits", query: filters)

  @doc """
  Reverses a promo credit (`POST /promo-credits/:promoCreditId/reverse`).
  Optional: `reason`.
  """
  @spec reverse(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def reverse(client, promo_credit_id, request \\ %{}),
    do:
      Wallet.invoke(
        client,
        "reversePromoCredit",
        params: %{"promoCreditId" => promo_credit_id},
        body: request
      )
end
