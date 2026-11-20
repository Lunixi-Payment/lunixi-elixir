defmodule Lunixi.Error do
  @moduledoc """
  Safe SDK diagnostics. Upstream messages, bodies, URLs and secrets are omitted.

  `fields` lists the field paths of an order or subscription customer field
  error (`buyer.email`, `basketItems.0.category1` …): the missing paths of a
  local `ORDER_DETAILS_REQUIRED` check, or the gateway's `details.fields` of a
  `payment.order.*` / `subscription.customer.*` answer. It is `nil` otherwise.
  """
  defexception [:kind, :code, :status, :request_id, :fields]

  @type t :: %__MODULE__{
          kind: atom(),
          code: String.t() | nil,
          status: integer() | nil,
          request_id: String.t() | nil,
          fields: [String.t()] | nil
        }
  @impl true
  def message(%__MODULE__{kind: kind, code: code, status: status, fields: [_ | _] = fields}),
    do: "lunixi: #{kind} (#{code || "UNKNOWN"}, HTTP #{status || 0}): #{Enum.join(fields, ", ")}"

  def message(%__MODULE__{kind: kind, code: code, status: status}),
    do: "lunixi: #{kind} (#{code || "UNKNOWN"}, HTTP #{status || 0})"

  @doc false
  def invalid(code), do: {:error, %__MODULE__{kind: :invalid, code: code}}

  @doc false
  def invalid(code, fields), do: {:error, %__MODULE__{kind: :invalid, code: code, fields: fields}}
end
