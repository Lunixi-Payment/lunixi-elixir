defmodule Lunixi.Payment.RoutingPin do
  @moduledoc """
  The `routing` object: pins a payment to a provider and/or one of your
  connections (`%{"providerCode" => ..., "credentialId" => ..., "mode" => ...}`)
  on direct payments, checkout and marketplace intents, marketplace card
  charges, split payment legs, a payment link's `checkout.routing`,
  subscriptions and the installment quote.

  `mode` is `PREFER` (the gateway's default: the target first, then normal
  routing, with `routing.outcome` `FALLBACK` and a `reason` in the response)
  or `STRICT` (only the target; 422 `payment.routing.pin_not_eligible` with
  `details.reason` before any bank call; with a `credentialId` there is no
  failover to another connection). On a method other than card the provider
  pin is always strict (the method block's `providerCode`); `mode` then
  applies to the connection choice.

  Local errors: `ROUTING_PIN` (not a map, unknown field, or neither
  `providerCode` nor `credentialId`), `ROUTING_PROVIDER_CODE`,
  `ROUTING_CREDENTIAL_ID` (not a uuid), `ROUTING_MODE`,
  `ROUTING_PROVIDER_MISMATCH` (the block's `providerCode` differs) and
  `BANK_TRANSFER_ROUTING`.
  """
  alias Lunixi.Error
  alias Lunixi.Payment.MethodFields

  @fields ~w(providerCode credentialId mode)
  @result_fields ~w(requested outcome reason)
  @modes ~w(PREFER STRICT)
  @credential_id ~r/\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z/

  @doc "Fields of the `routing` request object; at least one of `providerCode` and `credentialId` is required."
  @spec fields() :: [String.t()]
  def fields, do: @fields

  @doc "Fields of the `routing` result of a pinned payment."
  @spec result_fields() :: [String.t()]
  def result_fields, do: @result_fields

  @doc """
  Checks a `routing` value (string or atom keys; `:provider_code`,
  `:credential_id` and `:mode` are accepted) and returns `{:ok, map}` with the
  given fields only, string-keyed. Whether the connection is yours and
  belongs to the provider is checked by the gateway.
  """
  @spec validate(term()) :: {:ok, map()} | {:error, Error.t()}
  def validate(value) when is_map(value) and not is_struct(value) do
    data = Map.new(value, fn {key, item} -> {wire_key(key), item} end)

    with true <- Enum.all?(Map.keys(data), &(&1 in @fields)) || Error.invalid("ROUTING_PIN"),
         pin = data |> Map.take(@fields) |> Map.reject(fn {_, item} -> is_nil(item) end),
         true <-
           (Map.has_key?(pin, "providerCode") or Map.has_key?(pin, "credentialId")) ||
             Error.invalid("ROUTING_PIN"),
         true <- provider_ok?(pin["providerCode"]) || Error.invalid("ROUTING_PROVIDER_CODE"),
         true <- credential_ok?(pin["credentialId"]) || Error.invalid("ROUTING_CREDENTIAL_ID"),
         true <- (is_nil(pin["mode"]) or pin["mode"] in @modes) || Error.invalid("ROUTING_MODE") do
      {:ok, pin}
    end
  end

  def validate(_), do: Error.invalid("ROUTING_PIN")

  @doc """
  Checks `body["routing"]` of a string-keyed body when present and returns
  `{:ok, body}` with the checked copy. Options: `:payment_method` (the body's
  method; `BANK_TRANSFER` takes no `routing`) and `:block_provider_code` (the
  `providerCode` of a non-card method block; it must equal
  `routing.providerCode` when both are given).
  """
  @spec field(map(), keyword()) :: {:ok, map()} | {:error, Error.t()}
  def field(body, opts \\ [])

  def field(%{"routing" => nil}, _opts), do: Error.invalid("ROUTING_PIN")

  def field(%{"routing" => value} = body, opts) do
    block_code = Keyword.get(opts, :block_provider_code)

    with {:ok, pin} <- validate(value),
         true <-
           Keyword.get(opts, :payment_method) != "BANK_TRANSFER" ||
             Error.invalid("BANK_TRANSFER_ROUTING"),
         true <-
           (is_nil(block_code) or is_nil(pin["providerCode"]) or pin["providerCode"] == block_code) ||
             Error.invalid("ROUTING_PROVIDER_MISMATCH") do
      {:ok, Map.put(body, "routing", pin)}
    end
  end

  def field(body, _opts), do: {:ok, body}

  @doc """
  `data.routing` of a payment response, detail or installment quote
  (`"requested"`, `"outcome"`, `"reason"`), or `nil` when the request carried
  no pin. An unknown `reason` is returned as it is. In a quote with a `STRICT`
  pin whose target does not offer the installment `"outcome"` is `nil` (the
  installment is answered as not offered, `offered: false`).
  """
  @spec result(term()) :: map() | nil
  def result(%{"data" => data}), do: result(data)
  def result(%{"routing" => %{} = routing}), do: routing
  def result(_), do: nil

  defp provider_ok?(nil), do: true
  defp provider_ok?(code), do: MethodFields.provider_code?(code)

  defp credential_ok?(nil), do: true
  defp credential_ok?(id), do: is_binary(id) and Regex.match?(@credential_id, id)

  defp wire_key(:provider_code), do: "providerCode"
  defp wire_key(:credential_id), do: "credentialId"
  defp wire_key(key) when is_atom(key), do: Atom.to_string(key)
  defp wire_key(key), do: key
