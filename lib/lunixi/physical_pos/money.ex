defmodule Lunixi.PhysicalPos.Money do
  @moduledoc false
  # Declared physical POS response money: canonical minor-unit strings. Counts,
  # quantities and opaque metadata stay untouched. Inside `difference` and for
  # `net*` fields the amount may be negative.

  @fields ~w(amountFromMinor amountMinor amountToMinor approvedAmountMinor baseMinor capturedMinor lineTotalMinor netBaseMinor netMinor netTaxMinor refundBaseMinor refundMinor refundTaxMinor refundedAmountMinor refundedMinor reservedAmountMinor reservedMinor reversalReservedMinor reversedMinor saleBaseMinor saleMinor saleTaxMinor unitAmountMinor unitPriceMinor voidBaseMinor voidMinor voidTaxMinor)
  @containers ~w(data payment payments items refundItems taxes rows transaction transactions root children itemSummary amountTotals reported system difference totals lines)
  @nullable ~w(approvedAmountMinor unitAmountMinor)

  def valid?(value, difference \\ false)
  def valid?(value, difference) when is_list(value), do: Enum.all?(value, &valid?(&1, difference))

  def valid?(value, difference) when is_map(value) and not is_struct(value) do
    Enum.all?(value, fn {key, entry} ->
      cond do
        key in @fields ->
          (is_nil(entry) and key in @nullable) or
            Lunixi.Money.valid?(entry, false, difference or String.starts_with?(key, "net"))

        key in @containers ->
          valid?(entry, difference or key == "difference")

        true ->
          true
      end
    end)
  end

  def valid?(_, _), do: true
end
