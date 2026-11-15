defmodule Lunixi.Subscriptions.Plans do
  @moduledoc "Plans: the templates a subscription is created against (`/api/v1/subscriptions/plans`)."
  alias Lunixi.{Routes, Subscriptions}
  alias Lunixi.Subscriptions.Values

  @doc """
  Creates a plan: `productId`, `code`, `name`, `price`, `currency`, `billing`
  and optional `description`, `trialPeriodDays`, `maxDunningAttempts`,
  `dunningScheduleDays`, `gracePeriodDays`, `metadata`. `price` is a
  minor-unit string (`"0"` for a free plan); `currency` a gateway currency
  (`CURRENCY` otherwise); `billing` is `frequency` (`DAILY`, `WEEKLY`,
  `MONTHLY`, `YEARLY`, any case) and optional `interval` (default 1),
  `byMonthDay` (1–31), `byWeekDay` (`MO` … `SU`), `timezone`,
  `lastDayOfMonthFix`, `count`. The key is optional.
  """
  @spec create(Subscriptions.client(), Subscriptions.fields(), String.t() | nil) ::
          Subscriptions.result()
  def create(client, request, key \\ nil) do
    with {:ok, body} <- Routes.checked(fn -> plan_body(request) end),
         do: Subscriptions.invoke(client, "plans.create", body: body, idempotency_key: key)
  end

  @doc "One plan."
  @spec get(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def get(client, plan_id), do: Subscriptions.invoke(client, "plans.get", params: params(plan_id))

  @doc "Plans. Filters: `productId`, `includeArchived`, `pageSize`, `pageToken`."
  @spec list(Subscriptions.client(), Subscriptions.fields()) :: Subscriptions.page()
  def list(client, filters \\ %{}),
    do: Subscriptions.cursor_page(client, "plans.list", query: filters)

  @doc "Changes a plan (price, billing, metadata …); a `price` is a minor-unit string."
  @spec update(Subscriptions.client(), String.t(), Subscriptions.fields()) ::
          Subscriptions.result()
  def update(client, plan_id, changes),
    do: Subscriptions.changes(client, "plans.update", params(plan_id), changes)

  @doc "Archives a plan."
  @spec archive(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def archive(client, plan_id),
    do: Subscriptions.invoke(client, "plans.archive", params: params(plan_id))

  @doc "The translations of a plan."
  @spec translations(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def translations(client, plan_id),
    do: Subscriptions.invoke(client, "plans.translations", params: params(plan_id))

  @doc "Creates or replaces the translation of a plan for `locale`."
  @spec upsert_translation(
          Subscriptions.client(),
          String.t(),
          String.t(),
          Subscriptions.fields()
        ) :: Subscriptions.result()
  def upsert_translation(client, plan_id, locale, translation),
    do:
      Subscriptions.changes(
        client,
        "plans.upsertTranslation",
        %{"planId" => plan_id, "locale" => locale},
        translation
      )

  defp params(plan_id), do: %{"planId" => plan_id}

  defp plan_body(request) do
    body = Subscriptions.request_map(request)

    body =
      Enum.reduce(~w(productId code name), body, fn field, body ->
        if is_nil(body[field]),
          do: body,
          else: Map.put(body, field, Routes.text!(body[field], Subscriptions.code("VALUE")))
      end)

    if is_nil(body["price"]), do: Routes.fail!(Subscriptions.code("REQUIRED"))

    body =
      if is_nil(body["currency"]),
        do: body,
        else:
          Map.put(
            body,
            "currency",
            Lunixi.Money.supported_currency(body["currency"]) || Routes.fail!("CURRENCY")
          )

    body = if is_nil(body["billing"]), do: body, else: Map.update!(body, "billing", &billing/1)

    Enum.each(
      ~w(trialPeriodDays maxDunningAttempts gracePeriodDays),
      &Subscriptions.count!(body, &1, 0)
    )

    if is_nil(body["dunningScheduleDays"]),
      do: body,
      else:
        Map.update!(
          body,
          "dunningScheduleDays",
          &Subscriptions.integer_list!(&1, 0, 9_007_199_254_740_991)
        )
  end

  defp billing(value) do
    rule =
      value
      |> Subscriptions.plain_map!()
      |> Map.reject(fn {_, entry} -> is_nil(entry) end)

    if Enum.any?(Map.keys(rule), &(&1 not in Values.billing_rule_fields())),
      do: Routes.fail!(Subscriptions.code("FIELD"))

    frequency =
      Routes.value!(
        Values.billing_frequencies(),
        Subscriptions.upcase(rule["frequency"] || ""),
        Subscriptions.code("VALUE")
      )

    rule = rule |> Map.put("frequency", frequency) |> Map.put_new("interval", 1)
    Subscriptions.count!(rule, "interval", 1)
    Subscriptions.count!(rule, "count", 0)
    Subscriptions.boolean!(rule, "lastDayOfMonthFix")

    if not is_nil(rule["byWeekDay"]) and
         not (is_list(rule["byWeekDay"]) and Enum.all?(rule["byWeekDay"], &is_binary/1)),
       do: Routes.fail!(Subscriptions.code("VALUE"))

    if is_nil(rule["byMonthDay"]),
      do: rule,
      else: Map.update!(rule, "byMonthDay", &Subscriptions.integer_list!(&1, 1, 31))
  end
end
