defmodule Lunixi.PhysicalPos.WebhookEvent do
  @moduledoc """
  A verified `physical_pos.*` webhook event (`Lunixi.PhysicalPos.parse_webhook_event/3`).

  - `category`: `"payment"`, `"fiscal_document"`, `"settlement"` or `"other"`.
  - `history_seq`: the payment's history sequence; nil for end-of-day events
    (deduplicate those by `id`).
  - `original`: `%{"paymentId" => ..., "origin" => ...}` of a reversal's
    original payment (`origin` `"API"` or `"DEVICE_DIRECT"`), nil on a root
    payment.
  - `cashier`: `%{"cashierId" => ..., "cashierCode" => ...}` for a payment
    started from a device cashier session, otherwise nil.
  - `device_sale`: true for `physical_pos.payment.device_sale`, a sale made
    directly on the device.
  - `data`: the event payload (amounts are minor-unit strings); `envelope`:
    the whole signed body.
  """
  @derive {Inspect, only: [:id, :type, :category]}
  @enforce_keys [:id, :type, :category, :data, :envelope]
  defstruct [
    :id,
    :type,
    :category,
    :environment,
    :created_at,
    :history_seq,
    :original,
    :cashier,
    :data,
    :envelope,
    device_sale: false
  ]

  @type t :: %__MODULE__{}
end

defimpl Jason.Encoder, for: Lunixi.PhysicalPos.WebhookEvent do
  def encode(event, opts),
    do: Jason.Encode.map(%{id: event.id, type: event.type, data: "[REDACTED]"}, opts)
end

defmodule Lunixi.PhysicalPos.Webhook do
  @moduledoc """
  Verifies and reads a physical POS webhook. There is no way in without the
  signature: the raw body and headers go through `Lunixi.Webhook.verify/3`
  first (signature, event id, timestamp); the payload is read only after it
  passed.

  The event payload is the envelope's `data`; a `payloadJson` envelope (map or
  JSON string) is read the same way. The event type comes from the signed body
  only. Amounts must be minor-unit strings (`"4500"`), as in the HTTP API;
  otherwise the result is `MONEY_STRING`.

  Delivery order is not guaranteed and an event can arrive more than once:
  deduplicate by `id` and ignore an event whose `history_seq` is not greater
  than the last one you applied for the same `data["paymentId"]`.
  """
  alias Lunixi.{Error, JSON}
  alias Lunixi.PhysicalPos.{Events, Money, WebhookEvent}

  @prefix "physical_pos."
  @safe_integer 9_007_199_254_740_991

  @doc """
  Verifies `raw` (the exact request bytes) with `headers` and `opts` (as in
  `Lunixi.Webhook.verify/3`: `:secrets`, `:tolerance_seconds`, `:now`) and
  returns `{:ok, %Lunixi.PhysicalPos.WebhookEvent{}}`. A signature failure is
  `{:error, %Lunixi.Error{kind: :webhook, code: "VERIFICATION_FAILED"}}`; a
  verified event that is not `physical_pos.*` is `PHYSICAL_POS_EVENT`, one
  without data `PHYSICAL_POS_EVENT_DATA`.
  """
  @spec parse(binary(), list(), keyword()) :: {:ok, WebhookEvent.t()} | {:error, Error.t()}
  def parse(raw, headers, opts) do
    with {:ok, event} <- Lunixi.Webhook.verify(raw, headers, opts),
         {:ok, envelope} <- JSON.decode(raw),
         true <- String.starts_with?(event.type, @prefix) || Error.invalid("PHYSICAL_POS_EVENT"),
         {:ok, data} <- payload(envelope),
         true <- Money.valid?(data) || Error.invalid("MONEY_STRING") do
      {:ok,
       %WebhookEvent{
         id: text([envelope["id"], envelope["eventId"], event.id]),
         type: event.type,
         category: category(event.type),
         environment: text([envelope["environment"]]),
         created_at: text([envelope["createdAt"], envelope["occurredAt"], envelope["timestamp"]]),
         history_seq: history_seq(data["historySeq"]),
         original: original(data),
         cashier: cashier(data),
         device_sale: event.type == Events.payment_device_sale(),
         data: data,
         envelope: envelope
       }}
    end
  end

  @doc """
  The original payment of a reversal event: `%{"paymentId", "origin"}` when
  `data["original"]` carries both as non-empty strings (other keys are
  dropped), otherwise nil.
  """
  @spec original(term()) :: map() | nil
  def original(data), do: pair(data, "original", "paymentId", "origin")

  @doc """
  The cashier of a payment event: `%{"cashierId", "cashierCode"}` when
  `data["cashier"]` carries both as non-empty strings (other keys are
  dropped), otherwise nil (no cashier session; the key is absent).
  """
  @spec cashier(term()) :: map() | nil
  def cashier(data), do: pair(data, "cashier", "cashierId", "cashierCode")

  @doc "`\"payment\"`, `\"fiscal_document\"`, `\"settlement\"` or `\"other\"` for an event type."
  @spec category(String.t()) :: String.t()
  def category("physical_pos.payment." <> _), do: "payment"
  def category("physical_pos.fiscal_document." <> _), do: "fiscal_document"
  def category("physical_pos.settlement." <> _), do: "settlement"
  def category(_), do: "other"

  defp pair(data, name, first, second) do
    value = if is_map(data), do: data[name]

    with true <- is_map(value),
         a when is_binary(a) and a != "" <- value[first],
         b when is_binary(b) and b != "" <- value[second] do
      %{first => a, second => b}
    else
      _ -> nil
    end
  end

  defp payload(%{"data" => data}) when is_map(data) and map_size(data) > 0, do: {:ok, data}

  defp payload(%{"payloadJson" => json}) when is_binary(json) do
    case JSON.decode(json) do
      {:ok, data} -> payload(%{"payloadJson" => data})
      _ -> Error.invalid("PHYSICAL_POS_EVENT_DATA")
    end
  end

  defp payload(%{"payloadJson" => data}) when is_map(data) and map_size(data) > 0,
    do: {:ok, data}

  defp payload(_), do: Error.invalid("PHYSICAL_POS_EVENT_DATA")

  defp history_seq(value) when is_integer(value) and abs(value) <= @safe_integer, do: value
  defp history_seq(_), do: nil

  defp text(values), do: Enum.find(values, &(is_binary(&1) and &1 != ""))
end
