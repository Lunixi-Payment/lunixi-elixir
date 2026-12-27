defmodule Lunixi.Wallet.PortalValues do
  @moduledoc """
  Wallet portal route table (`/api/portal/v1/wallet/me/*` and
  `/api/portal/v1/wallet/auth/email-change`), the customer's own routes called
  by your server with a merchant-vouched customer session
  (`Lunixi.Wallet.Portal`).

  `routes/0` has the shape of `Lunixi.Wallet.Values.routes/0` (the Node SDK's
  `WALLET_PORTAL_ROUTES`). `idempotency_key: true` means the SDK requires one
  (the gateway passes it through on these money routes and the step-up and
  e-mail change starts refuse to run without it); `idempotency_key_optional`
  takes one when given. No route takes an end-user id or an OTP channel.
  `rules/1` holds the per-field checks, `key_pattern/1` the key format a
  route checks and `pass_through/1` the body objects the gateway validates
  (sent as given).
  """

  @base "/api/portal/v1/wallet"
  @transfer_optional ~w(easyAddressResolutionId destinationWalletNo destinationPhone paymentPurpose)

  @routes %{
    "getMe" => %{method: "GET", path: @base <> "/me", idempotency_key: false},
    "getBalances" => %{method: "GET", path: @base <> "/me/balances", idempotency_key: false},
    "listWallets" => %{method: "GET", path: @base <> "/me/wallets", idempotency_key: false},
    "getLimits" => %{
      method: "GET",
      path: @base <> "/me/limits",
      idempotency_key: false,
      query: ~w(operationType currency)
    },
    "getKycLevel" => %{method: "GET", path: @base <> "/me/kyc-level", idempotency_key: false},
    "listOperations" => %{
      method: "GET",
      path: @base <> "/me/operations",
      idempotency_key: false,
      query:
        ~w(operationType createdFrom createdTo search statuses walletAccountId status limit cursor)
    },
    "getOperation" => %{
      method: "GET",
      path: @base <> "/me/operations/:operationId",
      idempotency_key: false
    },
    "getOperationReceipt" => %{
      method: "GET",
      path: @base <> "/me/operations/:operationId/receipt",
      idempotency_key: false
    },
    "startCardTopup" => %{
      method: "POST",
      path: @base <> "/me/topups/card",
      idempotency_key: true,
      required: ~w(creditWalletAccountId amount currency),
      optional: ~w(fundingCardId returnUrl buyer billingAddress shippingAddress)
    },
    "getTopup" => %{
      method: "GET",
      path: @base <> "/me/topups/:operationId",
      idempotency_key: false
    },
    "quoteW2W" => %{
      method: "POST",
      path: @base <> "/me/transfers/w2w/quote",
      idempotency_key: false,
      required: ~w(sourceWalletAccountId amount currency),
      optional: @transfer_optional
    },
    "initiateW2W" => %{
      method: "POST",
      path: @base <> "/me/transfers/w2w",
      idempotency_key: true,
      required: ~w(sourceWalletAccountId amount currency),
      optional: @transfer_optional ++ ~w(scheduleVersionId feeQuoteToken locale)
    },
    "completeW2W" => %{
      method: "POST",
      path: @base <> "/me/transfers/w2w/:operationId/complete",
      idempotency_key: true,
      required: ~w(integrityHash nonce),
      optional: ~w(otpCode trustedActionToken)
    },
    "startOperationStepUp" => %{
      method: "POST",
      path: @base <> "/me/operations/:operationId/step-up",
      idempotency_key: true,
      required: ~w(password),
      optional: ~w(locale)
    },
    "verifyOperationStepUp" => %{
      method: "POST",
      path: @base <> "/me/operations/:operationId/step-up/verify",
      idempotency_key: false,
      required: ~w(challengeId code)
    },
    "payQr" => %{
      method: "POST",
      path: @base <> "/me/qr/pay",
      idempotency_key: true,
      required: ~w(payload sourceWalletAccountId),
      optional: ~w(amount locale priceQuoteId)
    },
    # Instant discount of a dynamic merchant QR before paying: the quoteId goes
    # to payQr as priceQuoteId. No key.
    "priceQrPay" => %{
      method: "POST",
      path: @base <> "/me/qr/pay/price",
      idempotency_key: false,
      required: ~w(payload sourceWalletAccountId)
    },
    "completeQrPay" => %{
      method: "POST",
      path: @base <> "/me/qr/pay/:qrId/complete",
      idempotency_key: true,
      required: ~w(operationId integrityHash nonce),
      optional: ~w(otpCode trustedActionToken)
    },
    "mintPaymentCode" => %{
      method: "POST",
      path: @base <> "/me/payment-code",
      idempotency_key: false,
      required: ~w(currency)
    },
    "revokePaymentCode" => %{
      method: "DELETE",
      path: @base <> "/me/payment-code",
      idempotency_key: false
    },
    "listLoyaltyPrograms" => %{
      method: "GET",
      path: @base <> "/me/loyalty/programs",
      idempotency_key: false
    },
    "getLoyaltyBalance" => %{
      method: "GET",
      path: @base <> "/me/loyalty/balance",
      idempotency_key: false,
      query: ~w(loyaltyProgramId lotLimit),
      required_query: ~w(loyaltyProgramId)
    },
    "getLoyaltyHistory" => %{
      method: "GET",
      path: @base <> "/me/loyalty/history",
      idempotency_key: false,
      query: ~w(loyaltyProgramId limit),
      required_query: ~w(loyaltyProgramId)
    },
    # The idempotency key travels in the body (idempotencyKey), not as a header.
    "redeemLoyaltyPoints" => %{
      method: "POST",
      path: @base <> "/me/loyalty/redeem",
      idempotency_key: false,
      required: ~w(loyaltyProgramId walletAccountId points idempotencyKey)
    },
    "getCashback" => %{
      method: "GET",
      path: @base <> "/me/cashback",
      idempotency_key: false,
      query: ~w(limit)
    },
    "getTier" => %{method: "GET", path: @base <> "/me/tier", idempotency_key: false},
    "startPhoneVerification" => %{
      method: "POST",
      path: @base <> "/me/phone-verification/start",
      idempotency_key: false,
      idempotency_key_optional: true,
      optional: ~w(locale)
    },
    "completePhoneVerification" => %{
      method: "POST",
      path: @base <> "/me/phone-verification/complete",
      idempotency_key: false,
      required: ~w(challengeId code)
    },
    # Wallet e-mail change: wallet password + a code to the current address + a
    # code to the new address; completion answers reauthRequired: true.
    "startEmailChange" => %{
      method: "POST",
      path: @base <> "/auth/email-change",
      idempotency_key: true,
      required: ~w(newEmail password),
      optional: ~w(locale)
    },
    "getEmailChange" => %{
      method: "GET",
      path: @base <> "/auth/email-change/:changeId",
      idempotency_key: false
    },
    "resendEmailChange" => %{
      method: "POST",
      path: @base <> "/auth/email-change/:changeId/resend",
      idempotency_key: false,
      optional: ~w(locale)
    },
    "verifyCurrentEmailChange" => %{
      method: "POST",
      path: @base <> "/auth/email-change/:changeId/current",
      idempotency_key: false,
      required: ~w(code),
      optional: ~w(locale)
    },
    "completeEmailChange" => %{
      method: "POST",
      path: @base <> "/auth/email-change/:changeId/complete",
      idempotency_key: false,
      required: ~w(code),
      optional: ~w(locale)
    }
  }

  @doc "Every portal route by name."
  @spec routes() :: %{String.t() => map()}
  def routes, do: @routes

  @doc "One route of `routes/0`."
  @spec route(String.t()) :: map()
  def route(name), do: Map.fetch!(@routes, name)

  @doc "Body fields that carry a minor-unit amount string."
  @spec amount_fields() :: [String.t()]
  def amount_fields, do: ~w(amount)

  @doc "Body objects the gateway validates itself (sent as given)."
  @spec pass_through(String.t()) :: [String.t()]
  def pass_through("startCardTopup"), do: ~w(buyer billingAddress shippingAddress)
  def pass_through(_name), do: []

  @doc """
  The `Idempotency-Key` format of a route when the gateway checks it: the
  step-up start 8–100 of `[A-Za-z0-9_-]`, the phone verification and e-mail
  change starts 16–64 of `[A-Za-z0-9_-]`; `nil` otherwise (1–128 printable
  characters).
  """
  @spec key_pattern(String.t()) :: Regex.t() | nil
  def key_pattern("startOperationStepUp"), do: ~r/\A[A-Za-z0-9_-]{8,100}\z/
  def key_pattern("startPhoneVerification"), do: ~r/\A[A-Za-z0-9_-]{16,64}\z/
  def key_pattern("startEmailChange"), do: ~r/\A[A-Za-z0-9_-]{16,64}\z/
  def key_pattern(_name), do: nil

  @doc """
  Per-field checks of a portal route (body and query): `pattern`, `min` /
  `max` (UTF-16 code units), `int` (`%{min:, max:}`, sent as an integer),
  `list` (`%{max:, pattern:}`, a list or comma-separated text, sent
  comma-separated), `email` (an e-mail address).
  """
  @spec rules(String.t()) :: %{String.t() => map()}
  def rules(name) do
    uuid = %{pattern: Lunixi.Wallet.Values.uuid_pattern()}
    currency = %{pattern: ~r/\A[A-Za-z]{3,8}\z/}
    locale8 = %{max: 8}
    code6 = %{pattern: ~r/\A\d{6,10}\z/}
    password = %{min: 1, max: 256}
    date = %{pattern: ~r/\A\d{4}-\d{2}-\d{2}(?:T[\d:.]+(?:Z|[+-]\d{2}:\d{2})?)?\z/}

    transfer = %{
      "easyAddressResolutionId" => uuid,
      "sourceWalletAccountId" => uuid,
      "destinationWalletNo" => %{pattern: ~r/\A\d{10}\z/},
      "destinationPhone" => %{pattern: ~r/\A[+0-9 ()-]{8,20}\z/},
      "currency" => currency,
      "paymentPurpose" => %{max: 64},
      "scheduleVersionId" => %{max: 64},
      "feeQuoteToken" => %{max: 2048},
      "locale" => locale8
    }

    case name do
      "getLimits" ->
        %{"operationType" => %{pattern: ~r/\A[A-Za-z0-9_]{1,32}\z/}, "currency" => currency}

      "listOperations" ->
        %{
          "operationType" => %{pattern: ~r/\A[A-Z0-9_]{3,64}\z/},
          "createdFrom" => date,
          "createdTo" => date,
          "search" => %{max: 140},
          "statuses" => %{list: %{max: 12, pattern: ~r/\A[A-Z_]{3,24}\z/}},
          "walletAccountId" => uuid,
          "status" => %{pattern: ~r/\A[A-Z_]{3,24}\z/},
          "limit" => %{int: %{min: 1, max: 100}},
          "cursor" => %{max: 512}
        }

      "startCardTopup" ->
        %{
          "creditWalletAccountId" => uuid,
          "currency" => currency,
          "fundingCardId" => uuid,
          "returnUrl" => %{max: 2048}
        }

      name when name in ["quoteW2W", "initiateW2W"] ->
        transfer

      "completeW2W" ->
        %{
          "integrityHash" => %{max: 128},
          "nonce" => %{max: 64},
          "otpCode" => %{max: 16},
          "trustedActionToken" => %{max: 2048}
        }

      "startOperationStepUp" ->
        %{"password" => password, "locale" => locale8}

      "verifyOperationStepUp" ->
        %{"challengeId" => uuid, "code" => code6}

      "payQr" ->
        %{
          "payload" => %{max: 2048},
          "sourceWalletAccountId" => uuid,
          "locale" => locale8,
          "priceQuoteId" => %{max: 128}
        }

      "priceQrPay" ->
        %{"payload" => %{max: 2048}, "sourceWalletAccountId" => uuid}

      "completeQrPay" ->
        %{
          "operationId" => uuid,
          "integrityHash" => %{max: 256},
          "nonce" => %{max: 128},
          "otpCode" => %{max: 16},
          "trustedActionToken" => %{max: 2048}
        }

      "mintPaymentCode" ->
        %{"currency" => currency}

      "getLoyaltyBalance" ->
        %{"loyaltyProgramId" => uuid, "lotLimit" => %{int: %{min: 1, max: 500}}}

      "getLoyaltyHistory" ->
        %{"loyaltyProgramId" => uuid, "limit" => %{int: %{min: 1, max: 200}}}

      "redeemLoyaltyPoints" ->
        %{
          "loyaltyProgramId" => uuid,
          "walletAccountId" => uuid,
          "points" => %{pattern: ~r/\A\d{1,19}\z/},
          "idempotencyKey" => %{min: 8, max: 128}
        }

      "getCashback" ->
        %{"limit" => %{int: %{min: 1}}}

      "startPhoneVerification" ->
        %{"locale" => %{pattern: Lunixi.Wallet.Values.locale_pattern()}}

      "completePhoneVerification" ->
        %{
          "challengeId" => uuid,
          "code" => %{pattern: Lunixi.Wallet.Values.session_code_pattern()}
        }

      "startEmailChange" ->
        %{"newEmail" => %{email: true, max: 160}, "password" => password, "locale" => locale8}

      "resendEmailChange" ->
        %{"locale" => locale8}

      name when name in ["verifyCurrentEmailChange", "completeEmailChange"] ->
        %{"code" => code6, "locale" => locale8}

      _ ->
        %{}
    end
  end
end
