defmodule Lunixi.Marketplace do
  @moduledoc """
  Marketplace: split charges across sub-dealers, the sub-dealer lifecycle,
  commissions, payouts and the audit log.

  Split charges (`/api/v1/payments/marketplace`) take an optional
  `Idempotency-Key` (the checkout intent requires one, as
  `Lunixi.Payments.create_marketplace_intent/3` does). A split is aggregate
  per seller: group the basket by vendor and pass one leg per sub-dealer,
  `%{"subDealerId" => ..., "amountMinor" => "60000", "scenario" => %{...}}`;
  the legs must add up to `amount` (`MARKETPLACE_TOTAL`), a malformed leg is
  `MARKETPLACE_SELLERS`, and the legs and `multiSellerPolicy` are arguments,
  never body fields (`MARKETPLACE_FIELD`).

  Card data (card number, expiry, security code) is sent as given; it is
  never logged and never part of an error (`%Lunixi.Error{}` carries only a
  code). A direct card charge is PCI DSS SAQ-D scope, so most marketplaces
  use `create_checkout_intent/5` (hosted form).

  Bodies and filters are maps or keyword lists with the gateway's camelCase
  field names, checked against `Lunixi.Marketplace.Values.routes/0` before
  anything is sent (`MARKETPLACE_FIELD`, `MARKETPLACE_REQUIRED`,
  `MARKETPLACE_VALUE`, `MARKETPLACE_FILTER`, `MARKETPLACE_REQUEST`). Amounts
  are canonical minor-unit strings in bodies, filters and answers
  (`MONEY_STRING`). Entity calls return the envelope's `data`; lists return
  `{:ok, %Lunixi.Page{}}`; the split charges return `{:ok, %Lunixi.Response{}}`
  as `Lunixi.Payments` does.
  """

  alias Lunixi.{Error, Guards, Page, Response, Routes}
  alias Lunixi.Marketplace.Values
  alias Lunixi.Payment.{Intent, OrderDetails}

  @type client :: GenServer.server()
  @type fields :: map() | keyword()
  @type result :: {:ok, term()} | {:error, Lunixi.Error.t()}
  @type page :: {:ok, Page.t()} | {:error, Lunixi.Error.t()}
  @type response :: {:ok, Response.t()} | {:error, Lunixi.Error.t()}

  @default_policy "ALL_OR_NOTHING"

  # ── Split charges ─────────────────────────────────────────────────────────

  @doc """
  Hosted-form split checkout (`POST /api/v1/payments/marketplace/intents`):
  a `%Lunixi.Payment.Intent{}` (or its string-keyed body) plus the seller
  legs and `multi_seller_policy` (`ALL_OR_NOTHING` by default). An answer
  without a `token` or `checkoutFormContent` (a seller not eligible under
  `ALL_OR_NOTHING`) is `{:error, %Lunixi.Error{kind: :api}}` with the
  gateway's code instead of an empty checkout page. The order details are
  required (`Lunixi.Payment.OrderDetails`; `buyer.ip` may be left out, the
  Lunixi form takes it from the browser): code `ORDER_DETAILS_REQUIRED`.
  """
  @spec create_checkout_intent(
          client(),
          Intent.t() | fields(),
          [fields()],
          String.t(),
          String.t() | nil
        ) ::
          response()
  def create_checkout_intent(
        client,
        request,
        sellers,
        multi_seller_policy \\ @default_policy,
        key \\ nil
      ) do
    with {:ok, body} <- intent_body(request),
         {:ok, body} <- Routes.checked(fn -> split_body(body, sellers, multi_seller_policy) end),
         :ok <- OrderDetails.validate(body, checkout_intent: true),
         {:ok, body} <- Lunixi.Payment.RoutingPin.field(body),
         {:ok, response} <- call(client, "createCheckoutIntent", body: body, idempotency_key: key) do
      checkout_page(response)
    end
  end

  @doc """
  Direct split card charge from a raw body (`amount`, `currency`, `orderId`,
  `card`, `buyer`, `billingAddress`, `basketItems`, `sellers`,
  `multiSellerPolicy`, optional `preauth` …): `POST /payments/marketplace/3d`
  when `three_ds` is true, `/2d` otherwise. The order details are required
  (`Lunixi.Payment.OrderDetails`, `buyer.ip` included): code
  `ORDER_DETAILS_REQUIRED`. Prefer `charge_marketplace_card2d/5` and
  `charge_marketplace_card3d/5`, which check the body and the legs.
  """
  @spec charge_marketplace_card(client(), fields(), boolean(), String.t() | nil) :: response()
  def charge_marketplace_card(client, payload, three_ds \\ false, key \\ nil) do
    with {:ok, body} <- Routes.checked(fn -> charge_amount!(request_map(payload)) end),
         :ok <- OrderDetails.validate(body),
         {:ok, body} <- Lunixi.Payment.RoutingPin.field(body, payment_method: "CARD") do
      route = if three_ds == true, do: "chargeMarketplaceCard3d", else: "chargeMarketplaceCard2d"
      call(client, route, body: body, idempotency_key: key)
    end
  end

  @doc "Split card charge without 3-D Secure: the card payment body plus the seller legs."
  @spec charge_marketplace_card2d(client(), fields(), [fields()], String.t(), String.t() | nil) ::
          response()
  def charge_marketplace_card2d(
        client,
        request,
        sellers,
        multi_seller_policy \\ @default_policy,
        key \\ nil
      ),
      do: charge(client, request, sellers, multi_seller_policy, false, key)

  @doc "Split card charge with 3-D Secure (`callbackUrl` in the body): the card payment body plus the seller legs."
  @spec charge_marketplace_card3d(client(), fields(), [fields()], String.t(), String.t() | nil) ::
          response()
  def charge_marketplace_card3d(
        client,
        request,
        sellers,
        multi_seller_policy \\ @default_policy,
        key \\ nil
      ),
      do: charge(client, request, sellers, multi_seller_policy, true, key)

  # ── Sub-dealers ───────────────────────────────────────────────────────────

  @doc """
  Creates a sub-dealer: `legalName` and optional `taxId`, `dealerType`
  (`LEGAL_ENTITY`, `INDIVIDUAL`), `categoryCode`, `email`, `externalRef`. The
  dealer then onboards itself (KYC, IBAN, contract) before it is `ACTIVE`.
  """
  @spec create_dealer(client(), fields()) :: result()
  def create_dealer(client, request) do
    with {:ok, body} <- Routes.checked(fn -> dealer_body(request) end),
         do: invoke(client, "createDealer", body: body)
  end

  @doc "Creates several dealers at once (an import); each row as in `create_dealer/2`."
  @spec bulk_create_dealers(client(), [fields()]) :: result()
  def bulk_create_dealers(client, dealers) do
    with {:ok, rows} <- Routes.checked(fn -> dealer_rows(dealers) end),
         do: invoke(client, "bulkCreateDealers", body: %{"dealers" => rows})
  end

  @doc "Sub-dealers. Filters: `status`, `search`, `limit`, `offset`."
  @spec list_dealers(client(), fields()) :: page()
  def list_dealers(client, filters \\ %{}), do: page(client, "listDealers", query: filters)

  @doc "One sub-dealer."
  @spec get_dealer(client(), String.t()) :: result()
  def get_dealer(client, dealer_id), do: invoke(client, "getDealer", dealer(dealer_id))

  @doc "Changes the status of a sub-dealer (`Lunixi.Marketplace.Values.dealer_statuses/0`)."
  @spec update_dealer_status(client(), String.t(), String.t()) :: result()
  def update_dealer_status(client, dealer_id, status) do
    with {:ok, status} <-
           Routes.checked(fn ->
             Routes.value!(Values.dealer_statuses(), status, "MARKETPLACE_VALUE")
           end),
         do:
           invoke(
             client,
             "updateDealerStatus",
             dealer(dealer_id) ++ [body: %{"status" => status}]
           )
  end

  @doc """
  A self-onboarding link: `token`, `url` … (read from the envelope root and
  `data`; `token` also starts the embedded onboarding SDK). `onboarding_url/2`
  gives the URL.
  """
  @spec onboarding_token(client(), String.t()) :: result()
  def onboarding_token(client, dealer_id),
    do: client |> call("onboardingToken", dealer(dealer_id)) |> Routes.merged()

  @doc "The onboarding / application status of a sub-dealer."
  @spec dealer_application(client(), String.t()) :: result()
  def dealer_application(client, dealer_id),
    do: invoke(client, "dealerApplication", dealer(dealer_id))

  @doc "Submits the application of a sub-dealer."
  @spec submit_dealer_application(client(), String.t(), fields()) :: result()
  def submit_dealer_application(client, dealer_id, payload \\ %{}),
    do: free(client, "submitDealerApplication", dealer(dealer_id), payload)

  @doc "Sets the commission / terms of a sub-dealer."
  @spec set_dealer_terms(client(), String.t(), fields()) :: result()
  def set_dealer_terms(client, dealer_id, payload),
    do: free(client, "setDealerTerms", dealer(dealer_id), payload)

  @doc "Records the signature / contract acceptance of a sub-dealer."
  @spec sign_dealer_contract(client(), String.t(), fields()) :: result()
  def sign_dealer_contract(client, dealer_id, payload \\ %{}),
    do: free(client, "signDealerContract", dealer(dealer_id), payload)

  @doc "Activates a sub-dealer."
  @spec activate_dealer(client(), String.t()) :: result()
  def activate_dealer(client, dealer_id), do: invoke(client, "activateDealer", dealer(dealer_id))

  @doc "Records a KYC outcome, when you run the dealer's KYC yourself."
  @spec record_dealer_kyc_result(client(), String.t(), fields()) :: result()
  def record_dealer_kyc_result(client, dealer_id, payload),
    do: free(client, "recordDealerKycResult", dealer(dealer_id), payload)

  # ── Reporting and commissions ─────────────────────────────────────────────

  @doc "The payout ledger. Filters: `status`, `subDealerId`, `days`, `limit`."
  @spec payout_ledger(client(), fields()) :: page()
  def payout_ledger(client, filters \\ %{}), do: page(client, "payoutLedger", query: filters)

  @doc "Split transactions. Filters: `status`, `subDealerId`, `limit`."
  @spec transactions(client(), fields()) :: page()
  def transactions(client, filters \\ %{}), do: page(client, "transactions", query: filters)

  @doc "Commission rules. Filter: `limit`."
  @spec commission_rules(client(), fields()) :: page()
  def commission_rules(client, filters \\ %{}),
    do: page(client, "commissionRules", query: filters)

  @doc "Creates or replaces a commission rule."
  @spec upsert_commission_rule(client(), fields()) :: result()
  def upsert_commission_rule(client, rule), do: free(client, "upsertCommissionRule", [], rule)

  @doc "A dry run of a commission rule's effect."
  @spec preview_commission_rule(client(), fields()) :: result()
  def preview_commission_rule(client, rule), do: free(client, "previewCommissionRule", [], rule)

  @doc """
  The effective commission of a sub-dealer. Options: `categoryCode` and
  `mtdVolumeMinor` (the month-to-date volume, a minor-unit string).
  """
  @spec resolve_commission(client(), String.t(), fields()) :: result()
  def resolve_commission(client, sub_dealer_id, options \\ []) do
    with {:ok, query} <- Routes.checked(fn -> commission_query(sub_dealer_id, options) end),
         do: invoke(client, "resolveCommission", query: query)
  end

  # ── Payouts ───────────────────────────────────────────────────────────────

  @doc "A manual payout: `subDealerId`, `amountMinor` (a positive minor-unit string), `currency`, optional `reference` …"
  @spec create_payout(client(), fields()) :: result()
  def create_payout(client, payload) do
    with {:ok, body} <- Routes.checked(fn -> payout_body(payload) end),
         do: invoke(client, "createPayout", body: body)
  end

  @doc "Marks a payout paid: optional `paidAt`, `reference` …"
  @spec mark_payout_paid(client(), String.t(), fields()) :: result()
  def mark_payout_paid(client, payout_id, payload \\ %{}),
    do: free(client, "markPayoutPaid", [params: %{"payoutId" => payout_id}], payload)

  @doc "Marks several payouts paid; `extra` (`paidAt`, `reference` …) applies to all."
  @spec bulk_mark_payouts_paid(client(), [String.t()], fields()) :: result()
  def bulk_mark_payouts_paid(client, payout_ids, extra \\ %{}) do
    with {:ok, body} <- Routes.checked(fn -> bulk_paid_body(payout_ids, extra) end),
         do: invoke(client, "bulkMarkPayoutsPaid", body: body)
  end

  # ── Audit log (append-only, hash-chained) ─────────────────────────────────

  @doc "The audit log. Filters: `limit`, `type`."
  @spec audit_log(client(), fields()) :: page()
  def audit_log(client, filters \\ %{}), do: page(client, "auditLog", query: filters)

  @doc "Verifies the integrity of the audit log's hash chain."
  @spec verify_audit_log(client()) :: result()
  def verify_audit_log(client), do: invoke(client, "verifyAuditLog", [])

  @doc "The onboarding URL of an `onboarding_token/2` answer: its `url`, else the hosted wizard with its `token`."
  @spec onboarding_url(map() | nil, String.t()) :: String.t()
  def onboarding_url(link, base \\ Values.dealer_onboarding_hosted_base())

  def onboarding_url(%{"url" => url}, _base) when is_binary(url) and url != "", do: url

  def onboarding_url(link, base) do
    token =
      case link do
        %{"token" => token} when is_binary(token) -> token
        _ -> ""
      end

    String.trim_trailing(base, "/") <> "/m/" <> URI.encode(token, &URI.char_unreserved?/1)
  end

  # ── Bodies ────────────────────────────────────────────────────────────────

  defp intent_body(%Intent{} = intent) do
    with :ok <- Intent.validate(intent), do: {:ok, Intent.to_map(intent)}
  end

  defp intent_body(request), do: Routes.checked(fn -> request_map(request) end)

  defp charge(client, request, sellers, policy, three_ds, key) do
    with {:ok, body} <- Routes.checked(fn -> charge_body(request, sellers, policy) end),
         do: charge_marketplace_card(client, body, three_ds, key)
  end

  defp charge_body(request, sellers, policy) do
    body = request_map(request)

    # The order details are checked with their paths (`OrderDetails`).
    if Enum.any?(
         Values.charge_required_fields() -- OrderDetails.required_fields(),
         &(body[&1] in [nil, ""])
       ),
       do: Routes.fail!("MARKETPLACE_REQUIRED")

    split_body(body, sellers, policy)
  end

  # Adds the seller legs and the policy; the legs must add up to `amount`.
  defp split_body(body, sellers, policy) do
    if Map.has_key?(body, "sellers") or Map.has_key?(body, "multiSellerPolicy"),
      do: Routes.fail!("MARKETPLACE_FIELD")

    body = charge_amount!(body)
    Routes.value!(Values.multi_seller_policies(), policy, "MARKETPLACE_VALUE")

    if not (is_list(sellers) and sellers != []), do: Routes.fail!("MARKETPLACE_SELLERS")
    legs = Enum.map(sellers, &seller_leg/1)

    if Enum.sum(Enum.map(legs, &String.to_integer(&1["amountMinor"]))) !=
         String.to_integer(body["amount"]),
       do: Routes.fail!("MARKETPLACE_TOTAL")

    Map.merge(body, %{"sellers" => legs, "multiSellerPolicy" => policy})
  end

  defp seller_leg(seller) do
    leg =
      seller
      |> Routes.fields("MARKETPLACE_SELLERS")
      |> Map.reject(fn {_, value} -> is_nil(value) end)

    if Enum.any?(Map.keys(leg), &(&1 not in Values.seller_fields())),
      do: Routes.fail!("MARKETPLACE_SELLERS")

    if not Guards.money?(leg["amountMinor"]), do: Routes.fail!("MARKETPLACE_SELLERS")

    if Map.has_key?(leg, "scenario") and
         not (is_map(leg["scenario"]) and not is_struct(leg["scenario"])),
       do: Routes.fail!("MARKETPLACE_SELLERS")

    Map.put(leg, "subDealerId", Routes.text!(leg["subDealerId"], "MARKETPLACE_SELLERS"))
  end

  # `amount` (the basket total) is a positive minor-unit string, `price` /
  # `paidPrice` / `autoCapture` are gone and `preauth` is a boolean.
  defp charge_amount!(body) do
    cond do
      Enum.any?(~w(price paidPrice autoCapture), &Map.has_key?(body, &1)) ->
        Routes.fail!("REMOVED_PAYMENT_FIELD")

      not Guards.money?(body["amount"]) ->
        Routes.fail!("INTEGER_MINOR_AMOUNT")

      Map.has_key?(body, "preauth") and not is_boolean(body["preauth"]) ->
        Routes.fail!("PREAUTH")

      not Lunixi.Money.fields?(body) ->
        Routes.fail!("MONEY_STRING")

      true ->
        body
    end
  end

  defp checkout_page(%Response{envelope: envelope} = response) do
    root = if is_map(envelope), do: envelope, else: %{}
    data = if is_map(root["data"]), do: root["data"], else: %{}
    intent = Map.merge(Map.delete(root, "data"), data)

    if text?(intent["token"]) or text?(intent["checkoutFormContent"]) do
      {:ok, response}
    else
      code = intent["code"]

      {:error,
       %Error{
         kind: :api,
         status: response.status,
         code:
           if(is_binary(code) and Regex.match?(~r/^[A-Za-z0-9_.:-]{1,128}$/, code),
             do: code,
             else: "MARKETPLACE_INTENT"
           ),
         request_id: response.request_id
       }}
    end
  end

  defp dealer_body(request) do
    body = request_map(request)

    if not is_nil(body["dealerType"]),
      do: Routes.value!(Values.dealer_types(), body["dealerType"], "MARKETPLACE_VALUE")

    body
  end

  defp dealer_rows(dealers) do
    if not (is_list(dealers) and dealers != []), do: Routes.fail!("MARKETPLACE_REQUIRED")
    Enum.map(dealers, &dealer_body/1)
  end

  defp commission_query(sub_dealer_id, options) do
    options = Routes.fields(options, "MARKETPLACE_FILTER")

    if Enum.any?(Map.keys(options), &(&1 not in ~w(categoryCode mtdVolumeMinor))),
      do: Routes.fail!("MARKETPLACE_FILTER")

    Map.put(options, "subDealerId", Routes.text!(sub_dealer_id, "MARKETPLACE_REQUIRED"))
  end

  defp payout_body(payload) do
    body = request_map(payload)

    if not (is_nil(body["amountMinor"]) or Guards.money?(body["amountMinor"])),
      do: Routes.fail!("MONEY_STRING")

    body
  end

  defp bulk_paid_body(payout_ids, extra) do
    if not (is_list(payout_ids) and payout_ids != []), do: Routes.fail!("MARKETPLACE_REQUIRED")
    ids = Enum.map(payout_ids, &Routes.text!(&1, "MARKETPLACE_VALUE"))
    extra |> request_map() |> Map.put("payoutIds", ids)
  end

  defp text?(value), do: is_binary(value) and value != ""

  defp dealer(dealer_id), do: [params: %{"dealerId" => dealer_id}]

  defp request_map(request), do: Routes.fields(request, "MARKETPLACE_REQUEST")

  defp free(client, name, opts, payload) do
    with {:ok, body} <- Routes.checked(fn -> request_map(payload) end),
         do: invoke(client, name, opts ++ [body: body])
  end

  defp invoke(client, name, opts), do: client |> call(name, opts) |> Routes.data()
  defp page(client, name, opts), do: client |> call(name, opts) |> Routes.route_page()

  defp call(client, name, opts),
    do: Routes.dispatch(client, %{code: "MARKETPLACE"}, Values.route(name), opts)
end
