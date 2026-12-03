defmodule Lunixi.Payment.PaymentLink do
  @moduledoc """
  Closed value sets and body rules of the payment-link API
  (`Lunixi.PaymentLinks`). The gateway checks every value set with a fixed list
  and answers an unknown value with 400, so the SDK checks them before any
  request.

  Amounts are canonical minor-unit strings (`"150000"` is 1,500.00 TRY).
  `usage`, `amountMode` and `currency` are fixed at creation
  (`immutable_fields/0`). Business rules (title length, amount ranges, which
  fields a mode allows) stay with the gateway, which answers 422
  `payment_link.validation.invalid` with `details.errors`.
  """
  alias Lunixi.{Error, Money}

  @usages ~w(SINGLE_USE MULTI_USE)
  @amount_modes ~w(FIXED OPEN ITEMIZED)
  @states ~w(ACTIVE PAUSED COMPLETED EXPIRED DEACTIVATED TAKEN_DOWN)
  @attempt_states ~w(OPEN BOUND SUCCEEDED FAILED EXPIRED ABANDONED NEEDS_REVIEW)
  @environments ~w(TEST LIVE)
  @create_only_fields ~w(environment)
  @buyer_field_requirements ~w(REQUIRED)
  @custom_field_types ~w(TEXT NUMBER EMAIL PHONE DATE SELECT CHECKBOX TCKN VKN)
  @button_labels ~w(PAY DONATE BUY BOOK)
  @delivery_channels ~w(EMAIL SMS)
  @qr_formats ~w(svg png)
  @locales ~w(tr en)
  @image_content_types ~w(image/png image/jpeg image/webp)
  @spec_fields ~w(usage amountMode currency amountMinor minAmountMinor maxAmountMinor suggestedAmountsMinor quantityEnabled minQuantity maxQuantity items capacity title description imageAssetId successMessage successRedirectUrl taxNote locale startsAt expiresAt eventAt buttonLabelKey requireTermsAcceptance buyerFields customFields recipient prefill verification reminders checkout reference tags branchCode salesChannel campaign agentCode merchantNotifyEmails metadata)
  @immutable_fields ~w(usage amountMode currency)
  @time_fields ~w(startsAt expiresAt eventAt)
  @object_fields ~w(buyerFields recipient prefill verification reminders checkout metadata)
  @buyer_fields ~w(name email phone address identityNumber)
  @recipient_fields ~w(name email phone)
  @prefill_fields ~w(name surname email phone identityNumber address city country zipCode)
  @minor_fields ~w(amountMinor minAmountMinor maxAmountMinor)
  @asset_id ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i

  @doc "`SINGLE_USE` (paid once) and `MULTI_USE` (paid many times)."
  def usages, do: @usages
  @doc "`FIXED` (merchant amount), `OPEN` (buyer amount) and `ITEMIZED` (buyer picks lines)."
  def amount_modes, do: @amount_modes

  @doc "Link states; every write on a `TAKEN_DOWN` link answers 409 `payment_link.link.taken_down`."
  def states, do: @states
  @doc "Payment attempt states."
  def attempt_states, do: @attempt_states
  @doc "`TEST` and `LIVE`; the signing key already decides the environment."
  def environments, do: @environments

  @doc """
  Requirement of a `buyerFields` entry: `REQUIRED` only. Payment providers
  require the buyer, the identity number and the billing address, so the link
  page always asks all five fields; leaving a field out means `REQUIRED`
  (the gateway answers any other value with 400).
  """
  def buyer_field_requirements, do: @buyer_field_requirements
  @doc "Types of a custom field the buyer answers (no file uploads)."
  def custom_field_types, do: @custom_field_types
  @doc "Button labels of the payment page."
  def button_labels, do: @button_labels
  @doc "Channels of `Lunixi.PaymentLinks.send/5`."
  def delivery_channels, do: @delivery_channels
  @doc "Formats of `Lunixi.PaymentLinks.qr/3`."
  def qr_formats, do: @qr_formats
  @doc "Languages of the payment page."
  def locales, do: @locales
  @doc "Declared types of a link image; SVG is never accepted."
  def image_content_types, do: @image_content_types

  @doc """
  Fields a create body takes besides `spec_fields/0`: `environment`. An update
  does not take it. The routing pin of a link is `checkout["routing"]` (a
  `Lunixi.Payment.RoutingPin` map; create and update): every payment of the
  link is charged with it. The connection must be in the link's environment
  (otherwise 400 `payment.routing.pin_mismatch`, `details.mismatch`
  `ENVIRONMENT`); a target in maintenance or inactive does not stop the link
  (a `STRICT` pin is checked when the buyer pays).
  """
  def create_only_fields, do: @create_only_fields

  @doc "Every field of a link definition; create also takes `create_only_fields/0`, update `expectedRowVersion`."
  def spec_fields, do: @spec_fields
  @doc "Fields fixed at creation; an update that names one is refused before any request."
  def immutable_fields, do: @immutable_fields
  @doc "Time fields; a `DateTime` is sent as ISO 8601."
  def time_fields, do: @time_fields
  @doc "Fields that are JSON objects."
  def object_fields, do: @object_fields
  @doc "Keys of `buyerFields`."
  def buyer_fields, do: @buyer_fields
  @doc "Keys of `recipient`."
  def recipient_fields, do: @recipient_fields
  @doc "Keys of `prefill`."
  def prefill_fields, do: @prefill_fields

  @doc false
  def asset_id?(value), do: is_binary(value) and Regex.match?(@asset_id, value)

  @doc false
  def create_body(body) when is_map(body) and not is_struct(body) do
    cond do
      not known?(body, @create_only_fields ++ @spec_fields) ->
        Error.invalid("PAYMENT_LINK_FIELD")

      not Enum.all?(~w(usage amountMode currency title), &text?(body[&1])) ->
        Error.invalid("PAYMENT_LINK_REQUIRED")

      not one_of?(body, "environment", @environments) ->
        Error.invalid("PAYMENT_LINK_VALUE")

      true ->
        with {:ok, body} <- checkout_routing(body), do: spec_body(body)
    end
  end

  def create_body(_), do: Error.invalid("PAYMENT_LINK_OBJECT")

  @doc false
  def update_body(changes) when is_map(changes) and not is_struct(changes) do
    cond do
      changes == %{} -> Error.invalid("PAYMENT_LINK_CHANGES")
      Enum.any?(@immutable_fields, &Map.has_key?(changes, &1)) -> Error.invalid("IMMUTABLE_FIELD")
      not known?(changes, @spec_fields) -> Error.invalid("PAYMENT_LINK_FIELD")
      true -> with {:ok, changes} <- checkout_routing(changes), do: spec_body(changes)
    end
  end

  def update_body(_), do: Error.invalid("PAYMENT_LINK_CHANGES")

  # `checkout["routing"]`, when given, is a routing pin (`routing` is not a top-level link field).
  defp checkout_routing(%{"checkout" => %{} = checkout} = body) when not is_struct(checkout) do
    with {:ok, checkout} <- Lunixi.Payment.RoutingPin.field(checkout),
         do: {:ok, Map.put(body, "checkout", checkout)}
  end

  defp checkout_routing(body), do: {:ok, body}

  defp spec_body(body) do
    checks = [
      {"PAYMENT_LINK_VALUE", values?(body)},
      {"PAYMENT_LINK_AMOUNT", amounts?(body)},
      {"PAYMENT_LINK_OBJECT_FIELD", objects?(body)},
      {"IMAGE_ASSET_ID", nullable?(body, "imageAssetId", &asset_id?/1)},
      {"ENABLED_INSTALLMENTS", checkout_installments?(body["checkout"])}
    ]

    case Enum.find(checks, fn {_, ok} -> not ok end) do
      {code, _} -> Error.invalid(code)
      nil -> body |> sort_installments() |> times()
    end
  end

  defp sort_installments(%{"checkout" => %{"enabledInstallments" => [_ | _] = counts}} = body),
    do: put_in(body, ["checkout", "enabledInstallments"], Enum.sort(counts))

  defp sort_installments(body), do: body

  defp values?(body) do
    one_of?(body, "usage", @usages) and one_of?(body, "amountMode", @amount_modes) and
      one_of?(body, "locale", @locales) and
      nullable?(body, "buttonLabelKey", &(&1 in @button_labels)) and
      (not Map.has_key?(body, "currency") or Lunixi.Guards.currency?(body["currency"]))
  end

  defp amounts?(body) do
    Enum.all?(@minor_fields, &nullable?(body, &1, fn value -> Money.valid?(value) end)) and
      nullable?(body, "suggestedAmountsMinor", fn values ->
        is_list(values) and Enum.all?(values, &Money.valid?/1)
      end)
  end

  defp objects?(body) do
    Enum.all?(@object_fields, &nullable?(body, &1, fn value -> plain_map?(value) end)) and
      nullable?(body, "buyerFields", fn fields ->
        known?(fields, @buyer_fields) and
          Enum.all?(Map.values(fields), &(&1 in @buyer_field_requirements))
      end) and
      nullable?(body, "recipient", &string_map?(&1, @recipient_fields)) and
      nullable?(body, "prefill", &string_map?(&1, @prefill_fields)) and
      nullable?(body, "metadata", &string_map?(&1, nil))
  end

  defp checkout_installments?(%{"enabledInstallments" => counts}) when not is_nil(counts),
    do: Lunixi.Payment.Intent.enabled_installments?(counts)

  defp checkout_installments?(_), do: true

  defp times(body) do
    Enum.reduce_while(@time_fields, {:ok, body}, fn field, {:ok, acc} ->
      case Map.fetch(acc, field) do
        :error ->
          {:cont, {:ok, acc}}

        {:ok, nil} ->
          {:cont, {:ok, acc}}

        {:ok, %DateTime{} = value} ->
          {:cont, {:ok, Map.put(acc, field, DateTime.to_iso8601(value))}}

        {:ok, value} ->
          if text?(value), do: {:cont, {:ok, acc}}, else: {:halt, time_error()}
      end
    end)
  end

  defp time_error, do: Error.invalid("PAYMENT_LINK_TIME")

  defp known?(map, allowed), do: Enum.all?(Map.keys(map), &(&1 in allowed))
  defp one_of?(body, key, values), do: not Map.has_key?(body, key) or body[key] in values

  defp nullable?(body, key, check) do
    case Map.fetch(body, key) do
      {:ok, nil} -> true
      {:ok, value} -> check.(value)
      :error -> true
    end
  end

  defp plain_map?(value), do: is_map(value) and not is_struct(value)

  defp string_map?(value, allowed) do
    plain_map?(value) and (is_nil(allowed) or known?(value, allowed)) and
      Enum.all?(value, fn {key, entry} -> is_binary(key) and is_binary(entry) end)
  end

  defp text?(value), do: is_binary(value) and String.trim(value) != ""
end
