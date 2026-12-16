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
  `currency`, `paymentPurpose`, `basketItems` and optional `orderRef`,
  `cashierRef`, `otpDestination`, `otpChannel`, `locale`, `orderDescription`.
  Approve with `approve/4`. The key is required.

  `basketItems` is what the buyer pays for, line by line (1-200 items, see
  `Lunixi.Wallet.Values.basket_item_required/0` and `basket_item_optional/0`);
  the item prices add up to `amount`. `orderDescription` (at most 140
  characters) is the order title the buyer sees.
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

  @doc "Collects with the payment code the buyer shows: `code`, `amount`, `currency`, `basketItems` and optional `orderRef`, `paymentPurpose`, `locale`, `orderDescription`. The key is required."
  @spec collect(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def collect(client, request, key),
    do: Wallet.invoke(client, "collectByCode", body: request, idempotency_key: key)

  @doc "`%{\"operation\", \"history\"}` of a payment; `operation` carries the basket (`Lunixi.Wallet.Values.basket_detail_fields/0`)."
  @spec get(Wallet.client(), String.t()) :: Wallet.result()
  def get(client, operation_id),
    do: Wallet.invoke(client, "getPayment", params: %{"operationId" => operation_id})

  @doc "Refunds a completed payment in full or in part. Without `amount` and `items` the remaining amount is refunded; `items` (`lineNo`, `amount?`, `quantity?`) names the returned basket lines. The payment becomes `REVERSED` with the last refund; `currency` and `orderRef` are optional checks. The key is required and is the refund's identity: retry a timeout or 5xx with the same key; a new key is a new refund."
  @spec refund(Wallet.client(), String.t(), Wallet.fields(), String.t()) :: Wallet.result()
  def refund(client, operation_id, request, key),
    do:
      Wallet.invoke(client, "refundPayment",
        params: %{"operationId" => operation_id},
        body: request,
        idempotency_key: key
      )

  @doc "The commission of a business account."
  @spec get_commission(Wallet.client(), String.t()) :: Wallet.result()
  def get_commission(client, business_account_id),
    do:
      Wallet.invoke(client, "getBusinessCommission",
        params: %{"businessAccountId" => business_account_id}
      )
end
