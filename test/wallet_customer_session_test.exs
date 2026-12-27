defmodule Lunixi.Test.LockingTokenStore do
  @moduledoc false
  # An in-memory token store that also implements with_lock/3 and counts it.
  @behaviour Lunixi.Wallet.CustomerTokenStore
  alias Lunixi.Wallet.InMemoryCustomerTokenStore, as: Memory

  @impl true
  def get({store, _locks}, key), do: Memory.get(store, key)
  @impl true
  def set({store, _locks}, key, record), do: Memory.set(store, key, record)
  @impl true
  def delete({store, _locks}, key), do: Memory.delete(store, key)

  @impl true
  def with_lock({_store, locks}, key, fun) do
    Agent.update(locks, &[key | &1])
    fun.()
  end
end

defmodule Lunixi.WalletCustomerSessionTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Page, TestTLS}
  alias Lunixi.Wallet.{CustomerSessions, CustomerTokens, EndUsers, Portal, PortalValues, Values}
  alias Lunixi.Wallet.InMemoryCustomerTokenStore, as: Memory

  @program "10000000-0000-4000-8000-000000000001"
  @challenge "b0000000-0000-4000-8000-00000000000b"
  @operation "50000000-0000-4000-8000-000000000005"
  @account "40000000-0000-4000-8000-000000000004"
  @qr "70000000-0000-4000-8000-000000000007"
  @loyalty "c0000000-0000-4000-8000-00000000000c"
  @customer_key "10000000-0000-4000-8000-000000000001:cust-1"
  @refresh_path "/api/v1/wallet/customer-sessions/refresh"
  @target %{
    "programId" => @program,
    "externalCustomerId" => "cust-1",
    "clientInstanceId" => "wp-7f3c9a1e2b4d"
  }
  @start Map.merge(@target, %{"clientLabel" => "Mağaza: example.com", "locale" => "tr"})

  defp token, do: ~s({"access_token":"at_TEST_fixture","expires_in":1800})
  defp now, do: System.os_time(:second)
  defp json(data), do: Jason.encode!(%{"status" => "success", "data" => data})
  defp error(status, code), do: {status, Jason.encode!(%{"code" => code, "message" => "x"})}

  # A client against a TLS gateway double; every call but the token is
  # signature-checked and logged. Returns {client, log, token_calls}.
  defp start_client(reply, options \\ []) do
    {:ok, log} = Agent.start_link(fn -> [] end)
    {:ok, tokens} = Agent.start_link(fn -> 0 end)

    server =
      TestTLS.start(fn request ->
        validate(request)

        if request.path == "/api/v1/auth/token" do
          Agent.update(tokens, &(&1 + 1))
          {200, token()}
        else
          Agent.update(log, &(&1 ++ [request]))
          reply.(request)
        end
      end)

    client = start_supervised!({Client, config: TestTLS.config(server, options)}, id: make_ref())
    {client, log, tokens}
  end

  defp ok(_), do: {200, json(%{"ok" => true})}
  defp calls(log), do: Agent.get(log, & &1)

  defp validate(request) do
    assert request.headers["x-key-id"] == "mk_test_fixture"

    canonical =
      request.method <>
        "\n" <>
        request.path <>
        "\nX-Date:" <> request.headers["x-date"] <> "\nX-Nonce:" <> request.headers["x-nonce"]

    canonical =
      if request.body == "" do
        refute Map.has_key?(request.headers, "digest")
        canonical
      else
        expected = "SHA-256=" <> Base.encode64(:crypto.hash(:sha256, request.body))
        assert request.headers["digest"] == expected
        canonical <> "\nDigest:" <> expected
      end

    seed = Base.decode64!("AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=")
    {public, _} = :crypto.generate_key(:eddsa, :ed25519, seed)

    assert :crypto.verify(
             :eddsa,
             :none,
             canonical,
             Base.decode64!(request.headers["x-signature"]),
             [public, :ed25519]
           )
  end

  defp issued(n),
    do: %{
      "tokenType" => "Bearer",
      "accessToken" => "at_cust_access_#{n}",
      "refreshToken" => "at_custr_refresh_#{n}",
      "sessionId" => "cs_session_1",
      "expiresIn" => 900,
      "refreshExpiresAt" => now() + 30 * 86_400
    }

  defp stored(n, expires_at),
    do: %{
      "accessToken" => "at_cust_access_#{n}",
      "refreshToken" => "at_custr_refresh_#{n}",
      "sessionId" => "cs_session_1",
      "expiresAt" => expires_at,
      "refreshExpiresAt" => now() + 30 * 86_400
    }

  defp memory do
    {:ok, store} = Memory.start_link()
    {Memory, store}
  end

  defp bearer(request), do: String.replace_prefix(request.headers["authorization"], "Bearer ", "")
  defp body(request), do: Jason.decode!(request.body)

  defp portal(client, store, opts \\ []) do
    {:ok, portal} = Portal.new(client, @customer_key, store, opts)
    portal
  end

  # ── Route table ─────────────────────────────────────────────────────────

  test "the customer session routes match the gateway contract" do
    assert %{
             method: "POST",
             path: "/api/v1/wallet/customer-sessions",
             idempotency_key: true,
             required: ~w(programId externalCustomerId clientInstanceId clientLabel locale),
             optional: ~w(password)
           } = Values.route("startCustomerSession")

    resend = Values.route("resendCustomerSession")
    assert resend.idempotency_key == false and resend.idempotency_key_optional == true
    assert resend.required == ~w(programId externalCustomerId clientInstanceId challengeId)
    complete = Values.route("completeCustomerSession")
    assert complete.idempotency_key == false and complete.idempotency_key_optional == true
    assert complete.optional == ~w(newPassword locale)
    refresh = Values.route("refreshCustomerSession")
    refute Map.has_key?(refresh, :idempotency_key_optional)
    assert refresh.required == ~w(refreshToken)
    revoke = Values.route("revokeCustomerSession")
    assert revoke.method == "DELETE" and not Map.has_key?(revoke, :required)
    assert revoke.query == ~w(programId externalCustomerId clientInstanceId reason)
    assert revoke.required_query == ~w(programId externalCustomerId clientInstanceId)
    assert "customerContact" in Values.route("createEndUser").optional

    for name <- ~w(startCustomerSession resendCustomerSession completeCustomerSession),
        forbidden <- ~w(otpChannel channel endUserId customerIdentityId tenantId storeDisplayName) do
      route = Values.route(name)

      refute forbidden in (route.required ++ Map.get(route, :optional, [])),
             "#{name}: #{forbidden}"
    end
  end

  test "the portal routes never take an end-user id or an OTP channel" do
    assert map_size(PortalValues.routes()) == 33

    for {name, route} <- PortalValues.routes(),
        forbidden <- ~w(endUserId otpChannel otpDestination customerIdentityId) do
      assert String.starts_with?(route.path, "/api/portal/v1/wallet/"), name

      fields =
        Map.get(route, :required, []) ++
          Map.get(route, :optional, []) ++ Map.get(route, :query, [])

      refute forbidden in fields, "#{name}: #{forbidden}"
    end

    assert PortalValues.route("startOperationStepUp").path ==
             "/api/portal/v1/wallet/me/operations/:operationId/step-up"

    assert PortalValues.route("completeQrPay").path ==
             "/api/portal/v1/wallet/me/qr/pay/:qrId/complete"

    assert PortalValues.route("revokePaymentCode").method == "DELETE"

    assert PortalValues.route("startEmailChange").path ==
             "/api/portal/v1/wallet/auth/email-change"
  end

  test "the error code table carries only the codes the gateway returns" do
    codes = Map.values(Values.customer_session_error_codes())

    for removed <-
          ~w(AUTH_PASSWORD_POLICY_VIOLATION AUTH_PASSWORD_SETUP_REQUIRED AUTH_PASSWORD_REQUIRED AUTH_PASSWORD_NOT_ALLOWED WALLET_INSUFFICIENT_SCOPE) do
      refute removed in codes
      refute removed in Values.customer_password_policy_codes()
    end

    assert Values.customer_session_error_codes()["PERMISSION_FORBIDDEN"] ==
             "auth.permission.forbidden"

    for code <-
          ~w(AUTH_CREDENTIAL_BINDING_MISMATCH AUTH_INTERNAL_ERROR AUTH_UPSTREAM_ERROR WALLET_CUSTOMER_REVOKE_INCOMPLETE AUTH_MERCHANT_SESSION_PASSWORD_NOT_EXPECTED),
        do: assert(code in codes, code)
  end

  # ── Local validation ────────────────────────────────────────────────────

  test "customer session fields are validated before anything is sent" do
    {client, log, _} = start_client(&ok/1)

    for {extra, field} <- [
          {%{"clientLabel" => "<script>"}, "clientLabel"},
          {%{"clientLabel" => "a"}, "clientLabel"},
          {%{"clientLabel" => "-shop"}, "clientLabel"},
          {%{"clientLabel" => "Shop\nexample"}, "clientLabel"},
          {%{"clientLabel" => "Shop \"x\""}, "clientLabel"},
          {%{"clientLabel" => String.duplicate("S", 65)}, "clientLabel"},
          {%{"clientInstanceId" => "short"}, "clientInstanceId"},
          {%{"clientInstanceId" => ".wp-7f3c9a1e"}, "clientInstanceId"},
          {%{"clientInstanceId" => String.duplicate("w", 129)}, "clientInstanceId"},
          {%{"locale" => "Turkish"}, "locale"},
          {%{"programId" => "not-a-uuid"}, "programId"},
          {%{"externalCustomerId" => String.duplicate("x", 129)}, "externalCustomerId"},
          {%{"password" => String.duplicate("p", 257)}, "password"}
        ] do
      assert {:error, %Error{kind: :invalid, code: "WALLET_VALUE", fields: [label]}} =
               CustomerSessions.start(client, Map.merge(@start, extra), "k1")

      assert label == "startCustomerSession." <> field
    end

    for unknown <- ~w(otpChannel endUserId storeDisplayName) do
      assert {:error, %Error{code: "WALLET_FIELD"}} =
               CustomerSessions.start(client, Map.put(@start, unknown, "x"), "k1")
    end

    assert {:error, %Error{code: "IDEMPOTENCY_KEY_REQUIRED"}} =
             CustomerSessions.start(client, @start, nil)

    assert {:error, %Error{code: "END_USER_IP"}} =
             CustomerSessions.start(client, @start, "k1", end_user_ip: "not-an-ip")

    challenge = Map.put(@target, "challengeId", @challenge)

    assert {:error, %Error{fields: ["resendCustomerSession.challengeId"]}} =
             CustomerSessions.resend(client, Map.put(@target, "challengeId", "abc"))

    for code <- ["12a456", "123", "12345678901", 123_456] do
      assert {:error, %Error{fields: ["completeCustomerSession.code"]}} =
               CustomerSessions.complete(client, Map.put(challenge, "code", code))
    end

    assert {:error, %Error{fields: ["completeCustomerSession.newPassword"]}} =
             CustomerSessions.complete(
               client,
               Map.merge(challenge, %{"code" => "123456", "newPassword" => "short"})
             )

    assert {:error, %Error{code: "WALLET_REQUIRED"}} =
             CustomerSessions.complete(client, challenge)

    assert {:error, %Error{fields: ["refreshCustomerSession.refreshToken"]}} =
             CustomerSessions.refresh(client, "at_cust_access_not_refresh")

    assert {:error,
            %Error{code: "WALLET_REQUIRED", fields: ["revokeCustomerSession.clientInstanceId"]}} =
             CustomerSessions.revoke(client, Map.delete(@target, "clientInstanceId"))

    assert {:error, %Error{fields: ["revokeCustomerSession.reason"]}} =
             CustomerSessions.revoke(client, Map.put(@target, "reason", "LOGOUT"))

    assert calls(log) == []
  end

  test "resend and complete send a key only when given" do
    {client, log, _} = start_client(&ok/1)
    challenge = Map.put(@target, "challengeId", @challenge)
    assert {:ok, _} = CustomerSessions.resend(client, challenge, "resend-1")
    assert {:ok, _} = CustomerSessions.resend(client, challenge)

    assert {:ok, _} =
             CustomerSessions.complete(client, Map.put(challenge, "code", "123456"), "complete-1")

    assert Enum.map(calls(log), & &1.headers["idempotency-key"]) == [
             "resend-1",
             nil,
             "complete-1"
           ]
  end

  test "customerContact takes only an e-mail, with an external id and a PERSONAL account" do
    {client, log, _} = start_client(&ok/1)

    base = %{
      "programId" => @program,
      "accountType" => "PERSONAL",
      "phone" => "+905301234567",
      "externalCustomerId" => "cust-1"
    }

    for extra <- [
          %{"customerContact" => %{"email" => "ayse@example.com", "phone" => "+90"}},
          %{"customerContact" => %{"email" => "not-an-email"}},
          %{"customerContact" => %{"email" => String.duplicate("a", 150) <> "@example.com"}},
          %{"customerContact" => "ayse@example.com"},
          %{"externalCustomerId" => nil, "customerContact" => %{"email" => "ayse@example.com"}},
          %{"accountType" => "BUSINESS", "customerContact" => %{"email" => "ayse@example.com"}}
        ] do
      assert {:error, %Error{kind: :invalid}} =
               EndUsers.create(client, Map.merge(base, extra), "eu-1")
    end

    assert calls(log) == []

    request = Map.put(base, "customerContact", %{email: "  ayse@example.com "})
    assert {:ok, _} = EndUsers.create(client, request, "eu-1")
    assert body(hd(calls(log)))["customerContact"] == %{"email" => "ayse@example.com"}
  end

  test "trimmed fields, the end-user IP header and a signed revoke query" do
    {client, log, _} = start_client(&ok/1)

    request =
      Map.merge(@start, %{
        "externalCustomerId" => "  cust-1 ",
        "clientLabel" => " Mağaza: example.com "
      })

    assert {:ok, _} =
             CustomerSessions.start(client, request, "start-1", end_user_ip: "2001:db8::1")

    assert {:ok, _} =
             CustomerSessions.revoke(client, Map.put(@target, "reason", "CREDENTIALS_CHANGED"))

    [start, revoke] = calls(log)
    assert body(start)["externalCustomerId"] == "cust-1"
    assert body(start)["clientLabel"] == "Mağaza: example.com"
    assert start.headers["x-lunixi-end-user-ip"] == "2001:db8::1"
    assert start.headers["idempotency-key"] == "start-1"
    assert revoke.method == "DELETE" and revoke.body == ""

    assert revoke.path ==
             "/api/v1/wallet/customer-sessions?programId=#{@program}&externalCustomerId=cust-1&clientInstanceId=wp-7f3c9a1e2b4d&reason=CREDENTIALS_CHANGED"
  end

  # ── Typed errors and single sends ───────────────────────────────────────

  test "every customer session call is sent once" do
    {client, log, _} =
      start_client(fn _ -> error(503, "AUTH_SERVICE_UNAVAILABLE") end, max_retries: 3)

    challenge = Map.put(@target, "challengeId", @challenge)
    assert {:error, _} = CustomerSessions.start(client, @start, "start-1")
    assert {:error, _} = CustomerSessions.resend(client, challenge, "resend-1")

    assert {:error, _} =
             CustomerSessions.complete(client, Map.put(challenge, "code", "123456"), "c-1")

    assert {:error, _} = CustomerSessions.refresh(client, "at_custr_refresh_1")
    assert {:error, _} = CustomerSessions.revoke(client, @target)
    assert length(calls(log)) == 5
  end

  test "not issued and revoke incomplete are typed" do
    {client, log, _} =
      start_client(fn request ->
        if request.method == "DELETE",
          do: error(503, "WALLET_CUSTOMER_REVOKE_INCOMPLETE"),
          else: error(503, "WALLET_CUSTOMER_SESSION_NOT_ISSUED")
      end)

    complete = Map.merge(@target, %{"challengeId" => @challenge, "code" => "123456"})

    assert {:error, %Error{kind: :wallet_customer_session_not_issued, status: 503}} =
             CustomerSessions.complete(client, complete, "complete-1")

    assert {:error, %Error{kind: :wallet_customer_revoke_incomplete}} =
             CustomerSessions.revoke(client, @target)

    assert length(calls(log)) == 2
  end

  test "a 401 is not answered by re-sending; refresh errors are typed" do
    {client, log, tokens} =
      start_client(fn request ->
        case request.body != "" && body(request)["refreshToken"] do
          "at_custr_reused" -> error(401, "AUTH_REFRESH_REUSED")
          token when is_binary(token) -> error(401, "AUTH_SESSION_BINDING_MISMATCH")
          _ -> error(401, "AUTH_INVALID_CREDENTIALS")
        end
      end)

    assert {:error, %Error{kind: :api, status: 401, code: "AUTH_INVALID_CREDENTIALS"}} =
             CustomerSessions.start(client, Map.put(@start, "password", "wrong-pass"), "start-1")

    assert Agent.get(tokens, & &1) == 1

    assert {:error, %Error{kind: :wallet_customer_refresh_reused, session_ended: true}} =
             CustomerSessions.refresh(client, "at_custr_reused")

    assert {:error, %Error{kind: :wallet_customer_session_binding, session_ended: false}} =
             CustomerSessions.refresh(client, "at_custr_other")

    assert length(calls(log)) == 3
  end

  # ── Portal ──────────────────────────────────────────────────────────────

  test "portal calls carry the customer bearer and the signature of the same key" do
    {client, log, tokens} = start_client(&ok/1)
    portal = portal(client, memory())
    assert {:ok, %{"sessionId" => "cs_session_1"}} = Portal.save_session(portal, issued(1))
    assert {:ok, _} = Portal.get_me(portal)

    assert {:ok, _} =
             Portal.quote_w2w(portal, %{
               sourceWalletAccountId: @account,
               destinationWalletNo: "5810763412",
               amount: "12550",
               currency: "TRY"
             })

    assert {:ok, _} = Portal.get_loyalty_balance(portal, loyaltyProgramId: @loyalty, lotLimit: 10)
    [me, quote, balance] = calls(log)
    assert Enum.all?([me, quote, balance], &(bearer(&1) == "at_cust_access_1"))
    assert me.path == "/api/portal/v1/wallet/me"
    assert is_binary(quote.headers["digest"])

    assert balance.path ==
             "/api/portal/v1/wallet/me/loyalty/balance?loyaltyProgramId=#{@loyalty}&lotLimit=10"

    assert Agent.get(tokens, & &1) == 0, "no merchant token for portal calls"
  end

  test "every portal route is reachable and keyed as its route says" do
    {client, log, _} = start_client(&ok/1)
    p = portal(client, memory())
    {:ok, _} = Portal.save_session(p, issued(1))
    hash = String.duplicate("a", 64)
    nonce = String.duplicate("b", 32)

    invocations = [
      {"getMe", fn -> Portal.get_me(p) end},
      {"getBalances", fn -> Portal.get_balances(p) end},
      {"listWallets", fn -> Portal.list_wallets(p) end},
      {"getLimits", fn -> Portal.get_limits(p, operationType: "W2W", currency: "TRY") end},
      {"getKycLevel", fn -> Portal.get_kyc_level(p) end},
      {"listOperations",
       fn -> Portal.list_operations(p, statuses: ["COMPLETED", "FAILED"], limit: 20) end},
      {"getOperation", fn -> Portal.get_operation(p, @operation) end},
      {"getOperationReceipt", fn -> Portal.get_operation_receipt(p, @operation) end},
      {"startCardTopup",
       fn ->
         Portal.start_card_topup(
           p,
           %{
             creditWalletAccountId: @account,
             amount: "25000",
             currency: "TRY",
             returnUrl: "https://shop.example/return"
           },
           "topup-1"
         )
       end},
      {"getTopup", fn -> Portal.get_topup(p, @operation) end},
      {"quoteW2W",
       fn ->
         Portal.quote_w2w(p, %{
           sourceWalletAccountId: @account,
           destinationWalletNo: "5810763412",
           amount: "12550",
           currency: "TRY"
         })
       end},
      {"initiateW2W",
       fn ->
         Portal.initiate_w2w(
           p,
           %{
             sourceWalletAccountId: @account,
             destinationWalletNo: "5810763412",
             amount: "12550",
             currency: "TRY",
             locale: "tr"
           },
           "w2w-init-1"
         )
       end},
      {"completeW2W",
       fn ->
         Portal.complete_w2w(
           p,
           @operation,
           %{integrityHash: hash, nonce: nonce, trustedActionToken: "tat_1"},
           "w2w-complete-1"
         )
       end},
      {"startOperationStepUp",
       fn ->
         Portal.start_operation_step_up(
           p,
           @operation,
           %{password: "wallet-pass-2026", locale: "tr"},
           "stepup_req_0001"
         )
       end},
      {"verifyOperationStepUp",
       fn ->
         Portal.verify_operation_step_up(p, @operation, %{challengeId: @challenge, code: "123456"})
       end},
      {"payQr",
       fn ->
         Portal.pay_qr(
           p,
           %{payload: "LNX1|P2P_STATIC|TRY|sig", sourceWalletAccountId: @account, amount: "7500"},
           "qr-pay-1"
         )
       end},
      {"priceQrPay",
       fn ->
         Portal.price_qr_pay(p, %{
           payload: "LNX1|MERCHANT_DYNAMIC|TRY|sig",
           sourceWalletAccountId: @account
         })
       end},
      {"completeQrPay",
       fn ->
         Portal.complete_qr_pay(
           p,
           @qr,
           %{operationId: @operation, integrityHash: hash, nonce: nonce, otpCode: "123456"},
           "qr-complete-1"
         )
       end},
      {"mintPaymentCode", fn -> Portal.mint_payment_code(p, "TRY") end},
      {"revokePaymentCode", fn -> Portal.revoke_payment_code(p) end},
      {"listLoyaltyPrograms", fn -> Portal.list_loyalty_programs(p) end},
      {"getLoyaltyBalance", fn -> Portal.get_loyalty_balance(p, loyaltyProgramId: @loyalty) end},
      {"getLoyaltyHistory",
       fn -> Portal.get_loyalty_history(p, loyaltyProgramId: @loyalty, limit: 50) end},
      {"redeemLoyaltyPoints",
       fn ->
         Portal.redeem_loyalty_points(
           p,
           %{loyaltyProgramId: @loyalty, walletAccountId: @account, points: "500"},
           "redeem-key-0001"
         )
       end},
      {"getCashback", fn -> Portal.get_cashback(p, limit: 10) end},
      {"getTier", fn -> Portal.get_tier(p) end},
      {"startPhoneVerification", fn -> Portal.start_phone_verification(p, %{locale: "tr"}) end},
      {"completePhoneVerification",
       fn -> Portal.complete_phone_verification(p, %{challengeId: @challenge, code: "483920"}) end},
      {"startEmailChange",
       fn ->
         Portal.start_email_change(
           p,
           %{newEmail: "new@example.com", password: "wallet-pass", locale: "tr"},
           "email-change-000000042"
         )
       end},
      {"getEmailChange", fn -> Portal.get_email_change(p, @challenge) end},
      {"resendEmailChange", fn -> Portal.resend_email_change(p, @challenge, %{locale: "tr"}) end},
      {"verifyCurrentEmailChange",
       fn -> Portal.verify_current_email_change(p, @challenge, %{code: "111111"}) end},
      {"completeEmailChange",
       fn -> Portal.complete_email_change(p, @challenge, %{code: "222222"}) end}
    ]

    assert Enum.sort(Enum.map(invocations, &elem(&1, 0))) ==
             Enum.sort(Map.keys(PortalValues.routes()))

    for {name, invoke} <- invocations do
      before = length(calls(log))
      assert {:ok, _} = invoke.(), name
      assert length(calls(log)) == before + 1, name
      call = List.last(calls(log))
      route = PortalValues.route(name)
      assert call.method == route.method, name
      assert Map.has_key?(call.headers, "idempotency-key") == route.idempotency_key, name
      assert bearer(call) == "at_cust_access_1", name

      if call.body != "" do
        allowed = Map.get(route, :required, []) ++ Map.get(route, :optional, [])
        assert Enum.all?(Map.keys(body(call)), &(&1 in allowed)), name
      end
    end

    list = Enum.find(calls(log), &String.contains?(&1.path, "/me/operations?"))
    assert String.contains?(list.path, "statuses=COMPLETED%2CFAILED")
    redeem = Enum.find(calls(log), &String.ends_with?(&1.path, "/me/loyalty/redeem"))
    assert body(redeem)["idempotencyKey"] == "redeem-key-0001"
    refute Map.has_key?(redeem.headers, "idempotency-key")
  end

  test "price_qr_pay offers the instant discount and pay_qr carries the quote" do
    {client, log, _} = start_client(&ok/1)
    p = portal(client, memory())
    {:ok, _} = Portal.save_session(p, issued(1))
    price = %{"payload" => "LNX1|MERCHANT_DYNAMIC|TRY|sig", "sourceWalletAccountId" => @account}

    assert {:ok, _} = Portal.price_qr_pay(p, price)
    assert {:ok, _} = Portal.pay_qr(p, Map.put(price, "priceQuoteId", "q-1"), "qr-pay-1")

    too_long = Map.put(price, "priceQuoteId", String.duplicate("q", 129))
    assert {:error, %Error{kind: :invalid}} = Portal.pay_qr(p, too_long, "qr-pay-2")

    assert {:error, %Error{kind: :invalid}} =
             Portal.price_qr_pay(p, Map.put(price, "sourceWalletAccountId", "not-a-uuid"))

    [priced, paid] = Enum.take(calls(log), -2)
    assert priced.method == "POST"
    assert String.ends_with?(priced.path, "/api/portal/v1/wallet/me/qr/pay/price")
    refute Map.has_key?(priced.headers, "idempotency-key")
    assert body(priced) == price
    assert body(paid)["priceQuoteId"] == "q-1"
  end

  test "phone verification: the key is optional and an empty body is signed" do
    {client, log, _} = start_client(&ok/1)
    p = portal(client, memory())
    {:ok, _} = Portal.save_session(p, issued(1))
    assert {:ok, _} = Portal.start_phone_verification(p, %{}, "phone-verify-key-0001")
    assert {:ok, _} = Portal.start_phone_verification(p)
    [keyed, plain] = calls(log)
    assert keyed.path == "/api/portal/v1/wallet/me/phone-verification/start"
    assert keyed.headers["idempotency-key"] == "phone-verify-key-0001"
    refute Map.has_key?(plain.headers, "idempotency-key")
    assert plain.body == "{}"
  end

  test "portal validation runs before anything is sent" do
    {client, log, _} = start_client(&ok/1)
    p = portal(client, memory())
    {:ok, _} = Portal.save_session(p, issued(1))
    step = %{"password" => "p"}
    transfer = %{"sourceWalletAccountId" => @account, "amount" => "100", "currency" => "TRY"}

    results = [
      Portal.start_operation_step_up(p, @operation, step, "short"),
      Portal.start_operation_step_up(p, @operation, step, "has space 123"),
      Portal.start_operation_step_up(p, @operation, step),
      Portal.start_operation_step_up(
        p,
        @operation,
        Map.put(step, "channel", "SMS"),
        "stepup_req_0001"
      ),
      Portal.verify_operation_step_up(p, @operation, %{challengeId: @challenge, code: "1234"}),
      Portal.verify_operation_step_up(
        p,
        @operation,
        %{challengeId: @challenge, code: "123456"},
        "stepup_req_0001"
      ),
      Portal.initiate_w2w(p, Map.put(transfer, "otpChannel", "SMS"), "k1"),
      Portal.quote_w2w(p, Map.put(transfer, "amount", 125.5)),
      Portal.quote_w2w(p, Map.put(transfer, "destinationWalletNo", "123")),
      Portal.get_loyalty_balance(p, %{}),
      Portal.get_loyalty_history(p, loyaltyProgramId: @loyalty, limit: 201),
      Portal.list_operations(p, endUserId: "x"),
      Portal.redeem_loyalty_points(
        p,
        %{loyaltyProgramId: @loyalty, walletAccountId: @account, points: "5"},
        "short"
      ),
      Portal.redeem_loyalty_points(
        p,
        %{loyaltyProgramId: @loyalty, walletAccountId: @account, points: "5", note: "x"},
        "redeem-key-0001"
      ),
      Portal.start_phone_verification(p, %{}, "too-short-key"),
      Portal.start_phone_verification(p, %{locale: "Turkish"}),
      Portal.start_phone_verification(p, %{locale: "tr", channel: "EMAIL"}),
      Portal.complete_phone_verification(p, %{challengeId: @challenge, code: "12"}),
      Portal.complete_phone_verification(
        p,
        %{challengeId: @challenge, code: "123456"},
        "phone-verify-key-0001"
      ),
      Portal.start_email_change(p, %{newEmail: "new@example.com", password: "p"}, "short-key"),
      Portal.start_email_change(
        p,
        %{newEmail: "not-an-address", password: "p"},
        "email-change-000000042"
      ),
      Portal.complete_email_change(p, @challenge, %{code: "1234"}),
      Portal.verify_current_email_change(
        p,
        @challenge,
        %{code: "123456"},
        "email-change-000000042"
      )
    ]

    for {result, index} <- Enum.with_index(results),
        do: assert(match?({:error, %Error{kind: :invalid}}, result), "case #{index}")

    assert calls(log) == []
  end

  test "e-mail change verifies both addresses, then forgets the session; the IP goes along" do
    {client, log, _} =
      start_client(fn request ->
        if String.ends_with?(request.path, "/complete"),
          do:
            {200,
             json(%{"changeId" => @challenge, "phase" => "COMPLETED", "reauthRequired" => true})},
          else: {200, json(%{"changeId" => @challenge, "phase" => "CURRENT"})}
      end)

    {Memory, pid} = store = memory()
    p = portal(client, store, end_user_ip: " 203.0.113.7 ")
    {:ok, _} = Portal.save_session(p, issued(1))

    assert {:ok, _} =
             Portal.start_email_change(
               p,
               %{newEmail: "new@example.com", password: "wallet-pass", locale: "tr"},
               "email-change-000000042"
             )

    assert {:ok, _} = Portal.verify_current_email_change(p, @challenge, %{code: "111111"})

    assert {:ok, %{"phase" => "COMPLETED"}} =
             Portal.complete_email_change(p, @challenge, %{code: "222222"})

    assert {:ok, nil} = Memory.get(pid, @customer_key)

    [start, current, complete] = calls(log)
    assert start.path == "/api/portal/v1/wallet/auth/email-change"
    assert start.headers["idempotency-key"] == "email-change-000000042"

    assert body(start) == %{
             "newEmail" => "new@example.com",
             "password" => "wallet-pass",
             "locale" => "tr"
           }

    assert current.path == "/api/portal/v1/wallet/auth/email-change/#{@challenge}/current"
    assert body(complete) == %{"code" => "222222"}

    assert Enum.all?(
             [start, current, complete],
             &(&1.headers["x-lunixi-end-user-ip"] == "203.0.113.7")
           )

    assert {:error, %Error{code: "END_USER_IP"}} =
             Portal.new(client, @customer_key, store, end_user_ip: "10.0.0.0/8")
  end

  # ── Token store contract and refresh ────────────────────────────────────

  test "token store contract and missing sessions" do
    {client, log, _} = start_client(&ok/1)
    {Memory, pid} = store = memory()
    assert {:error, %Error{code: "CUSTOMER_KEY"}} = Portal.new(client, "  ", store)
    assert {:error, %Error{code: "TOKEN_STORE"}} = Portal.new(client, @customer_key, Enum)

    assert {:error, %Error{code: "REFRESH_SKEW_SECONDS"}} =
             Portal.new(client, @customer_key, store, refresh_skew_seconds: -1)

    p = portal(client, store)
    assert {:ok, false} = Portal.has_session?(p)

    assert {:error,
            %Error{
              kind: :wallet_customer_session_expired,
              status: 0,
              session_ended: true,
              customer_key: @customer_key
            }} =
             Portal.get_me(p)

    assert calls(log) == [], "nothing is sent without a session"
    before = now()
    assert {:ok, %{"sessionId" => "cs_session_1"}} = Portal.save_session(p, issued(1))
    {:ok, record} = Memory.get(pid, @customer_key)

    assert Enum.sort(Map.keys(record)) ==
             ~w(accessToken expiresAt refreshExpiresAt refreshToken sessionId)

    assert record["expiresAt"] >= before + 900 and record["expiresAt"] <= now() + 900
    assert {:ok, true} = Portal.has_session?(p)
    assert {:error, _} = Portal.save_session(p, Map.put(issued(2), "accessToken", "at_live_x"))
    assert {:error, _} = Portal.save_session(p, Map.put(issued(2), "expiresIn", 0))
    assert :ok = Portal.forget_session(p)
    assert {:ok, nil} = Memory.get(pid, @customer_key)

    :ok = Memory.set(pid, @customer_key, %{"accessToken" => "x"})
    assert {:error, %Error{code: "TOKEN_STORE_RECORD"}} = Portal.get_me(p)
  end

  test "an expiring access token is refreshed once for concurrent calls" do
    {:ok, rotation} = Agent.start_link(fn -> 1 end)

    {client, log, _} =
      start_client(fn request ->
        if request.path == @refresh_path do
          Process.sleep(200)
          n = Agent.get_and_update(rotation, &{&1 + 1, &1 + 1})
          {200, json(issued(n))}
        else
          {200, json(%{"ok" => true})}
        end
      end)

    {Memory, pid} = store = memory()
    :ok = Memory.set(pid, @customer_key, stored(1, now() + 5))
    first = portal(client, store)
    second = portal(client, store)

    [
      fn -> Portal.get_me(first) end,
      fn -> Portal.get_balances(first) end,
      fn -> Portal.get_tier(second) end,
      fn -> Portal.list_wallets(second) end
    ]
    |> Enum.map(&Task.async/1)
    |> Enum.each(&assert({:ok, _} = Task.await(&1, 15_000)))

    refreshes = Enum.filter(calls(log), &(&1.path == @refresh_path))
    assert length(refreshes) == 1, "one refresh per customer and client"
    assert body(hd(refreshes)) == %{"refreshToken" => "at_custr_refresh_1"}
    assert bearer(hd(refreshes)) == "at_TEST_fixture", "the refresh is a signed merchant call"

    for call <- calls(log),
        call.path != @refresh_path,
        do: assert(bearer(call) == "at_cust_access_2")
  end

  test "a 401 AUTH_CUSTOMER_SESSION_INVALID refreshes once and re-sends" do
    {client, log, _} =
      start_client(fn request ->
        cond do
          request.path == @refresh_path -> {200, json(issued(2))}
          bearer(request) == "at_cust_access_1" -> error(401, "AUTH_CUSTOMER_SESSION_INVALID")
          true -> {200, json(%{"id" => "me"})}
        end
      end)

    {Memory, pid} = store = memory()
    :ok = Memory.set(pid, @customer_key, stored(1, now() + 900))
    assert {:ok, %{"id" => "me"}} = Portal.get_me(portal(client, store))

    assert Enum.map(calls(log), &if(&1.path == @refresh_path, do: "refresh", else: bearer(&1))) ==
             ["at_cust_access_1", "refresh", "at_cust_access_2"]
  end

  test "a token refused right after a refresh ends the session and deletes the record" do
    {client, log, _} =
      start_client(fn request ->
        if request.path == @refresh_path,
          do: {200, json(issued(2))},
          else: error(401, "AUTH_CUSTOMER_SESSION_INVALID")
      end)

    {Memory, pid} = store = memory()
    :ok = Memory.set(pid, @customer_key, stored(1, now() + 900))

    assert {:error, %Error{kind: :wallet_customer_session_expired, session_ended: true}} =
             Portal.get_me(portal(client, store))

    assert Enum.count(calls(log), &(&1.path == @refresh_path)) == 1
    assert {:ok, nil} = Memory.get(pid, @customer_key)
  end

  test "refresh reuse deletes the record; a binding mismatch keeps it" do
    {client, log, _} =
      start_client(fn request ->
        if request.path == @refresh_path,
          do: error(401, "AUTH_REFRESH_REUSED"),
          else: error(401, "AUTH_SESSION_BINDING_MISMATCH")
      end)

    {Memory, pid} = store = memory()
    :ok = Memory.set(pid, @customer_key, stored(1, now() - 1))

    assert {:error, %Error{kind: :wallet_customer_refresh_reused, customer_key: @customer_key}} =
             Portal.get_me(portal(client, store))

    assert {:ok, nil} = Memory.get(pid, @customer_key)
    assert length(calls(log)) == 1, "only the refresh was sent"

    :ok = Memory.set(pid, @customer_key, stored(1, now() + 900))

    assert {:error, %Error{kind: :wallet_customer_session_binding, session_ended: false}} =
             Portal.get_me(portal(client, store))

    assert {:ok, %{"accessToken" => "at_cust_access_1"}} = Memory.get(pid, @customer_key)
  end

  test "an expired refresh token is not sent; the record is deleted" do
    {client, log, _} = start_client(&ok/1)
    {Memory, pid} = store = memory()

    :ok =
      Memory.set(pid, @customer_key, %{stored(1, now() - 10) | "refreshExpiresAt" => now() - 1})

    assert {:error, %Error{kind: :wallet_customer_session_expired}} =
             Portal.get_me(portal(client, store))

    assert calls(log) == []
    assert {:ok, nil} = Memory.get(pid, @customer_key)
  end

  test "a refresh made by another process is picked up instead of refreshing again" do
    {client, _log, _} = start_client(&ok/1)
    {Memory, pid} = store = memory()
    :ok = Memory.set(pid, @customer_key, stored(2, now() + 900))
    parent = self()

    refresher = fn token ->
      send(parent, {:refresh, token})
      {:ok, issued(9)}
    end

    # The caller still holds token 1 (it read the store before the other process refreshed).
    assert {:ok, %{"accessToken" => "at_cust_access_2"}} =
             CustomerTokens.refresh(client, store, @customer_key, "at_cust_access_1",
               refresher: refresher
             )

    refute_received {:refresh, _}
  end

  test "AUTH_REFRESH_IN_PROGRESS waits for the other refresh and never re-sends the refresh token" do
    {client, _log, _} = start_client(&ok/1)
    {Memory, pid} = store = memory()
    :ok = Memory.set(pid, @customer_key, stored(1, now() - 1))
    parent = self()
    {:ok, waits} = Agent.start_link(fn -> [] end)

    refresher = fn token ->
      send(parent, {:refresh, token})
      {:error, %Error{kind: :api, status: 409, code: "AUTH_REFRESH_IN_PROGRESS"}}
    end

    sleep = fn ms ->
      Agent.update(waits, &(&1 ++ [ms]))

      if length(Agent.get(waits, & &1)) == 2,
        do: Memory.set(pid, @customer_key, stored(2, now() + 900))
    end

    assert {:ok, %{"accessToken" => "at_cust_access_2"}} =
             CustomerTokens.refresh(client, store, @customer_key, "at_cust_access_1",
               refresher: refresher,
               sleep: sleep
             )

    assert_received {:refresh, "at_custr_refresh_1"}
    refute_received {:refresh, _}
    assert Agent.get(waits, & &1) == [250, 500]

    :ok = Memory.set(pid, @customer_key, stored(3, now() - 1))

    assert {:error,
            %Error{
              kind: :wallet_customer_session,
              code: "AUTH_REFRESH_IN_PROGRESS",
              session_ended: false
            }} =
             CustomerTokens.refresh(client, store, @customer_key, "at_cust_access_3",
               refresher: refresher,
               sleep: fn _ -> :ok end
             )

    assert {:ok, %{"refreshToken" => "at_custr_refresh_3"}} = Memory.get(pid, @customer_key)
  end

  test "a store with with_lock runs each refresh inside the lock, once for concurrent callers" do
    {client, _log, _} = start_client(&ok/1)
    {:ok, memory_pid} = Memory.start_link()
    {:ok, locks} = Agent.start_link(fn -> [] end)
    store = {Lunixi.Test.LockingTokenStore, {memory_pid, locks}}
    :ok = Memory.set(memory_pid, @customer_key, stored(1, now() - 1))
    parent = self()

    refresher = fn token ->
      send(parent, {:refresh, token})
      Process.sleep(200)
      {:ok, issued(2)}
    end

    results =
      1..3
      |> Enum.map(fn _ ->
        Task.async(fn ->
          CustomerTokens.refresh(client, store, @customer_key, "at_cust_access_1",
            refresher: refresher
          )
        end)
      end)
      |> Enum.map(&Task.await(&1, 15_000))

    assert Enum.all?(results, &match?({:ok, %{"accessToken" => "at_cust_access_2"}}, &1))
    assert Agent.get(locks, & &1) == [@customer_key]
    assert_received {:refresh, "at_custr_refresh_1"}
    refute_received {:refresh, _}
  end

  test "list pages read the operations" do
    {client, _log, _} =
      start_client(fn _ ->
        {200, json(%{"operations" => [%{"id" => "o1"}], "nextCursor" => nil})}
      end)

    p = portal(client, memory())
    {:ok, _} = Portal.save_session(p, issued(1))
    assert {:ok, %Page{items: [%{"id" => "o1"}], has_more: false}} = Portal.list_operations(p)
  end
end
