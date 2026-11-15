defmodule Lunixi.PhysicalPos.PaymentWriteResult do
  @moduledoc """
  Answer of `create_payment/3`, `create_reversal/4` and `cancel_payment/3`.

  - `payment`: the payment view (for a reversal, the new child payment).
  - `replayed`: `true` when the same key and body were sent before; `payment`
    is then its current state, not a copy of the first answer.
  - `status_code`: 202 for a new payment or reversal (accepted, not paid: the
    outcome follows by webhook or `get_payment/2`), 200 for a replay and for
    every cancel.
  - `idempotency_key`: the key sent. Keep it with your order; an uncertain
    retry must reuse it.
  - `data`: the whole response payload.
  """
  @derive {Inspect, only: [:replayed, :status_code]}
  defstruct [:payment, :status_code, :idempotency_key, replayed: false, data: %{}]

  @type t :: %__MODULE__{
          payment: map(),
          replayed: boolean(),
          status_code: integer(),
          idempotency_key: String.t(),
          data: map()
        }
end

defmodule Lunixi.PhysicalPos.WriteResult do
  @moduledoc """
  Answer of a write that carries an `Idempotency-Key` (`start_settlement/3`
  and the keyed `Lunixi.PhysicalPosManagement` writes).

  - `data`: the route's payload unchanged (`%{"run" => ...}`,
    `%{"store" => ...}`, `%{"device" => ..., "closedAssignment" => ...}` …).
  - `replayed`: `true` when the same key and body were sent before.
  - `status_code`: 201 for a created record, 202 for an accepted end-of-day,
    200 for a replay or a state change.
  - `idempotency_key`: the key sent (the one you passed, or the new UUID).
  """
  @derive {Inspect, only: [:replayed, :status_code]}
  defstruct [:status_code, :idempotency_key, replayed: false, data: %{}]

  @type t :: %__MODULE__{
          data: map(),
          replayed: boolean(),
          status_code: integer(),
          idempotency_key: String.t()
        }
end

defmodule Lunixi.PhysicalPos.Page do
  @moduledoc """
  One page of a physical POS list. `next_cursor` is the `cursor` filter of the
  next page (nil on the last page); `total_count` is filled only with
  `includeTotal: true` on entity lists.
  """
  @derive {Inspect, only: [:has_more, :total_count]}
  defstruct items: [], has_more: false, next_cursor: nil, total_count: nil

  @type t :: %__MODULE__{
          items: [map()],
          has_more: boolean(),
          next_cursor: String.t() | nil,
          total_count: non_neg_integer() | nil
        }
end
