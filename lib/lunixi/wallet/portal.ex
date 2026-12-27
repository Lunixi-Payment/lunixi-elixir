defmodule Lunixi.Wallet.Portal do
  @moduledoc """
  Wallet portal for one customer: the customer's own routes
  (`/api/portal/v1/wallet/me/*` and `/api/portal/v1/wallet/auth/email-change`)
  with the merchant-vouched session stored under `customer_key`.

      {:ok, portal} =
        Lunixi.Wallet.Portal.new(MyApp.Lunixi, "\#{program_id}:\#{customer_id}",
          {MyApp.WalletTokenStore, []}, end_user_ip: remote_ip)

      {:ok, _} = Lunixi.Wallet.Portal.save_session(portal, tokens)
      {:ok, balances} = Lunixi.Wallet.Portal.get_balances(portal)

  Every call sends `Authorization: Bearer <accessToken>` and the Ed25519
  signature of the client's key; the merchant access token is never sent.
  `end_user_ip:` is sent as `X-Lunixi-End-User-Ip` on every call. The access
  token is refreshed when it expires within `refresh_skew_seconds` (default
  30) or when the gateway answers 401 `AUTH_CUSTOMER_SESSION_INVALID` (the
  request is then sent once more with the new token), one refresh at a time
  per customer for every portal of the same client; a 409
  `AUTH_REFRESH_IN_PROGRESS` waits for the other process (250 / 500 / 1000 /
  1500 ms) instead of sending the refresh token again.

  Bodies are taken whole and checked against
  `Lunixi.Wallet.PortalValues.routes/0`: an unknown field (`otpChannel`,
  `channel` …) is `WALLET_PORTAL_FIELD`, a refused value `WALLET_PORTAL_VALUE`
  (the field in `fields`), a key on a route that takes none
  `IDEMPOTENCY_KEY_NOT_ACCEPTED`. Amounts are minor-unit strings.

  Errors: `:wallet_customer_session_expired` / `:wallet_customer_refresh_reused`
  (`session_ended: true`: the stored record is deleted; start a new session),
  `:wallet_customer_session_binding` (signed with another key; the record is
  kept), otherwise `:api`. A failing token store is `:token_store`.

  Money moves in two steps as on the merchant API: `initiate_w2w/3` /
  `pay_qr/3` return `operationId`, `integrityHash`, `nonce`, `otpRequired`,
  `stepUpRequired`; when a step-up is required, `start_operation_step_up/4`
  (wallet password) sends a code bound to the operation and
  `verify_operation_step_up/4` returns the single-use `trustedActionToken` for
  `complete_w2w/4` / `complete_qr_pay/4`.
  """

  alias Lunixi.{Client, Error, Response, Routes, Wallet}
  alias Lunixi.Wallet.{CustomerTokens, PortalValues, Rules}

  @enforce_keys [:client, :customer_key, :token_store]
  defstruct [:client, :customer_key, :token_store, refresh_skew_seconds: 30, end_user_ip: nil]

  @type t :: %__MODULE__{
          client: GenServer.server(),
          customer_key: String.t(),
          token_store: module() | {module(), term()},
          refresh_skew_seconds: 0..600,
          end_user_ip: String.t() | nil
        }

  @methods %{"GET" => :get, "POST" => :post, "DELETE" => :delete}

  @doc """
  A portal for `customer_key` (1–512 characters, for example
  `"\#{program_id}:\#{external_customer_id}"`) whose tokens live in
  `token_store` (`Lunixi.Wallet.CustomerTokenStore`). Options:
  `refresh_skew_seconds` (0–600, default 30), `end_user_ip` (IPv4 or IPv6).
  """
  @spec new(Wallet.client(), String.t(), module() | {module(), term()}, keyword()) ::
          {:ok, t()} | {:error, Error.t()}
  def new(client, customer_key, token_store, opts \\ []) do
    skew = Keyword.get(opts, :refresh_skew_seconds, 30)

    cond do
      not is_binary(customer_key) or String.trim(customer_key) == "" or
          String.length(customer_key) > 512 ->
        Error.invalid("CUSTOMER_KEY")

      not CustomerTokens.valid_store?(token_store) ->
        Error.invalid("TOKEN_STORE")

      not (is_integer(skew) and skew in 0..600) ->
        Error.invalid("REFRESH_SKEW_SECONDS")

      true ->
        with {:ok, ip} <- Rules.end_user_ip(Keyword.get(opts, :end_user_ip)) do
          {:ok,
           %__MODULE__{
             client: client,
             customer_key: customer_key,
             token_store: token_store,
             refresh_skew_seconds: skew,
             end_user_ip: ip
           }}
        end
    end
  end

  # ── Session record ──────────────────────────────────────────────────────

  @doc """
  Stores the answer of `Lunixi.Wallet.CustomerSessions.complete/4` (or of a
  refresh you made yourself). Returns `%{"sessionId", "expiresAt",
  "refreshExpiresAt"}` (epoch seconds).
  """
  @spec save_session(t(), map()) :: {:ok, map()} | {:error, Error.t()}
  def save_session(%__MODULE__{} = portal, issued) do
    with {:ok, record} <- CustomerTokens.session_record(issued, nil, CustomerTokens.now()),
         :ok <- CustomerTokens.store_set(portal.token_store, portal.customer_key, record) do
      {:ok, Map.take(record, ~w(sessionId expiresAt refreshExpiresAt))}
    end
  end

  @doc "`{:ok, true}` when a session is stored whose refresh token has not expired."
  @spec has_session?(t()) :: {:ok, boolean()} | {:error, Error.t()}
  def has_session?(%__MODULE__{} = portal) do
    with {:ok, record} <- CustomerTokens.store_get(portal.token_store, portal.customer_key) do
      {:ok,
       is_map(record) and is_integer(record["refreshExpiresAt"]) and
         record["refreshExpiresAt"] > CustomerTokens.now()}
    end
  end

  @doc """
  Deletes the stored tokens (your logout). Nothing is revoked at the gateway;
  revoke the installation with `Lunixi.Wallet.CustomerSessions.revoke/3`.
  """
  @spec forget_session(t()) :: :ok | {:error, Error.t()}
  def forget_session(%__MODULE__{} = portal),
    do: CustomerTokens.store_delete(portal.token_store, portal.customer_key)

  # ── Account ─────────────────────────────────────────────────────────────

  @doc "Identity, program and wallet provisioning state (`GET /me`)."
  def get_me(portal), do: data(portal, "getMe", [])
  @doc "Balances (`GET /me/balances`)."
  def get_balances(portal), do: data(portal, "getBalances", [])
  @doc "Wallets and accounts (`GET /me/wallets`)."
  def list_wallets(portal), do: data(portal, "listWallets", [])
  @doc "Limit usage (`GET /me/limits`): `operationType`, `currency`."
  def get_limits(portal, filters \\ %{}), do: data(portal, "getLimits", query: filters)
  @doc "Current and effective KYC level (`GET /me/kyc-level`)."
  def get_kyc_level(portal), do: data(portal, "getKycLevel", [])

  # ── Operations ──────────────────────────────────────────────────────────

  @doc """
  Operations (`GET /me/operations`): `operationType`, `createdFrom`,
  `createdTo`, `search`, `statuses` (a list or comma-separated text),
  `walletAccountId`, `status`, `limit` (1–100), `cursor`.
  """
  @spec list_operations(t(), Wallet.fields()) :: Wallet.page()
  def list_operations(portal, filters \\ %{}),
    do: portal |> send_route("listOperations", query: filters) |> Routes.page(:wallet)

  @doc "Every operation of `list_operations/2` (a lazy `Stream`; a failed page raises its error)."
  @spec iterate_operations(t(), Wallet.fields()) :: Enumerable.t()
  def iterate_operations(portal, filters \\ %{}),
    do: Routes.stream(&list_operations(portal, &1), filters, "WALLET_PORTAL_FILTER")

  @doc "One operation (`GET /me/operations/{operationId}`)."
  def get_operation(portal, operation_id),
    do: data(portal, "getOperation", params: %{"operationId" => operation_id})

  @doc "The operation's receipt (`GET /me/operations/{operationId}/receipt`)."
  def get_operation_receipt(portal, operation_id),
    do: data(portal, "getOperationReceipt", params: %{"operationId" => operation_id})

  # ── Top-up ──────────────────────────────────────────────────────────────

  @doc """
  Card top-up into one of the customer's accounts (`POST /me/topups/card`):
  `creditWalletAccountId`, `amount`, `currency` and optional `fundingCardId`,
  `returnUrl`, `buyer`, `billingAddress`, `shippingAddress`. The key is required.
  """
  def start_card_topup(portal, request, key),
    do: data(portal, "startCardTopup", body: request, idempotency_key: key)

  @doc "One top-up (`GET /me/topups/{operationId}`)."
  def get_topup(portal, operation_id),
    do: data(portal, "getTopup", params: %{"operationId" => operation_id})

  # ── Wallet-to-wallet transfer ───────────────────────────────────────────

  @doc "Fee quote (`POST /me/transfers/w2w/quote`)."
  def quote_w2w(portal, request), do: data(portal, "quoteW2W", body: request)

  @doc "Starts a transfer (`POST /me/transfers/w2w`). The key is required."
  def initiate_w2w(portal, request, key),
    do: data(portal, "initiateW2W", body: request, idempotency_key: key)

  @doc "Completes it (`POST /me/transfers/w2w/{operationId}/complete`): `integrityHash`, `nonce`, `otpCode` and/or `trustedActionToken`. The key is required."
  def complete_w2w(portal, operation_id, request, key),
    do:
      data(portal, "completeW2W",
        params: %{"operationId" => operation_id},
        body: request,
        idempotency_key: key
      )

  # ── Step-up (wallet password + operation code) ─────────────────────────

  @doc """
  Checks the wallet password and sends a code bound to the operation
  (`POST /me/operations/{operationId}/step-up`): `password`, optional
  `locale`. The key (8–100 of `[A-Za-z0-9_-]`) is required.
  """
  def start_operation_step_up(portal, operation_id, request, key \\ nil),
    do:
      data(portal, "startOperationStepUp",
        params: %{"operationId" => operation_id},
        body: request,
        idempotency_key: key
      )

  @doc """
  `challengeId` and `code` (6–10 digits) → `operationId`,
  `trustedActionToken`, `expiresAt` (`POST
  /me/operations/{operationId}/step-up/verify`). The route takes no key.
  """
  def verify_operation_step_up(portal, operation_id, request, key \\ nil),
    do:
      data(portal, "verifyOperationStepUp",
        params: %{"operationId" => operation_id},
        body: request,
        idempotency_key: key
      )

  # ── QR payment ──────────────────────────────────────────────────────────

  @doc "Pays a scanned QR (`POST /me/qr/pay`): `payload`, `sourceWalletAccountId`, `amount` (static QR only), `locale`, `priceQuoteId` (the `quoteId` of `price_qr_pay/2`, at most 128). The key is required."
  def pay_qr(portal, request, key), do: data(portal, "payQr", body: request, idempotency_key: key)

  @doc """
  Instant discount of a dynamic merchant QR before paying
  (`POST /me/qr/pay/price`, no key): `payload`, `sourceWalletAccountId`. The
  answer: `quoteId` (`nil` without an INSTANT campaign), `currency`,
  `amount`, `discountTotal`, `payableAmount`, `expiresAt`, `discounts`. Pass
  `quoteId` to `pay_qr/3` as `priceQuoteId`.
  """
  def price_qr_pay(portal, request), do: data(portal, "priceQrPay", body: request)

  @doc "Completes it (`POST /me/qr/pay/{qrId}/complete`): `operationId`, `integrityHash`, `nonce`, `otpCode` and/or `trustedActionToken`. The key is required."
  def complete_qr_pay(portal, qr_id, request, key),
    do:
      data(portal, "completeQrPay",
        params: %{"qrId" => qr_id},
        body: request,
        idempotency_key: key
      )

  # ── Payment code ────────────────────────────────────────────────────────

  @doc "Mints the code shown at the till (`POST /me/payment-code`); the plain code is only in this answer."
  def mint_payment_code(portal, currency),
    do: data(portal, "mintPaymentCode", body: %{"currency" => currency})

  @doc "Revokes it (`DELETE /me/payment-code`)."
  def revoke_payment_code(portal), do: data(portal, "revokePaymentCode", [])

  # ── Loyalty, cashback, tier ─────────────────────────────────────────────

  @doc "Loyalty programs (`GET /me/loyalty/programs`)."
  def list_loyalty_programs(portal), do: data(portal, "listLoyaltyPrograms", [])

  @doc "Points balance (`GET /me/loyalty/balance`): `loyaltyProgramId`, `lotLimit` (1–500)."
  def get_loyalty_balance(portal, filters), do: data(portal, "getLoyaltyBalance", query: filters)

  @doc "Points history (`GET /me/loyalty/history`): `loyaltyProgramId`, `limit` (1–200)."
  def get_loyalty_history(portal, filters), do: data(portal, "getLoyaltyHistory", query: filters)

  @doc """
  Redeems points into a wallet account (`POST /me/loyalty/redeem`):
  `loyaltyProgramId`, `walletAccountId`, `points`; the key (8–128
  characters) travels in the body as `idempotencyKey`.
  """
  def redeem_loyalty_points(portal, request, key) do
    with true <-
           (is_binary(key) and String.trim(key) != "") ||
             Error.invalid("IDEMPOTENCY_KEY_REQUIRED"),
         {:ok, body} <-
           Routes.checked(fn -> Routes.fields(request || %{}, "WALLET_PORTAL_REQUEST") end),
         true <- is_nil(body["idempotencyKey"]) || Error.invalid("IDEMPOTENCY_KEY_IN_BODY") do
      data(portal, "redeemLoyaltyPoints", body: Map.put(body, "idempotencyKey", String.trim(key)))
    end
  end

  @doc "Cashback (`GET /me/cashback`): `limit`."
  def get_cashback(portal, filters \\ %{}), do: data(portal, "getCashback", query: filters)

  @doc "Tier (`GET /me/tier`)."
  def get_tier(portal), do: data(portal, "getTier", [])

  # ── Phone verification (SMS) ────────────────────────────────────────────

  @doc """
  Sends a code by SMS to the identity's phone (`POST
  /me/phone-verification/start`): optional `locale` (an empty body is sent as
  `{}`). The optional key is 16–64 of `[A-Za-z0-9_-]`.
  """
  def start_phone_verification(portal, request \\ %{}, key \\ nil),
    do: data(portal, "startPhoneVerification", body: request, idempotency_key: key)

  @doc "`challengeId` and `code` → `phoneVerified: true` (`POST /me/phone-verification/complete`). The route takes no key."
  def complete_phone_verification(portal, request, key \\ nil),
    do: data(portal, "completePhoneVerification", body: request, idempotency_key: key)

  # ── Wallet e-mail change ────────────────────────────────────────────────

  @doc """
  Starts a wallet e-mail change (`POST /auth/email-change`): `newEmail`,
  `password`, optional `locale`. The key (16–64 of `[A-Za-z0-9_-]`) is
  required. A code goes to the current address.
  """
  def start_email_change(portal, request, key),
    do: data(portal, "startEmailChange", body: request, idempotency_key: key)

  @doc "The change request (`GET /auth/email-change/{changeId}`): `changeId`, `phase`, masks."
  def get_email_change(portal, change_id),
    do: data(portal, "getEmailChange", params: %{"changeId" => change_id})

  @doc "A new code to the address of the current phase (`POST /auth/email-change/{changeId}/resend`): optional `locale`."
  def resend_email_change(portal, change_id, request \\ %{}, key \\ nil),
    do:
      data(portal, "resendEmailChange",
        params: %{"changeId" => change_id},
        body: request,
        idempotency_key: key
      )

  @doc "The code sent to the current address (`POST /auth/email-change/{changeId}/current`): `code` (6–10 digits), optional `locale`."
  def verify_current_email_change(portal, change_id, request, key \\ nil),
    do:
      data(portal, "verifyCurrentEmailChange",
        params: %{"changeId" => change_id},
        body: request,
        idempotency_key: key
      )

  @doc """
  The code sent to the new address (`POST
  /auth/email-change/{changeId}/complete`): `code`, optional `locale`. On
  success (`phase: COMPLETED`, `reauthRequired: true`) the platform ends the
  customer's sessions: the stored record is deleted and the customer signs in
  again.
  """
  def complete_email_change(portal, change_id, request, key \\ nil) do
    result =
      data(portal, "completeEmailChange",
        params: %{"changeId" => change_id},
        body: request,
        idempotency_key: key
      )

    case result do
      {:ok, %{"reauthRequired" => true}} ->
        with :ok <- CustomerTokens.store_delete(portal.token_store, portal.customer_key),
             do: result

      _ ->
        result
    end
  end

  # ── Plumbing ────────────────────────────────────────────────────────────

  defp data(portal, name, opts), do: portal |> send_route(name, opts) |> Routes.data()

  # One portal route with the customer's bearer token and the client's
  # signature. A 401 AUTH_CUSTOMER_SESSION_INVALID refreshes once and re-sends;
  # a fresh token refused too ends the session (the record is deleted).
  defp send_route(%__MODULE__{} = portal, name, opts) do
    spec = %{
      prefix: "WALLET_PORTAL",
      rules: PortalValues.rules(name),
      key_pattern: PortalValues.key_pattern(name),
      amount_fields: PortalValues.amount_fields(),
      pass_through: PortalValues.pass_through(name)
    }

    with {:ok, built} <- Rules.build(name, PortalValues.route(name), opts, spec),
         {:ok, token} <-
           CustomerTokens.access_token(
             portal.client,
             portal.token_store,
             portal.customer_key,
             portal.refresh_skew_seconds
           ) do
      attempt(portal, built, token, 0)
    end
  end

  defp attempt(portal, built, token, tries) do
    options =
      [
        query: built.query,
        body: built.body,
        idempotency_key: built.key,
        bearer: token,
        end_user_ip: portal.end_user_ip
      ]
      |> Enum.reject(fn {_, value} -> is_nil(value) end)

    case Client.answer(portal.client, Map.fetch!(@methods, built.method), built.path, options) do
      {:ok, %Response{status: status} = response} when status in 200..299 ->
        {:ok, response}

      {:ok, %Response{} = response} ->
        expired = response.status == 401 and code(response) == "AUTH_CUSTOMER_SESSION_INVALID"

        if expired and tries == 0 do
          with {:ok, fresh} <-
                 CustomerTokens.refresh(
                   portal.client,
                   portal.token_store,
                   portal.customer_key,
                   token
                 ),
               do: attempt(portal, built, fresh["accessToken"], 1)
        else
          error = CustomerTokens.typed_error(response, portal.customer_key, expired)

          if error.session_ended,
            do: CustomerTokens.store_delete(portal.token_store, portal.customer_key)

          {:error, error}
        end

      {:error, {:no_answer, error}} ->
        {:error, error}

      error ->
        error
    end
  end

  defp code(%Response{envelope: %{"code" => code}}), do: code
  defp code(_), do: nil
end
