defmodule Lunixi.Wallet.Transfers do
  @moduledoc """
  Wallet-to-wallet transfers and transfers to an IBAN
  (`/api/v1/wallet/transfers`).

  Quote first to show the fee and send its `feeQuoteToken` back to
  `initiate_*` to hold that fee (`scheduleVersionId` keeps working; a refusal
  because the fee changed: `Lunixi.Wallet.Values.fee_requote_required?/2`); `initiate_*` returns `operationId`,
  `integrityHash`, `nonce` and `otpRequired`; `complete_*` with the same
  `integrityHash` and `nonce` (and `otpCode` when required) commits it.
  Initiate and complete require a key.
  """
  alias Lunixi.Wallet

  @doc "Quotes a wallet-to-wallet transfer: `endUserId`, `sourceWalletAccountId`, `amount`, `currency` and `destinationWalletNo` or `destinationPhone`."
  @spec quote_w2w(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def quote_w2w(client, request), do: Wallet.invoke(client, "quoteW2W", body: request)

  @doc "Starts a wallet-to-wallet transfer (the quote fields plus optional `feeQuoteToken`, `scheduleVersionId`, `otpDestination`, `otpChannel`, `locale`)."
  @spec initiate_w2w(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def initiate_w2w(client, request, key),
    do: Wallet.invoke(client, "initiateW2W", body: request, idempotency_key: key)

  @doc "Commits a wallet-to-wallet transfer: `endUserId`, `integrityHash`, `nonce` and optional `otpCode`, `trustedActionToken`."
  @spec complete_w2w(Wallet.client(), String.t(), Wallet.fields(), String.t()) ::
          Wallet.result()
  def complete_w2w(client, operation_id, request, key),
    do: complete(client, "completeW2W", operation_id, request, key)

  @doc """
  Sends the code of a wallet-to-wallet transfer again: `endUserId` and
  optional `otpDestination` (the first send's), `locale`; no key. Only for a
  transfer started with the merchant API that is still waiting for the code;
  the channel and the destination stay as on the first send. Refused before
  `resendAvailableAt` and after the most sends; the previous code stops
  working. Answer: `operationId`, `otpChannel`, `destinationMasked`,
  `expiresAt`, `resendAvailableAt`.
  """
  @spec resend_w2w_otp(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def resend_w2w_otp(client, operation_id, request),
    do:
      Wallet.invoke(client, "resendW2WOtp",
        params: %{"operationId" => operation_id},
        body: request
      )

  @doc """
  Cancels a wallet-to-wallet transfer: `endUserId`; no key. Only for a
  transfer started with the merchant API that is not completed
  (`INITIALIZED`, `CHALLENGED`); a completed or held one is refused
  (`WALLET_OPERATION_STATE_INVALID`). The transfer becomes `FAILED`
  (`failureCode` `WALLET_TRANSFER_CANCELLED`), the reserved limit is released
  and `wallet.transfer.failed` is sent; no money moves. A repeat returns the
  same answer: `operationId`, `status`, `failureCode`.
  """
  @spec cancel_w2w(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def cancel_w2w(client, operation_id, request),
    do:
      Wallet.invoke(client, "cancelW2W",
        params: %{"operationId" => operation_id},
        body: request
      )

  @doc "Quotes a transfer to an IBAN: `endUserId`, `sourceWalletAccountId`, `beneficiaryName`, `iban`, `amount`, `currency` and optional `bankCode`, `paymentPurpose`."
  @spec quote_w2_iban(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def quote_w2_iban(client, request), do: Wallet.invoke(client, "quoteW2Iban", body: request)

  @doc "Starts a transfer to an IBAN."
  @spec initiate_w2_iban(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def initiate_w2_iban(client, request, key),
    do: Wallet.invoke(client, "initiateW2Iban", body: request, idempotency_key: key)

  @doc "Commits a transfer to an IBAN."
  @spec complete_w2_iban(Wallet.client(), String.t(), Wallet.fields(), String.t()) ::
          Wallet.result()
  def complete_w2_iban(client, operation_id, request, key),
    do: complete(client, "completeW2Iban", operation_id, request, key)

  @doc false
  def complete(client, name, operation_id, request, key) do
    with {:ok, body} <- Wallet.with_operation_id(operation_id, request) do
      Wallet.invoke(client, name,
        params: %{"operationId" => operation_id},
        body: body,
        idempotency_key: key
      )
    end
  end
end
