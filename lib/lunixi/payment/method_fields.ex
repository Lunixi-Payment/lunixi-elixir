defmodule Lunixi.Payment.MethodFields do
  @moduledoc """
  Shape rules of a method block and of confirm `fields`.

  The values themselves follow the provider's `inputFields` and are validated by
  the gateway; this module stops a body that would be rejected for its shape:

    * a string-keyed map of at most 32 fields; names start with a letter and
      contain only letters and digits (`constructor` and `prototype` are reserved);
    * a value is a string (at most 1024 characters), a number or a boolean; a
      map of such values (`ADDRESS`, at most 16 fields); or a list of at most
      10 maps (`GROUP`, at most 32 fields each) whose values are scalars or maps.

  `providerCode` is never one of the fields: it is passed as its own argument
  (pattern `^[A-Za-z0-9_-]{1,64}$`).
  """
  @max_keys 32
  @max_nested_keys 16
  @max_group_items 10
  @max_value_length 1024
  @key_pattern ~r/\A[A-Za-z][A-Za-z0-9]{0,63}\z/
  @provider_code_pattern ~r/\A[A-Za-z0-9_-]{1,64}\z/
  @reserved ~w(__proto__ constructor prototype)

  @doc "Checks a block or confirm `fields`; returns code `METHOD_FIELDS` when the shape is invalid."
  @spec validate(term()) :: :ok | {:error, Lunixi.Error.t()}
  def validate(fields) do
    if fields?(fields), do: :ok, else: Lunixi.Error.invalid("METHOD_FIELDS")
  end

  @doc "True for a provider code shape (`^[A-Za-z0-9_-]{1,64}$`)."
  @spec provider_code?(term()) :: boolean()
  def provider_code?(value), do: is_binary(value) and Regex.match?(@provider_code_pattern, value)

  defp fields?(fields) do
    plain_map?(fields) and map_size(fields) <= @max_keys and
      Enum.all?(fields, fn {key, value} ->
        key != "providerCode" and key?(key) and value?(value, true)
      end)
  end

  defp plain_map?(value), do: is_map(value) and not is_struct(value)

  defp key?(key),
    do: is_binary(key) and Regex.match?(@key_pattern, key) and key not in @reserved

  defp scalar?(value) when is_binary(value),
    do: String.valid?(value) and String.length(value) <= @max_value_length

  defp scalar?(value), do: is_number(value) or is_boolean(value)

  defp nested?(value) do
    plain_map?(value) and map_size(value) <= @max_nested_keys and
      Enum.all?(value, fn {key, entry} -> key?(key) and scalar?(entry) end)
  end

  defp value?(value, allow_list) do
    cond do
      scalar?(value) -> true
      plain_map?(value) -> nested?(value)
      allow_list and is_list(value) -> group?(value)
      true -> false
    end
  end

  defp group?(items) do
    length(items) <= @max_group_items and
      Enum.all?(items, fn item ->
        plain_map?(item) and map_size(item) <= @max_keys and
          Enum.all?(item, fn {key, entry} -> key?(key) and value?(entry, false) end)
      end)
  end
end
