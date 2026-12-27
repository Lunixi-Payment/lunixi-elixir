defmodule Lunixi.Wallet.Topups do
  @moduledoc "Card and agent top-ups (`/api/v1/wallet/topups`, `/api/v1/wallet/agent-topups`)."
  alias Lunixi.Payment.OrderDetails
  alias Lunixi.Wallet

  @doc """
  Starts a card top-up: `creditWalletAccountId`, `amount`, `currency`, the
  card holder's `buyer` (with `ip`, the user's browser IP) and
  `billingAddress`, and optional `shippingAddress`, `fundingMerchantId`,
  saved-card fields and `returnUrl`. A missing buyer or billing address field
  returns code `ORDER_DETAILS_REQUIRED` with the paths in `fields` before any
  request (`Lunixi.Payment.OrderDetails`; the gateway answers 400
  `payment.order.field_required` with `details.fields`). Render
  `checkoutFormContent` (or follow `redirectUrl` / `threeDsHtml`); the wallet
  is credited when the payment completes (`wallet.topup.completed`). The key
  is required.

  `paymentMethods` (`Lunixi.Wallet.Values.topup_form_methods/0`, at most 16)
  only narrows the program's top-up form; a method the form does not offer
  is a 400.
  """
  @spec start_card(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def start_card(client, request, key) do
    with :ok <- OrderDetails.validate(request, basket: false),
         do: Wallet.invoke(client, "startCardTopup", body: request, idempotency_key: key)
  end

  @doc "`%{\"operation\", \"history\"}` of a top-up."
  @spec get(Wallet.client(), String.t()) :: Wallet.result()
  def get(client, operation_id),
    do: Wallet.invoke(client, "getTopup", params: %{"operationId" => operation_id})

  @doc """
  Refunds a card top-up to the card: `reason`, `requesterPrincipal`,
  `approverPrincipal`. Four eyes: the approver must differ from the
  requester; binding them to two real people is your approval flow's job.
  """
  @spec refund(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def refund(client, operation_id, request),
    do:
      Wallet.invoke(client, "refundTopup",
        params: %{"operationId" => operation_id},
        body: request
      )

  @doc "Cash top-up through an agent of the program: `agentId`, `creditWalletAccountId`, `amount`, `currency`. The key is required."
  @spec agent(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def agent(client, request, key),
    do: Wallet.invoke(client, "agentTopup", body: request, idempotency_key: key)

  @doc """
  Starts a top-up by open banking, request-to-pay or shopping loan (method)
  (`POST /topups/method`). Body: `method`, `creditWalletAccountId`, `amount`,
  `currency`; optional `returnUrl`, `bankCode`, `iban`, `accountHolderName`,
  `buyer`, `billingAddress`, `shippingAddress`. The key is required.
  """
  @spec start_method(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def start_method(client, request, key),
    do: Wallet.invoke(client, "startMethodTopup", body: request, idempotency_key: key)

  @doc """
  Shopping-loan top-up: starts the customer's verification (a code is sent)
  (`POST /topups/:operationId/loan/verification`). Body: `identityNumber`,
  `birthDate`, `phone`.
  """
  @spec start_loan_verification(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def start_loan_verification(client, operation_id, request),
    do:
      Wallet.invoke(
        client,
        "startLoanTopupVerification",
        params: %{"operationId" => operation_id},
        body: request
      )

  @doc """
  Shopping-loan top-up: the loan offers after the code
  (`POST /topups/:operationId/loan/offers`). Body: `verificationId`, `code`.
  """
  @spec get_loan_offers(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def get_loan_offers(client, operation_id, request),
    do:
      Wallet.invoke(
        client,
        "getLoanTopupOffers",
        params: %{"operationId" => operation_id},
        body: request
      )

  @doc """
  Shopping-loan top-up: starts the chosen offer
  (`POST /topups/:operationId/loan/start`). Body: `offerId`. The key is
  required.
  """
  @spec start_loan(Wallet.client(), String.t(), Wallet.fields(), String.t()) :: Wallet.result()
  def start_loan(client, operation_id, request, key),
    do:
      Wallet.invoke(
        client,
        "startLoanTopupOffer",
        params: %{"operationId" => operation_id},
        body: request,
        idempotency_key: key
      )
end
