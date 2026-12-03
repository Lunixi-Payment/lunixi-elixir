defmodule Lunixi.Fraud.UkClaims do
  @moduledoc """
  UK APP reimbursement claims (`/api/v1/fraud/uk-claims`).

  Opening a claim is the only claim action available with an API key; the
  assessment, approval, milestones and clock stops are done in the panel.
  Tenant identity always comes from credentials: `merchantId` and `tenantId`
  are never accepted in the body.
  """

  alias Lunixi.Error
  alias Lunixi.Fraud.UkClaimValues

  @path "/api/v1/fraud/uk-claims"
  @actor_pattern ~r/\A[A-Za-z0-9._@+-]{1,64}\z/
  @positive_minor ~r/\A[1-9][0-9]*\z/
  @nonnegative_minor ~r/\A(?:0|[1-9][0-9]*)\z/
  @max_payments 200
  @max_linked_claims 20

  @type client :: GenServer.server()

  @doc """
  Records a UK APP reimbursement claim (`POST /api/v1/fraud/uk-claims`) and
  returns `{:ok, %Lunixi.Response{}}` whose `data` is the claim view (`id`,
  `caseId`, `regime`, `claimState`, `amounts`, `deadlines`, `deadlineAlerts`,
  `channel: "api"`). Sending the same `externalClaimRef` again returns the
  existing claim.

  `actor_id` is sent as `X-Actor-Id`: the analyst recording the claim
  (required with an API key, stored as your declaration; 1–64 characters of
  letters, digits and `. _ @ + -`). An invalid one returns code `ACTOR_ID`
  before any request.

  The claim is a map with the gateway's camelCase names (string or atom
  keys). `role`, `reportedAt` and 1–#{@max_payments} `payments` (each with
  `executedAt` and `amountMinor`) are required. Amounts (`amountMinor`,
  `payerTurnoverOrBalanceEurMinor`, `payerAnnualIncomeGbpMinor`) are
  canonical minor-unit strings (`"250000"` = £2,500.00), never numbers;
  `payerStaffCount` is an integer; `currency` is `"GBP"` only. A body that
  breaks these rules returns `{:error, %Lunixi.Error{kind: :invalid}}` before
  sending, with `fields` naming the offending path:

    * `UK_CLAIM_OBJECT`: the claim or a payment is not a map
    * `UK_CLAIM_FIELD`: an unknown field (see `Lunixi.Fraud.UkClaimValues`)
    * `UK_CLAIM_REQUIRED`: `role`, `reportedAt`, `payments[i].executedAt` or
      `payments[i].amountMinor` missing
    * `UK_CLAIM_VALUE`: a value outside its set, a date that is not ISO 8601,
      a bad `payerStaffCount` or `linkedClaimIds`
    * `UK_CLAIM_MINOR`: an amount that is not a minor-unit string
    * `UK_CLAIM_CURRENCY`: a currency other than `GBP`
    * `UK_CLAIM_PAYMENTS`: fewer than 1 or more than #{@max_payments} payments
  """
  @spec open(client(), map(), String.t()) :: {:ok, Lunixi.Response.t()} | {:error, Error.t()}
  def open(client, claim, actor_id) do
    with {:ok, actor} <- actor(actor_id),
         {:ok, body} <- body(claim) do
      Lunixi.Client.request(client, :post, @path, body: body, actor_id: actor)
    end
  end

  defp actor(actor_id) when is_binary(actor_id) do
    actor = String.trim(actor_id)
    if Regex.match?(@actor_pattern, actor), do: {:ok, actor}, else: Error.invalid("ACTOR_ID")
  end

  defp actor(_), do: Error.invalid("ACTOR_ID")

  defp body(claim) do
    {:ok, check_claim(claim)}
  catch
    {:uk_claim, code, path} -> Error.invalid(code, [path])
  end

  defp check_claim(claim) do
    claim = object(claim, "claim")
    unknown(claim, UkClaimValues.fields(), "")

    if not Map.has_key?(claim, "role"), do: fail("UK_CLAIM_REQUIRED", "role")
    one_of(claim, "role", UkClaimValues.roles(), "")
    iso(claim["reportedAt"], "reportedAt")
    one_of(claim, "payerType", UkClaimValues.payer_types(), "")
    one_of(claim, "reportedBy", UkClaimValues.reported_by(), "")
    one_of(claim, "scamType", UkClaimValues.scam_types(), "")

    if Map.has_key?(claim, "currency") and claim["currency"] != "GBP",
      do: fail("UK_CLAIM_CURRENCY", "currency")

    case Map.fetch(claim, "payerStaffCount") do
      {:ok, count} when not (is_integer(count) and count >= 0) ->
        fail("UK_CLAIM_VALUE", "payerStaffCount")

      _ ->
        :ok
    end

    minor(claim, "payerTurnoverOrBalanceEurMinor", @nonnegative_minor, "")
    minor(claim, "payerAnnualIncomeGbpMinor", @nonnegative_minor, "")

    case Map.fetch(claim, "linkedClaimIds") do
      {:ok, ids} when not (is_list(ids) and length(ids) <= @max_linked_claims) ->
        fail("UK_CLAIM_VALUE", "linkedClaimIds")

      _ ->
        :ok
    end

    payments =
      case claim["payments"] do
        list when is_list(list) and list != [] and length(list) <= @max_payments -> list
        _ -> fail("UK_CLAIM_PAYMENTS", "payments")
      end

    payments =
      payments
      |> Enum.with_index()
      |> Enum.map(fn {payment, index} -> check_payment(payment, "payments[#{index}]") end)

    Map.put(claim, "payments", payments)
  end

  defp check_payment(payment, where) do
    payment = object(payment, where)
    unknown(payment, UkClaimValues.payment_fields(), where <> ".")
    iso(payment["executedAt"], where <> ".executedAt")

    if not Map.has_key?(payment, "amountMinor"),
      do: fail("UK_CLAIM_REQUIRED", where <> ".amountMinor")

    minor(payment, "amountMinor", @positive_minor, where <> ".")
    one_of(payment, "scheme", UkClaimValues.schemes(), where <> ".")
    payment
  end

  # A map with string keys (atom keys are converted).
  defp object(value, _where) when is_map(value) and not is_struct(value),
    do: Map.new(value, fn {key, entry} -> {key_text(key), entry} end)

  defp object(_, where), do: fail("UK_CLAIM_OBJECT", where)

  defp key_text(key) when is_atom(key), do: Atom.to_string(key)
  defp key_text(key) when is_binary(key), do: key
  defp key_text(key), do: inspect(key)

  defp unknown(object, allowed, prefix) do
    case Enum.find(Map.keys(object), &(&1 not in allowed)) do
      nil -> :ok
      key -> fail("UK_CLAIM_FIELD", prefix <> key)
    end
  end

  defp one_of(object, field, values, prefix) do
    case Map.fetch(object, field) do
      {:ok, value} -> if value in values, do: :ok, else: fail("UK_CLAIM_VALUE", prefix <> field)
      :error -> :ok
    end
  end

  defp minor(object, field, pattern, prefix) do
    case Map.fetch(object, field) do
      {:ok, value} when is_binary(value) ->
        if Regex.match?(pattern, value), do: :ok, else: fail("UK_CLAIM_MINOR", prefix <> field)

      {:ok, _} ->
        fail("UK_CLAIM_MINOR", prefix <> field)

      :error ->
        :ok
    end
  end

  # An ISO 8601 date-time (or date) string.
  defp iso(value, path) when is_binary(value) do
    if match?({:ok, _, _}, DateTime.from_iso8601(value)) or
         match?({:ok, _}, NaiveDateTime.from_iso8601(value)) or
         match?({:ok, _}, Date.from_iso8601(value)),
       do: :ok,
       else: fail("UK_CLAIM_VALUE", path)
  end

  defp iso(nil, path), do: fail("UK_CLAIM_REQUIRED", path)
  defp iso(_, path), do: fail("UK_CLAIM_VALUE", path)

  defp fail(code, path), do: throw({:uk_claim, code, path})
end
