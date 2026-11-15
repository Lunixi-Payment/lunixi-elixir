defmodule Lunixi.Insurance.Checks do
  @moduledoc false
  # Field, filter and Idempotency-Key checks of Lunixi.Insurance. They run
  # inside Lunixi.Routes.checked/1 and stop with Lunixi.Routes.fail!/1:
  # INSURANCE_FIELD (unknown field), INSURANCE_REQUIRED (missing),
  # INSURANCE_VALUE (malformed), INSURANCE_FILTER / INSURANCE_FILTER_VALUE,
  # MONEY_STRING, IDEMPOTENCY_KEY / IDEMPOTENCY_KEY_REQUIRED.

  alias Lunixi.Insurance.Values
  alias Lunixi.{Guards, Routes}

  @cursor_max 512
  @text_max 128

  @doc false
  def object(value) do
    if (is_map(value) and not is_struct(value)) or is_list(value),
      do: Routes.fields(value, "INSURANCE_VALUE"),
      else: Routes.fail!("INSURANCE_VALUE")
  end

  @doc false
  def keys(map, allowed) do
    if Enum.any?(Map.keys(map), &(&1 not in allowed)), do: Routes.fail!("INSURANCE_FIELD")
    map
  end

  @doc false
  def text(value, max \\ nil)
  def text(nil, _max), do: Routes.fail!("INSURANCE_REQUIRED")

  def text(value, max) when is_binary(value) do
    case String.trim(value) do
      "" -> Routes.fail!("INSURANCE_REQUIRED")
      text -> if max && String.length(text) > max, do: Routes.fail!("INSURANCE_VALUE"), else: text
    end
  end

  def text(_, _max), do: Routes.fail!("INSURANCE_VALUE")

  @doc false
  def optional_text(value, max \\ @text_max),
    do: if(Routes.present?(value), do: text(value, max))

  @doc false
  def currency(nil), do: Routes.fail!("INSURANCE_REQUIRED")

  def currency(value) when is_binary(value) do
    currency = value |> String.trim() |> String.upcase()

    if Regex.match?(~r/\A[A-Z]{3}\z/, currency),
      do: currency,
      else: Routes.fail!("INSURANCE_VALUE")
  end

  def currency(_), do: Routes.fail!("INSURANCE_VALUE")

  @doc false
  def uuid(value) do
    id = if is_binary(value), do: String.trim(value)

    if is_binary(id) and
         Regex.match?(~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i, id),
       do: id,
       else: Routes.fail!("INSURANCE_VALUE")
  end

  @doc false
  def positive_minor(value),
    do: if(Lunixi.Money.valid?(value, true), do: value, else: Routes.fail!("MONEY_STRING"))

  @doc false
  # A DateTime or ISO 8601 text with a time zone (the gateway refuses one
  # without a zone with 422).
  def time(%DateTime{} = value), do: DateTime.to_iso8601(value)
  def time(nil), do: Routes.fail!("INSURANCE_REQUIRED")
  def time(value) when is_binary(value), do: text(value)
  def time(_), do: Routes.fail!("INSURANCE_VALUE")

  @doc false
  # `context: %{items: [...]}`: the basket items the payment carries (1–100,
  # `Lunixi.Payment.BasketItem` structs or maps).
  def context(value) do
    context = value |> object() |> keys(~w(items))
    items = context["items"]

    if is_list(items) and length(items) in 1..Values.max_context_items() and
         Enum.all?(items, &is_map/1),
       do: %{"items" => items},
       else: Routes.fail!("INSURANCE_VALUE")
  end

  @doc false
  def required_key(key) do
    if is_nil(key) or (is_binary(key) and String.trim(key) == ""),
      do: Routes.fail!("IDEMPOTENCY_KEY_REQUIRED"),
      else: optional_key(key)
  end

  @doc false
  def optional_key(key) when key in [nil, ""], do: nil

  def optional_key(key) do
    key = if is_binary(key), do: String.trim(key)
    if Guards.link_key?(key), do: key, else: Routes.fail!("IDEMPOTENCY_KEY")
  end

  @doc false
  # Query pairs of one read; `required` filters must be present.
  def query(filters, route, required \\ []) do
    allowed = Values.filters(route)
    filters = if is_nil(filters), do: %{}, else: Routes.fields(filters, "INSURANCE_FILTER")
    if Enum.any?(Map.keys(filters), &(&1 not in allowed)), do: Routes.fail!("INSURANCE_FILTER")

    pairs =
      Enum.flat_map(allowed, fn key ->
        value = filters[key]
        if Routes.present?(value), do: [{key, filter(key, value)}], else: []
      end)

    if Enum.any?(required, &(not List.keymember?(pairs, &1, 0))),
      do: Routes.fail!("INSURANCE_REQUIRED")

    pairs
  end

  defp filter("limit", value) do
    if is_integer(value) and value in 1..Values.max_limit(),
      do: Integer.to_string(value),
      else: Routes.fail!("INSURANCE_FILTER_VALUE")
  end

  defp filter("cursor", value) do
    if is_binary(value) and String.length(value) <= @cursor_max,
      do: value,
      else: Routes.fail!("INSURANCE_FILTER_VALUE")
  end

  defp filter("currency", value), do: currency(value)
  defp filter(key, value) when key in ~w(paymentIntentId connectionId), do: uuid(value)
  defp filter(key, value) when key in ~w(from to), do: time(value)
  defp filter(key, value) when key in ~w(insuranceType parentCode), do: text(value, 64)
  defp filter("merchantOrderId", value), do: text(value, @text_max)

  defp filter("status", value) do
    if value in Values.lead_statuses(),
      do: value,
      else: Routes.fail!("INSURANCE_FILTER_VALUE")
  end

  @doc false
  def reference_kind(kind) do
    if kind in Values.reference_kinds(), do: kind, else: Routes.fail!("INSURANCE_REFERENCE_KIND")
  end

  @doc false
  # The lead `note` is free text sent as given (not trimmed), at most 1000 characters.
  def note(value) do
    if is_binary(value) and length(String.codepoints(value)) <= Values.lead_note_max(),
      do: value,
      else: Routes.fail!("INSURANCE_VALUE")
  end
end
