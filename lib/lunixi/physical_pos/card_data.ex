defmodule Lunixi.PhysicalPos.CardData do
  @moduledoc """
  The gateway's card-data rules, applied before a physical POS request is sent.

  - Field names (`key?/1`, `find_field/2`): a key whose tokens spell a card
    number, a security code, track data, a PIN or an expiry date (`pan`,
    `cardNumber`, `card_number`, `cvv2`, `track2Data`, `expiryDate` …) is card
    data; `masked` / `mask` exempts the number terms (`maskedPan`). A key that
    holds a 13+ digit run is card data too.
  - Values (`pan_like?/2`): a stand-alone, Luhn-valid 13–19 digit number
    (plain, space or dash separated). In item names (`:item_text`) an
    unseparated 13 or 14 digit number with a valid GTIN check digit is a
    barcode, not a card.
  """

  @number_terms ~w(pan pannumber cardpan cardnumber cardno cardnum cardnr ccnumber ccnum primaryaccountnumber)
  @secret_terms ~w(cvv cvv2 cvc cvc2 cvn cvn2 cav2 cvvcode cvccode cardcode securitycode cardverificationcode cardverificationvalue track1 track2 track3 tracki trackii trackiii trackdata magstripe magneticstripe pinblock pincode pinnumber pindata cardpin cardholderpin encryptedpin expdate expmonth expyear expmmyy expirydate expirymonth expiryyear expirymmyy expirationdate expirationmonth expirationyear expiremonth expireyear cardexpiry cardexpiration)
  @suffix_terms ~w(cardnumber pannumber primaryaccountnumber cvv cvv2 cvc cvc2 cvvcode securitycode track1 track2 trackdata pinblock expmonth expyear expirydate expirymonth expiryyear expirationdate cardexpiry)
  @whole_key_terms ~w(track expiry expiration pin cid csc)
  @mask_tokens ~w(masked mask)
  @digit_run_key ~r/[0-9](?:[ -]?[0-9]){12,}/

  @card_terms MapSet.new(@number_terms ++ @secret_terms)
  @numbers MapSet.new(@number_terms)

  @doc """
  The term lists of the card-data key rule (`:number_terms`, `:secret_terms`,
  `:suffix_terms`, `:whole_key_terms`, `:mask_tokens`, `:digit_run_key_pattern`).
  """
  @spec key_rule() :: map()
  def key_rule,
    do: %{
      number_terms: @number_terms,
      secret_terms: @secret_terms,
      suffix_terms: @suffix_terms,
      whole_key_terms: @whole_key_terms,
      mask_tokens: @mask_tokens,
      digit_run_key_pattern: Regex.source(@digit_run_key)
    }

  @doc "True when a field name is card data (`pan`, `cardNumber`, `cvv`, `track2Data`, `expiryDate` …)."
  @spec key?(String.t() | atom()) :: boolean()
  def key?(key) do
    tokens = tokens(key_text(key))
    joined = Enum.join(tokens)

    cond do
      tokens == [] -> false
      joined in @whole_key_terms -> true
      true -> card_tokens?(tokens, Enum.any?(tokens, &(&1 in @mask_tokens)))
    end
  end

  defp card_tokens?(tokens, masked) do
    count = length(tokens)

    Enum.any?(0..(count - 1), fn start ->
      tokens
      |> Enum.drop(start)
      |> Enum.scan(&(&2 <> &1))
      |> Enum.any?(fn joined ->
        (MapSet.member?(@card_terms, joined) and not (masked and MapSet.member?(@numbers, joined))) or
          Enum.any?(@suffix_terms, fn term ->
            String.ends_with?(joined, term) and not (masked and MapSet.member?(@numbers, term))
          end)
      end)
    end)
  end

  defp tokens(key) do
    key
    |> then(&Regex.replace(~r/([a-z0-9])([A-Z])/, &1, "\\1 \\2"))
    |> then(&Regex.replace(~r/([A-Z]+)([A-Z][a-z])/, &1, "\\1 \\2"))
    |> then(&Regex.replace(~r/([A-Za-z])([0-9])/, &1, "\\1 \\2"))
    |> then(&Regex.replace(~r/([0-9])([A-Za-z])/, &1, "\\1 \\2"))
    |> String.downcase()
    |> String.split(~r/[^a-z0-9]+/, trim: true)
  end

  @doc """
  Path of the first card-data key in a body or filter map (`"items[1].cvv"`),
  or nil. A key holding a 13+ digit run stops at the parent path (`root` at
  the top). A key that is not an identifier shows as `[?]`. Values are not
  read here.
  """
  @spec find_field(term(), String.t()) :: String.t() | nil
  def find_field(value, root \\ "(body)"), do: walk([{value, ""}], root)

  defp walk([], _root), do: nil

  defp walk([{node, path} | rest], root) when is_list(node) do
    children =
      node |> Enum.with_index() |> Enum.map(fn {entry, i} -> {entry, "#{path}[#{i}]"} end)

    walk(children ++ rest, root)
  end

  defp walk([{%_{}, _} | rest], root), do: walk(rest, root)

  defp walk([{node, path} | rest], root) when is_map(node) do
    entries = Enum.map(node, fn {key, entry} -> {key_text(key), entry} end)

    found =
      Enum.find_value(entries, fn {key, _} ->
        cond do
          Regex.match?(@digit_run_key, key) -> if path == "", do: root, else: path
          key?(key) -> child(path, key)
          true -> nil
        end
      end)

    found ||
      walk(Enum.map(entries, fn {key, entry} -> {entry, child(path, key)} end) ++ rest, root)
  end

  defp walk([_ | rest], root), do: walk(rest, root)

  defp child(path, key) do
    cond do
      not Regex.match?(~r/^[A-Za-z_$][A-Za-z0-9_$]*$/, key) -> path <> "[?]"
      path == "" -> key
      true -> path <> "." <> key
    end
  end

  defp key_text(key) when is_binary(key), do: key
  defp key_text(key) when is_atom(key), do: Atom.to_string(key)
  defp key_text(key), do: inspect(key)

  @pan_candidate ~r/(?<![\p{L}\p{N}])(?<![\p{L}\p{N}]-)[0-9](?:[ -]?[0-9]){12,18}(?![\p{L}\p{N}])(?!-[\p{L}\p{N}])/u

  @doc """
  True when the text holds a stand-alone, Luhn-valid 13–19 digit number.
  `mode` is `:strict` (default) or `:item_text` (item names: an unseparated
  13 or 14 digit number with a valid GTIN check digit is a barcode).
  """
  @spec pan_like?(term(), :strict | :item_text) :: boolean()
  def pan_like?(text, mode \\ :strict)

  def pan_like?(text, mode) when is_binary(text) do
    String.valid?(text) and
      @pan_candidate
      |> Regex.scan(text)
      |> Enum.any?(fn [match] ->
        digits = String.replace(match, [" ", "-"], "")

        byte_size(digits) in 13..19 and
          not (mode == :item_text and digits == match and byte_size(digits) <= 14 and
                 gtin?(digits)) and luhn?(digits)
      end)
  end

  def pan_like?(_, _), do: false

  defp luhn?(digits) do
    digits
    |> String.reverse()
    |> String.to_charlist()
    |> Enum.with_index()
    |> Enum.reduce(0, fn {char, index}, sum ->
      digit = char - ?0
      digit = if rem(index, 2) == 1, do: digit * 2, else: digit
      sum + if(digit > 9, do: digit - 9, else: digit)
    end)
    |> rem(10) == 0
  end

  defp gtin?(digits) do
    if Regex.match?(~r/^(?:[0-9]{8}|[0-9]{12,14})$/, digits) do
      [check | body] = digits |> String.to_charlist() |> Enum.map(&(&1 - ?0)) |> Enum.reverse()

      sum =
        body
        |> Enum.with_index()
        |> Enum.reduce(0, fn {digit, index}, acc ->
          acc + digit * if(rem(index, 2) == 0, do: 3, else: 1)
        end)

      rem(10 - rem(sum, 10), 10) == check
    else
      false
    end
  end
end