end

defmodule Lunixi.Payment.RoutingPinMode do
  @moduledoc "`routing.mode`: `PREFER` (the default: the target first, then normal routing) or `STRICT` (only the target)."
  @values ~w(PREFER STRICT)

  for value <- @values do
    @doc "`#{value}`."
    @spec unquote(value |> String.downcase() |> String.to_atom())() :: String.t()
    def unquote(value |> String.downcase() |> String.to_atom())(), do: unquote(value)
  end

  @doc "All modes."
  @spec all() :: [String.t()]
  def all, do: @values
end

defmodule Lunixi.Payment.RoutingPinOutcome do
  @moduledoc "`routing.outcome` of a pinned payment: `APPLIED`, or `FALLBACK` (`PREFER` only; see `reason`)."
  @values ~w(APPLIED FALLBACK)

  for value <- @values do
    @doc "`#{value}`."
    @spec unquote(value |> String.downcase() |> String.to_atom())() :: String.t()
    def unquote(value |> String.downcase() |> String.to_atom())(), do: unquote(value)
  end

  @doc "All outcomes."
  @spec all() :: [String.t()]
  def all, do: @values
end

defmodule Lunixi.Payment.RoutingPinReason do
  @moduledoc """
  `routing.reason` of a `FALLBACK` and `details.reason` of 422
  `payment.routing.pin_not_eligible`. The list may grow; treat an unknown
  value as "not eligible". `REWARD_BINDING`: a card reward selection is bound
  to another connection (`PREFER`: the pin is dropped).
  """
  @values ~w(INACTIVE MAINTENANCE CAPACITY ENVIRONMENT_MISMATCH CURRENCY_NOT_SUPPORTED AMOUNT_OUT_OF_RANGE INSTALLMENT_NOT_AUTHORIZED THREE_DS_NOT_SUPPORTED TWO_D_NOT_SUPPORTED BANK_NOT_ENABLED REWARD_BINDING)

  for value <- @values do
    @doc "`#{value}`."
    @spec unquote(value |> String.downcase() |> String.to_atom())() :: String.t()
    def unquote(value |> String.downcase() |> String.to_atom())(), do: unquote(value)
  end

  @doc "All reasons known to this SDK version."
  @spec all() :: [String.t()]
  def all, do: @values
end

defmodule Lunixi.Payment.RoutingPinErrorCode do
  @moduledoc """
  Error codes of the routing pin (`Lunixi.Error` `code` of a gateway answer):
  400 `payment.routing.credential_unknown`, `payment.routing.provider_not_connected`,
  `payment.routing.pin_mismatch` (`details.mismatch`, a
  `Lunixi.Payment.RoutingPinMismatch` value); 422 `payment.routing.pin_not_eligible`
  (`STRICT`, `details.reason`; nothing was charged), `payment.routing.pin_conflict`
  (`STRICT`, card reward selection bound elsewhere) and
  `installment.quote.pin_mismatch` (ask for a new quote with the same `routing`);
  500 `payment.routing.pin_violation` (nothing was charged; retry later).
  """
  @codes %{
    credential_unknown: "payment.routing.credential_unknown",
    provider_not_connected: "payment.routing.provider_not_connected",
    pin_mismatch: "payment.routing.pin_mismatch",
    pin_not_eligible: "payment.routing.pin_not_eligible",
    pin_conflict: "payment.routing.pin_conflict",
    pin_violation: "payment.routing.pin_violation",
    installment_quote_pin_mismatch: "installment.quote.pin_mismatch"
  }

  for {name, code} <- @codes do
    @doc "`#{code}`."
    @spec unquote(name)() :: String.t()
    def unquote(name)(), do: unquote(code)
  end

  @doc "All codes."
  @spec all() :: [String.t()]
  def all, do: @codes |> Map.values() |> Enum.sort()
end

defmodule Lunixi.Payment.RoutingPinMismatch do
  @moduledoc """
  `details.mismatch` of 400 `payment.routing.pin_mismatch`: `PROVIDER_CREDENTIAL`
  (the connection does not belong to `routing.providerCode`), `BLOCK_PROVIDER`
  (the method block's `providerCode` differs), `PAYMENT_METHOD` (the target
  does not support the payment method) or `ENVIRONMENT` (payment link: the
  target has no connection in the link's environment, `details.environment`).
  """
  @values ~w(PROVIDER_CREDENTIAL BLOCK_PROVIDER PAYMENT_METHOD ENVIRONMENT)

  for value <- @values do
    @doc "`#{value}`."
    @spec unquote(value |> String.downcase() |> String.to_atom())() :: String.t()
    def unquote(value |> String.downcase() |> String.to_atom())(), do: unquote(value)
  end

  @doc "All values."
  @spec all() :: [String.t()]
  def all, do: @values
