defmodule Lunixi.Wallet do
  @moduledoc """
  Wallet: the merchant (server-to-server) surface of the closed-loop wallet
  (`/api/v1/wallet`, product WALLET_SERVICE).

  The calls are grouped by area, as in the other Lunixi SDKs:
  `Lunixi.Wallet.Programs`, `EndUsers`, `Wallets`, `Deposits`, `Corporate`,
  `Fees`, `Transfers`, `Withdrawals`, `Operations`, `Topups`, `Payments`,
  `Qr`, `BulkPayouts`, `Rewards`, `PromoCredits`, `Segments`, `Loyalty`,
  `Referrals`, `Coupons`, `Quests`, `Leaderboards`, `Campaigns` and
  `CustomerSessions`;
  `Lunixi.Wallet.Portal` calls the
  customer's own portal routes with a merchant-vouched customer session
  (`portal/4`). Every call is signed, reads included; the
  merchant, its programs and its end users come from the signing key. The key
  needs the WALLET_SERVICE product (otherwise 403 `PRODUCT_NOT_ENABLED`) and
  the wallet permission behind the route (otherwise 403
  `WALLET_INSUFFICIENT_SCOPE`).

  Bodies and filters are maps or keyword lists with the gateway's camelCase
  field names (`"sourceWalletAccountId"` or `:sourceWalletAccountId`). Every
  call is checked against `Lunixi.Wallet.Values.routes/0` before anything is
  sent: an unknown field (`WALLET_FIELD`), a missing required field
  (`WALLET_REQUIRED`), a bad nested row (`WALLET_VALUE`), an unknown filter
  (`WALLET_FILTER`), an amount that is not a minor-unit digit string
  (`MONEY_STRING`; `"12550"` is 125.50 TRY, numbers are refused) or a missing
  `Idempotency-Key` (`IDEMPOTENCY_KEY_REQUIRED`) returns
  `{:error, %Lunixi.Error{kind: :invalid}}`. A key passed to a route that
  takes none is `IDEMPOTENCY_KEY_NOT_ACCEPTED`.

  ## Idempotency

  Routes that move money or create records require a stable key: 1–128
  printable characters (trimmed). Store it with your own record first and
  reuse it when you retry the same operation; a keyed call is retried by the
  client on a network error, 429 or 5xx with the same key.

  ## Money movement

  Transfers, IBAN transfers and bank withdrawals take two steps: `initiate*`
  reserves the limit and returns `operationId`, `integrityHash`, `nonce` and
  `otpRequired`; `complete*` with the same `integrityHash` and `nonce` (and
  the OTP when required) commits it. The complete calls put `operationId` in
  the body themselves. A call that moves money for an end user names them
  (`endUserId`, `buyerEndUserId`); the source account must belong to them or
  the answer is 404 `WALLET_NOT_FOUND`.

  Answers are the envelope's `data` (`{:ok, map}`); lists return
  `{:ok, %Lunixi.Page{}}` and the `iterate` functions stream every page.
  """

  alias Lunixi.{Guards, Page, Routes}
  alias Lunixi.Wallet.Values

  @type client :: GenServer.server()
  @typedoc "A body or filter map (string or atom keys) or keyword list."
  @type fields :: map() | keyword()
  @type result :: {:ok, term()} | {:error, Lunixi.Error.t()}
  @type page :: {:ok, Page.t()} | {:error, Lunixi.Error.t()}

  @doc "Checks the key reaches the wallet (`GET /ping`: signature, product, a manage permission)."
  @spec ping(client()) :: result()
  def ping(client), do: invoke(client, "ping")

  @doc """
  A `Lunixi.Wallet.Portal` for `customer_key` whose session tokens live in
  `token_store` (`Lunixi.Wallet.CustomerTokenStore`). Options:
  `refresh_skew_seconds`, `end_user_ip`.
  """
  @spec portal(client(), String.t(), module() | {module(), term()}, keyword()) ::
          {:ok, Lunixi.Wallet.Portal.t()} | {:error, Lunixi.Error.t()}
  def portal(client, customer_key, token_store, opts \\ []),
    do: Lunixi.Wallet.Portal.new(client, customer_key, token_store, opts)

  @doc false
  # One route of the table; the answer's `data`.
  def invoke(client, name, opts \\ []) do
    route = Values.route(name)

    with :ok <- required_query(name, route, Keyword.get(opts, :query)),
         do: client |> Routes.call(product(), name, route, opts) |> Routes.data()
  end

  @doc false
  # One list route of the table as a page.
  def page(client, name, opts \\ []) do
    route = Values.route(name)

    with :ok <- required_query(name, route, Keyword.get(opts, :query)),
         do: client |> Routes.call(product(), name, route, opts) |> Routes.page(:wallet)
  end

  # The filters a route is not sent without (`required_query`, e.g. `programId`
  # of the end-user reward lists): WALLET_REQUIRED naming `route.filter`.
  defp required_query(name, route, filters) do
    with {:ok, _} <-
           Routes.checked(fn ->
             given = if is_nil(filters), do: %{}, else: Routes.fields(filters, "WALLET_FILTER")

             missing =
               Enum.filter(
                 Map.get(route, :required_query, []),
                 &(Map.get(given, &1) in [nil, ""])
               )

             if missing != [],
               do: Routes.fail!("WALLET_REQUIRED", Enum.map(missing, &(name <> "." <> &1)))
           end),
         do: :ok
  end

  @doc false
  def stream(fetch, filters), do: Routes.stream(fetch, filters, "WALLET_FILTER")

  @doc false
  # The complete DTOs require `operationId` in the body as well; the path wins
  # on the server. A different one in the body is refused.
  def with_operation_id(operation_id, request) do
    Routes.checked(fn ->
      body = Routes.fields(request, "WALLET_REQUEST")

      if Map.has_key?(body, "operationId") and body["operationId"] != operation_id,
        do: Routes.fail!("WALLET_OPERATION_ID")

      Map.put(body, "operationId", operation_id)
    end)
  end

  @doc false
  def product,
    do: %{
      code: "WALLET",
      amount_fields: Values.amount_fields(),
      amount_digits: Values.amount_digits(),
      nested: Values.nested_fields(),
      key: :required,
      key_trim: true,
      key_check: &Guards.wallet_key?/1
    }
end
