defmodule Lunixi.Payment.RefundToWallet do
  @moduledoc """
  Request rules of `Lunixi.Payments.refund_to_wallet/4` and
  `Lunixi.Payments.refund_to_wallet_eligibility/3`
  (`POST /api/v1/payments/{id}/refund-to-wallet` and
  `…/refund-to-wallet/eligibility`, permission `payment:refund-to-wallet`,
  signed). Source of truth: nest-payment-gateway
  `refund-to-wallet.controller.ts` and `dtos/refund-to-wallet.dto.ts`.

  Keys are strings or atoms in the wire names; `:program_id` and
  `:customer_id` are accepted too. Local errors: `REFUND_TO_WALLET_REQUEST`
  (not a map), `REFUND_TO_WALLET_FIELD` (an unknown field, or one given
  twice; `fields` names them), `REFUND_TO_WALLET_AMOUNT` (`amount` is not a
  positive canonical minor-unit string) and `REFUND_TO_WALLET_TEXT` (`reason`,
  `programId` or `customerId` is not non-empty text; `fields` names it).
  """
  alias Lunixi.{Error, Guards}

  @fields ~w(amount reason programId customerId)
  @eligibility_fields ~w(customerId programId)
  @wallet_partial_refund_unsupported "payment.refund.wallet_partial_unsupported"

  @doc "Body members of `Lunixi.Payments.refund_to_wallet/4` (gateway `RefundToWalletDto`)."
  @spec fields() :: [String.t()]
  def fields, do: @fields

  @doc "Body members of `Lunixi.Payments.refund_to_wallet_eligibility/3` (gateway `RefundToWalletEligibilityDto`)."
  @spec eligibility_fields() :: [String.t()]
  def eligibility_fields, do: @eligibility_fields

  @doc """
  `payment.refund.wallet_partial_unsupported`: a payment paid with the wallet
  is refunded with `Lunixi.Payments.refund/5` only in full; a partial refund
  is answered with this code.
  """
  @spec wallet_partial_refund_unsupported() :: String.t()
  def wallet_partial_refund_unsupported, do: @wallet_partial_refund_unsupported

  @doc """
  Checks a request against `allowed` and returns `{:ok, body}`, string-keyed,
  with the given members only (`nil` members dropped): `amount` a positive
  canonical minor-unit string, every other member non-empty text. `nil`
  gives `%{}`.
  """
  @spec body(term(), [String.t()]) :: {:ok, map()} | {:error, Error.t()}
  def body(nil, _allowed), do: {:ok, %{}}

  def body(request, allowed) when is_map(request) and not is_struct(request) do
    wire = Enum.map(request, fn {key, value} -> {wire_key(key), value} end)
    names = Enum.map(wire, &elem(&1, 0))
    unknown = Enum.reject(names, &(&1 in allowed))
    twice = names -- Enum.uniq(names)

    cond do
      unknown != [] -> Error.invalid("REFUND_TO_WALLET_FIELD", Enum.sort(unknown))
      twice != [] -> Error.invalid("REFUND_TO_WALLET_FIELD", Enum.uniq(twice))
      true -> wire |> Enum.reject(fn {_, value} -> is_nil(value) end) |> members(%{})
    end
  end

  def body(_request, _allowed), do: Error.invalid("REFUND_TO_WALLET_REQUEST")

  defp members([], body), do: {:ok, body}

  defp members([{"amount", amount} | rest], body) do
    if Guards.money?(amount),
      do: members(rest, Map.put(body, "amount", amount)),
      else: Error.invalid("REFUND_TO_WALLET_AMOUNT")
  end

  defp members([{field, value} | rest], body) do
    if is_binary(value) and String.trim(value) != "",
      do: members(rest, Map.put(body, field, value)),
      else: Error.invalid("REFUND_TO_WALLET_TEXT", [field])
  end

  defp wire_key(:program_id), do: "programId"
  defp wire_key(:customer_id), do: "customerId"
  defp wire_key("program_id"), do: "programId"
  defp wire_key("customer_id"), do: "customerId"
  defp wire_key(key) when is_atom(key), do: Atom.to_string(key)
  defp wire_key(key), do: key
end

defmodule Lunixi.Payment.RefundToWalletMatchStrength do
  @moduledoc """
  `matchStrength` of a refund-to-wallet eligibility answer: `STRONG` (found by
  your `customerId` inside the wallet program), `WEAK` (found only by the
  phone recorded on the order) or `NONE`.
  """
  @values ~w(STRONG WEAK NONE)

  for value <- @values do
    @doc "`#{value}`."
    @spec unquote(value |> String.downcase() |> String.to_atom())() :: String.t()
    def unquote(value |> String.downcase() |> String.to_atom())(), do: unquote(value)
  end

  @doc "All match strengths."
  @spec all() :: [String.t()]
  def all, do: @values
end

defmodule Lunixi.Payment.RefundToWalletMatchedBy do
  @moduledoc "`matchedBy` of a refund-to-wallet eligibility answer: `CUSTOMER_ID`, `PHONE` or `NONE`."
  @values ~w(CUSTOMER_ID PHONE NONE)

  for value <- @values do
    @doc "`#{value}`."
    @spec unquote(value |> String.downcase() |> String.to_atom())() :: String.t()
    def unquote(value |> String.downcase() |> String.to_atom())(), do: unquote(value)
  end

  @doc "All match sources."
  @spec all() :: [String.t()]
  def all, do: @values
end

defmodule Lunixi.Payment.RefundToWalletEligibilityReason do
  @moduledoc """
  `reason` of a refund-to-wallet eligibility answer: `MATCHED`,
  `NO_CANDIDATE` (no `customerId` and no phone on the order), `NOT_FOUND`,
  `LOOKUP_UNAVAILABLE` (the wallet could not be asked; the refund would go to
  the card), `MARKETPLACE_EXCLUDED` (marketplace / split payments are refunded
  to the card) and `WALLET_REQUIRES_LIVE_PAYMENT` (only a LIVE payment can be
  refunded to a wallet).
  """
  @values ~w(MATCHED NO_CANDIDATE NOT_FOUND LOOKUP_UNAVAILABLE MARKETPLACE_EXCLUDED WALLET_REQUIRES_LIVE_PAYMENT)

  for value <- @values do
    @doc "`#{value}`."
    @spec unquote(value |> String.downcase() |> String.to_atom())() :: String.t()
    def unquote(value |> String.downcase() |> String.to_atom())(), do: unquote(value)
  end

  @doc "All reasons known to this SDK version."
  @spec all() :: [String.t()]
  def all, do: @values
end
