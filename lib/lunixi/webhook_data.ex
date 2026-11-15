defmodule Lunixi.WebhookData do
  @moduledoc false
  # Reads the `data` of a verified webhook event (Lunixi.Webhook.verify/3)
  # against an allowlist: the event type must be one of `types`, `data` a
  # map, money fields minor-unit strings. Keys outside the allowlist are
  # dropped; an allowlisted key that is missing reads as nil.

  alias Lunixi.Error

  @doc false
  def read(%Lunixi.Webhook.Event{type: type, data: data}, types, fields, money, code) do
    cond do
      type not in types ->
        Error.invalid(code <> "_EVENT")

      not is_map(data) ->
        Error.invalid(code <> "_EVENT_DATA")

      not Enum.all?(money, &(is_nil(data[&1]) or Lunixi.Money.valid?(data[&1]))) ->
        Error.invalid("MONEY_STRING")

      true ->
        {:ok, Map.new(fields, &{&1, Map.get(data, &1)})}
    end
  end

  def read(_event, _types, _fields, _money, code), do: Error.invalid(code <> "_EVENT")
end
