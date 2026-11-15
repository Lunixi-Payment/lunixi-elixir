defmodule Lunixi.Insurance.ReconciliationExport do
  @moduledoc """
  The reconciliation report of `Lunixi.Insurance.export_reconciliation/2`:
  CSV bytes (UTF-8 with BOM, one line per policy, amounts in minor units).

  - `truncated`: the file holds the order cap (20000 orders) and was cut;
    pass `next_cursor` as the `cursor` filter for the rest.
  - `aborted`: the file ends with the gateway's abort line; it is
    incomplete, request it again.
  """
  @derive {Inspect, only: [:content_type, :truncated, :aborted]}
  defstruct [
    :content_type,
    :request_id,
    :next_cursor,
    bytes: "",
    truncated: false,
    aborted: false
  ]

  @type t :: %__MODULE__{
          content_type: String.t(),
          request_id: String.t() | nil,
          bytes: binary(),
          truncated: boolean(),
          next_cursor: String.t() | nil,
          aborted: boolean()
        }
end
