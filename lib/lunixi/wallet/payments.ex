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

  Optional `couponCode` and `pointsToUse` (positive integer string) apply a
  coupon and loyalty points at payment; the answer adds `discountTotal`,
  `customerCharge` (taken from the buyer's balance) and `discounts`. The
  business receives the full `amount`.
  """
  @spec request(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def request(client, request, key),
    do: Wallet.invoke(client, "requestPayment", body: request, idempotency_key: key)

  @doc """
  Platform payment (`POST /payments/platform/buy`, key permission
  `wallet:payment:platform`): the buyer pays any business wallet of the
  program, named by the business's own customer id
  (`businessExternalCustomerId`, required). The buyer is
  `buyerExternalCustomerId`, `buyerWalletNo` or `buyerPhone`. Same body as
  `request/3` without `cashierRef` (400); same answer. Approve with
  `approve/4`; with this permission `refund/4` works only on payments started
  here. The key is required.
  """
  @spec platform_buy(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def platform_buy(client, request, key),
    do: Wallet.invoke(client, "requestPlatformPayment", body: request, idempotency_key: key)

  @doc """
  Coupon / points preview at payment (`POST /payments/quote`): coupon
  discount, points used and their value, remaining amount and the most points
  usable. Body: `amount`, `currency` and optional `buyerWalletNo`,
  `buyerPhone`, `couponCode`, `pointsToUse` (omit it to read only
  `maxUsablePoints`). Reserves nothing; fees and tax are not part of it.
  """
  @spec quote(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def quote(client, request), do: Wallet.invoke(client, "quotePaymentDiscount", body: request)

  @doc "Approves a payment request: `buyerEndUserId`, `integrityHash`, `nonce` and optional `otpCode`, `trustedActionToken`. The key is required."
  @spec approve(Wallet.client(), String.t(), Wallet.fields(), String.t()) :: Wallet.result()
  def approve(client, operation_id, request, key),
    do:
      Wallet.invoke(client, "approvePayment",
        params: %{"operationId" => operation_id},
        body: request,
        idempotency_key: key
      )

  @doc "Collects with the payment code the buyer shows: `code`, `amount`, `currency`, `basketItems` and optional `orderRef`, `paymentPurpose`, `locale`, `orderDescription`, `couponCode`. Points are chosen by the customer when creating the code (`pointsToUse` here is refused, 400 `WALLET_POINTS_NOT_ACCEPTED`); the answer carries `discountTotal`, `customerCharge` and `discounts`. The key is required."
  @spec collect(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def collect(client, request, key),
    do: Wallet.invoke(client, "collectByCode", body: request, idempotency_key: key)

  @doc "`%{\"operation\", \"history\"}` of a payment; `operation` carries the basket (`Lunixi.Wallet.Values.basket_detail_fields/0`) and the coupon / points discount (`discountAmount`, `discounts`)."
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
