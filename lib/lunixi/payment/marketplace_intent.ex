defmodule Lunixi.Payment.MarketplaceIntent do
  @moduledoc """
  Body rules of `Lunixi.Payments.create_marketplace_intent/3`
  (`POST /api/v1/payments/marketplace/intents`): the checkout intent fields
  (string keys, as `Lunixi.Payment.Intent` sends them) plus `sellers` and an
  optional `multiSellerPolicy`.

  Each seller is `%{"subDealerId" => ..., "amountMinor" => "6000"}` with an
  optional `"scenario"` map (a commission scenario override); `amountMinor` is
  a minor-unit digit string. The
  sellers' amounts must add up to `amount`, otherwise code `MARKETPLACE_TOTAL`
  before any request (the gateway refuses any other total with 400 and charges
  nothing). A malformed seller list returns code `MARKETPLACE_SELLERS`.
  """
  alias Lunixi.{Error, Guards, Money}

  @seller_fields ~w(subDealerId amountMinor scenario)

  @doc "Checks a marketplace intent body; returns `{:ok, body}` with `enabledInstallments` sorted."
  def validate(body) when is_map(body) and not is_struct(body) do
    sellers = body["sellers"]
    counts = body["enabledInstallments"]

    cond do
      Enum.any?(~w(price paidPrice autoCapture), &Map.has_key?(body, &1)) ->
        Error.invalid("REMOVED_PAYMENT_FIELD")

      not Guards.money?(body["amount"]) ->
        Error.invalid("INTEGER_MINOR_AMOUNT")

      not (is_list(sellers) and sellers != [] and length(sellers) <= 100 and
               Enum.all?(sellers, &seller?/1)) ->
        Error.invalid("MARKETPLACE_SELLERS")

      Enum.sum(Enum.map(sellers, &String.to_integer(&1["amountMinor"]))) !=
          String.to_integer(body["amount"]) ->
        Error.invalid("MARKETPLACE_TOTAL")

      Map.has_key?(body, "preauth") and not is_boolean(body["preauth"]) ->
        Error.invalid("PREAUTH")

      is_nil(counts) ->
        {:ok, body}

      Lunixi.Payment.Intent.enabled_installments?(counts) ->
        {:ok, Map.put(body, "enabledInstallments", Enum.sort(counts))}

      true ->
        Error.invalid("ENABLED_INSTALLMENTS")
    end
  end

  def validate(_), do: Error.invalid("PAYMENT_OBJECT")

  defp seller?(seller) when is_map(seller) and not is_struct(seller) do
    Enum.all?(Map.keys(seller), &(&1 in @seller_fields)) and
      is_binary(seller["subDealerId"]) and String.trim(seller["subDealerId"]) != "" and
      Money.valid?(seller["amountMinor"]) and
      (is_nil(seller["scenario"]) or
         (is_map(seller["scenario"]) and not is_struct(seller["scenario"])))
  end

  defp seller?(_), do: false
end
