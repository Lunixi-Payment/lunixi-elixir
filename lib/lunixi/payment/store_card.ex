defmodule Lunixi.Payment.StoreCard do
  @moduledoc """
  Body of `Lunixi.Payments.store_card/3` (`POST /api/v1/payments/cards`):
  `card` (the card fields, as in a card payment), `card_user_key` (your
  buyer's card wallet key), `callback_url`, an optional `currency` and the
  card holder's `buyer` and `billing_address` (required; string-keyed
  gateway schemas, see `Lunixi.Payment.OrderDetails`; no basket).

  A raw body may carry only `card`, `cardUserKey`, `callbackUrl`, `currency`,
  `buyer` and `billingAddress`; anything else returns code `STORE_CARD`
  before any request, a missing buyer or billing address field code
  `ORDER_DETAILS_REQUIRED` with the paths in `fields`. `inspect/1` never
  shows the card.
  """
  alias Lunixi.Payment.OrderDetails

  @derive {Inspect, only: [:currency]}
  @enforce_keys [:card, :card_user_key, :callback_url]
  defstruct [:card, :card_user_key, :callback_url, :currency, :buyer, :billing_address]

  @type t :: %__MODULE__{}

  @fields ~w(card cardUserKey callbackUrl currency buyer billingAddress)

  @doc false
  def to_map(%__MODULE__{} = request) do
    %{
      "card" => request.card,
      "cardUserKey" => request.card_user_key,
      "callbackUrl" => request.callback_url,
      "currency" => if(is_binary(request.currency), do: String.upcase(request.currency)),
      "buyer" => request.buyer,
      "billingAddress" => request.billing_address
    }
    |> Enum.reject(fn {_, value} -> is_nil(value) end)
    |> Map.new()
    |> validate()
  end

  @doc "Checks a string-keyed stored-card body before any request; returns `{:ok, body}`."
  def validate(body) when is_map(body) and not is_struct(body) do
    card = body["card"]

    if Enum.all?(Map.keys(body), &(&1 in @fields)) and is_map(card) and not is_struct(card) and
         map_size(card) > 0 and text?(body["cardUserKey"], 256) and
         text?(body["callbackUrl"], 2048) and
         (is_nil(body["currency"]) or Lunixi.Guards.currency?(body["currency"])) do
      with :ok <- OrderDetails.validate(body, basket: false), do: {:ok, body}
    else
      invalid()
    end
  end

  def validate(_), do: invalid()

  defp text?(value, max),
    do: is_binary(value) and String.trim(value) != "" and byte_size(value) <= max

  defp invalid, do: Lunixi.Error.invalid("STORE_CARD")
end
