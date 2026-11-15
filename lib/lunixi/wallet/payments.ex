defmodule Lunixi.Wallet.Payments do
  @moduledoc """
  The end user pays the merchant (`/api/v1/wallet/payments`,
  `/api/v1/wallet/collect`). The creditor is the wallet terminal bound to the
  signing key (403 `WALLET_TERMINAL_*` without one); a `businessAccountId`
  in the body is refused.
  """
  alias Lunixi.Wallet

  @doc """
  Asks the buyer (`buyerWalletNo` or `buyerPhone`) to pay: `amount`,
  `currency`, `paymentPurpose` and optional `orderRef`, `cashierRef`,
  `otpDestination`, `otpChannel`, `locale`. Approve with `approve/4`. The key
  is required.
  """
  @spec request(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def request(client, request, key),
    do: Wallet.invoke(client, "requestPayment", body: request, idempotency_key: key)

  @doc "Approves a payment request: `buyerEndUserId`, `integrityHash`, `nonce` and optional `otpCode`, `trustedActionToken`. The key is required."
  @spec approve(Wallet.client(), String.t(), Wallet.fields(), String.t()) :: Wallet.result()
  def approve(client, operation_id, request, key),
    do:
      Wallet.invoke(client, "approvePayment",
        params: %{"operationId" => operation_id},
        body: request,
        idempotency_key: key
      )

  @doc "Collects with the payment code the buyer shows: `code`, `amount`, `currency` and optional `orderRef`, `paymentPurpose`, `locale`. The key is required."
  @spec collect(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def collect(client, request, key),
    do: Wallet.invoke(client, "collectByCode", body: request, idempotency_key: key)

  @doc "`%{\"operation\", \"history\"}` of a payment."
  @spec get(Wallet.client(), String.t()) :: Wallet.result()
  def get(client, operation_id),
    do: Wallet.invoke(client, "getPayment", params: %{"operationId" => operation_id})

  @doc "The commission of a business account."
  @spec get_commission(Wallet.client(), String.t()) :: Wallet.result()
  def get_commission(client, business_account_id),
    do:
      Wallet.invoke(client, "getBusinessCommission",
        params: %{"businessAccountId" => business_account_id}
      )
end
