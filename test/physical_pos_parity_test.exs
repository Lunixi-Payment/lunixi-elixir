defmodule Lunixi.PhysicalPosParityTest do
  @moduledoc """
  Physical POS parity with the gateway and the other SDKs.

  `test/fixtures/physical-pos-parity.json` is byte-identical to the Node,
  PHP, Java and Python copies. Its expected values come from the gateway rules
  (card-data key tokens, the guard's field paths, the PAN value scan); the
  closed field and filter lists are the gateway DTOs.
  """
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, TestTLS}
  alias Lunixi.PhysicalPos
  alias Lunixi.PhysicalPos.{CardData, CardDataRejectedError, Events, Request, Values, Webhook}

  @fixture "fixtures/physical-pos-parity.json"
           |> Path.expand(__DIR__)
           |> File.read!()
           |> Jason.decode!()
  @key "pos-parity-key-0001"
  @sale %{
    "operation" => "SALE",
    "target" => %{"deviceId" => "5f0c2b1e-1111-4222-8333-444455556666"},
    "amountMinor" => "4500",
    "currency" => "TRY"
  }
  @item_fields %{
    "paymentTarget" => :payment_target_fields,
    "saleItem" => :sale_item_fields,
    "refundItem" => :refund_item_fields
  }

  defp snake(name),
    do: name |> String.replace(~r/([a-z0-9])([A-Z])/, "\\1_\\2") |> String.downcase()

  test "card-data term lists match" do
    rule = @fixture["cardDataKeyRule"]
    ours = CardData.key_rule()
    assert ours.number_terms == rule["numberTerms"]
    assert ours.secret_terms == rule["secretTerms"]
    assert ours.suffix_terms == rule["suffixTerms"]
    assert ours.whole_key_terms == rule["wholeKeyTerms"]
    assert ours.mask_tokens == rule["maskTokens"]
    assert ours.digit_run_key_pattern == rule["digitRunKeyPattern"]
  end

  test "card-data key cases" do
    for %{"key" => key, "cardData" => expected} <- @fixture["cardDataKeyCases"] do
      assert CardData.key?(key) == expected, "key #{inspect(key)}"
    end
  end

  test "card-data path cases" do
    for %{"body" => body, "field" => field} <- @fixture["cardDataPathCases"] do
      assert CardData.find_field(body) == field, "body #{inspect(body)}"
    end
  end

  test "PAN value cases" do
    for %{"value" => value, "mode" => mode, "pan" => expected} <- @fixture["panValueCases"] do
      mode = if mode == "ITEM_TEXT", do: :item_text, else: :strict
      assert CardData.pan_like?(value, mode) == expected, "#{mode} #{inspect(value)}"
    end
  end

  test "idempotency key cases" do
    for %{"key" => key, "valid" => valid} <- @fixture["idempotencyKeyCases"] do
      assert Values.idempotency_key?(key) == valid, "key #{inspect(key)}"

      if valid,
        do: assert(Request.required_idempotency_key(key) == {:ok, key}),
        else:
          assert({:error, %Lunixi.Error{kind: :invalid}} = Request.required_idempotency_key(key))
    end
  end

  test "not-started codes, event types and path identifiers match" do
    assert Values.not_started_codes() == @fixture["notStartedCodes"]
    assert Events.all() == @fixture["eventTypes"]
    assert Events.pattern() == "physical_pos.*"

    for %{"id" => id, "valid" => valid} = path_case <- @fixture["pathIdCases"] do
      if valid,
        do: assert(Request.path_id(id) == {:ok, Map.get(path_case, "encoded", id)}),
        else: assert({:error, %Lunixi.Error{code: "RESOURCE_ID"}} = Request.path_id(id))
    end
  end

  test "request field lists match the gateway DTOs" do
    for {name, fields} <- @fixture["requestFields"] do
      ours =
        case Map.fetch(@item_fields, name) do
          {:ok, function} -> apply(Values, function, [])
          :error -> Values.request_fields(String.to_atom(snake(name)))
        end

      assert ours == fields, name
    end
  end

  test "filter lists match the gateway query DTOs" do
    for {route, filters} <- @fixture["filters"] do
      assert Values.filters(String.to_atom(snake(route))) == filters, route
    end
  end

  test "webhook original, cashier and category cases" do
    for %{"name" => name, "data" => data, "original" => expected} <-
          @fixture["webhookOriginalCases"] do
      assert Webhook.original(data) == expected, name
    end

    for %{"name" => name, "data" => data, "cashier" => expected} <-
          @fixture["webhookCashierCases"] do
      assert Webhook.cashier(data) == expected, name
    end

    for %{"type" => type, "category" => category} <- @fixture["webhookCategoryCases"] do
      assert Webhook.category(type) == category, type
    end
  end

  test "forbidden fields are refused before sending" do
    parent = self()

    server =
      TestTLS.start(fn request ->
        send(parent, {:request, request.path})
        {500, "{}"}
      end)

    client = start_supervised!({Client, config: TestTLS.config(server)}, id: make_ref())

    for field <- @fixture["forbiddenFields"] do
      assert {:error, error} =
               PhysicalPos.create_payment(client, Map.put(@sale, field, "x"), @key)

      assert match?(%CardDataRejectedError{}, error) or
               match?(%Lunixi.Error{kind: :invalid}, error)
    end

    refute_received {:request, _}
  end
end
