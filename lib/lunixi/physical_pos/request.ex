defmodule Lunixi.PhysicalPos.Request do
  @moduledoc false
  # Request checks shared by Lunixi.PhysicalPos and Lunixi.PhysicalPosManagement:
  # field lists, card data (field names and card-number values), filters,
  # Idempotency-Key, paging, the payment-write attempt loop and error mapping.
  # Every check runs before anything is sent.

  alias Lunixi.{Client, Error, Response}

  alias Lunixi.PhysicalPos.{
    CardData,
    CardDataRejectedError,
    Money,
    OutcomeUnknownError,
    Page,
    PaymentWriteResult,
    RateLimitError,
    Values,
    VoidAfterSettlementError,
    WriteResult
  }

  @base "/api/v1/physical-pos"
  @safe_integer 9_007_199_254_740_991
  @amount_filters ~w(amountFromMinor amountToMinor)
  @free_text_filters ~w(merchantReference q)
  @sale_item_kinds %{
    "lineNo" => "int*",
    "name" => "string*",
    "quantityMilli" => "int*",
    "unitCode" => "string*",
    "unitPriceMinor" => "money*",
    "taxGroupCode" => "string*",
    "lineTotalMinor" => "money*",
    "barcode" => "string"
  }
  @refund_item_kinds %{"lineNo" => "int*", "quantityMilli" => "int*", "amountMinor" => "money"}

  # ── Bodies ────────────────────────────────────────────────────────────────

  @doc false
  # Card-data keys first (CardDataRejectedError), then unknown fields, required
  # fields and value types (Lunixi.Error codes), then card-number values in
  # the free-text fields the gateway scans.
  def body(request, name) do
    spec = Values.request_spec(name)

    checked(fn ->
      request = request(request, "PHYSICAL_POS_REQUEST")
      reject_card_data(request, "(body)")
      assert_keys(request, Enum.map(spec, &elem(&1, 0)), "PHYSICAL_POS_FIELD")

      out =
        Enum.reduce(spec, %{}, fn {field, kind}, out ->
          case Map.fetch(request, field) do
            :error ->
              if required?(kind), do: invalid("PHYSICAL_POS_REQUIRED"), else: out

            {:ok, value} ->
              put(out, field, check(kind, value))
          end
        end)

      reject_card_numbers(out)
      out
    end)
  end

  defp check(spec, value) do
    kind = String.trim_trailing(spec, "*") |> String.trim_trailing("?")

    cond do
      kind == "money" ->
        if Lunixi.Money.valid?(value, true), do: {:ok, value}, else: invalid("MONEY_STRING")

      is_nil(value) ->
        cond do
          String.ends_with?(spec, "?") -> {:ok, nil}
          required?(spec) -> invalid("PHYSICAL_POS_REQUIRED")
          true -> :omit
        end

      value == "" and not required?(spec) ->
        :omit

      true ->
        {:ok, typed(kind, value)}
    end
  end

  defp typed("string", value) when is_binary(value) and value != "", do: value
  defp typed("int", value) when is_integer(value) and abs(value) <= @safe_integer, do: value
  defp typed("bool", value) when is_boolean(value), do: value

  defp typed("rowVersion", value) do
    if is_integer(value) and value in 1..Values.row_version_max(),
      do: value,
      else: invalid("ROW_VERSION")
  end

  defp typed("strings", values) when is_list(values) do
    if Enum.all?(values, &(is_binary(&1) and &1 != "")),
      do: values,
      else: invalid("PHYSICAL_POS_VALUE")
  end

  defp typed("target", value),
    do: object(value, Values.payment_target_fields(), fn _ -> "string" end)

  defp typed("saleItems", value),
    do: items(value, Values.sale_item_fields(), @sale_item_kinds)

  defp typed("refundItems", value),
    do: items(value, Values.refund_item_fields(), @refund_item_kinds)

  defp typed(_, _), do: invalid("PHYSICAL_POS_VALUE")

  defp object(value, allowed, kind_of) when is_map(value) and not is_struct(value) do
    assert_keys(value, allowed, "PHYSICAL_POS_FIELD")

    Enum.reduce(allowed, %{}, fn field, out ->
      case Map.fetch(value, field) do
        :error -> out
        {:ok, entry} -> put(out, field, check(kind_of.(field), entry))
      end
    end)
  end

  defp object(_, _, _), do: invalid("PHYSICAL_POS_VALUE")

  defp items([_ | _] = values, allowed, kinds) do
    Enum.map(values, fn item ->
      out = object(item, allowed, &Map.fetch!(kinds, &1))

      if Enum.any?(kinds, fn {field, kind} -> required?(kind) and not Map.has_key?(out, field) end),
         do: invalid("PHYSICAL_POS_REQUIRED"),
         else: out
    end)
  end

  defp items(_, _, _), do: invalid("PHYSICAL_POS_VALUE")

  defp put(out, _field, :omit), do: out
  defp put(out, field, {:ok, value}), do: Map.put(out, field, value)

  defp required?(spec), do: String.ends_with?(spec, "*")

  defp assert_keys(map, allowed, code) do
    if Enum.all?(Map.keys(map), &(&1 in allowed)), do: :ok, else: invalid(code)
  end

  defp reject_card_data(value, root) do
    case CardData.find_field(value, root) do
      nil -> :ok
      field -> card_data(field)
    end
  end

  defp reject_card_numbers(body) do
    if CardData.pan_like?(body["merchantReference"]), do: card_data("merchantReference")

    body
    |> Map.get("items", [])
    |> Enum.with_index()
    |> Enum.each(fn {item, index} ->
      if CardData.pan_like?(item["name"], :item_text), do: card_data("items[#{index}].name")

      if CardData.pan_like?(item["taxGroupCode"]),
        do: card_data("items[#{index}].taxGroupCode")
    end)
  end

  # ── Filters ───────────────────────────────────────────────────────────────

  @doc false
  def query(nil, _route), do: {:ok, []}

  def query(filters, route) do
    allowed = Values.filters(route)

    checked(fn ->
      filters = request(filters, "PHYSICAL_POS_FILTER")
      reject_card_data(filters, "(query)")
      assert_keys(filters, allowed, "PHYSICAL_POS_FILTER")

      Enum.flat_map(allowed, fn key ->
        case Map.fetch(filters, key) do
          :error -> []
          {:ok, value} when key in @amount_filters -> [{key, amount_filter(value)}]
          {:ok, value} when value in [nil, ""] -> []
          {:ok, value} -> [{key, filter_text(key, value)}]
        end
      end)
    end)
  end

  defp amount_filter(value),
    do: if(Lunixi.Money.valid?(value, true), do: value, else: invalid("MONEY_STRING"))

  defp filter_text(key, value) do
    text = filter_value(key, value)
    if key in @free_text_filters and CardData.pan_like?(text), do: card_data(key)
    text
  end

  defp filter_value("limit", value) do
    if is_integer(value) and value in 1..Values.max_limit(),
      do: Integer.to_string(value),
      else: invalid("PHYSICAL_POS_FILTER")
  end

  defp filter_value("includeTotal", value) when is_boolean(value), do: to_string(value)
  defp filter_value("includeTotal", _), do: invalid("PHYSICAL_POS_FILTER")
  defp filter_value(_, %Date{} = date), do: Date.to_iso8601(date)

  defp filter_value(key, %DateTime{} = time) when key in ~w(dateFrom dateTo),
    do: time |> DateTime.to_date() |> Date.to_iso8601()

  defp filter_value(_, %DateTime{} = time), do: DateTime.to_iso8601(time)
  defp filter_value(_, value) when is_binary(value), do: value
  defp filter_value(_, _), do: invalid("PHYSICAL_POS_FILTER")

  @doc false
  # `DELETE …/settlement-policy?expectedRowVersion=`; left out when nil.
  def expected_row_version(nil), do: {:ok, []}

  def expected_row_version(version) do
    if is_integer(version) and version in 1..Values.row_version_max(),
      do: {:ok, [{"expectedRowVersion", Integer.to_string(version)}]},
      else: Error.invalid("ROW_VERSION")
  end

  # Request and filter maps: string keys (atom keys are converted, nested maps
  # too); a keyword list is read as a map.
  defp request(value, code) when is_map(value) and not is_struct(value),
    do: stringify(value, code)

  defp request(value, code) when is_list(value) do
    if Keyword.keyword?(value), do: stringify(Map.new(value), code), else: invalid(code)
  end

  defp request(_, code), do: invalid(code)

  defp stringify(value, _code) when is_struct(value), do: value

  defp stringify(value, code) when is_map(value),
    do: Map.new(value, fn {key, entry} -> {key_string(key, code), stringify(entry, code)} end)

  defp stringify(value, code) when is_list(value), do: Enum.map(value, &stringify(&1, code))
  defp stringify(value, _code), do: value

  defp key_string(key, _code) when is_binary(key), do: key
  defp key_string(key, _code) when is_atom(key), do: Atom.to_string(key)
  defp key_string(_, code), do: invalid(code)

  defp invalid(code), do: throw({__MODULE__, %Error{kind: :invalid, code: code}})
  defp card_data(field), do: throw({__MODULE__, %CardDataRejectedError{field: field}})

  defp checked(fun) do
    {:ok, fun.()}
  catch
    {__MODULE__, error} -> {:error, error}
  end

  # ── Identifiers, Idempotency-Key ──────────────────────────────────────────

  @doc false
  # A path segment: a non-empty string, not "." / "..", URL-encoded.
  def path_id(value) when is_binary(value) and value not in ["", ".", ".."],
    do: {:ok, URI.encode(value, &URI.char_unreserved?/1)}

  def path_id(_), do: Error.invalid("RESOURCE_ID")

  @doc false
  def new_idempotency_key do
    <<a::48, _::4, b::12, _::2, c::62>> = :crypto.strong_rand_bytes(16)
    hex = Base.encode16(<<a::48, 4::4, b::12, 2::2, c::62>>, case: :lower)
    <<p1::binary-8, p2::binary-4, p3::binary-4, p4::binary-4, p5::binary-12>> = hex
    Enum.join([p1, p2, p3, p4, p5], "-")
  end

  @doc false
  # The caller's key (checked, never trimmed) or a new UUID for nil.
  def idempotency_key(nil), do: {:ok, new_idempotency_key()}

  def idempotency_key(key) do
    if Values.idempotency_key?(key), do: {:ok, key}, else: Error.invalid("IDEMPOTENCY_KEY")
  end

  @doc false
  # Payment start and reversal: the caller must pass the key.
  def required_idempotency_key(nil), do: Error.invalid("IDEMPOTENCY_KEY_REQUIRED")
  def required_idempotency_key(key), do: idempotency_key(key)

  # ── Responses ─────────────────────────────────────────────────────────────

  @doc false
  # One signed physical POS request (reads and management writes) with its
  # errors mapped. Returns the 2xx response.
  def call(client, method, path, opts \\ []) do
    key = Keyword.get(opts, :idempotency_key)

    case Client.answer(client, method, @base <> path, opts) do
      {:ok, %Response{status: status} = response} when status in 200..299 ->
        if Money.valid?(response.envelope),
          do: {:ok, response},
          else: Error.invalid("MONEY_STRING")

      {:ok, response} ->
        {:error, to_error(response, key)}

      {:error, {:no_answer, error}} ->
        {:error, error}

      {:error, error} ->
        {:error, error}
    end
  end

  @doc false
  def data({:ok, %Response{data: data}}), do: {:ok, data}
  def data(error), do: error

  @doc false
  # The named record of `data` (`data.payment`), or `data` itself.
  def record({:ok, %Response{data: data}}, name) do
    if is_map(data) and not is_nil(data[name]), do: {:ok, data[name]}, else: {:ok, data}
  end

  def record(error, _name), do: error

  @doc false
  def page({:ok, %Response{data: payload, page_info: page_info}}) do
    payload = if is_map(payload), do: payload, else: %{}
    items = if is_list(payload["items"]), do: payload["items"], else: []

    info =
      cond do
        is_map(page_info) -> page_info
        is_map(payload["pageInfo"]) -> payload["pageInfo"]
        true -> %{}
      end

    cursor = if is_binary(info["nextCursor"]) and info["nextCursor"] != "", do: info["nextCursor"]
    total = info["totalCount"]

    {:ok,
     %Page{
       items: items,
       has_more: info["hasMore"] == true and not is_nil(cursor),
       next_cursor: cursor,
       total_count: if(is_integer(total) and total in 0..@safe_integer, do: total)
     }}
  end

  def page(error), do: error

  @doc false
  # Keyed write: the payload, `replayed` where the route reports it, the HTTP
  # status and the key sent.
  def write_result({:ok, %Response{data: data} = response}, key) do
    record = if is_map(data), do: data, else: %{}

    {:ok,
     %WriteResult{
       data: record,
       replayed: record["replayed"] == true,
       status_code: status_code(response),
       idempotency_key: key
     }}
  end

  def write_result(error, _key), do: error

  @doc false
  # Lazy pages of a list call; raises the error of a failed page.
  def stream(fetch, filters) do
    Stream.resource(
      fn ->
        case checked(fn ->
               if is_nil(filters), do: %{}, else: request(filters, "PHYSICAL_POS_FILTER")
             end) do
          {:ok, base} -> {base, Map.get(base, "cursor")}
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

  defp status_code(%Response{envelope: envelope, status: status}) do
    code = if is_map(envelope), do: envelope["statusCode"]
    if is_integer(code), do: code, else: status
  end

  @doc false
  # Typed errors of one answered request: card data → field path, void after
  # end-of-day → allowed operation, 429 → Retry-After or
  # details.retryAfterSeconds. Others stay %Lunixi.Error{kind: :api}.
  def to_error(%Response{} = response, key) do
    code = error_code(response)
    details = details(response)

    cond do
      code == CardDataRejectedError.code() ->
        %CardDataRejectedError{
          kind: :api,
          status: response.status,
          request_id: response.request_id,
          idempotency_key: key,
          field: if(is_binary(details["field"]), do: details["field"])
        }

      code == VoidAfterSettlementError.code() ->
        %VoidAfterSettlementError{
          status: response.status,
          request_id: response.request_id,
          idempotency_key: key,
          allowed_operation:
            if(is_binary(details["allowedOperation"]), do: details["allowedOperation"])
        }

      response.status == 429 ->
        %RateLimitError{
          code: code,
          request_id: response.request_id,
          idempotency_key: key,
          retry_after: retry_after(response)
        }

      true ->
        %Error{kind: :api, status: response.status, code: code, request_id: response.request_id}
    end
  end

  defp error_code(%Response{envelope: envelope}) do
    code = if is_map(envelope), do: envelope["code"]

    if is_binary(code) and Regex.match?(~r/^[A-Za-z0-9_.:-]{1,128}$/, code),
      do: code,
      else: "HTTP_ERROR"
  end

  defp details(%Response{envelope: envelope}) do
    details = if is_map(envelope), do: envelope["details"]
    if is_map(details), do: details, else: %{}
  end

  defp retry_after(%Response{retry_after: seconds}) when is_integer(seconds), do: seconds

  defp retry_after(response) do
    case details(response)["retryAfterSeconds"] do
      seconds when is_number(seconds) and seconds >= 0 ->
        seconds

      text when is_binary(text) ->
        case Integer.parse(String.trim(text)) do
          {seconds, ""} when seconds >= 0 -> seconds
          _ -> nil
        end

      _ ->
        nil
    end
  end

  # ── Payment writes: start, reversal, cancel ───────────────────────────────

  @doc false
  # Sends a payment write with its own attempts (the client's transient retries
  # are off for it): 1 + max_retries attempts, the same key and body every time.
  #
  # Success is only a 2xx carrying a payment. A 2xx without a readable payment,
  # no HTTP answer, or a 5xx that does not say "not started" leaves the outcome
  # unknown and is retried while attempts remain. A 4xx stops at once. When any
  # attempt was ambiguous the call returns OutcomeUnknownError whatever the
  # last answer was (a later 429 or 409 included): the key may hold a payment.
  def payment_write(client, path, body, key) do
    with {:ok, settings} <- Client.settings(client) do
      attempts = 1 + max(settings.max_retries, 0)
      attempt(client, @base <> path, body, key, 1, attempts, false, nil)
    end
  end

  defp attempt(client, path, body, key, made, attempts, ambiguous, last) do
    result = Client.answer(client, :post, path, body: body, idempotency_key: key, retry: false)

    case outcome(result) do
      {:paid, response} ->
        {:ok, payment_result(response, key)}

      {:local, error} ->
        if ambiguous, do: unknown(last || error, key, made), else: {:error, error}

      {:definite, response} ->
        finish(ambiguous, {:answer, response}, key, made)

      {kind, failure} when made < attempts ->
        Process.sleep(min(2_000, 100 * Integer.pow(2, made - 1)))

        attempt(
          client,
          path,
          body,
          key,
          made + 1,
          attempts,
          ambiguous or kind == :ambiguous,
          failure
        )

      {kind, failure} ->
        finish(ambiguous or kind == :ambiguous, failure, key, made)
    end
  end

  defp outcome({:ok, %Response{status: status} = response}) when status in 200..299 do
    if payment?(response),
      do: {:paid, response},
      else: {:ambiguous, {:no_payment, response}}
  end

  defp outcome({:ok, %Response{status: status} = response}) when status >= 500 do
    if error_code(response) in Values.not_started_codes(),
      do: {:not_started, {:answer, response}},
      else: {:ambiguous, {:answer, response}}
  end

  defp outcome({:ok, response}), do: {:definite, response}
  defp outcome({:error, {:no_answer, error}}), do: {:ambiguous, {:no_answer, error}}
  defp outcome({:error, error}), do: {:local, error}

  defp payment?(%Response{envelope: envelope, data: data}) do
    payment = if is_map(data), do: data["payment"]

    Money.valid?(envelope) and is_map(payment) and is_binary(payment["paymentId"]) and
      payment["paymentId"] != ""
  end

  defp payment_result(response, key) do
    %PaymentWriteResult{
      payment: response.data["payment"],
      replayed: response.data["replayed"] == true,
      status_code: status_code(response),
      idempotency_key: key,
      data: response.data
    }
  end

  defp finish(true, last, key, made), do: unknown(last, key, made)
  defp finish(false, {:answer, response}, key, _made), do: {:error, to_error(response, key)}
  defp finish(false, {:no_answer, error}, _key, _made), do: {:error, error}

  defp unknown(last, key, made) do
    base = %OutcomeUnknownError{idempotency_key: key, attempts: made}

    error =
      case last do
        {:answer, response} ->
          %{
            base
            | status: response.status,
              code: error_code(response),
              request_id: response.request_id,
              retry_after: retry_after(response),
              cause: to_error(response, key)
          }

        {:no_payment, response} ->
          %{
            base
            | status: response.status,
              request_id: response.request_id,
              cause: %Error{kind: :response, code: "PHYSICAL_POS_PAYMENT_MISSING"}
          }

        {:no_answer, error} ->
          %{base | cause: error}

        error ->
          %{base | cause: error}
      end

    {:error, error}
  end
end
