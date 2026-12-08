defmodule Lunixi.Fraud do
  @moduledoc """
  Typed fraud evaluation/event operations. Tenant identity always comes from credentials.

  UK APP reimbursement claims are opened with `Lunixi.Fraud.UkClaims.open/3`;
  named lists (`@list:<slug>` in rule values) are managed with
  `Lunixi.Fraud.NamedLists`; past events, outcome labels, list entries and
  customer profiles are imported with `Lunixi.Fraud.HistoryImports`; webhook
  event types are in `Lunixi.Fraud.Events`.

  The `evaluate/2` answer may carry `data["warnings"]`
  (`%{"code" => "field_missing", "field" => ..., "affects" => ...}`): request
  fields that were missing and the check family that is weaker without them.
  Informational only, a warning never changes the decision; the values are in
  `Lunixi.Fraud.DecisionWarningValues`.
  """
  @fields ~w(integrationMode productContext transactionRef channel surface stage operationKind authModeRequested authModeApplied subMerchantRef subjectType subjectId paymentRail transferDirection merchantGroupIds paymentId payment bankTransfer cryptoTransfer walletOperation billPayment loanApplication payout pointOfSale customer device session merchant mobileApp telemetry metadata identitySnapshot identityAssertion)
  @batch_limit 500
  @event_fields ~w(eventId subjectType eventType occurredAt)
  @doc """
  Evaluates a transaction; rejects unknown top-level fields including tenantId.
  A card-present transaction sends channel `"card_present"` and `"pointOfSale"`;
  an unknown `pointOfSale` key returns code `FRAUD_POINT_OF_SALE`
  (`Lunixi.Fraud.CardPresentValues`).
  """
  def evaluate(client, body) when is_map(body) do
    cond do
      not Enum.all?(Map.keys(body), &(&1 in @fields)) ->
        Lunixi.Error.invalid("FRAUD_FIELD")

      not Lunixi.Fraud.CardPresentValues.valid_point_of_sale?(body["pointOfSale"]) ->
        Lunixi.Error.invalid("FRAUD_POINT_OF_SALE")

      true ->
        Lunixi.Client.request(client, :post, "/api/v1/fraud/decisions/evaluate", body: body)
    end
  end

  def evaluate(_, _), do: Lunixi.Error.invalid("FRAUD_OBJECT")
  @doc "Ingests a stable transaction event with a persisted key."
  def record_event(client, body, key) when is_map(body) do
    if event?(body) and Lunixi.Guards.key?(key) do
      Lunixi.Client.request(client, :post, "/api/v1/fraud/events/transactions",
        body: body,
        idempotency_key: key
      )
    else
      Lunixi.Error.invalid("FRAUD_EVENT_OR_KEY")
    end
  end

  def record_event(_, _, _), do: Lunixi.Error.invalid("FRAUD_EVENT")

  @doc """
  Ingests up to #{@batch_limit} transaction events in one signed call
  (`POST /api/v1/fraud/events/transactions/batch`, sent as a JSON array). Each
  event needs `eventId`, `subjectType`, `eventType` and `occurredAt`; an empty,
  oversized or malformed batch returns code `FRAUD_EVENT_BATCH` before any
  request. The idempotency key is optional; when given it is reused on retries.
  """
  def record_batch(client, events, key \\ nil)

  def record_batch(client, events, key)
      when is_list(events) and events != [] and length(events) <= @batch_limit do
    if Enum.all?(events, &event?/1),
      do:
        Lunixi.Client.request(client, :post, "/api/v1/fraud/events/transactions/batch",
          body: events,
          idempotency_key: key
        ),
      else: Lunixi.Error.invalid("FRAUD_EVENT_BATCH")
  end

  def record_batch(_, _, _), do: Lunixi.Error.invalid("FRAUD_EVENT_BATCH")
  @doc "Lists decision logs and preserves pageInfo."
  def decisions(client, query \\ []),
    do: Lunixi.Client.request(client, :get, "/api/v1/fraud/decision-logs", query: query)

  @doc """
  The most recent decision for a payment (`GET /api/v1/fraud/decision-logs?paymentId=…&limit=1`):
  `{:ok, decision}` with the decision log map, or `{:ok, nil}` when the payment
  has none.
  """
  def latest_for_payment(client, payment_id) do
    if Lunixi.Guards.id?(payment_id) do
      with {:ok, response} <- decisions(client, [{"paymentId", payment_id}, {"limit", "1"}]),
           do: {:ok, first_decision(response.data)}
    else
      Lunixi.Error.invalid("PAYMENT_ID")
    end
  end

  @doc "Reads one decision by trace ID."
  def decision(client, id),
    do:
      if(Lunixi.Guards.id?(id),
        do: Lunixi.Client.request(client, :get, "/api/v1/fraud/decision-logs/" <> id),
        else: Lunixi.Error.invalid("TRACE_ID")
      )

  defp event?(event) when is_map(event) and not is_struct(event),
    do: Enum.all?(@event_fields, &(is_binary(event[&1]) and event[&1] != ""))

  defp event?(_), do: false

  defp first_decision([decision | _]) when is_map(decision), do: decision
  defp first_decision(%{"items" => [decision | _]}) when is_map(decision), do: decision
  defp first_decision(_), do: nil
end
