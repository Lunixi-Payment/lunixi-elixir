defmodule Lunixi.Payment.InstallmentOptions do
  @moduledoc """
  Body of `Lunixi.Payments.installment_options/2` (`POST /api/v1/bin/installments`):
  the installment table for an amount and, with `installment` above 1 and a
  `bin_or_pan`, a binding `quoteToken` for `Lunixi.Payment.DirectMethodPayment.with_installment/3`.

  `amount` is a canonical minor-unit string (the basket total without any
  installment fee); `intent_id` reads the table of an existing intent instead.
  `enabled_installments` limits the table to these counts (e.g. `[1, 2, 3]`),
  with the same rules as `Lunixi.Payment.Intent.enabled_installments`
  (code `ENABLED_INSTALLMENTS`); it is sent in ascending order. `bin_or_pan`
  is 6–19 digits (code `BIN_OR_PAN`) and is never shown by `inspect/1`.
  """
  @derive {Inspect, only: [:amount, :currency, :installment]}
  defstruct [
    :amount,
    :currency,
    :intent_id,
    :bin_or_pan,
    :installment,
    :card_brand,
    :enabled_installments,
    # The same `Lunixi.Payment.RoutingPin` you will charge with: the table is
    # computed for the pinned target and the quote token is bound to the pin
    # (another pin: 422 `installment.quote.pin_mismatch`).
    :routing
  ]

  @type t :: %__MODULE__{}

  @bin_or_pan ~r/\A[0-9]{6,19}\z/

  @doc false
  def to_map(%__MODULE__{} = request) do
    request
    |> Map.from_struct()
    |> Enum.reject(fn {_, value} -> is_nil(value) end)
    |> Map.new(fn
      {:currency, value} when is_binary(value) -> {"currency", String.upcase(value)}
      {key, value} -> {Lunixi.Payment.Intent.camel(key), value}
    end)
    |> validate()
  end

  @doc """
  Checks a string-keyed installment body before any request: `amount` (or
  `intentId`), `currency`, `binOrPan`, `installment` (1–36) and
  `enabledInstallments`. Returns `{:ok, body}` with `enabledInstallments` sorted.
  """
  def validate(body) when is_map(body) and not is_struct(body) do
    counts = body["enabledInstallments"]

    cond do
      is_nil(body["amount"]) and not text?(body["intentId"]) ->
        invalid()

      not is_nil(body["amount"]) and not Lunixi.Guards.money?(body["amount"]) ->
        Lunixi.Error.invalid("INTEGER_MINOR_AMOUNT")

      not is_nil(body["currency"]) and not Lunixi.Guards.currency?(body["currency"]) ->
        invalid()

      not is_nil(body["binOrPan"]) and not bin_or_pan?(body["binOrPan"]) ->
        Lunixi.Error.invalid("BIN_OR_PAN")

      not is_nil(body["installment"]) and
          not (is_integer(body["installment"]) and body["installment"] in 1..36) ->
        invalid()

      is_nil(counts) ->
        Lunixi.Payment.RoutingPin.field(body)

      Lunixi.Payment.Intent.enabled_installments?(counts) ->
        body
        |> Map.put("enabledInstallments", Enum.sort(counts))
        |> Lunixi.Payment.RoutingPin.field()

      true ->
        Lunixi.Error.invalid("ENABLED_INSTALLMENTS")
    end
  end

  def validate(_), do: invalid()

  @doc false
  def bin_or_pan?(value), do: is_binary(value) and Regex.match?(@bin_or_pan, value)

  defp text?(value), do: is_binary(value) and String.trim(value) != ""
  defp invalid, do: Lunixi.Error.invalid("INSTALLMENT_OPTIONS")
end
