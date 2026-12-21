defmodule Lunixi.Error do
  @moduledoc """
  Safe SDK diagnostics. Upstream messages, bodies, URLs and secrets are omitted.

  `fields` lists the field paths of an order or subscription customer field
  error (`buyer.email`, `basketItems.0.category1` …): the missing paths of a
  local `ORDER_DETAILS_REQUIRED` check, or the gateway's `details.fields` of a
  `payment.order.*` / `subscription.customer.*` answer. It is `nil` otherwise.

  Wallet customer session errors (`Lunixi.Wallet.CustomerSessions`,
  `Lunixi.Wallet.Portal`) use these kinds:

    * `:wallet_customer_session_expired` — expired, revoked, refresh token
      invalid, re-authentication required, or no session stored (`status` 0);
      `session_ended: true`, start a new session (the portal has deleted the
      stored record)
    * `:wallet_customer_refresh_reused` — 401 `AUTH_REFRESH_REUSED`: the
      gateway revoked the whole session; `session_ended: true`
    * `:wallet_customer_session_binding` — 401 `AUTH_SESSION_BINDING_MISMATCH`
      / `_REQUIRED`: signed with another key; the session is kept
    * `:wallet_customer_session` — 409 `AUTH_REFRESH_IN_PROGRESS` still
      running after the waits; the session is kept, retry shortly
    * `:wallet_customer_session_not_issued` — 503
      `WALLET_CUSTOMER_SESSION_NOT_ISSUED`: no session was opened; start again
    * `:wallet_customer_revoke_incomplete` — 503
      `WALLET_CUSTOMER_REVOKE_INCOMPLETE`: send the same revoke again

  `customer_key` names the portal's customer; `retry_after` is the
  `Retry-After` header in seconds when there was one.

  For an `:api` error `reason` is a fixed SDK value derived from the answer,
  never its text: `"fee_requote_required"` when a wallet start was refused
  because the fee changed since the quote (`WALLET_VALIDATION`, see
  `Lunixi.Wallet.Values.fee_requote_required?/1`). `details` keeps only the
  amounts of a 422 `WALLET_BULK_INSUFFICIENT_FUNDS`
  (`Lunixi.Wallet.Values.bulk_insufficient_funds_detail_fields/0`) and the
  `endUserId`, `status` and `matchedBy` of the end user a 409
  `WALLET_ENDUSER_EXISTS` found (short identifier or digit values); `nil`
  otherwise.

  `reason` is the sub-reason of a local `:invalid` error when the check has
  one, never a value: for an agent endpoint domain the server's rejection
  (`Lunixi.Identity.Values.agent_endpoint_domain_rejections/0`, for example
  `scheme_not_allowed`, `path_not_allowed`) with `fields: ["domain"]`. It is
  `nil` otherwise.
  """
  defexception [
    :kind,
    :code,
    :status,
    :request_id,
    :fields,
    :retry_after,
    :customer_key,
    :reason,
    :details,
    session_ended: false
  ]

  @type t :: %__MODULE__{
          kind: atom(),
          code: String.t() | nil,
          status: integer() | nil,
          request_id: String.t() | nil,
          fields: [String.t()] | nil,
          retry_after: non_neg_integer() | nil,
          customer_key: String.t() | nil,
          reason: String.t() | nil,
          details: %{String.t() => String.t()} | nil,
          session_ended: boolean()
        }
  @impl true
  def message(%__MODULE__{
        kind: kind,
        code: code,
        status: status,
        fields: [_ | _] = fields,
        reason: reason
      })
      when is_binary(reason),
      do:
        "lunixi: #{kind} (#{code || "UNKNOWN"}, HTTP #{status || 0}): #{Enum.join(fields, ", ")} (#{reason})"

  def message(%__MODULE__{kind: kind, code: code, status: status, fields: [_ | _] = fields}),
    do: "lunixi: #{kind} (#{code || "UNKNOWN"}, HTTP #{status || 0}): #{Enum.join(fields, ", ")}"

  def message(%__MODULE__{kind: kind, code: code, status: status}),
    do: "lunixi: #{kind} (#{code || "UNKNOWN"}, HTTP #{status || 0})"

  @doc false
  def invalid(code), do: {:error, %__MODULE__{kind: :invalid, code: code}}

  @doc false
  def invalid(code, fields), do: {:error, %__MODULE__{kind: :invalid, code: code, fields: fields}}
end
