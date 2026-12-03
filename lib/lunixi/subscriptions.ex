defmodule Lunixi.Subscriptions do
  @moduledoc """
  Subscriptions (`/api/v1/subscriptions`): recurring billing against plans,
  with customers, saved cards, invoices, the customer portal, catalog
  products, entitlement features, add-ons and metered usage.

  The subscription calls are here; the related resources are grouped as in
  the other Lunixi SDKs: `Lunixi.Subscriptions.Plans`, `Customers`, `Cards`,
  `Invoices`, `Portal`, `Products`, `Features`, `Addons` and `Usage`.

  Bodies and filters are maps or keyword lists with the gateway's camelCase
  field names (`"customerId"` or `:customerId`). Every call is checked
  against `Lunixi.Subscriptions.Values.routes/0` before anything is sent: an
  unknown field (`SUBSCRIPTION_FIELD`), a missing required field
  (`SUBSCRIPTION_REQUIRED`), a value outside its set or of the wrong type
  (`SUBSCRIPTION_VALUE`), an unknown filter (`SUBSCRIPTION_FILTER`), an
  amount that is not a canonical minor-unit string (`MONEY_STRING`; `"9900"`
  is 99.00 TRY, `"0"` is a free plan, numbers are refused) returns
  `{:error, %Lunixi.Error{kind: :invalid}}`. Amounts in answers are checked
  the same way.

  ## Idempotency

  Creating a subscription needs an `Idempotency-Key` (`IDEMPOTENCY_KEY_REQUIRED`
  otherwise): store it with your own record and reuse it when you retry the
  same subscription. It is sent in the header and in the body. Plan,
  customer, card, plan-change and charge-retry writes accept one; the other
  routes take none (`IDEMPOTENCY_KEY_NOT_ACCEPTED`). A key is 1–255
  printable characters (trimmed). A keyed call is retried by the client on a
  network error, 429 or 5xx with the same key.

  Answers are the envelope's `data` (`{:ok, map}`); lists return
  `{:ok, %Lunixi.Page{}}`. On the subscription, plan, customer, card,
  invoice and audit-log lists send `next_cursor` back as `pageToken`
  (`page_size` is the size the gateway reports); on the other lists as
  `cursor`.
  """

  alias Lunixi.{Page, Routes}
  alias Lunixi.Subscriptions.Values

  @type client :: GenServer.server()
  @typedoc "A body or filter map (string or atom keys) or keyword list."
  @type fields :: map() | keyword()
  @type result :: {:ok, term()} | {:error, Lunixi.Error.t()}
  @type page :: {:ok, Page.t()} | {:error, Lunixi.Error.t()}

  @doc """
  Creates a subscription: `customerId`, `planId` and optional
  `paymentCardId`, `paymentMethodId`, `collectionMethod` (`AUTO_CHARGE`,
  `SEND_INVOICE`, `MANUAL`), `priceUpdatePolicy`, `entitlementPolicy`,
  `billingTimezone`, `startsAt`, `chargeOnCreate`, `billingCycleAnchorOverride`,
  `skipTrial`, `metadata`, `routing`. The key is required (argument or the request's
  `idempotencyKey`; both given must agree, otherwise `IDEMPOTENCY_KEY_MISMATCH`).

  `routing` (`Lunixi.Payment.RoutingPin`) is stored on the subscription and
  sent with every period charge and retry. These charges run without the
  buyer, so there is no 3D Secure step: a `STRICT` target that cannot charge
  without it answers 422 `payment.routing.pin_not_eligible` and the charge is
  not retried daily.
  """
  @spec create(client(), fields(), String.t() | nil) :: result()
  def create(client, request, key \\ nil) do
    with {:ok, {body, key}} <- Routes.checked(fn -> create_body(request, key) end),
         do: invoke(client, "create", body: body, idempotency_key: key)
  end

  @doc "One subscription."
  @spec get(client(), String.t()) :: result()
  def get(client, subscription_id),
    do: invoke(client, "get", params: %{"subscriptionId" => subscription_id})

  @doc "Subscriptions. Filters: `customerId`, `status`, `pageSize`, `pageToken`."
  @spec list(client(), fields()) :: page()
  def list(client, filters \\ %{}), do: cursor_page(client, "list", query: filters)

  @doc """
  Cancels a subscription now, or at the period end with `atPeriodEnd: true`;
  optional `reason`.
  """
  @spec cancel(client(), String.t(), fields()) :: result()
  def cancel(client, subscription_id, options \\ []) do
    with {:ok, body} <- Routes.checked(fn -> cancel_body(options) end) do
      invoke(client, "cancel", params: %{"subscriptionId" => subscription_id}, body: body)
    end
  end

  @doc "Pauses billing; `resume_at` (ISO 8601 text or a `DateTime`) resumes it automatically."
  @spec pause(client(), String.t(), String.t() | DateTime.t() | nil) :: result()
  def pause(client, subscription_id, resume_at \\ nil) do
    with {:ok, body} <- Routes.checked(fn -> %{"resumeAt" => optional_text(resume_at)} end) do
      invoke(client, "pause", params: %{"subscriptionId" => subscription_id}, body: body)
    end
  end

  @doc "Resumes a paused subscription."
  @spec resume(client(), String.t()) :: result()
  def resume(client, subscription_id),
    do: invoke(client, "resume", params: %{"subscriptionId" => subscription_id})

  @doc """
  Changes the plan: `newPlanId` and optional `behavior` (`IMMEDIATE` or
  `NEXT_PERIOD`, any case) and `reason`. An `Idempotency-Key` (argument or
  the request's `idempotencyKey`) is sent in the header and the body.
  """
  @spec change_plan(client(), String.t(), fields(), String.t() | nil) :: result()
  def change_plan(client, subscription_id, request, key \\ nil) do
    with {:ok, {body, key}} <- Routes.checked(fn -> change_plan_body(request, key) end) do
      invoke(client, "changePlan",
        params: %{"subscriptionId" => subscription_id},
        body: body,
        idempotency_key: key
      )
    end
  end

  @doc """
  Changes the routing pin of the subscription's charges
  (`POST …/subscriptions/{id}/routing`). `routing` is a pin map (see
  `Lunixi.Payment.RoutingPin.validate/1`) or `nil` to remove the pin (normal
  routing); `reason:` (at most 500 characters) goes to the audit trail. The
  block mark is cleared and an open invoice held by the old pin is charged
  again in the next retry round. Answers the subscription; read its pin with
  `routing/1`.
  """
  @spec update_routing(client(), String.t(), map() | nil, keyword()) :: result()
  def update_routing(client, subscription_id, routing, options \\ []) do
    with {:ok, body} <- update_routing_body(routing, Keyword.get(options, :reason)) do
      invoke(client, "updateRouting",
        params: %{"subscriptionId" => subscription_id},
        body: body,
        null_fields: ["routing"]
      )
    end
  end

  defp update_routing_body(routing, reason) do
    with {:ok, pin} <-
           if(is_nil(routing), do: {:ok, nil}, else: Lunixi.Payment.RoutingPin.validate(routing)) do
      cond do
        reason in [nil, ""] ->
          {:ok, %{"routing" => pin}}

        not is_binary(reason) or String.length(reason) > 500 ->
          Lunixi.Error.invalid("SUBSCRIPTION_VALUE")

        true ->
          {:ok, %{"routing" => pin, "reason" => reason}}
      end
    end
  end

  @doc """
  `routing` of a subscription with a pin (`Lunixi.Subscriptions.Values.routing_fields/0`):
  `%{requested: pin, blocked: nil | %{code:, reason:, at:}}` (`requested` the
  given fields of the pin; `blocked` set while the charges are stopped by the
  pin). `nil` without a pin.
  """
  @spec routing(map() | nil) :: map() | nil
  def routing(%{"data" => data}) when is_map(data), do: routing(data)

  def routing(%{"routing" => %{} = routing}) do
    blocked =
      case routing["blocked"] do
        %{} = block ->
          %{code: text(block["code"]), reason: text(block["reason"]), at: text(block["at"])}

        _ ->
          nil
      end

    %{requested: routing_pin_of(routing["requested"]), blocked: blocked}
  end

  def routing(_), do: nil

  @doc false
  # The given fields of a pin map (`providerCode`, `credentialId`, `mode`).
  def routing_pin_of(%{} = pin) do
    pin
    |> Map.take(Lunixi.Payment.RoutingPin.fields())
    |> Map.filter(fn {_, value} -> is_binary(value) and value != "" end)
  end

  def routing_pin_of(_), do: %{}

  defp text(value) when is_binary(value) and value != "", do: value
  defp text(_), do: nil

  @doc "The audit trail of a subscription. Filters: `limit`, `pageToken`."
  @spec audit_logs(client(), String.t(), fields()) :: page()
  def audit_logs(client, subscription_id, filters \\ %{}),
    do:
      cursor_page(client, "auditLogs",
        params: %{"subscriptionId" => subscription_id},
        query: filters
      )

  @doc "True while the subscription (a map with `status`, or the status) may be billed: `TRIALING`, `ACTIVE`, `PAST_DUE`."
  @spec active?(map() | String.t()) :: boolean()
  def active?(subscription), do: status_of(subscription) in Values.active_states()

  @doc "True for `UPGRADED`, `DOWNGRADED`, `CANCELED` and `EXPIRED`."
  @spec terminal?(map() | String.t()) :: boolean()
  def terminal?(subscription), do: status_of(subscription) in Values.terminal_states()

  @doc """
  The hosted portal URL of a portal link (the answer of
  `Lunixi.Subscriptions.Portal.create_portal_link/3`, or its token).
  """
  @spec portal_url(map() | String.t(), String.t()) :: String.t()
  def portal_url(link, base \\ Values.portal_hosted_base()) do
    token =
      case link do
        token when is_binary(token) -> token
        %{"token" => token} when is_binary(token) -> token
        _ -> ""
      end

    String.trim_trailing(base, "/") <> "/?token=" <> URI.encode(token, &URI.char_unreserved?/1)
  end

  defp status_of(status) when is_binary(status), do: status
  defp status_of(%{"status" => status}) when is_binary(status), do: status
  defp status_of(_), do: ""

  defp create_body(request, key) do
    {body, key} = request |> request_map() |> Routes.with_idempotency_key(key)

    if not is_nil(body["collectionMethod"]),
      do: Routes.value!(Values.collection_methods(), body["collectionMethod"], code("VALUE"))

    Enum.each(~w(chargeOnCreate skipTrial), &boolean!(body, &1))
    if not is_nil(body["metadata"]), do: plain_map!(body["metadata"])

    case Lunixi.Payment.RoutingPin.field(body) do
      {:ok, body} -> {body, key}
      {:error, error} -> Routes.fail!(error.code)
    end
  end

  defp cancel_body(options) do
    options = request_map(options)

    if Enum.any?(Map.keys(options), &(&1 not in ~w(atPeriodEnd reason))),
      do: Routes.fail!(code("FIELD"))

    at_period_end = Map.get(options, "atPeriodEnd", false)
    if not is_boolean(at_period_end), do: Routes.fail!(code("VALUE"))
    %{"cancelAtPeriodEnd" => at_period_end, "reason" => optional_text(options["reason"])}
  end

  defp change_plan_body(request, key) do
    {body, key} = request |> request_map() |> Routes.with_idempotency_key(key)

    body =
      if is_nil(body["behavior"]),
        do: body,
        else:
          Map.put(
            body,
            "behavior",
            Routes.value!(Values.plan_change_behaviors(), upcase(body["behavior"]), code("VALUE"))
          )

    {body, key}
  end

  # ── Shared by the sub-modules ─────────────────────────────────────────────

  @doc false
  # One route of the table; the answer's `data`.
  def invoke(client, name, opts \\ []),
    do: client |> Routes.dispatch(product(), Values.route(name), opts) |> Routes.data()

  @doc false
  # A list route whose paging is `cursor` / `nextCursor`.
  def page(client, name, opts \\ []),
    do: client |> Routes.dispatch(product(), Values.route(name), opts) |> Routes.route_page()

  @doc false
  # A list route whose paging is `pageToken` / `nextPageToken` and `pageSize`.
  def cursor_page(client, name, opts \\ []),
    do:
      client
      |> Routes.dispatch(product(), Values.route(name), opts)
      |> Routes.route_page(page_size: true)

  @doc false
  # A free body: a map or keyword list (anything else is SUBSCRIPTION_REQUEST).
  def changes(client, name, params, changes) do
    with {:ok, body} <- Routes.checked(fn -> request_map(changes) end),
         do: invoke(client, name, params: params, body: body)
  end

  @doc false
  def request_map(request), do: Routes.fields(request, code("REQUEST"))

  @doc false
  # nil, or text (a DateTime as ISO 8601); anything else is SUBSCRIPTION_VALUE.
  def optional_text(nil), do: nil
  def optional_text(%DateTime{} = value), do: DateTime.to_iso8601(value)
  def optional_text(value) when is_binary(value), do: value
  def optional_text(_), do: Routes.fail!(code("VALUE"))

  @doc false
  def boolean!(body, field) do
    if not (is_nil(body[field]) or is_boolean(body[field])), do: Routes.fail!(code("VALUE"))
    :ok
  end

  @doc false
  # An integer of at least `min` (or nil).
  def count!(body, field, min) do
    value = body[field]

    if not (is_nil(value) or (is_integer(value) and value >= min)),
      do: Routes.fail!(code("VALUE"))

    :ok
  end

  @doc false
  def integer_list!(values, min, max) do
    if is_list(values) and Enum.all?(values, &(is_integer(&1) and &1 >= min and &1 <= max)),
      do: values,
      else: Routes.fail!(code("VALUE"))
  end

  @doc false
  def plain_map!(value) do
    if is_map(value) and not is_struct(value), do: value, else: Routes.fail!(code("VALUE"))
  end

  @doc false
  def upcase(value) when is_binary(value), do: String.upcase(value)
  def upcase(value) when is_atom(value), do: value |> Atom.to_string() |> String.upcase()
  def upcase(_), do: Routes.fail!(code("VALUE"))

  @doc false
  def code(suffix), do: "SUBSCRIPTION_" <> suffix

  @doc false
  def product, do: %{code: "SUBSCRIPTION"}
end
