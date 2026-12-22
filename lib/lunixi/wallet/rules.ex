defmodule Lunixi.Wallet.Rules do
  @moduledoc false
  # Checks of the wallet customer session and portal routes, run before
  # anything is sent: the body taken whole (unknown or missing fields, field
  # rules, pass-through objects, amounts), the query (unknown filters,
  # required_query, rules), the key rule (required, optional with a pattern,
  # or refused), customerContact and the end-user IP. A failure is
  # {:error, %Lunixi.Error{kind: :invalid}} naming the field in `fields`,
  # never its value (passwords and codes included).
  #
  # `prefix` is the error-code prefix: "WALLET" (customer session routes) or
  # "WALLET_PORTAL" → WALLET_PORTAL_FIELD, _REQUIRED, _FILTER, _VALUE.

  alias Lunixi.{Error, Routes}

  @email ~r/\A[^\s@]+@[^\s@]+\.[^\s@]+\z/

  @doc false
  # The checked request of one route: %{method:, path:, query:, body:, key:}.
  # opts: :params, :body, :query, :idempotency_key; spec: :prefix, :rules,
  # :key_pattern, :amount_fields, :pass_through.
  def build(name, route, opts, spec) do
    prefix = spec.prefix

    with {:ok, path} <- Routes.path(route.path, Keyword.get(opts, :params, %{})),
         {:ok, query} <-
           Routes.checked(fn ->
             query!(name, route, spec.rules, Keyword.get(opts, :query), prefix)
           end),
         {:ok, body} <-
           Routes.checked(fn -> body!(name, route, Keyword.get(opts, :body), spec) end),
         {:ok, key} <-
           key(route, Keyword.get(opts, :idempotency_key), Map.get(spec, :key_pattern)) do
      {:ok, %{method: route.method, path: path, query: query, body: body, key: key}}
    end
  end

  defp query!(name, route, rules, filters, prefix) do
    allowed = Map.get(route, :query, [])
    code = prefix <> "_FILTER"
    given = if is_nil(filters), do: %{}, else: Routes.fields(filters, code)
    given = given |> Enum.reject(fn {_, value} -> value in [nil, ""] end) |> Map.new()

    if Enum.any?(Map.keys(given), &(&1 not in allowed)), do: Routes.fail!(code)

    missing = Enum.reject(Map.get(route, :required_query, []), &Map.has_key?(given, &1))

    if missing != [],
      do: Routes.fail!(prefix <> "_REQUIRED", Enum.map(missing, &(name <> "." <> &1)))

    checked = apply!(name, rules, given, prefix)

    Enum.flat_map(allowed, fn key ->
      case Map.fetch(checked, key) do
        {:ok, value} -> [{key, Routes.scalar(value, code)}]
        :error -> []
      end
    end)
  end

  defp body!(name, route, body, spec) do
    prefix = spec.prefix

    cond do
      Map.has_key?(route, :required) or Map.has_key?(route, :optional) ->
        plain =
          (body || %{})
          |> Routes.fields(prefix <> "_REQUEST")
          |> Enum.reject(fn {_, value} -> is_nil(value) end)
          |> Map.new()

        required = Map.get(route, :required, [])
        allowed = required ++ Map.get(route, :optional, [])
        if Enum.any?(Map.keys(plain), &(&1 not in allowed)), do: Routes.fail!(prefix <> "_FIELD")

        missing = Enum.reject(required, &Routes.present?(plain[&1]))

        if missing != [],
          do: Routes.fail!(prefix <> "_REQUIRED", Enum.map(missing, &(name <> "." <> &1)))

        plain = apply!(name, spec.rules, plain, prefix)

        for field <- Map.get(spec, :pass_through, []),
            Map.has_key?(plain, field) and
              not (is_map(plain[field]) and not is_struct(plain[field])),
            do: Routes.fail!(prefix <> "_VALUE", [name <> "." <> field])

        plain = amounts!(plain, Map.get(spec, :amount_fields, []))

        if Map.has_key?(plain, "customerContact"),
          do: Map.put(plain, "customerContact", customer_contact!(plain)),
          else: plain

      body in [nil, %{}, []] ->
        nil

      true ->
        Routes.fail!(prefix <> "_FIELD")
    end
  end

  defp amounts!(plain, fields) do
    Map.new(plain, fn {key, value} ->
      if key in fields and not (Lunixi.Money.valid?(value, true) and byte_size(value) <= 18),
        do: Routes.fail!("MONEY_STRING"),
        else: {key, value}
    end)
  end

  @doc false
  # Applies the field rules to the present values; returns the values to send.
  def apply!(name, rules, values, prefix) do
    Map.new(values, fn {field, value} ->
      case Map.fetch(rules, field) do
        {:ok, rule} -> {field, check!(name <> "." <> field, rule, value, prefix)}
        :error -> {field, value}
      end
    end)
  end

  defp check!(label, %{int: bounds}, value, prefix) do
    number =
      cond do
        is_integer(value) -> value
        is_binary(value) and Regex.match?(~r/\A\d+\z/, value) -> String.to_integer(value)
        true -> nil
      end

    min = Map.get(bounds, :min)
    max = Map.get(bounds, :max)

    if is_integer(number) and (is_nil(min) or number >= min) and (is_nil(max) or number <= max),
      do: number,
      else: Routes.fail!(prefix <> "_VALUE", [label])
  end

  defp check!(label, %{list: spec}, value, prefix) do
    items = if is_binary(value), do: String.split(value, ","), else: value

    valid =
      is_list(items) and items != [] and length(items) <= spec.max and
        Enum.all?(items, &(is_binary(&1) and Regex.match?(spec.pattern, &1)))

    if valid, do: Enum.join(items, ","), else: Routes.fail!(prefix <> "_VALUE", [label])
  end

  defp check!(label, rule, value, prefix) do
    if not is_binary(value) or not String.valid?(value),
      do: Routes.fail!(prefix <> "_VALUE", [label])

    text = if Map.get(rule, :trim, false), do: String.trim(value), else: value
    length = utf16_length(text)

    valid =
      (is_nil(rule[:min]) or length >= rule.min) and (is_nil(rule[:max]) or length <= rule.max) and
        (is_nil(rule[:one_of]) or text in rule.one_of) and
        (is_nil(rule[:pattern]) or Regex.match?(rule.pattern, text)) and
        (not Map.get(rule, :email, false) or Regex.match?(@email, text))

    if valid, do: text, else: Routes.fail!(prefix <> "_VALUE", [label])
  end

  defp utf16_length(text),
    do: text |> String.to_charlist() |> Enum.reduce(0, &(&2 + if(&1 > 0xFFFF, do: 2, else: 1)))

  # The key of a route: required (`idempotency_key: true`), optional
  # (`idempotency_key_optional`) or refused. `pattern` is the format the
  # gateway checks; otherwise 1–128 printable characters, trimmed.
  defp key(route, key, pattern) do
    required = Map.get(route, :idempotency_key, false)
    optional = Map.get(route, :idempotency_key_optional, false)

    cond do
      is_nil(key) and required ->
        Error.invalid("IDEMPOTENCY_KEY_REQUIRED")

      is_nil(key) ->
        {:ok, nil}

      not required and not optional ->
        Error.invalid("IDEMPOTENCY_KEY_NOT_ACCEPTED")

      not is_binary(key) ->
        Error.invalid("IDEMPOTENCY_KEY")

      String.trim(key) == "" ->
        Error.invalid("IDEMPOTENCY_KEY_REQUIRED")

      true ->
        key = String.trim(key)
        valid = if pattern, do: Regex.match?(pattern, key), else: Lunixi.Guards.wallet_key?(key)
        if valid, do: {:ok, key}, else: Error.invalid("IDEMPOTENCY_KEY")
    end
  end

  @doc false
  # customerContact of create end user: only `email` (trimmed, at most 160
  # characters, an e-mail address), with externalCustomerId and accountType
  # PERSONAL. Returns the contact to send.
  def customer_contact!(plain) do
    contact = plain["customerContact"]

    if not (is_map(contact) and not is_struct(contact)),
      do: Routes.fail!("WALLET_VALUE", ["createEndUser.customerContact"])

    fields =
      contact
      |> Routes.fields("WALLET_VALUE")
      |> Enum.reject(fn {_, value} -> is_nil(value) end)
      |> Map.new()

    if Enum.any?(Map.keys(fields), &(&1 not in Lunixi.Wallet.Values.customer_contact_fields())),
      do: Routes.fail!("WALLET_FIELD", ["createEndUser.customerContact"])

    email = if is_binary(fields["email"]), do: String.trim(fields["email"]), else: ""

    if email == "" or utf16_length(email) > 160 or not Regex.match?(@email, email),
      do: Routes.fail!("WALLET_VALUE", ["createEndUser.customerContact.email"])

    external = plain["externalCustomerId"]

    if not (is_binary(external) and String.trim(external) != ""),
      do: Routes.fail!("WALLET_REQUIRED", ["createEndUser.externalCustomerId"])

    if plain["accountType"] != "PERSONAL",
      do: Routes.fail!("WALLET_VALUE", ["createEndUser.accountType"])

    %{"email" => email}
  end

  @doc false
  # The create-end-user body with a checked customerContact (the rest is
  # checked by the route table).
  def end_user_request(request) do
    Routes.checked(fn ->
      plain = Routes.fields(request || %{}, "WALLET_REQUEST")
      end_user_phone!(plain)

      if is_nil(plain["customerContact"]),
        do: plain,
        else: Map.put(plain, "customerContact", customer_contact!(plain))
    end)
  end

  # phone is required for PERSONAL. A BUSINESS end user may be opened without
  # it; then externalCustomerId is required (the wallet cannot be found by phone).
  defp end_user_phone!(plain) do
    unless text?(plain["phone"]) do
      if plain["accountType"] != "BUSINESS",
        do: Routes.fail!("WALLET_REQUIRED", ["createEndUser.phone"])

      if not text?(plain["externalCustomerId"]),
        do: Routes.fail!("WALLET_REQUIRED", ["createEndUser.externalCustomerId"])
    end

    :ok
  end

  defp text?(value), do: is_binary(value) and String.trim(value) != ""

  @doc false
  # X-Lunixi-End-User-Ip: the end user's IP (IPv4 or IPv6), trimmed; a signal only.
  def end_user_ip(nil), do: {:ok, nil}

  def end_user_ip(value) when is_binary(value) do
    text = String.trim(value)

    case :inet.parse_strict_address(String.to_charlist(text)) do
      {:ok, _} -> {:ok, text}
      _ -> Error.invalid("END_USER_IP")
    end
  end

  def end_user_ip(_), do: Error.invalid("END_USER_IP")
end
