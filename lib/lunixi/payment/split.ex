defmodule Lunixi.Payment.Split do
  @moduledoc """
  Split payment leg and list rules.

  A card leg (`paymentMethod` omitted, empty or `CARD`) carries no method block.
  A non-card leg carries exactly its own block, one of
  `Lunixi.Payment.Method.split_leg_block_fields/0` (`mobileBilling`, `wallet`,
  `promissoryNote`), with a `providerCode`; meal card, open banking, shopping
  loan and bank transfer cannot be legs. A promissory-note leg gives the number
  of notes with `noteCount`, not a schedule.
  """
  alias Lunixi.{Error, Guards}
  alias Lunixi.Payment.{BasketItem, Method, MethodFields, PromissoryNote}

  @statuses ~w(COMPOSING AUTHORIZING AWAITING_3DS AWAITING_ACTION AWAITING_CREDIT_APPROVAL AWAITING_REPLACEMENT_CARD AUTHORIZED CAPTURING COMPLETED COMPENSATING VOIDED FAILED RECONCILIATION_REQUIRED)
  @fields ~w(totalAmount currency ownerRef legs orderId ownerScope callbackUrl buyer billingAddress shippingAddress basketItems)
  @leg_fields ~w(paymentMethod cardToken card cardRewardSelection amount force3D installment installmentQuoteToken methodFeeQuoteToken routing mobileBilling wallet promissoryNote)
  @card_leg_only_fields ~w(cardToken card cardRewardSelection force3D installmentQuoteToken)
  @list_filters ~w(status currency createdFrom createdTo orderId ownerRef limit after)
  @iso_8601 ~r/\A\d{4}-\d{2}-\d{2}(T\d{2}:\d{2}(:\d{2}(\.\d{1,9})?)?(Z|[+-]\d{2}:?\d{2})?)?\z/

  @doc "Split payment statuses (`status`)."
  @spec statuses() :: [String.t()]
  def statuses, do: @statuses

  @doc """
  Body fields of `Lunixi.Payments.split/3`. The order details (`buyer`,
  `billingAddress`, `basketItems`, `shippingAddress` for a `PHYSICAL` item)
  are required (`Lunixi.Payment.OrderDetails`).
  """
  @spec fields() :: [String.t()]
  def fields, do: @fields

  @doc "Fields of one leg."
  @spec leg_fields() :: [String.t()]
  def leg_fields, do: @leg_fields

  @doc "Filters of `Lunixi.Payments.list_splits/2`."
  @spec list_filters() :: [String.t()]
  def list_filters, do: @list_filters

  @doc false
  # `%Lunixi.Payment.BasketItem{}` entries as their string-keyed wire form.
  def with_basket_maps(%{"basketItems" => items} = body) when is_list(items),
    do: %{body | "basketItems" => Enum.map(items, &basket_map/1)}

  def with_basket_maps(body), do: body

  defp basket_map(%BasketItem{} = item), do: BasketItem.to_map(item)
  defp basket_map(item), do: item

  @doc false
  # The leg's blocks, then its `routing` (`Lunixi.Payment.RoutingPin`; a
  # non-card leg's `providerCode` must equal `routing.providerCode`).
  def leg_blocks(leg) do
    with :ok <- leg_method_blocks(leg), do: leg_routing(leg)
  end

  defp leg_routing(leg) do
    method = leg["paymentMethod"]

    opts =
      if method in [nil, "", "CARD"] do
        [payment_method: "CARD"]
      else
        name = leg |> Map.keys() |> Enum.find(&(&1 in Method.split_leg_block_fields()))
        [payment_method: method, block_provider_code: get_in(leg, [name, "providerCode"])]
      end

    with {:ok, _} <- Lunixi.Payment.RoutingPin.field(leg, opts), do: :ok
  end

  defp leg_method_blocks(leg) do
    blocks = Method.block_fields()
    given = Enum.filter(blocks, &(not is_nil(leg[&1])))
    method = leg["paymentMethod"]

    cond do
      Enum.any?(given, &(&1 not in Method.split_leg_block_fields())) -> leg_error()
      method in [nil, "", "CARD"] -> card_leg(leg, given)
      true -> method_leg(leg, method, given)
    end
  end

  defp card_leg(leg, given) do
    if given == [] and is_nil(leg["methodFeeQuoteToken"]),
      do: reward_leg(leg),
      else: leg_error()
  end

  defp reward_leg(%{"cardRewardSelection" => selection} = leg) do
    with %{"selectionId" => id, "amountMinor" => amount} <- selection,
         true <- map_size(selection) == 2 and is_binary(id) and byte_size(id) == 36,
         true <- Guards.money?(amount),
         %{"cardNumber" => pan} <- leg["card"],
         true <-
           is_binary(pan) and pan != "" and is_nil(leg["cardToken"]) and leg["force3D"] != true do
      :ok
    else
      _ -> leg_error()
    end
  end

  defp reward_leg(_), do: :ok

  defp method_leg(leg, method, given) do
    with {:ok, name} <- Method.block_name(method),
         true <- name in Method.split_leg_block_fields() and given == [name],
         false <- Enum.any?(@card_leg_only_fields, &(not is_nil(leg[&1]))),
         true <- leg["installment"] in [nil, 1],
         token = leg["methodFeeQuoteToken"],
         true <- is_nil(token) or Method.fee_quote_token?(token),
         %{"providerCode" => code} = block <- leg[name],
         true <- MethodFields.provider_code?(code),
         fields = Map.delete(block, "providerCode"),
         :ok <- MethodFields.validate(fields),
         :ok <- promissory_leg(name, fields) do
      :ok
    else
      _ -> leg_error()
    end
  end

  defp promissory_leg("promissoryNote", fields) do
    if is_nil(fields["schedule"]) and
         match?({:ok, _}, PromissoryNote.note_count(fields["noteCount"])),
       do: :ok,
       else: leg_error()
  end

  defp promissory_leg(_, _), do: :ok

  @doc false
  def list_query(filters) when is_list(filters) or is_map(filters) do
    filters
    |> Enum.map(fn {key, value} -> {to_string(key), value} end)
    |> Enum.reject(fn {_, value} -> value in [nil, ""] end)
    |> Enum.reduce_while({:ok, []}, fn {key, value}, {:ok, query} ->
      case list_filter(key, value) do
        {:ok, pairs} -> {:cont, {:ok, query ++ pairs}}
        error -> {:halt, error}
      end
    end)
  rescue
    _ -> list_error()
  end

  def list_query(_), do: list_error()

  defp list_filter(key, value) when key in ["status", "currency"] do
    values = List.wrap(value)
    check = if key == "status", do: &(&1 in @statuses), else: &Guards.currency?/1

    if length(values) in 1..20 and Enum.all?(values, check),
      do: {:ok, Enum.map(values, &{key, &1})},
      else: list_error()
  end

  defp list_filter(key, value) when key in ["createdFrom", "createdTo"] do
    if is_binary(value) and Regex.match?(@iso_8601, value),
      do: {:ok, [{key, value}]},
      else: list_error()
  end

  defp list_filter("limit", value) when is_integer(value) and value in 1..100,
    do: {:ok, [{"limit", Integer.to_string(value)}]}

  defp list_filter(key, value) when key in ["orderId", "ownerRef", "after"] do
    max = if key == "after", do: 2048, else: 200

    if is_binary(value) and String.trim(value) != "" and String.length(value) <= max,
      do: {:ok, [{key, value}]},
      else: list_error()
  end

  defp list_filter(_, _), do: list_error()

  defp leg_error, do: Error.invalid("SPLIT_LEG_BLOCK")
  defp list_error, do: Error.invalid("SPLIT_LIST_FILTER")
end
