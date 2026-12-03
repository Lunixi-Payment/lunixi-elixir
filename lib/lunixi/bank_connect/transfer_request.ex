defmodule Lunixi.BankConnect.TransferRequest do
  @moduledoc false
  # Calls of Lunixi.BankConnect.Transfers, .TransferRecipients and .Fx through
  # the route table (Values.transfer_routes/0): bodies are whitelisted and
  # their values checked (BANK_TRANSFER_FIELD, BANK_TRANSFER_REQUIRED,
  # BANK_TRANSFER_VALUE, BANK_TRANSFER_RECEIVER, MONEY_STRING); a caller's
  # Idempotency-Key is checked (8–200 printable ASCII) and a missing one
  # becomes a new UUID v4. A keyed call is retried by the client with the same
  # key on a network error, 429 or 5xx.

  alias Lunixi.{Guards, Routes}
  alias Lunixi.BankConnect.{Filters, Values}

  @doc false
  def product,
    do: %{
      code: "BANK_TRANSFER",
      amount_fields: ~w(amountMinor sourceAmountMinor targetAmountMinor),
      drop_blank: true,
      key: :generated,
      key_check: &Guards.link_key?/1
    }

  @doc false
  # A checked write: the table's body rules, then `extra` (value rules of the
  # route) on the plain body.
  def write(client, name, request, key, extra) do
    route = Values.transfer_route(name)

    with {:ok, body} <- Routes.body(product(), name, route, request),
         {:ok, body} <- Routes.checked(fn -> body |> trim_required(route) |> extra.() end) do
      client
      |> Routes.call(product(), name, route, body: body, idempotency_key: key)
      |> Routes.data()
    end
  end

  @doc false
  # A list route with the bank-connect filter rules.
  def list(client, name, filters) do
    route = Values.transfer_route(name)

    with {:ok, pairs} <- Filters.query(filters, name, route.query) do
      client
      |> Routes.call(product(), name, route, query: Map.new(pairs))
      |> Routes.page(:cursor)
    end
  end

  @doc false
  # A read by `connectionId` (purposes, rates).
  def by_connection(client, name, connection_id) do
    with {:ok, id} <- Routes.checked(fn -> required_text(connection_id) end) do
      client
      |> Routes.call(product(), name, Values.transfer_route(name), query: %{"connectionId" => id})
      |> Routes.data()
    end
  end

  @doc false
  # A read of one record by its path identifier.
  def get(client, name, param, id) do
    client
    |> Routes.call(product(), name, Values.transfer_route(name), params: %{param => id})
    |> Routes.data()
  end

  @doc false
  def description(body) do
    case Map.fetch(body, "description") do
      {:ok, value} -> within(value, Values.description_max())
      :error -> :ok
    end

    body
  end

  @doc false
  def within(value, max) do
    if is_binary(value) and length(String.codepoints(value)) <= max,
      do: value,
      else: Routes.fail!("BANK_TRANSFER_VALUE")
  end

  @doc false
  # A receiver or recipient name: 2–140 characters, trimmed.
  def name(value) do
    name = required_text(value)

    if length(String.codepoints(name)) in Values.receiver_name_length(),
      do: name,
      else: Routes.fail!("BANK_TRANSFER_VALUE")
  end

  @doc false
  # A saved recipient nickname: a string of at most 64 characters, trimmed ("" is kept).
  def nickname(value) do
    text = if is_binary(value), do: String.trim(value)

    if is_binary(text) and length(String.codepoints(text)) <= Values.recipient_nickname_max(),
      do: text,
      else: Routes.fail!("BANK_TRANSFER_VALUE")
  end

  @doc false
  # A trimmed, non-empty string.
  def required_text(value) do
    text = if is_binary(value), do: String.trim(value)
    if text in [nil, ""], do: Routes.fail!("BANK_TRANSFER_VALUE"), else: text
  end

  defp trim_required(body, route) do
    Enum.reduce(route.required -- product().amount_fields, body, fn key, body ->
      Map.put(body, key, required_text(body[key]))
    end)
  end
end
