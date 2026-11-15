defmodule Lunixi.Payment.BankTransfer.Instruction do
  @moduledoc """
  Transfer instruction of a `BANK_TRANSFER` payment (the merchant's own bank
  account) to show the buyer. `amount_minor` is the canonical minor-unit amount
  to send; `payment_code` is written in the transfer description and matches the
  transfer to the payment; `other_bank` is true when the buyer chose "Other
  banks" (`9999`) and pays by EFT/FAST.
  """
  @derive {Inspect, only: [:bank_code, :currency, :expires_at, :other_bank]}
  defstruct [
    :bank_code,
    :bank_name,
    :holder_name,
    :iban,
    :amount_minor,
    :currency,
    :payment_code,
    :expires_at,
    other_bank: false
  ]

  @type t :: %__MODULE__{
          bank_code: String.t() | nil,
          bank_name: String.t() | nil,
          holder_name: String.t() | nil,
          iban: String.t() | nil,
          amount_minor: String.t() | nil,
          currency: String.t() | nil,
          payment_code: String.t() | nil,
          expires_at: String.t() | nil,
          other_bank: boolean()
        }
end

defmodule Lunixi.Payment.BankTransfer do
  @moduledoc """
  Bank transfer payments (`paymentMethod: BANK_TRANSFER`): the buyer sends the
  money from their own bank to the merchant's bank account. The block carries
  only the buyer's bank, `%{"bankCode" => "0062"}`, never `providerCode`;
  `other_banks_code/0` (`"9999"`) means a bank that is not listed (EFT/FAST).

  The payment answers with a `DISPLAY` action whose `bankTransfer` object is the
  transfer instruction to show the buyer; read it with `instruction/1`.
  Late, short and excess transfers become exceptions
  (`Lunixi.Payments.list_bank_transfer_exceptions/2`).
  """
  alias Lunixi.Error
  alias Lunixi.Payment.BankTransfer.Instruction

  @other_banks_code "9999"
  @exception_limit_max 200
  @exception_kinds ~w(LATE UNDERPAID OVERPAID)
  @exception_statuses ~w(PENDING_DECISION ACCEPTED REFUND_PENDING REFUNDED)
  @environments ~w(TEST LIVE)
  @uuid_pattern ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i

  @doc "The \"Other banks\" `bankCode` option: the buyer pays by EFT/FAST from a bank not listed."
  @spec other_banks_code() :: String.t()
  def other_banks_code, do: @other_banks_code

  @doc "Largest `limit` of the exception list."
  @spec exception_limit_max() :: pos_integer()
  def exception_limit_max, do: @exception_limit_max

  @doc "Exception kinds: `LATE` (after the deadline), `UNDERPAID`, `OVERPAID`."
  @spec exception_kinds() :: [String.t()]
  def exception_kinds, do: @exception_kinds

  @doc "Exception statuses: `PENDING_DECISION`, `ACCEPTED`, `REFUND_PENDING`, `REFUNDED`."
  @spec exception_statuses() :: [String.t()]
  def exception_statuses, do: @exception_statuses

  @doc "Environments of the exception list filter: `TEST`, `LIVE`."
  @spec environments() :: [String.t()]
  def environments, do: @environments

  @doc """
  The transfer instruction of a `DISPLAY` action, from a `%Lunixi.Response{}`
  or its `data` map. Returns `nil` when there is no action, the action is not
  `DISPLAY` or it carries no `bankTransfer` object.
  """
  @spec instruction(Lunixi.Response.t() | map() | nil) ::
          Instruction.t() | nil
  def instruction(%Lunixi.Response{data: data}), do: instruction(data)

  def instruction(%{"action" => %{"type" => "DISPLAY", "bankTransfer" => transfer}})
      when is_map(transfer) do
    %Instruction{
      bank_code: text(transfer["bankCode"]),
      bank_name: text(transfer["bankName"]),
      holder_name: text(transfer["holderName"]),
      iban: text(transfer["iban"]),
      amount_minor: text(transfer["amountMinor"]),
      currency: text(transfer["currency"]),
      payment_code: text(transfer["paymentCode"]),
      expires_at: text(transfer["expiresAt"]),
      other_bank: transfer["otherBank"] == true
    }
  end

  def instruction(_), do: nil

  @doc false
  def exceptions_query(nil), do: {:ok, []}

  def exceptions_query(filters) when is_list(filters) or is_map(filters) do
    filters
    |> Enum.reject(fn {_, value} -> is_nil(value) end)
    |> Enum.reduce_while({:ok, []}, fn {key, value}, {:ok, query} ->
      case exception_filter(to_string(key), value) do
        {:ok, pair} -> {:cont, {:ok, query ++ [pair]}}
        error -> {:halt, error}
      end
    end)
  rescue
    _ -> Error.invalid("BANK_TRANSFER_EXCEPTION_FILTER")
  end

  def exceptions_query(_), do: Error.invalid("BANK_TRANSFER_EXCEPTION_FILTER")

  @doc false
  def exception_id?(value), do: is_binary(value) and Regex.match?(@uuid_pattern, value)

  defp exception_filter("environment", value) when value in @environments,
    do: {:ok, {"environment", value}}

  defp exception_filter("status", value) when value in @exception_statuses,
    do: {:ok, {"status", value}}

  defp exception_filter("limit", value)
       when is_integer(value) and value in 1..@exception_limit_max,
       do: {:ok, {"limit", Integer.to_string(value)}}

  defp exception_filter(_, _), do: Error.invalid("BANK_TRANSFER_EXCEPTION_FILTER")

  defp text(value) when is_binary(value), do: value
  defp text(_), do: nil
end
