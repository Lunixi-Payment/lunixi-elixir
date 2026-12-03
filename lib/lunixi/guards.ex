defmodule Lunixi.Guards do
  @moduledoc false
  @max 9_223_372_036_854_775_807
  def money?(n),
    do: is_binary(n) and Regex.match?(~r/\A[1-9][0-9]*\z/, n) and String.to_integer(n) <= @max

  def currency?(value), do: is_binary(value) and Regex.match?(~r/^[A-Z]{3}$/, value)

  def header?(value, max),
    do:
      is_binary(value) and byte_size(value) in 1..max and
        Enum.all?(:binary.bin_to_list(value), &(&1 in 33..126))

  def key?(value), do: header?(value, 128) and byte_size(value) >= 16

  # Payment-link routes accept 8–200 printable ASCII characters without spaces.
  def link_key?(value), do: header?(value, 200) and byte_size(value) >= 8

  # Wallet routes accept 1–128 characters without control characters; the
  # SDK sends printable ASCII only (inner spaces allowed, never at the ends).
  def wallet_key?(value),
    do:
      is_binary(value) and byte_size(value) in 1..128 and String.trim(value) == value and
        Enum.all?(:binary.bin_to_list(value), &(&1 in 32..126))

  # Subscription, KYC and marketplace routes: 1–255 printable ASCII
  # characters, inner spaces allowed, never at the ends.
  def route_key?(value),
    do:
      is_binary(value) and byte_size(value) in 1..255 and String.trim(value) == value and
        Enum.all?(:binary.bin_to_list(value), &(&1 in 32..126))

  def id?(value),
    do:
      is_binary(value) and value not in [".", ".."] and
        Regex.match?(~r/^[A-Za-z0-9][A-Za-z0-9_.:-]{0,199}$/, value)

  def path?(path),
    do:
      is_binary(path) and byte_size(path) <= 4096 and
        String.starts_with?(path, [
          "/api/v1/",
          "/api/panel/v1/subscriptions/portal/",
          "/api/portal/v1/wallet/"
        ]) and
        Regex.match?(~r/^(?:[A-Za-z0-9\/_~.:-]|%[0-9A-F]{2})+$/, path) and encoded_reserved?(path) and
        not String.contains?(path, "//") and
        not Enum.any?(String.split(path, "/"), &(&1 in [".", ".."])) and
        not (path == "/api/v1/auth" or String.starts_with?(path, "/api/v1/auth/"))

  # A percent-encoded byte is accepted only where encoding is required (an
  # encoded "/" inside an identifier); "%2E" or an encoded letter is refused.
  defp encoded_reserved?(path),
    do:
      ~r/%([0-9A-F]{2})/
      |> Regex.scan(path)
      |> Enum.all?(fn [_, hex] -> not URI.char_unreserved?(String.to_integer(hex, 16)) end)
end
