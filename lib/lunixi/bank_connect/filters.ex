defmodule Lunixi.BankConnect.Filters do
  @moduledoc false
  # Query filters of the bank-connect reads (Lunixi.BankConnect), the POS
  # account lists (Lunixi.BankConnect.PosAccounts) and the transfer,
  # recipient and exchange lists (Lunixi.BankConnect.Transfers,
  # .TransferRecipients, .Fx), checked before anything is sent: unknown
  # filter (BANK_CONNECT_FILTER), value outside its set or malformed
  # (BANK_CONNECT_FILTER_VALUE), amount (MONEY_STRING), min > max
  # (BANK_CONNECT_AMOUNT_RANGE), the booked window (BANK_CONNECT_BOOKED_RANGE)
  # and the POS transaction window (BANK_POS_RANGE).

  alias Lunixi.BankConnect.Values
  alias Lunixi.Routes

  @cursor_max 2048
  @safe_integer 9_007_199_254_740_991
  @day_seconds 86_400
  @day ~r/\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z/

  @doc false
  # Query pairs for `route` (a read name of Values.filters/1, a POS list of
  # Values.pos_filters/1, or "listTransfers" / "listFxOrders" /
  # "listTransferRecipients" with their route's query list).
  def query(filters, route, allowed) do
    Routes.checked(fn ->
      filters = if is_nil(filters), do: %{}, else: Routes.fields(filters, "BANK_CONNECT_FILTER")

      if Enum.any?(Map.keys(filters), &(&1 not in allowed)), do: fail("BANK_CONNECT_FILTER")

      pairs =
        Enum.flat_map(allowed, fn key ->
          value = Map.get(filters, key)
          if Routes.present?(value), do: [{key, value(key, value, route)}], else: []
        end)

      if route == "listTransactions", do: transaction_rules(filters, pairs)
      if route == "listPosTransactions", do: pos_transaction_rules(filters, pairs)
      pairs
    end)
  end

  defp value("limit", value, _route) do
    if is_integer(value) and value in 1..Values.max_limit(),
      do: Integer.to_string(value),
      else: fail("BANK_CONNECT_FILTER_VALUE")
  end

  defp value("cursor", value, _route) do
    if is_binary(value) and byte_size(value) <= @cursor_max,
      do: value,
      else: fail("BANK_CONNECT_FILTER_VALUE")
  end

  defp value("status", value, "listAccounts"), do: one_of(value, Values.account_statuses())
  defp value("status", value, "listTransfers"), do: list_of(value, Values.transfer_statuses())
  defp value("status", value, "listFxOrders"), do: list_of(value, Values.fx_order_statuses())
  defp value("status", value, _route), do: list_of(value, Values.connection_statuses())
  defp value("direction", value, _route), do: one_of(value, Values.transaction_directions())
  defp value("canonicalType", value, _route), do: list_of(value, Values.transaction_types())
  defp value("accountId", value, "listTransfers"), do: id(value)
  defp value("accountId", value, _route), do: id_list(value)
  defp value(key, value, _route) when key in ~w(bankId connectionId terminalId), do: id(value)
  defp value(key, value, "listPosStatement") when key in ~w(from to), do: day(value)
  defp value(key, value, _route) when key in ~w(from to), do: time(value)
  defp value("type", value, _route), do: list_of(value, Values.pos_transaction_types())

  defp value("cardBrand", value, _route) do
    brand = if is_binary(value), do: String.trim(value)

    if is_binary(brand) and Regex.match?(~r/\A[A-Za-z]{1,16}\z/, brand),
      do: brand,
      else: fail("BANK_CONNECT_FILTER_VALUE")
  end

  defp value("provisional", value, _route) when is_boolean(value), do: to_string(value)
  defp value("provisional", _value, _route), do: fail("BANK_CONNECT_FILTER_VALUE")

  defp value("q", value, _route) do
    text = if is_binary(value), do: String.trim(value)

    if is_binary(text) and text != "" and String.length(text) <= Values.recipient_search_max(),
      do: text,
      else: fail("BANK_CONNECT_FILTER_VALUE")
  end

  defp value("currency", value, _route) do
    currency = if is_binary(value), do: value |> String.trim() |> String.upcase()

    if is_binary(currency) and Regex.match?(~r/\A[A-Z]{3}\z/, currency),
      do: currency,
      else: fail("BANK_CONNECT_FILTER_VALUE")
  end

  defp value(key, value, _route) when key in ~w(bookedFrom bookedTo createdFrom createdTo),
    do: time(value)

  defp value(key, value, _route) when key in ~w(minAmountMinor maxAmountMinor) do
    if Lunixi.Money.valid?(value) and String.to_integer(value) <= @safe_integer,
      do: value,
      else: fail("MONEY_STRING")
  end

  defp value(_key, _value, _route), do: fail("BANK_CONNECT_FILTER")

  defp one_of(value, allowed),
    do: if(value in allowed, do: value, else: fail("BANK_CONNECT_FILTER_VALUE"))

  defp list_of(value, allowed),
    do: value |> List.wrap() |> Enum.map_join(",", &one_of(&1, allowed))

  defp id_list(value) do
    ids = List.wrap(value)
    if length(ids) > Values.max_account_filter(), do: fail("BANK_CONNECT_FILTER_VALUE")

    Enum.map_join(ids, ",", fn entry ->
      if is_binary(entry) and String.contains?(entry, ","),
        do: fail("BANK_CONNECT_FILTER_VALUE"),
        else: id(entry)
    end)
  end

  @doc false
  # A trimmed, non-empty identifier.
  def id(value) do
    text = if is_binary(value), do: String.trim(value)
    if text in [nil, ""], do: fail("BANK_CONNECT_FILTER_VALUE"), else: text
  end

  @doc false
  # A `YYYY-MM-DD` date (trimmed); a `Date` is accepted too.
  def day(%Date{} = value), do: Date.to_iso8601(value)

  def day(value) do
    text = if is_binary(value), do: String.trim(value)

    if is_binary(text) and Regex.match?(@day, text),
      do: text,
      else: fail("BANK_CONNECT_FILTER_VALUE")
  end

  defp time(%DateTime{} = value), do: DateTime.to_iso8601(value)

  defp time(value) when is_binary(value) do
    case String.trim(value) do
      "" -> fail("BANK_CONNECT_FILTER_VALUE")
      text -> text
    end
  end

  defp time(_), do: fail("BANK_CONNECT_FILTER_VALUE")

  # `bookedTo` needs `bookedFrom`; when both ends are readable, from <= to and
  # at most 92 days apart; minAmountMinor <= maxAmountMinor.
  defp transaction_rules(filters, pairs) do
    if Routes.present?(filters["bookedTo"]) and not Routes.present?(filters["bookedFrom"]),
      do: fail("BANK_CONNECT_BOOKED_RANGE")

    with {:ok, from} <- instant(filters["bookedFrom"]),
         {:ok, to} <- instant(filters["bookedTo"]) do
      seconds = DateTime.diff(to, from, :second)

      if seconds < 0 or seconds > Values.booked_range_max_days() * @day_seconds,
        do: fail("BANK_CONNECT_BOOKED_RANGE")
    end

    case {List.keyfind(pairs, "minAmountMinor", 0), List.keyfind(pairs, "maxAmountMinor", 0)} do
      {{_, min}, {_, max}} ->
        if String.to_integer(min) > String.to_integer(max), do: fail("BANK_CONNECT_AMOUNT_RANGE")

      _ ->
        :ok
    end
  end

  # When both ends are readable, from <= to and at most 92 days apart;
  # minAmountMinor <= maxAmountMinor.
  defp pos_transaction_rules(filters, pairs) do
    with {:ok, from} <- instant(filters["from"]),
         {:ok, to} <- instant(filters["to"]) do
      seconds = DateTime.diff(to, from, :second)

      if seconds < 0 or seconds > Values.pos_transaction_range_max_days() * @day_seconds,
        do: fail("BANK_POS_RANGE")
    end

    amount_rule(pairs)
  end

  defp amount_rule(pairs) do
    case {List.keyfind(pairs, "minAmountMinor", 0), List.keyfind(pairs, "maxAmountMinor", 0)} do
      {{_, min}, {_, max}} ->
        if String.to_integer(min) > String.to_integer(max), do: fail("BANK_CONNECT_AMOUNT_RANGE")

      _ ->
        :ok
    end
  end

  defp instant(%DateTime{} = value), do: {:ok, value}

  defp instant(value) when is_binary(value) do
    case DateTime.from_iso8601(String.trim(value)) do
      {:ok, time, _offset} -> {:ok, time}
      _ -> :unreadable
    end
  end

  defp instant(_), do: :unreadable

  defp fail(code), do: Routes.fail!(code)
end
