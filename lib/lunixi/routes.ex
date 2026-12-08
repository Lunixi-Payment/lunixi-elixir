defmodule Lunixi.Routes do
  @moduledoc false
  # Table-driven calls shared by Lunixi.Wallet, Lunixi.Sanction and the bank
  # transfer and FX clients, plus the request-map, paging and stream helpers
  # Lunixi.BankConnect and Lunixi.Insurance reuse. dispatch/5 is the caller of
  # the subscription, KYC, identity and marketplace tables (see below).
  #
  # A route is a map with the shared catalog's keys (contracts/products):
  # :method, :path, :idempotency_key, and where they apply :required,
  # :optional, :any_of, :query, :binary, :screening.
  #
  # A product describes the checks of one product:
  #   code          error-code prefix ("WALLET" → WALLET_FIELD, WALLET_REQUIRED …)
  #   amount_fields body (and row) fields that carry a minor-unit string
  #   amount_digits longest amount, or nil
  #   nested        %{"route.field" => %{required:, optional:, non_empty:}}
  #   value_sets    %{"route.field" => [allowed values]}
  #   drop_blank    "" counts as left out (otherwise only nil)
  #   key           :required (a missing key is an error) or :generated (a
  #                 missing key becomes a new UUID v4)
  #   key_check     the Idempotency-Key format; key_trim: trim it first
  #
  # Every check runs before anything is sent; a failed one is
  # {:error, %Lunixi.Error{kind: :invalid, code: ...}}.

  alias Lunixi.{Client, Error, Page, Response}

  @methods %{
    "GET" => :get,
    "POST" => :post,
    "PUT" => :put,
    "PATCH" => :patch,
    "DELETE" => :delete
  }
  @safe_integer 9_007_199_254_740_991

  # ── One route ─────────────────────────────────────────────────────────────

  @doc false
  # Options: :params (path parameters by name), :body, :query, :idempotency_key, :accept.
  def call(client, product, name, route, opts \\ []) do
    with {:ok, path} <- path(route.path, Keyword.get(opts, :params, %{})),
         {:ok, query} <- query(product, route, Keyword.get(opts, :query)),
         {:ok, body} <- body(product, name, route, Keyword.get(opts, :body)),
         {:ok, key} <- key(product, route, Keyword.get(opts, :idempotency_key)) do
      request =
        [query: query, body: body, idempotency_key: key]
        |> Enum.reject(fn {_, value} -> is_nil(value) end)
        |> Kernel.++(Keyword.take(opts, [:accept, :actor_id]))

      Client.request(client, Map.fetch!(@methods, route.method), path, request)
    end
  end

  @doc false
  # Fills the `:name` segments of a path template: a non-empty string, trimmed
  # and percent-encoded.
  def path(template, params) do
    checked(fn ->
      template
      |> String.split("/")
      |> Enum.map_join("/", fn
        ":" <> name -> segment(Map.get(params, name))
        part -> part
      end)
    end)
  end

  @doc false
  def segment(value) when is_binary(value) do
    case String.trim(value) do
      text when text in ["", ".", ".."] -> fail!("RESOURCE_ID")
      text -> URI.encode(text, &URI.char_unreserved?/1)
    end
  end

  def segment(_), do: fail!("RESOURCE_ID")

  @doc false
  # The body of a route that takes fields: unknown fields, required fields,
  # the any-of group, amounts, nested rows and value sets. nil for a route
  # without fields.
  def body(product, name, route, request) do
    if Map.has_key?(route, :required) or Map.has_key?(route, :optional) do
      checked(fn -> check_body(product, name, route, request || %{}) end)
    else
      {:ok, nil}
    end
  end

  defp check_body(product, name, route, request) do
    plain =
      request
      |> fields(product.code <> "_REQUEST")
      |> compact(product)
      |> row(Map.get(route, :required, []), Map.get(route, :optional, []), product)

    any_of = Map.get(route, :any_of, [])

    if any_of != [] and not Enum.any?(any_of, &present?(plain[&1])),
      do: fail!(product.code <> "_REQUIRED")

    Map.new(plain, fn {key, value} ->
      label = name <> "." <> key
      value = if key in product.amount_fields, do: amount(product, value), else: value

      value =
        case Map.fetch(Map.get(product, :nested, %{}), label) do
          {:ok, spec} -> rows(product, spec, value)
          :error -> value
        end

      case Map.fetch(Map.get(product, :value_sets, %{}), label) do
        {:ok, allowed} -> one_of(product, allowed, value)
        :error -> :ok
      end

      {key, value}
    end)
  end

  defp row(plain, required, optional, product) do
    if Enum.any?(Map.keys(plain), &(&1 not in required and &1 not in optional)),
      do: fail!(product.code <> "_FIELD")

    if Enum.any?(required, &(not present?(plain[&1]))), do: fail!(product.code <> "_REQUIRED")
    plain
  end

  defp rows(product, spec, value) do
    if not is_list(value) or (Map.get(spec, :non_empty, false) and value == []),
      do: fail!(product.code <> "_VALUE")

    Enum.map(value, fn entry ->
      if not (is_map(entry) and not is_struct(entry)), do: fail!(product.code <> "_VALUE")

      entry
      |> compact(product)
      |> row(spec.required, spec.optional, product)
      |> Map.new(fn {key, item} ->
        {key, if(key in product.amount_fields, do: amount(product, item), else: item)}
      end)
    end)
  end

  defp one_of(product, allowed, value) do
    if Enum.all?(List.wrap(value), &(&1 in allowed)),
      do: :ok,
      else: fail!(product.code <> "_VALUE")
  end

  defp amount(product, value) do
    digits = Map.get(product, :amount_digits)

    if Lunixi.Money.valid?(value, true) and (is_nil(digits) or byte_size(value) <= digits),
      do: value,
      else: fail!("MONEY_STRING")
  end

  defp compact(map, product) do
    blank = if Map.get(product, :drop_blank, false), do: [nil, ""], else: [nil]
    map |> Enum.reject(fn {_, value} -> value in blank end) |> Map.new()
  end

  @doc false
  # Query pairs of a route: only its `query` names; nil and "" are left out;
  # strings, integers, booleans and DateTime values are sent as text.
  def query(_product, _route, nil), do: {:ok, []}

  def query(product, route, filters) do
    code = product.code <> "_FILTER"

    checked(fn ->
      filters = fields(filters, code)
      allowed = Map.get(route, :query, [])

      if Enum.any?(filters, fn {key, value} -> key not in allowed and not is_nil(value) end),
        do: fail!(code)

      Enum.flat_map(allowed, fn key ->
        case Map.get(filters, key) do
          value when value in [nil, ""] -> []
          value -> [{key, scalar(value, code)}]
        end
      end)
    end)
  end

  @doc false
  def scalar(value, _code) when is_binary(value), do: value
  def scalar(value, _code) when is_boolean(value), do: to_string(value)

  def scalar(value, _code) when is_integer(value) and abs(value) <= @safe_integer,
    do: Integer.to_string(value)

  def scalar(%DateTime{} = value, _code), do: DateTime.to_iso8601(value)
  def scalar(_, code), do: fail!(code)

  defp key(product, %{idempotency_key: true}, key) do
    cond do
      key in [nil, ""] and product.key == :generated ->
        {:ok, new_idempotency_key()}

      is_nil(key) or (is_binary(key) and String.trim(key) == "") ->
        Error.invalid("IDEMPOTENCY_KEY_REQUIRED")

      not is_binary(key) ->
        Error.invalid("IDEMPOTENCY_KEY")

      true ->
        key = if Map.get(product, :key_trim, false), do: String.trim(key), else: key
        if product.key_check.(key), do: {:ok, key}, else: Error.invalid("IDEMPOTENCY_KEY")
    end
  end

  defp key(_product, _route, nil), do: {:ok, nil}
  defp key(_product, _route, _key), do: Error.invalid("IDEMPOTENCY_KEY_NOT_ACCEPTED")

  @doc false
  # A new UUID v4 for an Idempotency-Key.
  def new_idempotency_key do
    <<a::48, _::4, b::12, _::2, c::62>> = :crypto.strong_rand_bytes(16)
    hex = Base.encode16(<<a::48, 4::4, b::12, 2::2, c::62>>, case: :lower)
    <<p1::binary-8, p2::binary-4, p3::binary-4, p4::binary-4, p5::binary-12>> = hex
    Enum.join([p1, p2, p3, p4, p5], "-")
  end

  # ── Route tables with a key rule ──────────────────────────────────────────
  #
  # The subscription, KYC, identity and marketplace tables (the shared
  # catalog's SUBSCRIPTION_ROUTES, KYC_ROUTES, IDENTITY_ROUTES and
  # MARKETPLACE_ROUTES) describe a route with :method, :path, :step_up (the
  # gateway wants the per-request signature; this client signs every call),
  # :idempotency_key ("required" | "optional" | "none") and, where they
  # apply, :required / :optional (the body fields; anything else is refused),
  # :free (a map the gateway validates itself), :optional_body (an empty body
  # is sent as no body), :query and :any_query (any scalar filter).
  #
  # The product is %{code: "SUBSCRIPTION"}: the prefix of the error codes
  # (SUBSCRIPTION_FIELD, SUBSCRIPTION_REQUIRED, SUBSCRIPTION_FILTER,
  # SUBSCRIPTION_REQUEST, SUBSCRIPTION_VALUE). Under /api/v1/subscriptions and
  # /api/v1/marketplace every money member of the body, the filters and the
  # answer must be a canonical minor-unit string (MONEY_STRING).

  @wire_money ~r{\A/api/v1/(?:subscriptions|marketplace)(?:/|\z)}

  @doc false
  # Options: :params (path parameters by name), :body, :query, :idempotency_key.
  def dispatch(client, product, route, opts \\ []) do
    money = Regex.match?(@wire_money, route.path)

    with {:ok, path} <- path(route.path, Keyword.get(opts, :params, %{})),
         {:ok, key} <- route_key(route.idempotency_key, Keyword.get(opts, :idempotency_key)),
         {:ok, query} <- route_query(product, route, Keyword.get(opts, :query), money),
         {:ok, body} <-
           route_body(
             product,
             route,
             Keyword.get(opts, :body),
             Keyword.get(opts, :null_fields, [])
           ),
         true <- (not money or Lunixi.Money.wire_fields?(body)) || Error.invalid("MONEY_STRING") do
      request =
        Enum.reject([query: query, body: body, idempotency_key: key], fn {_, value} ->
          is_nil(value)
        end)

      client
      |> Client.request(Map.fetch!(@methods, route.method), path, request)
      |> wire_money_answer(money)
    end
  end

  defp route_key(rule, nil),
    do: if(rule == "required", do: Error.invalid("IDEMPOTENCY_KEY_REQUIRED"), else: {:ok, nil})

  defp route_key("none", _key), do: Error.invalid("IDEMPOTENCY_KEY_NOT_ACCEPTED")

  defp route_key(rule, key) when is_binary(key) do
    key = String.trim(key)

    cond do
      key == "" and rule == "required" -> Error.invalid("IDEMPOTENCY_KEY_REQUIRED")
      Lunixi.Guards.route_key?(key) -> {:ok, key}
      true -> Error.invalid("IDEMPOTENCY_KEY")
    end
  end

  defp route_key(_rule, _key), do: Error.invalid("IDEMPOTENCY_KEY")

  defp route_query(_product, _route, nil, _money), do: {:ok, []}

  defp route_query(product, route, filters, money) do
    code = product.code <> "_FILTER"

    with {:ok, plain} <- checked(fn -> fields(filters, code) end),
         true <- (not money or Lunixi.Money.wire_fields?(plain)) || Error.invalid("MONEY_STRING") do
      if Map.get(route, :any_query, false),
        do: query(product, %{query: plain |> Map.keys() |> Enum.sort()}, plain),
        else: query(product, route, plain)
    end
  end

  # A nil body field is left out, except the wire names in `null_fields`: those
  # are sent as an explicit JSON null (a required one is then present).
  defp route_body(product, route, body, null_fields) do
    checked(fn ->
      cond do
        Map.has_key?(route, :required) or Map.has_key?(route, :optional) ->
          map = request_map(body, product)
          explicit_null = Enum.filter(null_fields, &(Map.has_key?(map, &1) and is_nil(map[&1])))

          map
          |> compact(product)
          |> row(
            Map.get(route, :required, []) -- explicit_null,
            Map.get(route, :optional, []),
            product
          )
          |> Map.merge(Map.new(explicit_null, &{&1, nil}))
          |> optional_body(route)

        Map.get(route, :free, false) ->
          body |> request_map(product) |> compact(product) |> optional_body(route)

        is_nil(body) ->
          nil

        true ->
          fail!(product.code <> "_FIELD")
      end
    end)
  end

  defp request_map(nil, _product), do: %{}
  defp request_map(body, product), do: fields(body, product.code <> "_REQUEST")

  defp optional_body(plain, route) do
    if Map.get(route, :optional_body, false) and plain == %{}, do: nil, else: plain
  end

  defp wire_money_answer({:ok, %Response{envelope: envelope}} = result, true) do
    if Lunixi.Money.wire_fields?(envelope), do: result, else: Error.invalid("MONEY_STRING")
  end

  defp wire_money_answer(result, _money), do: result

  @doc false
  # The Idempotency-Key of a request whose body carries one as well
  # (`idempotencyKey`): the argument or the body's own, trimmed; both given
  # must agree (IDEMPOTENCY_KEY_MISMATCH). Returns the body with the key in
  # it (or without the field when there is none) and the key.
  def with_idempotency_key(body, key) do
    own = body["idempotencyKey"]

    if not (is_nil(own) or is_binary(own)) or not (is_nil(key) or is_binary(key)),
      do: fail!("IDEMPOTENCY_KEY")

    case {trimmed(own), trimmed(key)} do
      {own, given} when is_binary(own) and is_binary(given) and own != given ->
        fail!("IDEMPOTENCY_KEY_MISMATCH")

      {nil, nil} ->
        {Map.delete(body, "idempotencyKey"), nil}

      {own, given} ->
        {Map.put(body, "idempotencyKey", given || own), given || own}
    end
  end

  defp trimmed(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      text -> text
    end
  end

  defp trimmed(_), do: nil

  @doc false
  # `value` when it is one of `allowed`; otherwise fails with `code`.
  def value!(allowed, value, code), do: if(value in allowed, do: value, else: fail!(code))

  @doc false
  # Trimmed non-empty text; otherwise fails with `code`.
  def text!(value, code) do
    case trimmed(value) do
      nil -> fail!(code)
      text -> text
    end
  end

  @doc false
  # A list answer of the route tables as %Lunixi.Page{}: rows in data (a list)
  # or in data.items / operations / rows; the cursor from pageInfo
  # (nextCursor or endCursor; a pageInfo naming neither is the last page),
  # otherwise nextCursor / nextPageToken in data or at the envelope root;
  # has_more from pageInfo.hasMore, otherwise whether there is a cursor;
  # total_count from pageInfo.totalCount, data.totalCount or data.total.
  # `page_size: true` also fills page_size (the root pageSize, otherwise the
  # number of rows).
  def route_page(result, opts \\ [])

  def route_page({:ok, %Response{envelope: envelope, data: data}}, opts) do
    root = if is_map(envelope), do: envelope, else: %{}
    container = if is_map(data), do: data, else: %{}

    rows =
      if is_list(data),
        do: data,
        else: ~w(items operations rows) |> Enum.map(&container[&1]) |> Enum.find([], &is_list/1)

    info = Enum.find([container["pageInfo"], root["pageInfo"]], &is_map/1)
    token = route_cursor(info, container, root)
    items = Enum.filter(rows, &(is_map(&1) and not is_struct(&1)))

    total =
      Enum.find(
        [if(info, do: info["totalCount"]), container["totalCount"], container["total"]],
        &(is_integer(&1) and &1 in 0..@safe_integer)
      )

    page_size =
      if Keyword.get(opts, :page_size, false),
        do: if(is_integer(root["pageSize"]), do: root["pageSize"], else: length(items))

    {:ok,
     %Page{
       items: items,
       has_more:
         if(info && is_boolean(info["hasMore"]), do: info["hasMore"], else: not is_nil(token)),
       next_cursor: token,
       total_count: total,
       page_size: page_size,
       data: if(is_map(data) or is_list(data), do: data, else: %{})
     }}
  end

  def route_page(error, _opts), do: error

  defp route_cursor(info, container, root) do
    cond do
      is_map(info) and (text(info["nextCursor"]) || text(info["endCursor"])) ->
        text(info["nextCursor"]) || text(info["endCursor"])

      is_map(info) and (Map.has_key?(info, "nextCursor") or Map.has_key?(info, "endCursor")) ->
        nil

      true ->
        Enum.find_value(
          [
            container["nextCursor"],
            container["nextPageToken"],
            root["nextPageToken"],
            root["nextCursor"]
          ],
          &text/1
        )
    end
  end

  @doc false
  # The envelope root merged with a map `data` (answers that put their fields
  # at the root, under data, or both).
  def merged({:ok, %Response{envelope: envelope}}) do
    root = if is_map(envelope), do: envelope, else: %{}
    data = if is_map(root["data"]), do: root["data"], else: %{}
    {:ok, root |> Map.delete("data") |> Map.merge(data)}
  end

  def merged(error), do: error

  # ── Request maps ──────────────────────────────────────────────────────────

  @doc false
  # A request or filter map (string or atom keys) or keyword list as a
  # string-keyed map; nested maps too. DateTime and Date values become ISO
  # 8601 text and a basket item its wire map.
  def fields(value, code) when is_map(value) and not is_struct(value), do: stringify(value, code)

  def fields(value, code) when is_list(value) do
    if Keyword.keyword?(value), do: stringify(Map.new(value), code), else: fail!(code)
  end

  def fields(_, code), do: fail!(code)

  defp stringify(%DateTime{} = value, _code), do: DateTime.to_iso8601(value)
  defp stringify(%Date{} = value, _code), do: Date.to_iso8601(value)

  defp stringify(%Lunixi.Payment.BasketItem{} = item, code),
    do: item |> Lunixi.Payment.BasketItem.to_map() |> stringify(code)

  defp stringify(value, _code) when is_struct(value), do: value

  defp stringify(value, code) when is_map(value),
    do: Map.new(value, fn {key, entry} -> {key_text(key, code), stringify(entry, code)} end)

  defp stringify(value, code) when is_list(value), do: Enum.map(value, &stringify(&1, code))
  defp stringify(value, _code), do: value

  defp key_text(key, _code) when is_binary(key), do: key
  defp key_text(key, _code) when is_atom(key), do: Atom.to_string(key)
  defp key_text(_, code), do: fail!(code)

  @doc false
  # Not nil, not "" and not an empty list.
  def present?(value), do: value not in [nil, "", []]

  # ── Answers ───────────────────────────────────────────────────────────────

  @doc false
  def data({:ok, %Response{data: data}}), do: {:ok, data}
  def data(error), do: error

  @doc false
  # A binary 2xx answer (image, PDF, CSV): non-empty bytes whose content type
  # starts with `type`; anything else is a :response error with `code`.
  def binary({:ok, %Response{content_type: content_type, bytes: bytes}} = result, type, code)
      when is_binary(content_type) and byte_size(bytes) > 0 do
    if String.starts_with?(String.downcase(content_type), type),
      do: result,
      else: {:error, %Error{kind: :response, code: code}}
  end

  def binary({:ok, _}, _type, code), do: {:error, %Error{kind: :response, code: code}}
  def binary(error, _type, _code), do: error

  @doc false
  # A list answer as %Lunixi.Page{}.
  #   :cursor   rows in data.items; paging in the envelope's pageInfo (a copy
  #             inside data is read as a fallback); has_more needs a cursor.
  #   :wallet   rows in data.items, or the first list in data; the cursor is
  #             data.nextCursor or pageInfo.nextCursor.
  #   :sanction rows in data (a list) or data.items; cursor as :wallet;
  #             total_count from data or pageInfo.
  def page({:ok, %Response{data: data, page_info: page_info}}, style) do
    payload = if is_map(data) or is_list(data), do: data, else: %{}
    map = if is_map(payload), do: payload, else: %{}

    info =
      cond do
        is_map(page_info) -> page_info
        is_map(map["pageInfo"]) -> map["pageInfo"]
        true -> %{}
      end

    cursor =
      if style == :cursor,
        do: text(info["nextCursor"]),
        else: text(map["nextCursor"]) || text(info["nextCursor"])

    has_more =
      cond do
        is_nil(cursor) -> false
        style == :cursor -> info["hasMore"] == true
        is_boolean(info["hasMore"]) -> info["hasMore"]
        true -> true
      end

    total = if style == :sanction, do: map["totalCount"] || info["totalCount"]

    {:ok,
     %Page{
       items: items(style, payload),
       has_more: has_more,
       next_cursor: cursor,
       total_count: if(is_integer(total) and total in 0..@safe_integer, do: total),
       data: payload
     }}
  end

  def page(error, _style), do: error

  defp items(_style, payload) when is_list(payload), do: payload
  defp items(_style, %{"items" => items}) when is_list(items), do: items

  defp items(:wallet, payload),
    do: payload |> Map.values() |> Enum.find([], &is_list/1)

  defp items(_style, _payload), do: []

  defp text(value) when is_binary(value) and value != "", do: value
  defp text(_), do: nil

  @doc false
  # Every row of a list call as a lazy Stream; a failed page raises its error.
  def stream(fetch, filters, code) do
    Stream.resource(
      fn ->
        case checked(fn -> if is_nil(filters), do: %{}, else: fields(filters, code) end) do
          {:ok, base} -> {base, base["cursor"]}
          {:error, error} -> raise error
        end
      end,
      fn
        :done ->
          {:halt, :done}

        {base, cursor} ->
          filters = if is_nil(cursor), do: base, else: Map.put(base, "cursor", cursor)

          case fetch.(filters) do
            {:ok, %Page{items: items, has_more: true, next_cursor: next}} -> {items, {base, next}}
            {:ok, %Page{items: items}} -> {items, :done}
            {:error, error} -> raise error
          end
      end,
      fn _ -> :ok end
    )
  end

  # ── Checks ────────────────────────────────────────────────────────────────

  @doc false
  # Runs a check that may call fail!/1 and returns {:ok, result} or the error.
  def checked(fun) do
    {:ok, fun.()}
  catch
    {__MODULE__, error} -> {:error, error}
  end

  @doc false
  def fail!(code), do: throw({__MODULE__, %Error{kind: :invalid, code: code}})

  @doc false
  # fail!/1 naming the field paths (never their values).
  def fail!(code, fields),
    do: throw({__MODULE__, %Error{kind: :invalid, code: code, fields: fields}})

  @doc false
  # fail!/2 with the check's sub-reason (a code, never a value).
  def fail!(code, fields, reason),
    do: throw({__MODULE__, %Error{kind: :invalid, code: code, fields: fields, reason: reason}})
end
