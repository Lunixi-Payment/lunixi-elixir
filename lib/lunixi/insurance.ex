defmodule Lunixi.Insurance do
  @moduledoc """
  Insurance: offer, sell and service insurance for your basket items, and
  submit leads for the types sold by request only (`/api/v1/insurance`,
  product INSURANCE_SERVICE).

  Every call is signed, reads included; a key without the product is 403
  `PRODUCT_NOT_ENABLED`. The key decides the environment (TEST or LIVE).

  Bodies and filters are maps or keyword lists with the gateway's camelCase
  names. The top-level fields and filters (`Lunixi.Insurance.Values`) are
  checked before anything is sent: an unknown field (`INSURANCE_FIELD`), a
  missing one (`INSURANCE_REQUIRED`), a malformed value (`INSURANCE_VALUE`),
  an unknown or malformed filter (`INSURANCE_FILTER`,
  `INSURANCE_FILTER_VALUE`) or an amount that is not a minor-unit string
  (`MONEY_STRING`) returns `{:error, %Lunixi.Error{kind: :invalid}}`. The
  field rules of an insurance type's own object (`insured`, `tickets` …) are
  not repeated here: a violation comes back as 422
  `insurance.validation.invalid` with every `details.errors` at once.

  ## Idempotency

  `create_order/3`, `confirm_payment/4`, `issue_policy/3`, `cancel_order/3`,
  `refund_premium/4` and `create_lead/3` require a key; `create_quote/3` and
  `bind_payment/4` take an optional one. A key is 8–200 printable ASCII
  characters without spaces (`IDEMPOTENCY_KEY`; missing:
  `IDEMPOTENCY_KEY_REQUIRED`). The same key with the same body returns the
  recorded order or lead; with another body 409
  `insurance.idempotency.conflict`.

  Answers are the envelope's `data`; lists return `{:ok, %Lunixi.Page{}}`
  and the `iterate_*` functions stream every page. Policy documents,
  receipts and certificates are PDF bytes (`{:ok, %Lunixi.Response{bytes: pdf}}`);
  the reconciliation export is `%Lunixi.Insurance.ReconciliationExport{}`.
  Webhooks: `Lunixi.Insurance.Events`.
  """

  alias Lunixi.{Client, Error, Page, Response, Routes}
  alias Lunixi.Insurance.{Checks, ReconciliationExport, Values}
  alias Lunixi.Payment.BasketItem

  @base "/api/v1/insurance"
  @pdf "application/pdf, application/json"
  @csv "text/csv, application/json"
  @text_max 128

  @type client :: GenServer.server()
  @typedoc "A body or filter map (string or atom keys) or keyword list."
  @type fields :: map() | keyword()
  @type result :: {:ok, term()} | {:error, Error.t()}
  @type page :: {:ok, Page.t()} | {:error, Error.t()}
  @type file :: {:ok, Response.t()} | {:error, Error.t()}

  # ── Products and reference codes ─────────────────────────────────────────

  @doc """
  Insurance types offered for a payment's recorded basket (`GET /products`).
  Filters: `currency` (required), `paymentIntentId`, `insuranceType`.
  Without `paymentIntentId` it lists the types sold without a basket item.
  An empty `products` list means insurance is not offered; it is not an
  error. Each product says what the items already fill in (`prefill`,
  `providedFields`), whether a quote needs nothing more (`quoteReady`) and
  which `insuranceData` could not be used (`insuranceDataIssues`).
  """
  @spec list_products(client(), fields()) :: result()
  def list_products(client, filters) do
    with {:ok, query} <-
           Routes.checked(fn -> Checks.query(filters, "listProducts", ~w(currency)) end),
         do: client |> request(:get, "/products", query: query) |> Routes.data()
  end

  @doc """
  Insurance types offered for basket items before the payment exists
  (`POST /products`, read-only): `currency`, optional `insuranceType` and
  `context: %{items: [...]}` (the items you will send in the payment, maps
  or `Lunixi.Payment.BasketItem` structs, 1–100).
  """
  @spec search_products(client(), fields()) :: result()
  def search_products(client, request) do
    with {:ok, body} <- Routes.checked(fn -> search_body(request) end),
         do: client |> request(:post, "/products", body: body) |> Routes.data()
  end

  @doc "Lunixi reference codes of one kind (`Lunixi.Insurance.Values.reference_kinds/0`). Filters: `parentCode`, `limit`, `cursor`."
  @spec list_reference_values(client(), String.t(), fields()) :: page()
  def list_reference_values(client, kind, filters \\ %{}) do
    with {:ok, {kind, query}} <-
           Routes.checked(fn ->
             {Checks.reference_kind(kind), Checks.query(filters, "listReferenceValues")}
           end),
         do: client |> request(:get, "/reference/" <> kind, query: query) |> Routes.page(:cursor)
  end

  @doc "Every code of `list_reference_values/3` (a lazy `Stream`; a failed page raises its error)."
  @spec iterate_reference_values(client(), String.t(), fields()) :: Enumerable.t()
  def iterate_reference_values(client, kind, filters \\ %{}),
    do: stream(&list_reference_values(client, kind, &1), filters)

  # ── Quotes and orders ─────────────────────────────────────────────────────

  @doc """
  Prices an insurance type (HTTP 201): `insuranceType`, `currency`, the
  person fields and the type object, plus the basket either as
  `paymentIntentId` (a payment that exists) or as `context.items` (before
  the payment), not both (`INSURANCE_BASKET_SOURCE`); neither for a type
  sold without a basket item. Every option of the answer has its own
  `quoteId`, `terms` and `expiresAt`; a company the request could not be
  priced with is in `excludedOptions`. The key is optional and only
  correlates traces: every call is a new, time-limited price.
  """
  @spec create_quote(client(), fields(), String.t() | nil) :: result()
  def create_quote(client, request, key \\ nil) do
    with {:ok, {body, key}} <-
           Routes.checked(fn -> {quote_body(request), Checks.optional_key(key)} end),
         do: client |> request(:post, "/quotes", body: body, key: key) |> Routes.data()
  end

  @doc "One quote option; 404 `insurance.quote.not_found` for an unknown or another merchant's quote."
  @spec get_quote(client(), String.t()) :: result()
  def get_quote(client, quote_id), do: read(client, "/quotes/", quote_id)

  @doc """
  Turns a quote option into an order (HTTP 201) and records the buyer's
  consent: `quoteId`, optional `merchantOrderId` and `consent`
  (`termsVersion`, `termsSha256`, `acceptedAt`; `consent_from_quote/2`
  builds it). No provider call and no money movement. The key is required.
  """
  @spec create_order(client(), fields(), String.t()) :: result()
  def create_order(client, request, key) do
    with {:ok, {body, key}} <-
           Routes.checked(fn -> {order_body(request), Checks.required_key(key)} end),
         do: client |> request(:post, "/orders", body: body, key: key) |> Routes.data()
  end

  @doc "Your insurance orders, newest first. Filters: `limit`, `cursor`, `paymentIntentId`, `merchantOrderId`."
  @spec list_orders(client(), fields()) :: page()
  def list_orders(client, filters \\ %{}), do: list(client, "/orders", filters, "listOrders")

  @doc "Every order of `list_orders/2` (a lazy `Stream`)."
  @spec iterate_orders(client(), fields()) :: Enumerable.t()
  def iterate_orders(client, filters \\ %{}), do: stream(&list_orders(client, &1), filters)

  @doc "One order; 404 `insurance.order.not_found` for an unknown or another merchant's order."
  @spec get_order(client(), String.t()) :: result()
  def get_order(client, order_id), do: read(client, "/orders/", order_id)

  @doc """
  Binds an order to the Lunixi payment that collects its premium. When you
  collect it (`premiumCollectedBy: MERCHANT`) the payment basket must hold the
  premium item (`premium_basket_item/2`). Binding the same payment again
  returns the order. The key is optional.
  """
  @spec bind_payment(client(), String.t(), String.t(), String.t() | nil) :: result()
  def bind_payment(client, order_id, payment_intent_id, key \\ nil) do
    order_write(client, order_id, "/bind-payment", fn ->
      {%{"paymentIntentId" => Checks.uuid(payment_intent_id)}, Checks.optional_key(key)}
    end)
  end

  @doc """
  Records a premium you collected outside Lunixi: `externalPaymentId`,
  `paidAmount` (minor-unit string), `paidCurrency`, `paidAt` and optional
  `paymentProvider`. `paidAmount` and `paidCurrency` must equal the order's
  premium. The key is required; the same `externalPaymentId` again returns
  the order.
  """
  @spec confirm_payment(client(), String.t(), fields(), String.t()) :: result()
  def confirm_payment(client, order_id, payment, key) do
    order_write(client, order_id, "/confirm-payment", fn ->
      {%{"payment" => payment_body(payment)}, Checks.required_key(key)}
    end)
  end

  @doc """
  Requests the policy of an order whose premium you collected outside Lunixi
  (`policyStatus: PENDING`; the result arrives by webhook). 412
  `insurance.premium.not_captured` before the premium is collected. The key
  is required.
  """
  @spec issue_policy(client(), String.t(), String.t()) :: result()
  def issue_policy(client, order_id, key),
    do: order_write(client, order_id, "/issue-policy", fn -> {nil, Checks.required_key(key)} end)

  @doc """
  Opens a cancellation at the provider for every issued policy of the order
  (`policyStatus: CANCEL_PENDING`; `insurance.policy.cancelled` confirms it).
  Cancelling does not refund the premium: call `refund_premium/4` after it.
  The key is required.
  """
  @spec cancel_order(client(), String.t(), String.t()) :: result()
  def cancel_order(client, order_id, key),
    do: order_write(client, order_id, "/cancel", fn -> {nil, Checks.required_key(key)} end)

  @doc """
  Refunds the premium. With a Lunixi payment leave `request` empty: the
  premium is refunded from that payment (`refundStatus: PENDING`, then
  `insurance.refund.completed`). For a premium collected outside Lunixi send
  the refund you made: `%{"externalRefund" => %{"externalRefundId", "refundedAt"}}`.
  An in-force policy must be cancelled first. The key is required.
  """
  @spec refund_premium(client(), String.t(), String.t(), fields()) :: result()
  def refund_premium(client, order_id, key, request \\ %{}) do
    order_write(client, order_id, "/refund-premium", fn ->
      {refund_body(request), Checks.required_key(key)}
    end)
  end

  # ── Leads ─────────────────────────────────────────────────────────────────

  @doc """
  Submits a lead (HTTP 201) for an insurance type sold by request only:
  `insuranceType`, `schemaVersion`, `policyholder`, the type object,
  `shipment`, `company` and an optional `note` (sent as given, at most 1000
  characters). The answer's `status` is `SUBMITTED` (followed by the
  `insurance.lead.submitted` webhook) or `UNKNOWN` (the lead is not sent
  again). A provider refusal is 422 `insurance.lead.rejected`. The key is
  required.
  """
  @spec create_lead(client(), fields(), String.t()) :: result()
  def create_lead(client, request, key) do
    with {:ok, {key, body}} <-
           Routes.checked(fn -> {Checks.required_key(key), lead_body(request)} end),
         do: client |> request(:post, "/leads", body: body, key: key) |> Routes.data()
  end

  @doc "Your leads, newest first; personal data is masked in `requestMasked`. Filters: `limit`, `cursor`, `insuranceType`, `status`."
  @spec list_leads(client(), fields()) :: page()
  def list_leads(client, filters \\ %{}), do: list(client, "/leads", filters, "listLeads")

  @doc "Every lead of `list_leads/2` (a lazy `Stream`)."
  @spec iterate_leads(client(), fields()) :: Enumerable.t()
  def iterate_leads(client, filters \\ %{}), do: stream(&list_leads(client, &1), filters)

  @doc "One lead; 404 `insurance.lead.not_found` for an unknown or another merchant's lead."
  @spec get_lead(client(), String.t()) :: result()
  def get_lead(client, lead_id), do: read(client, "/leads/", lead_id)

  # ── Policy files ──────────────────────────────────────────────────────────

  @doc """
  The policy PDF (`{:ok, %Lunixi.Response{bytes: pdf}}`), read from the
  provider on every call while the policy is in force; 503
  `insurance.document.unavailable` is temporary, retry later.
  """
  @spec get_policy_document(client(), String.t()) :: file()
  def get_policy_document(client, policy_id), do: policy_file(client, policy_id, "/document")

  @doc "The provider's receipt for the premium as PDF; 412 `insurance.document.not_supported` for a product without one."
  @spec get_policy_receipt(client(), String.t()) :: file()
  def get_policy_receipt(client, policy_id), do: policy_file(client, policy_id, "/receipt")

  @doc "The provider's certificate of the policy (e.g. the Green Card) as PDF; 412 `insurance.document.not_supported` for a product without one."
  @spec get_policy_certificate(client(), String.t()) :: file()
  def get_policy_certificate(client, policy_id),
    do: policy_file(client, policy_id, "/certificate")

  # ── Reconciliation ────────────────────────────────────────────────────────

  @doc """
  Reconciliation totals grouped by provider connection, currency and
  `premiumCollectedBy`. Filters: `from` (inclusive) and `to` (exclusive,
  both required, `DateTime` or ISO 8601 text with a time zone, at most 366
  days apart), `connectionId`, `insuranceType`, `currency`.
  """
  @spec get_reconciliation_summary(client(), fields()) :: result()
  def get_reconciliation_summary(client, filters) do
    with {:ok, query} <- reconciliation_query(filters, "getReconciliationSummary"),
         do:
           client
           |> request(:get, "/reconciliation/summary", query: query)
           |> Routes.data()
  end

  @doc "The orders and policies behind the summary for the same filters (plus `limit`, `cursor`), newest first."
  @spec list_reconciliation_orders(client(), fields()) :: page()
  def list_reconciliation_orders(client, filters) do
    with {:ok, query} <- reconciliation_query(filters, "listReconciliationOrders"),
         do:
           client
           |> request(:get, "/reconciliation/orders", query: query)
           |> Routes.page(:cursor)
  end

  @doc "Every order of `list_reconciliation_orders/2` (a lazy `Stream`)."
  @spec iterate_reconciliation_orders(client(), fields()) :: Enumerable.t()
  def iterate_reconciliation_orders(client, filters),
    do: stream(&list_reconciliation_orders(client, &1), filters)

  @doc """
  The reconciliation report as CSV (`%Lunixi.Insurance.ReconciliationExport{}`)
  for the summary filters plus `cursor`. A file holds at most 20000 orders;
  when it was cut, `truncated` is true and `next_cursor` continues it.
  `aborted` is true when the file ends with the gateway's abort line.
  """
  @spec export_reconciliation(client(), fields()) ::
          {:ok, ReconciliationExport.t()} | {:error, Error.t()}
  def export_reconciliation(client, filters) do
    with {:ok, query} <- reconciliation_query(filters, "exportReconciliation"),
         {:ok, response} <-
           client
           |> request(:get, "/reconciliation/export", query: query, accept: @csv)
           |> Routes.binary("text/csv", "EXPORT_CONTENT_TYPE") do
      {:ok, export(response)}
    end
  end

  # ── Helpers ───────────────────────────────────────────────────────────────

  @doc """
  `consent` for `create_order/3`: the quote option's `terms` unchanged and
  the moment the buyer accepted them (a `DateTime` or ISO 8601 text with a
  time zone, not in the future). An option without `terms` is
  `INSURANCE_VALUE`.
  """
  @spec consent_from_quote(map(), DateTime.t() | String.t()) ::
          {:ok, map()} | {:error, Error.t()}
  def consent_from_quote(option, accepted_at) do
    Routes.checked(fn ->
      terms = Checks.object(option)["terms"]
      if not is_map(terms), do: Routes.fail!("INSURANCE_VALUE")

      %{
        "termsVersion" => Checks.text(terms["version"]),
        "termsSha256" => Checks.text(terms["sha256"]),
        "acceptedAt" => Checks.time(accepted_at)
      }
    end)
  end

  @doc """
  The premium basket item for a payment that collects the premium of an
  order you collect (`premiumCollectedBy: MERCHANT`): `id` = `orderId`,
  `item_type` `VIRTUAL`, `price` = `premiumAmount`, with `name`,
  `category1` and optional `category2` from `fields`. Add it to the
  payment's basket next to the insured items and add the premium to the
  payment `amount`. A `PROVIDER` order has none (`INSURANCE_VALUE`).
  """
  @spec premium_basket_item(map(), fields()) :: {:ok, BasketItem.t()} | {:error, Error.t()}
  def premium_basket_item(order, fields) do
    Routes.checked(fn ->
      order = Checks.object(order)
      fields = Checks.object(fields) |> Checks.keys(~w(name category1 category2))
      if order["premiumCollectedBy"] != "MERCHANT", do: Routes.fail!("INSURANCE_VALUE")

      %BasketItem{
        id: Checks.text(order["orderId"]),
        price: Checks.positive_minor(order["premiumAmount"]),
        name: Checks.text(fields["name"]),
        category1: Checks.text(fields["category1"]),
        category2: Checks.optional_text(fields["category2"], nil),
        item_type: "VIRTUAL"
      }
    end)
  end

  # ── Internals ─────────────────────────────────────────────────────────────

  defp search_body(request) do
    body = request |> Checks.object() |> Checks.keys(Values.product_search_fields())

    %{
      "currency" => Checks.currency(body["currency"]),
      "context" => Checks.context(body["context"])
    }
    |> put_present("insuranceType", body["insuranceType"], &Checks.text/1)
  end

  defp quote_body(request) do
    body = request |> Checks.object() |> Checks.keys(Values.quote_fields())
    payment? = Routes.present?(body["paymentIntentId"])
    context? = Routes.present?(body["context"])
    if payment? and context?, do: Routes.fail!("INSURANCE_BASKET_SOURCE")

    body
    |> Map.merge(%{
      "insuranceType" => Checks.text(body["insuranceType"]),
      "currency" => Checks.currency(body["currency"]),
      "paymentIntentId" => if(payment?, do: Checks.uuid(body["paymentIntentId"])),
      "context" => if(context?, do: Checks.context(body["context"])),
      "merchantOrderId" => Checks.optional_text(body["merchantOrderId"])
    })
    |> compact()
  end

  defp order_body(request) do
    body = request |> Checks.object() |> Checks.keys(Values.order_fields())
    consent = (body["consent"] || Routes.fail!("INSURANCE_REQUIRED")) |> Checks.object()
    Checks.keys(consent, Values.consent_fields())

    compact(%{
      "quoteId" => Checks.text(body["quoteId"]),
      "merchantOrderId" => Checks.optional_text(body["merchantOrderId"]),
      "consent" => %{
        "termsVersion" => Checks.text(consent["termsVersion"]),
        "termsSha256" => Checks.text(consent["termsSha256"]),
        "acceptedAt" => Checks.time(consent["acceptedAt"])
      }
    })
  end

  defp payment_body(payment) do
    body = payment |> Checks.object() |> Checks.keys(Values.external_payment_fields())

    compact(%{
      "externalPaymentId" => Checks.text(body["externalPaymentId"], @text_max),
      "paidAmount" => Checks.positive_minor(body["paidAmount"]),
      "paidCurrency" => Checks.currency(body["paidCurrency"]),
      "paidAt" => Checks.time(body["paidAt"]),
      "paymentProvider" => Checks.optional_text(body["paymentProvider"], 64)
    })
  end

  # Without `externalRefund` the body is an empty JSON object.
  defp refund_body(request) do
    body = request |> Checks.object() |> Checks.keys(~w(externalRefund))

    if Routes.present?(body["externalRefund"]) do
      refund =
        body["externalRefund"] |> Checks.object() |> Checks.keys(Values.external_refund_fields())

      %{
        "externalRefund" => %{
          "externalRefundId" => Checks.text(refund["externalRefundId"], @text_max),
          "refundedAt" => Checks.time(refund["refundedAt"])
        }
      }
    else
      %{}
    end
  end

  defp lead_body(request) do
    body = request |> Checks.object() |> Checks.keys(Values.lead_fields())

    body
    |> Map.put("insuranceType", Checks.text(body["insuranceType"], 64))
    |> Map.put("note", if(Routes.present?(body["note"]), do: Checks.note(body["note"])))
    |> compact()
  end

  defp reconciliation_query(filters, route),
    do: Routes.checked(fn -> Checks.query(filters, route, ~w(from to)) end)

  defp list(client, path, filters, route) do
    with {:ok, query} <- Routes.checked(fn -> Checks.query(filters, route) end),
         do: client |> request(:get, path, query: query) |> Routes.page(:cursor)
  end

  defp read(client, path, id) do
    with {:ok, id} <- Routes.checked(fn -> Routes.segment(id) end),
         do: client |> request(:get, path <> id) |> Routes.data()
  end

  defp order_write(client, order_id, action, build) do
    with {:ok, {id, {body, key}}} <-
           Routes.checked(fn -> {Routes.segment(order_id), build.()} end),
         do:
           client
           |> request(:post, "/orders/" <> id <> action, body: body, key: key)
           |> Routes.data()
  end

  defp policy_file(client, policy_id, file) do
    with {:ok, id} <- Routes.checked(fn -> Routes.segment(policy_id) end) do
      client
      |> request(:get, "/policies/" <> id <> file, accept: @pdf)
      |> Routes.binary("application/pdf", "DOCUMENT_CONTENT_TYPE")
    end
  end

  defp request(client, method, path, opts \\ []) do
    options =
      [
        body: Keyword.get(opts, :body),
        query: Keyword.get(opts, :query),
        idempotency_key: Keyword.get(opts, :key),
        accept: Keyword.get(opts, :accept)
      ]
      |> Enum.reject(fn {_, value} -> is_nil(value) end)

    Client.request(client, method, @base <> path, options)
  end

  defp stream(fetch, filters), do: Routes.stream(fetch, filters, "INSURANCE_FILTER")

  defp export(%Response{} = response) do
    last =
      response.bytes
      |> String.split(~r/\r?\n/)
      |> Enum.reject(&(&1 == ""))
      |> List.last() || ""

    truncated = Regex.run(~r/\A# truncated=true orderCap=(\d+) nextCursor=(\S+)\s*\z/, last)

    %ReconciliationExport{
      content_type: response.content_type,
      request_id: response.request_id,
      bytes: response.bytes,
      truncated: not is_nil(truncated),
      next_cursor: if(truncated, do: List.last(truncated)),
      aborted: Regex.match?(~r/\A# export-aborted=true\s*\z/, last)
    }
  end

  defp put_present(map, key, value, check),
    do: if(Routes.present?(value), do: Map.put(map, key, check.(value)), else: map)

  defp compact(map), do: map |> Enum.reject(fn {_, value} -> is_nil(value) end) |> Map.new()
end
