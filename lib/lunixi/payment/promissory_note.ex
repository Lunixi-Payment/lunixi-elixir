defmodule Lunixi.Payment.PromissoryNote do
  @moduledoc """
  Promissory-note payments (`paymentMethod: PROMISSORY_NOTE`): value sets and
  the plan rules checked before sending.

  The plan is either a schedule (`[%{"amount" => "5000", "dueDate" => "2027-01-15"}]`)
  or a note count (`"1"`–`"24"`), never both. A schedule has 1–24 rows; each
  `amount` is a positive canonical minor-unit string, each `dueDate` a real
  `YYYY-MM-DD` calendar day, rows in non-decreasing date order, and the rows add
  up to the payment `amount`. That a due date lies in the future and that the
  note count is within your connection limits is checked by the gateway.
  """
  alias Lunixi.{Error, Guards}

  @max_schedule_items 24
  @statuses ~w(ISSUED PAID PROTESTED CANCELLED)
  @document_types ~w(PROMISSORY_NOTE PAYMENT_ORDER)
  @cancel_results ~w(CANCELLED ALREADY_CLOSED NOT_CANCELLABLE FAILED)
  @cancel_error_codes %{
    not_cancellable: "payment.promissory_note.not_cancellable",
    provider_unavailable: "payment.promissory_note.provider_unavailable",
    cancel_rejected: "payment.promissory_note.cancel_rejected"
  }
  @document_locales ~w(tr-TR en-GB)
  @due_date_pattern ~r/\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z/
  @note_count_pattern ~r/\A[1-9][0-9]?\z/
  @serial_number_pattern ~r/\A[A-Za-z0-9-]{4,64}\z/

  @doc "Most rows of a schedule (and most notes of a payment)."
  @spec max_schedule_items() :: pos_integer()
  def max_schedule_items, do: @max_schedule_items

  @doc "Note statuses (`notes[].status`): `ISSUED`, `PAID`, `PROTESTED`, `CANCELLED`."
  @spec statuses() :: [String.t()]
  def statuses, do: @statuses

  @doc "Document types of issued notes: `PROMISSORY_NOTE`, `PAYMENT_ORDER`."
  @spec document_types() :: [String.t()]
  def document_types, do: @document_types

  @doc "Per-note results of a cancellation (`cancelResults[].result`)."
  @spec cancel_results() :: [String.t()]
  def cancel_results, do: @cancel_results

  @doc """
  Lunixi cancellation error codes (`cancelResults[].errorCode`):
  `:not_cancellable`, `:provider_unavailable` (temporary) and `:cancel_rejected` (permanent).
  """
  @spec cancel_error_codes() :: %{atom() => String.t()}
  def cancel_error_codes, do: @cancel_error_codes

  @doc "Languages of the printable notes: `tr-TR`, `en-GB`."
  @spec document_locales() :: [String.t()]
  def document_locales, do: @document_locales

  @doc """
  Checks a `promissoryNote` block plan against the payment amount and returns
  the block with `noteCount` as text. Error code `PROMISSORY_NOTE_PLAN`.
  """
  @spec validate_plan(map(), String.t()) :: {:ok, map()} | {:error, Error.t()}
  def validate_plan(block, amount) when is_map(block) do
    schedule = Map.get(block, "schedule")
    count = Map.get(block, "noteCount")

    cond do
      not is_nil(schedule) and not is_nil(count) ->
        plan_error()

      not is_nil(count) ->
        with {:ok, text} <- note_count(count), do: {:ok, Map.put(block, "noteCount", text)}

      not is_nil(schedule) ->
        with :ok <- schedule(schedule, amount), do: {:ok, block}

      true ->
        plan_error()
    end
  end

  def validate_plan(_, _), do: plan_error()

  @doc false
  def schedule(rows, amount) do
    if schedule_rows?(rows) and dates_ordered?(rows) and
         Guards.money?(amount) and
         Enum.sum(Enum.map(rows, &String.to_integer(&1["amount"]))) == String.to_integer(amount),
       do: :ok,
       else: plan_error()
  end

  @doc false
  def note_count(value) when is_integer(value) and value in 1..@max_schedule_items,
    do: {:ok, Integer.to_string(value)}

  def note_count(value) when is_binary(value) do
    if Regex.match?(@note_count_pattern, value) and
         String.to_integer(value) <= @max_schedule_items,
       do: {:ok, value},
       else: plan_error()
  end

  def note_count(_), do: plan_error()

  @doc false
  def serial_numbers?(values),
    do:
      is_list(values) and length(values) in 1..@max_schedule_items and
        Enum.all?(values, &(is_binary(&1) and Regex.match?(@serial_number_pattern, &1)))

  @doc false
  def document_locale?(value), do: value in @document_locales

  defp schedule_rows?(rows) do
    is_list(rows) and length(rows) in 1..@max_schedule_items and
      Enum.all?(rows, fn row ->
        is_map(row) and not is_struct(row) and Enum.sort(Map.keys(row)) == ["amount", "dueDate"] and
          Guards.money?(row["amount"]) and calendar_date?(row["dueDate"])
      end)
  end

  defp dates_ordered?(rows) do
    rows
    |> Enum.map(& &1["dueDate"])
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.all?(fn [previous, next] -> previous <= next end)
  end

  defp calendar_date?(value) do
    is_binary(value) and Regex.match?(@due_date_pattern, value) and
      match?({:ok, _}, Date.from_iso8601(value))
  end

  defp plan_error, do: Error.invalid("PROMISSORY_NOTE_PLAN")
end