end

defmodule Lunixi.Payment.PaymentConnectionStatus do
  @moduledoc """
  `status` of a connection: `ACTIVE`, `MAINTENANCE` (listed so you can see why
  a `STRICT` pin answers 422) or `INACTIVE`; in the
  `payment.connection.status_changed` event also `DELETED` (a deleted
  connection is not listed).
  """
  @values ~w(ACTIVE MAINTENANCE INACTIVE DELETED)

  for value <- @values do
    @doc "`#{value}`."
    @spec unquote(value |> String.downcase() |> String.to_atom())() :: String.t()
    def unquote(value |> String.downcase() |> String.to_atom())(), do: unquote(value)
  end

  @doc "All statuses."
  @spec all() :: [String.t()]
  def all, do: @values
end

defmodule Lunixi.Payment.PaymentConnectionEnvironment do
  @moduledoc "`environment` of a connection: `LIVE` or `TEST`."
  @values ~w(LIVE TEST)

  for value <- @values do
    @doc "`#{value}`."
    @spec unquote(value |> String.downcase() |> String.to_atom())() :: String.t()
    def unquote(value |> String.downcase() |> String.to_atom())(), do: unquote(value)
  end

  @doc "All environments."
  @spec all() :: [String.t()]
  def all, do: @values
end

defmodule Lunixi.Payment.PaymentConnectionEvents do
  @moduledoc """
  Webhook event of a connection (one of the `payment.*` events):
  `payment.connection.status_changed` is delivered when the status of one of
  your connections changes (put into or taken out of maintenance,
  deactivated, reactivated or deleted), so a `STRICT` integration learns
  about it before a payment is refused. `status_changed/2` reads the event
  data (`fields/0`).
  """
  alias Lunixi.Error

  @status_changed "payment.connection.status_changed"
  @fields ~w(credentialId merchantId providerCode displayName environment status previousStatus)

  @doc "Fields of the event `data`."
  @spec fields() :: [String.t()]
  def fields, do: @fields

  @doc "`#{@status_changed}`."
  @spec status_changed() :: String.t()
  def status_changed, do: @status_changed

  @doc """
  The connection of a verified `payment.connection.status_changed` event:
  `{:ok, %{credential_id:, merchant_id:, provider_code:, display_name:,
  environment:, status:, previous_status:, raw:}}` (`status` and
  `previous_status` `Lunixi.Payment.PaymentConnectionStatus` values, `DELETED`
  when the connection was deleted; `raw` the whole data). Another event type
  returns code `EVENT_TYPE`.
  """
  @spec status_changed(String.t(), map()) :: {:ok, map()} | {:error, Error.t()}
  def status_changed(@status_changed, data) when is_map(data) do
    {:ok,
     %{
       credential_id: to_string(data["credentialId"] || ""),
       merchant_id: to_string(data["merchantId"] || ""),
       provider_code: to_string(data["providerCode"] || ""),
       display_name: to_string(data["displayName"] || ""),
       environment: to_string(data["environment"] || ""),
       status: to_string(data["status"] || ""),
       previous_status: to_string(data["previousStatus"] || ""),
       raw: data
     }}
  end

  def status_changed(_type, _data), do: Error.invalid("EVENT_TYPE")
end

defmodule Lunixi.Payments.Connections do
  @moduledoc """
  Your payment provider connections: the accounts a payment can be pinned to
  with `routing.credentialId`.

  Call it when you set up your integration, not before each payment: a
  connection's `credentialId` does not change for its lifetime, so keep it in
  your configuration. A pin with `providerCode` only needs no listing.
  """
  alias Lunixi.Client
  alias Lunixi.Payment.Method

  @fields ~w(credentialId providerCode providerName displayName paymentMethods environment status supports2D supports3DS installment currencies)
  @options ~w(paymentMethod)

  @doc "Fields of one row of `GET /payments/connections`. Secrets and provider-side account numbers are never returned."
  @spec fields() :: [String.t()]
  def fields, do: @fields

  @doc "Options of `list/2`."
  @spec options() :: [String.t()]
  def options, do: @options

  @doc """
  `GET /api/v1/payments/connections` (signed, server only). `data.connections[]`
  carries `fields/0`, ordered by `providerCode`, then `displayName`;
  connections in maintenance and inactive ones are listed too, deleted ones
  are not. `method` lists the connections of that method only (`QR` is sent
  as `QR_CODE`); a value that is not a method code returns code
  `PAYMENT_METHOD` before any request, an unknown code is a 400
  `payment.method.unknown`.
  """
  def list(client, method \\ nil)
  def list(client, nil), do: Client.request(client, :get, "/api/v1/payments/connections")

  def list(client, method) do
    with {:ok, code} <- Method.normalize(method),
         do:
           Client.request(client, :get, "/api/v1/payments/connections",
             query: [{"paymentMethod", code}]
           )
  end
end
