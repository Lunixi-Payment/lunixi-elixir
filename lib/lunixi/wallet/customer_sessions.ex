defmodule Lunixi.Wallet.CustomerSessions do
  @moduledoc """
  Merchant-vouched customer session (`/api/v1/wallet/customer-sessions`,
  permission `wallet:customer-session:create`; a missing permission is 403
  `auth.permission.forbidden`).

  The end user must have been created with `customerContact` (otherwise 409
  `WALLET_CUSTOMER_NOT_ENROLLED`). The code goes to that pinned contact over
  the channel the platform picks: there is no channel parameter. Your
  signature replaces the password on first activation, never the code.

    1. `start/4` sends the code and returns `challengeId`,
       `destinationMasked`, `deliveryChannel`, `expiresAt`, `codeLength`,
       `resendAvailableAt`, `passwordSetupRequired`, `otpPurpose`. An ACTIVE
       customer sends `password` (the wallet password): signing in again, or
       an end user whose enrollment answered `LINKED_EXISTING`.
    2. `complete/4` with the code (and `newPassword` when
       `passwordSetupRequired`) returns the tokens; store them with
       `Lunixi.Wallet.Portal.save_session/2`.
    3. `refresh/3` rotates them; the portal does it for you, one at a time per
       customer (a reused refresh token revokes the session).
    4. `revoke/3` ends this installation's access (user deleted, wallet
       detached, credentials changed), not on logout.

  Bodies are maps or keyword lists with the wire names, checked before
  sending against `Lunixi.Wallet.Values.routes/0` and
  `Lunixi.Wallet.Values.customer_session_rules/0`: an unknown field
  (`otpChannel`, `endUserId` …) is `WALLET_FIELD`, a value a rule refuses is
  `WALLET_VALUE` with the field in `fields` (never its value).

  All five calls are sent once (no automatic retry after a 5xx or a network
  error: a code must not go out twice, a code or a refresh token must not be
  burnt) and a 401 is a verdict on the request (wrong password, binding),
  never answered by sending again. Option `end_user_ip:` is sent as
  `X-Lunixi-End-User-Ip` (an IPv4 or IPv6 address, a signal only).

  Errors carry the session kinds of `Lunixi.Error`:
  `:wallet_customer_session_not_issued` (503, start again),
  `:wallet_customer_revoke_incomplete` (503, send the same revoke again),
  `:wallet_customer_refresh_reused`, `:wallet_customer_session_binding`,
  `:wallet_customer_session_expired`; otherwise `:api`.
  """

  alias Lunixi.{Client, Response, Wallet}
  alias Lunixi.Wallet.{CustomerTokens, Rules, Values}

  @methods %{"GET" => :get, "POST" => :post, "DELETE" => :delete}

  @doc """
  Sends the code to the pinned contact (`POST /customer-sessions`):
  `programId`, `externalCustomerId`, `clientInstanceId`, `clientLabel`,
  `locale` and `password` when the customer is ACTIVE. The key is required.
  """
  @spec start(Wallet.client(), Wallet.fields(), String.t(), keyword()) :: Wallet.result()
  def start(client, request, key, opts \\ []),
    do: send_route(client, "startCustomerSession", [body: request, idempotency_key: key], opts)

  @doc """
  Sends the same challenge's code again (`POST /customer-sessions/resend`):
  `programId`, `externalCustomerId`, `clientInstanceId`, `challengeId`,
  optional `locale`. The key is optional (sent only when given).
  """
  @spec resend(Wallet.client(), Wallet.fields(), String.t() | nil, keyword()) :: Wallet.result()
  def resend(client, request, key \\ nil, opts \\ []),
    do: send_route(client, "resendCustomerSession", [body: request, idempotency_key: key], opts)

  @doc """
  Consumes the code (`POST /customer-sessions/complete`): `programId`,
  `externalCustomerId`, `clientInstanceId`, `challengeId`, `code` (4–10
  digits, text), `newPassword` on first activation, optional `locale`. The
  key is optional. `:wallet_customer_session_not_issued` = no session was
  opened; start again.
  """
  @spec complete(Wallet.client(), Wallet.fields(), String.t() | nil, keyword()) ::
          Wallet.result()
  def complete(client, request, key \\ nil, opts \\ []),
    do: send_route(client, "completeCustomerSession", [body: request, idempotency_key: key], opts)

  @doc """
  Rotates the tokens (`POST /customer-sessions/refresh`), signed with the key
  that opened the session. Re-sending a refresh token the gateway already
  rotated revokes the session (`:wallet_customer_refresh_reused`). Prefer the
  portal, which serialises refreshes per customer.
  """
  @spec refresh(Wallet.client(), String.t(), keyword()) :: Wallet.result()
  def refresh(client, refresh_token, opts \\ []),
    do:
      send_route(
        client,
        "refreshCustomerSession",
        [body: %{"refreshToken" => refresh_token}],
        opts
      )

  @doc """
  Ends this installation's access (`DELETE /customer-sessions`, the target in
  the query, no body): `programId`, `externalCustomerId`, `clientInstanceId`
  and optional `reason` (`Lunixi.Wallet.Values.customer_session_revoke_reasons/0`;
  the gateway's default is `WALLET_DETACHED`). Idempotent:
  `:wallet_customer_revoke_incomplete` = send the same call again.
  """
  @spec revoke(Wallet.client(), Wallet.fields(), keyword()) :: Wallet.result()
  def revoke(client, target, opts \\ []),
    do: send_route(client, "revokeCustomerSession", [query: target], opts)

  defp send_route(client, name, request, opts) do
    spec = %{prefix: "WALLET", rules: Values.customer_session_rules(), amount_fields: []}

    with {:ok, built} <- Rules.build(name, Values.route(name), request, spec) do
      options =
        [
          query: built.query,
          body: built.body,
          idempotency_key: built.key,
          end_user_ip: Keyword.get(opts, :end_user_ip),
          retry: false,
          reauth: false
        ]
        |> Enum.reject(fn {_, value} -> is_nil(value) end)

      case Client.answer(client, Map.fetch!(@methods, built.method), built.path, options) do
        {:ok, %Response{status: status, data: data}} when status in 200..299 ->
          {:ok, data}

        {:ok, %Response{} = response} ->
          {:error, CustomerTokens.typed_error(response, nil, false)}

        {:error, {:no_answer, error}} ->
          {:error, error}

        error ->
          error
      end
    end
  end
end
