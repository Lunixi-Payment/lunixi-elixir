defmodule Lunixi.Identity.ArgumentsDigest do
  @moduledoc false
  # Canonical JSON and SHA-256 digest of a tool call's arguments
  # (`argumentsDigest` of Lunixi.Identity.Agents.verify/2 and
  # commit_reservation/3). Public entry point:
  # Lunixi.Identity.Agents.arguments_digest/1.
  #
  # Canonical JSON is RFC 8785 restricted to integers: object members sorted
  # by key in UTF-16 code-unit order, no whitespace, strings escaped only for
  # the quote, the backslash and control characters below U+0020 (\b \t \n
  # \f \r short, others as lowercase \u00xx; everything else raw UTF-8),
  # integers up to 2^53 - 1 in magnitude. Every Lunixi SDK returns the same
  # digest for the same arguments.

  alias Lunixi.Error

  @max_integer 9_007_199_254_740_991

  @doc false
  # {:ok, "sha256:" <> lowercase hex} or {:error, %Lunixi.Error{kind: :invalid}}.
  def digest(value) do
    with {:ok, canonical} <- canonical(value) do
      {:ok, "sha256:" <> Base.encode16(:crypto.hash(:sha256, canonical), case: :lower)}
    end
  end

  @doc false
  # {:ok, canonical JSON text} or {:error, %Lunixi.Error{kind: :invalid}}.
  def canonical(value) do
    {:ok, value |> encode("value") |> IO.iodata_to_binary()}
  catch
    {__MODULE__, code, path} -> {:error, %Error{kind: :invalid, code: code, fields: [path]}}
  end

  defp encode(nil, _path), do: "null"
  defp encode(true, _path), do: "true"
  defp encode(false, _path), do: "false"

  defp encode(value, path) when is_integer(value) do
    if value in -@max_integer..@max_integer,
      do: Integer.to_string(value),
      else: fail("IDENTITY_ARGUMENTS_DIGEST_NUMBER", path)
  end

  # A float (as a JSON decoder returns 12.0) only when it is a whole number
  # within range.
  defp encode(value, path) when is_float(value) do
    if value == trunc(value) and abs(value) <= @max_integer,
      do: Integer.to_string(trunc(value)),
      else: fail("IDENTITY_ARGUMENTS_DIGEST_NUMBER", path)
  end

  defp encode(value, path) when is_binary(value), do: string(value, path)
  defp encode(value, path) when is_atom(value), do: string(Atom.to_string(value), path)
  defp encode(value, path) when is_list(value), do: ["[", items(value, path, 0, []), "]"]

  defp encode(value, path) when is_struct(value),
    do: fail("IDENTITY_ARGUMENTS_DIGEST_VALUE", path)

  defp encode(value, path) when is_map(value), do: object(value, path)
  defp encode(_value, path), do: fail("IDENTITY_ARGUMENTS_DIGEST_VALUE", path)

  # A proper list only; a keyword list fails on its first tuple.
  defp items([], _path, _index, acc), do: Enum.reverse(acc)

  defp items([entry | rest], path, index, acc) do
    encoded = encode(entry, "#{path}[#{index}]")
    items(rest, path, index + 1, if(acc == [], do: [encoded], else: [encoded, "," | acc]))
  end

  defp items(_improper, path, _index, _acc), do: fail("IDENTITY_ARGUMENTS_DIGEST_VALUE", path)

  # RFC 8785 §3.2.3: members sorted by the UTF-16 code units of their key;
  # comparing the UTF-16BE bytes gives the same order. An atom key counts as
  # its text; a key given both ways is refused.
  defp object(map, path) do
    members =
      Enum.reduce(map, %{}, fn {key, entry}, acc ->
        text = key_text(key, path)

        if Map.has_key?(acc, text),
          do: fail("IDENTITY_ARGUMENTS_DIGEST_VALUE", path),
          else: Map.put(acc, text, entry)
      end)

    encoded =
      members
      |> Enum.sort_by(fn {key, _} ->
        :unicode.characters_to_binary(key, :utf8, {:utf16, :big})
      end)
      |> Enum.map(fn {key, entry} ->
        [string(key, path), ":", encode(entry, "#{path}.#{key}")]
      end)
      |> Enum.intersperse(",")

    ["{", encoded, "}"]
  end

  defp key_text(key, path) when is_binary(key) do
    if String.valid?(key), do: key, else: fail("IDENTITY_ARGUMENTS_DIGEST_VALUE", path)
  end

  defp key_text(key, _path) when is_atom(key), do: Atom.to_string(key)
  defp key_text(_key, path), do: fail("IDENTITY_ARGUMENTS_DIGEST_VALUE", path)

  # RFC 8785 §3.2.2.2: bytes 0x80 and above belong to multi-byte UTF-8
  # sequences and stay raw.
  defp string(text, path) do
    if not String.valid?(text), do: fail("IDENTITY_ARGUMENTS_DIGEST_VALUE", path)

    escaped =
      for <<byte <- text>>, into: "" do
        escape(byte)
      end

    ["\"", escaped, "\""]
  end

  defp escape(?"), do: "\\\""
  defp escape(?\\), do: "\\\\"
  defp escape(?\b), do: "\\b"
  defp escape(?\t), do: "\\t"
  defp escape(?\n), do: "\\n"
  defp escape(?\f), do: "\\f"
  defp escape(?\r), do: "\\r"

  defp escape(byte) when byte < 0x20,
    do: "\\u00" <> String.downcase(Base.encode16(<<byte>>))

  defp escape(byte), do: <<byte>>

  defp fail(code, path), do: throw({__MODULE__, code, path})
end
