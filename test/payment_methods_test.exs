defmodule Lunixi.PaymentMethodsTest do
  use ExUnit.Case, async: false
  @moduletag capture_log: true
  alias Lunixi.{Client, Error, Payments, Reference, TestTLS}

  alias Lunixi.Payment.{
    ActionType,
    BankTransfer,
    DirectMethodPayment,
    Events,
    Method,
    PromissoryNote,
    ProviderSelection,
    ProviderSelectionMode
  }

  alias Lunixi.Test.OrderFixture

  @key "attempt-0000000001"
  @exception_id "3f2b8c1e-9d4a-4c6b-8e2f-1a2b3c4d5e6f"

  defp token, do: ~s({"access_token":"at_TEST_fixture","expires_in":1800})

  defp start_client(reply \\ fn _ -> {200, ~s({"data":{}})} end) do
    parent = self()

    server =
      TestTLS.start(fn request ->
        if request.path == "/api/v1/auth/token" do
          {200, token()}
        else
          send(parent, {:request, request})
          reply.(request)
        end
      end)

    start_supervised!({Client, config: TestTLS.config(server)}, id: make_ref())
  end

  defp assert_signed(request) do
    target = request.path

    canonical =
      request.method <>
        "\n" <>
        target <>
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
    assert request.headers["x-key-id"] == "mk_test_fixture"
    assert request.headers["authorization"] == "Bearer at_TEST_fixture"

    assert :crypto.verify(
             :eddsa,
             :none,
             canonical,
             Base.decode64!(request.headers["x-signature"]),
             [public, :ed25519]
           )
  end

  defp invalid(code), do: {:error, %Error{kind: :invalid, code: code}}

  defp base(method, extra) do
    OrderFixture.details("10000")
    |> Map.merge(%{
      "paymentMethod" => method,
      "amount" => "10000",
      "currency" => "TRY",
      "orderId" => "order-1001"
    })
    |> Map.merge(extra)
  end

  # A builder with the order details every direct payment requires.
  defp new_request do
    DirectMethodPayment.new("10000", "TRY", "order-1001")
    |> DirectMethodPayment.with_buyer(OrderFixture.buyer())
    |> DirectMethodPayment.with_billing_address(OrderFixture.address())
    |> DirectMethodPayment.with_basket_items(OrderFixture.basket("10000"))
  end

  defp schedule(rows),
    do: Enum.map(rows, fn {amount, date} -> %{"amount" => amount, "dueDate" => date} end)

  defp note_body(block), do: base("PROMISSORY_NOTE", %{"promissoryNote" => block})

  defp wallet(fields), do: base("WALLET", %{"wallet" => fields})

  defp due_date(day), do: "2027-01-" <> String.pad_leading(Integer.to_string(day), 2, "0")

  test "constants match the gateway values" do
    assert Method.all() ==
             ~w(CARD BNPL SHOPPING_LOAN PROMISSORY_NOTE MEAL_CARD GIFT_CARD CASH CASH_ON_DELIVERY WALLET BANK_TRANSFER OPEN_BANKING MOBILE_BILLING QR_CODE CRYPTO OTHER)

    assert Method.bank_transfer() == "BANK_TRANSFER"
    assert Method.qr_code() == "QR_CODE"
    assert Method.normalize("QR") == {:ok, "QR_CODE"}
    assert Method.block_name("BANK_TRANSFER") == {:ok, "bankTransfer"}

    assert Method.block_fields() ==
             ~w(mobileBilling wallet promissoryNote mealCard openBanking shoppingLoan bankTransfer)

    assert Method.card_only_fields() ==
             ~w(card installment installmentQuoteToken force3D cardRewardSelection)

    assert Method.confirm_fields() == ~w(otp consentAccepted fields)
    assert Method.split_leg_block_fields() == ~w(mobileBilling wallet promissoryNote)
    assert Method.shopping_loan_max_basket_items() == 100
    assert "bankTransfer" in Method.direct_payment_fields()
    assert "paymentMethod" in Method.direct_payment_fields()
    assert ActionType.all() == ~w(OTP REDIRECT DISPLAY APP_APPROVAL INPUT)
    assert ActionType.display() == "DISPLAY"
    assert ProviderSelection.all() == ~w(ROUTED OPTIONAL REQUIRED)
    assert ProviderSelectionMode.all() == ~w(BUYER PLATFORM)

    assert BankTransfer.other_banks_code() == "9999"
    assert BankTransfer.exception_limit_max() == 200
    assert BankTransfer.exception_kinds() == ~w(LATE UNDERPAID OVERPAID)

    assert BankTransfer.exception_statuses() ==
             ~w(PENDING_DECISION ACCEPTED REFUND_PENDING REFUNDED)

    assert Events.bank_transfer_partially_received() ==
             "payment.bank_transfer.partially_received"

    assert Events.bank_transfer_underpaid() == "payment.bank_transfer.underpaid"
    assert Events.bank_transfer_overpaid() == "payment.bank_transfer.overpaid"
    assert Events.bank_transfer_late_arrival() == "payment.bank_transfer.late_arrival"
    assert Events.promissory_note_paid() == "payment.promissory_note.paid"
    assert Events.promissory_note_protested() == "payment.promissory_note.protested"
    assert Events.promissory_note_cancelled() == "payment.promissory_note.cancelled"
    assert Events.split_completed() == "payment.split.completed"
    assert Events.split_voided() == "payment.split.voided"
    assert Events.split_compensating() == "payment.split.compensating"
    assert Events.split_outcome_pending() == "payment.split.outcome_pending"
    assert Events.split_reconciliation_required() == "payment.split.reconciliation_required"
    assert Events.split_leg_refund_pending() == "payment.split.leg_refund_pending"
    assert Events.split_leg_events_subscription() == "payment.split.leg_events"

    assert PromissoryNote.statuses() == ~w(ISSUED PAID PROTESTED CANCELLED)
    assert PromissoryNote.document_types() == ~w(PROMISSORY_NOTE PAYMENT_ORDER)

    assert PromissoryNote.cancel_results() ==
             ~w(CANCELLED ALREADY_CLOSED NOT_CANCELLABLE FAILED)

    assert PromissoryNote.cancel_error_codes() == %{
             not_cancellable: "payment.promissory_note.not_cancellable",
             provider_unavailable: "payment.promissory_note.provider_unavailable",
             cancel_rejected: "payment.promissory_note.cancel_rejected"
           }

    assert PromissoryNote.document_locales() == ~w(tr-TR en-GB)
  end

  test "bank transfer body carries only the buyer's bank and goes signed with the key" do
    client =
      start_client(fn _ -> {202, ~s({"data":{"paymentId":"pay_1","status":"PENDING"}})} end)

    request =
      new_request()
      |> DirectMethodPayment.with_method_fields(Method.bank_transfer(), nil, %{
        "bankCode" => "0062"
      })

    assert {:ok, response} = Payments.direct_method_payment(client, request, @key)
    assert response.status == 202
    assert_receive {:request, sent}
    assert sent.method == "POST"
    assert sent.path == "/api/v1/payments/direct/payment"
    assert sent.headers["idempotency-key"] == @key
    assert_signed(sent)

    assert Jason.decode!(sent.body) ==
             Map.merge(OrderFixture.details("10000"), %{
               "paymentMethod" => "BANK_TRANSFER",
               "amount" => "10000",
               "currency" => "TRY",
               "orderId" => "order-1001",
               "bankTransfer" => %{"bankCode" => "0062"}
             })

    other_banks =
      new_request()
      |> DirectMethodPayment.with_method_fields("BANK_TRANSFER", nil, %{
        "bankCode" => BankTransfer.other_banks_code()
      })

    assert {:ok, %{"bankTransfer" => %{"bankCode" => "9999"}}} =
             DirectMethodPayment.to_map(other_banks)
  end

  test "bank transfer refuses a provider code in the builder and in a raw body" do
    request =
      new_request()
      |> DirectMethodPayment.with_method_fields("BANK_TRANSFER", "provider_a", %{
        "bankCode" => "0062"
      })

    assert DirectMethodPayment.to_map(request) == invalid("BANK_TRANSFER_PROVIDER_CODE")

    raw =
      base("BANK_TRANSFER", %{"bankTransfer" => %{"providerCode" => "p", "bankCode" => "0062"}})

    assert DirectMethodPayment.validate(raw) == invalid("BANK_TRANSFER_PROVIDER_CODE")

    in_fields =
      new_request()
      |> DirectMethodPayment.with_method_fields("BANK_TRANSFER", nil, %{"providerCode" => "p"})

    assert DirectMethodPayment.to_map(in_fields) == invalid("METHOD_FIELDS")
  end

  test "invalid direct bodies and a missing key fail before any request" do
    client = start_client()
    ok = base("WALLET", %{"wallet" => %{"providerCode" => "provider_a"}})
    assert {:ok, _} = DirectMethodPayment.validate(ok)

    cases = [
      {base("MOBILE_BILLING", %{"mobileBilling" => %{}, "wallet" => %{}}), "METHOD_BLOCK"},
      {base("WALLET", %{"wallet" => %{}, "force3D" => true}), "CARD_ONLY_FIELD"},
      {base("WALLET", %{"wallet" => %{}, "installment" => 2}), "CARD_ONLY_FIELD"},
      {base("WALLET", %{"wallet" => %{}, "unknownField" => "x"}), "DIRECT_PAYMENT_FIELD"},
      {base("WALLET", %{}), "METHOD_BLOCK_REQUIRED"},
      {base("CARD", %{}), "METHOD_BLOCK_REQUIRED"},
      {base("WALLET", %{"wallet" => %{}, "price" => "10000"}), "REMOVED_PAYMENT_FIELD"},
      {base("WALLET", %{"wallet" => %{}, "paidPrice" => "10000"}), "REMOVED_PAYMENT_FIELD"},
      {base("GIFT_CARD", %{}), "METHOD_NOT_PAYABLE"},
      {base("wallet", %{"wallet" => %{}}), "PAYMENT_METHOD"},
      {base("WALLET", %{"wallet" => %{}, "preauth" => "yes"}), "DIRECT_PAYMENT_FLAG"},
      {base("WALLET", %{"wallet" => %{"providerCode" => "bad code"}}), "PROVIDER_CODE"},
      {Map.delete(ok, "orderId"), "DIRECT_PAYMENT_REQUIRED"},
      {Map.put(ok, "amount", 10_000), "INTEGER_MINOR_AMOUNT"}
    ]

    for {body, code} <- cases do
      assert DirectMethodPayment.validate(body) == invalid(code)
      assert Payments.direct_method_payment(client, body, @key) == invalid(code)
    end

    assert Payments.direct_method_payment(client, ok, nil) == invalid("IDEMPOTENCY_KEY_REQUIRED")

    card =
      new_request()
      |> DirectMethodPayment.with_card(%{"cardUserKey" => "cuk", "cardToken" => "ct"})
      |> DirectMethodPayment.with_force_3d(true)

    assert {:ok, %{"paymentMethod" => "CARD", "force3D" => true}} =
             DirectMethodPayment.to_map(card)

    non_card =
      new_request()
      |> DirectMethodPayment.with_installment(3, "quote")
      |> DirectMethodPayment.with_method_fields("WALLET", "provider_a")

    assert DirectMethodPayment.to_map(non_card) == invalid("CARD_ONLY_FIELD")

    assert new_request()
           |> DirectMethodPayment.with_method_fields("CARD", nil, %{})
           |> DirectMethodPayment.to_map() == invalid("USE_WITH_CARD")

    assert DirectMethodPayment.to_map(DirectMethodPayment.new("10000", "TRY", "order-1001")) ==
             invalid("PAYMENT_METHOD_REQUIRED")

    refute_received {:request, _}
  end

  test "a direct payment and a split without the order details fail with the paths" do
    client = start_client()
    ok = base("WALLET", %{"wallet" => %{"providerCode" => "provider_a"}})

    physical = [
      %{
        "id" => "SKU-2",
        "name" => "Lamp",
        "category1" => "Home",
        "itemType" => "PHYSICAL",
        "price" => "10000"
      }
    ]

    cases = [
      {Map.delete(ok, "buyer"), ["buyer"]},
      {Map.put(ok, "buyer", Map.delete(OrderFixture.buyer(), "ip")), ["buyer.ip"]},
      {put_in(ok, ["billingAddress", "city"], " "), ["billingAddress.city"]},
      {Map.put(ok, "basketItems", []), ["basketItems"]},
      {Map.put(ok, "basketItems", physical), ["shippingAddress"]},
      {Map.put(ok, "basketItems", [Map.delete(hd(physical), "category1")]),
       ["basketItems.0.category1", "shippingAddress"]}
    ]

    for {body, paths} <- cases do
      assert {:error, %Error{kind: :invalid, code: "ORDER_DETAILS_REQUIRED", fields: ^paths}} =
               Payments.direct_method_payment(client, body, @key)
    end

    assert {:error, %Error{code: "ORDER_DETAILS_REQUIRED", fields: ["buyer", "billingAddress"]}} =
             DirectMethodPayment.new("10000", "TRY", "order-1001")
             |> DirectMethodPayment.with_method_fields("WALLET", "provider_a")
             |> DirectMethodPayment.with_basket_items(OrderFixture.basket("10000"))
             |> DirectMethodPayment.to_map()

    split = %{
      "totalAmount" => "100",
      "currency" => "TRY",
      "ownerRef" => "owner",
      "legs" => [%{"amount" => "100", "cardToken" => "ct_1"}]
    }

    assert {:error,
            %Error{
              code: "ORDER_DETAILS_REQUIRED",
              fields: ["buyer", "billingAddress", "basketItems"]
            }} = Payments.split(client, split, @key)

    assert Payments.split(client, Map.put(split, "note", "x"), @key) == invalid("SPLIT_FIELD")
    refute_received {:request, _}
  end

  test "split body fields include the order details" do
    assert Lunixi.Payment.Split.fields() ==
             ~w(totalAmount currency ownerRef legs orderId ownerScope callbackUrl buyer billingAddress shippingAddress basketItems)
  end

  test "shopping loan needs 1 to 100 basket items" do
    item = fn n ->
      %{
        "id" => "sku-#{n}",
        "name" => "Item",
        "category1" => "Goods",
        "itemType" => "VIRTUAL",
        "price" => "100"
      }
    end

    loan = fn items ->
      base("SHOPPING_LOAN", %{"shoppingLoan" => %{"bankCode" => "0001"}, "basketItems" => items})
    end

    assert DirectMethodPayment.validate(loan.([])) == invalid("SHOPPING_LOAN_BASKET")

    assert DirectMethodPayment.validate(loan.(Enum.map(1..101, item))) ==
             invalid("SHOPPING_LOAN_BASKET")

    assert DirectMethodPayment.validate(Map.delete(loan.([]), "basketItems")) ==
             invalid("SHOPPING_LOAN_BASKET")

    assert {:ok, _} = DirectMethodPayment.validate(loan.(Enum.map(1..100, item)))
  end

  test "promissory-note plan rules" do
    provider = %{"providerCode" => "provider_a"}
    valid = schedule([{"4000", "2027-01-15"}, {"6000", "2027-02-15"}])

    cases = [
      Map.merge(provider, %{"schedule" => valid, "noteCount" => "2"}),
      provider,
      Map.put(provider, "schedule", schedule([{"4000", "2027-01-15"}, {"5000", "2027-02-15"}])),
      Map.put(provider, "schedule", schedule([{"4000", "2027-01-15"}, {"6000", "2027-02-30"}])),
      Map.put(provider, "schedule", schedule([{"4000", "2027-02-15"}, {"6000", "2027-01-15"}])),
      Map.put(provider, "schedule", schedule([{"0", "2027-01-15"}, {"10000", "2027-02-15"}])),
      Map.put(provider, "schedule", schedule(Enum.map(1..25, &{"400", due_date(&1)}))),
      Map.put(provider, "schedule", [
        %{"amount" => "10000", "dueDate" => "2027-01-15", "note" => "x"}
      ]),
      Map.put(provider, "noteCount", "25"),
      Map.put(provider, "noteCount", "0")
    ]

    for block <- cases do
      assert DirectMethodPayment.validate(note_body(block)) == invalid("PROMISSORY_NOTE_PLAN")
    end

    assert {:ok, %{"promissoryNote" => %{"schedule" => ^valid}}} =
             DirectMethodPayment.validate(note_body(Map.put(provider, "schedule", valid)))

    assert {:ok, %{"promissoryNote" => %{"noteCount" => "3"}}} =
             DirectMethodPayment.validate(note_body(Map.put(provider, "noteCount", 3)))

    built =
      new_request()
      |> DirectMethodPayment.with_method_fields("PROMISSORY_NOTE", "provider_a", %{
        "debtorName" => "Ada"
      })
      |> DirectMethodPayment.with_promissory_note_schedule([
        %{amount: "4000", due_date: "2027-01-15"},
        %{amount: "6000", due_date: "2027-02-15"}
      ])

    assert DirectMethodPayment.to_map(built) ==
             {:ok,
              note_body(%{
                "providerCode" => "provider_a",
                "debtorName" => "Ada",
                "schedule" => valid
              })}

    counted =
      new_request()
      |> DirectMethodPayment.with_method_fields("PROMISSORY_NOTE", "provider_a")
      |> DirectMethodPayment.with_promissory_note_count(4)

    assert {:ok, %{"promissoryNote" => %{"noteCount" => "4"}}} =
             DirectMethodPayment.to_map(counted)

    twice =
      new_request()
      |> DirectMethodPayment.with_method_fields("PROMISSORY_NOTE", "provider_a", %{
        "noteCount" => "2"
      })
      |> DirectMethodPayment.with_promissory_note_count(4)

    assert DirectMethodPayment.to_map(twice) == invalid("PROMISSORY_NOTE_PLAN")

    in_fields =
      new_request()
      |> DirectMethodPayment.with_method_fields("PROMISSORY_NOTE", "provider_a", %{
        "schedule" => valid
      })

    assert DirectMethodPayment.to_map(in_fields) == invalid("PROMISSORY_NOTE_PLAN")

    other_method =
      new_request()
      |> DirectMethodPayment.with_method_fields("WALLET", "provider_a")
      |> DirectMethodPayment.with_promissory_note_count(2)

    assert DirectMethodPayment.to_map(other_method) == invalid("PROMISSORY_NOTE_PLAN")
  end

  test "method block shape limits" do
    too_many = Map.new(1..33, &{"field#{&1}", "v"})
    long = %{"name" => String.duplicate("a", 1025)}
    group = %{"items" => Enum.map(1..11, &%{"name" => "item#{&1}"})}

    for fields <- [
          too_many,
          long,
          group,
          %{"__proto__" => "x"},
          %{"constructor" => "x"},
          %{"1field" => "x"},
          %{"address" => Map.new(1..17, &{"k#{&1}", "v"})},
          %{"items" => [%{"nested" => [%{"a" => "b"}]}]},
          %{"value" => nil}
        ] do
      assert DirectMethodPayment.validate(wallet(fields)) == invalid("METHOD_FIELDS")

      assert new_request()
             |> DirectMethodPayment.with_method_fields("WALLET", "provider_a", fields)
             |> DirectMethodPayment.to_map() == invalid("METHOD_FIELDS")
    end

    accepted = %{
      "gsmNumber" => "+905321234567",
      "count" => 2,
      "consent" => true,
      "address" => %{"provinceCode" => "06", "districtCode" => "1231", "line" => "Street 1"},
      "guarantors" => Enum.map(1..10, &%{"name" => "g#{&1}", "address" => %{"line" => "x"}}),
      "limit" => String.duplicate("a", 1024)
    }

    assert {:ok, _} = DirectMethodPayment.validate(wallet(accepted))
  end

  test "confirm and resend actions" do
    client = start_client()

    for input <- [
          %{"otp" => "12a4"},
          %{"otp" => "12345678901234567"},
          %{"otp" => 1234},
          %{"token" => "t"},
          %{"checkoutSessionProof" => "p"},
          %{"otp" => "1234", "unknown" => true},
          %{"consentAccepted" => "yes"},
          %{"fields" => %{"providerCode" => "p"}},
          %{}
        ] do
      assert {:error, %Error{kind: :invalid}} =
               Payments.confirm_payment_action(client, "pay_1", "act_1", input)
    end

    assert Payments.confirm_payment_action(client, "pay_1", "act_1", %{"token" => "t"}) ==
             invalid("CONFIRM_FIELD")

    assert Payments.confirm_payment_action(client, "", "act_1", %{"otp" => "1"}) ==
             invalid("RESOURCE_ID")

    assert Payments.resend_payment_action(client, "pay_1", "../x") == invalid("RESOURCE_ID")
    refute_received {:request, _}

    assert {:ok, _} =
             Payments.confirm_payment_action(client, "pay_1", "act_1", %{
               "otp" => "123456",
               "consentAccepted" => true
             })

    assert_receive {:request, confirm}
    assert confirm.method == "POST"
    assert confirm.path == "/api/v1/payments/pay_1/actions/act_1/confirm"
    assert Jason.decode!(confirm.body) == %{"otp" => "123456", "consentAccepted" => true}
    assert_signed(confirm)

    assert {:ok, _} = Payments.resend_payment_action(client, "pay_1", "act_1")
    assert_receive {:request, resend}
    assert resend.path == "/api/v1/payments/pay_1/actions/act_1/resend"
    assert resend.body == ""
    assert_signed(resend)
  end

  test "bank transfer exceptions filters, ids and decisions" do
    client = start_client(fn _ -> {200, ~s({"data":{"items":[]}})} end)

    for filters <- [
          [environment: "PROD"],
          [limit: 0],
          [limit: 201],
          [limit: "10"],
          [status: "OPEN"],
          [unknown: "x"]
        ] do
      assert Payments.list_bank_transfer_exceptions(client, filters) ==
               invalid("BANK_TRANSFER_EXCEPTION_FILTER")
    end

    for id <- ["not-a-uuid", "3f2b8c1e9d4a4c6b8e2f1a2b3c4d5e6f", nil] do
      assert Payments.accept_bank_transfer_exception(client, id) ==
               invalid("BANK_TRANSFER_EXCEPTION_ID")

      assert Payments.mark_bank_transfer_exception_refunded(client, id) ==
               invalid("BANK_TRANSFER_EXCEPTION_ID")
    end

    refute_received {:request, _}

    assert {:ok, _} =
             Payments.list_bank_transfer_exceptions(client,
               environment: "LIVE",
               status: "PENDING_DECISION",
               limit: 50
             )

    assert_receive {:request, list}

    assert list.path ==
             "/api/v1/payments/bank-transfer/exceptions?environment=LIVE&status=PENDING_DECISION&limit=50"

    assert_signed(list)

    assert {:ok, _} = Payments.list_bank_transfer_exceptions(client, %{status: nil})
    assert_receive {:request, %{path: "/api/v1/payments/bank-transfer/exceptions"}}

    assert {:ok, _} = Payments.accept_bank_transfer_exception(client, @exception_id)
    assert_receive {:request, accept}
    assert accept.method == "POST"
    assert accept.path == "/api/v1/payments/bank-transfer/exceptions/#{@exception_id}/accept"
    assert accept.body == ""
    assert_signed(accept)

    upper = String.upcase(@exception_id)
    assert {:ok, _} = Payments.mark_bank_transfer_exception_refunded(client, upper)
    assert_receive {:request, refunded}
    assert refunded.path == "/api/v1/payments/bank-transfer/exceptions/#{upper}/refunded"
    assert_signed(refunded)
  end

  test "payment method list normalizes QR and refuses lower case" do
    client = start_client(fn _ -> {200, ~s({"data":{"methods":[]}})} end)
    assert Payments.list_payment_methods(client, "mobile_billing") == invalid("PAYMENT_METHOD")
    assert Payments.methods(client, "QR-CODE") == invalid("PAYMENT_METHOD")
    refute_received {:request, _}

    assert {:ok, _} = Payments.list_payment_methods(client, "QR")
    assert_receive {:request, filtered}
    assert filtered.path == "/api/v1/payments/methods?paymentMethod=QR_CODE"
    assert_signed(filtered)

    assert {:ok, _} = Payments.methods(client)
    assert_receive {:request, %{path: "/api/v1/payments/methods"}}
  end

  test "promissory-note document returns PDF bytes; locale and serial numbers are checked" do
    pdf = "%PDF-1.7\n" <> <<0, 1, 2, 255, 254>> <> "\n%%EOF"

    client =
      start_client(fn request ->
        if String.contains?(request.path, "/document"),
          do: {200, pdf, [{"content-type", "application/pdf"}]},
          else: {200, ~s({"data":{"notes":[]}})}
      end)

    assert Payments.download_promissory_note_document(client, "pay_1", "de-DE") ==
             invalid("DOCUMENT_LOCALE")

    assert Payments.cancel_promissory_notes(client, "pay_1", ["ab"]) == invalid("SERIAL_NUMBERS")
    assert Payments.cancel_promissory_notes(client, "pay_1", []) == invalid("SERIAL_NUMBERS")

    assert Payments.cancel_promissory_notes(client, "pay_1", Enum.map(1..25, &"SN-#{1000 + &1}")) ==
             invalid("SERIAL_NUMBERS")

    assert Payments.get_promissory_notes(client, "../x") == invalid("RESOURCE_ID")
    refute_received {:request, _}

    assert {:ok, response} = Payments.download_promissory_note_document(client, "pay_1", "en-GB")
    assert response.bytes == pdf
    assert response.content_type == "application/pdf"
    assert_receive {:request, document}
    assert document.path == "/api/v1/payments/pay_1/promissory-notes/document?locale=en-GB"
    assert document.headers["accept"] == "application/pdf, application/json"
    assert_signed(document)

    assert {:ok, _} = Payments.get_promissory_notes(client, "pay_1")
    assert_receive {:request, notes}
    assert notes.method == "GET"
    assert notes.path == "/api/v1/payments/pay_1/promissory-notes"
    assert notes.headers["accept"] == "application/json"
    assert_signed(notes)

    assert {:ok, _} = Payments.cancel_promissory_notes(client, "pay_1", ["SN-0001", "SN-0002"])
    assert_receive {:request, cancel}
    assert cancel.path == "/api/v1/payments/pay_1/promissory-notes/cancel"
    assert Jason.decode!(cancel.body) == %{"serialNumbers" => ["SN-0001", "SN-0002"]}
    assert_signed(cancel)

    assert {:ok, _} = Payments.cancel_promissory_notes(client, "pay_1")
    assert_receive {:request, cancel_all}
    assert cancel_all.body == ""
    assert_signed(cancel_all)
  end

  test "promissory-note document errors stay JSON" do
    client =
      start_client(fn _ ->
        {503, ~s({"code":"payment.promissory_note.document_unavailable"})}
      end)

    assert {:error,
            %Error{
              kind: :api,
              status: 503,
              code: "payment.promissory_note.document_unavailable"
            }} = Payments.download_promissory_note_document(client, "pay_1")

    json = start_client(fn _ -> {200, ~s({"data":{}})} end)

    assert {:error, %Error{kind: :response, code: "DOCUMENT_CONTENT_TYPE"}} =
             Payments.download_promissory_note_document(json, "pay_1")
  end

  test "split legs carry only mobileBilling, wallet or promissoryNote blocks" do
    client = start_client(fn _ -> {200, ~s({"data":{"status":"COMPLETED"}})} end)

    split = fn legs ->
      Map.merge(OrderFixture.details("300"), %{
        "totalAmount" => "300",
        "currency" => "TRY",
        "ownerRef" => "owner",
        "legs" => legs
      })
    end

    card = %{"amount" => "100", "cardToken" => "ct_1"}

    for leg <- [
          %{
            "amount" => "200",
            "paymentMethod" => "BANK_TRANSFER",
            "bankTransfer" => %{"bankCode" => "0062"}
          },
          %{
            "amount" => "200",
            "paymentMethod" => "OPEN_BANKING",
            "openBanking" => %{"providerCode" => "p"}
          },
          %{
            "amount" => "200",
            "paymentMethod" => "MEAL_CARD",
            "mealCard" => %{"providerCode" => "p"}
          },
          %{
            "amount" => "200",
            "paymentMethod" => "SHOPPING_LOAN",
            "shoppingLoan" => %{"providerCode" => "p"}
          },
          %{"amount" => "200", "paymentMethod" => "BANK_TRANSFER"},
          %{"amount" => "200", "cardToken" => "ct_2", "wallet" => %{"providerCode" => "p"}},
          %{
            "amount" => "200",
            "paymentMethod" => "WALLET",
            "mobileBilling" => %{"providerCode" => "p"}
          },
          %{"amount" => "200", "paymentMethod" => "WALLET", "wallet" => %{}},
          %{
            "amount" => "200",
            "paymentMethod" => "WALLET",
            "wallet" => %{"providerCode" => "p"},
            "force3D" => true
          },
          %{
            "amount" => "200",
            "paymentMethod" => "PROMISSORY_NOTE",
            "promissoryNote" => %{"providerCode" => "p", "schedule" => []}
          }
        ] do
      assert Payments.split(client, split.([card, leg]), @key) == invalid("SPLIT_LEG_BLOCK")
    end

    refute_received {:request, _}

    wallet_leg = %{
      "amount" => "100",
      "paymentMethod" => "WALLET",
      "wallet" => %{"providerCode" => "provider_a"}
    }

    note_leg = %{
      "amount" => "100",
      "paymentMethod" => "PROMISSORY_NOTE",
      "promissoryNote" => %{"providerCode" => "provider_b", "noteCount" => "2"}
    }

    assert {:ok, _} = Payments.split(client, split.([card, wallet_leg, note_leg]), @key)
    assert_receive {:request, sent}
    assert sent.path == "/api/v1/payments/split"
    assert_signed(sent)
  end

  test "split list filters" do
    client = start_client(fn _ -> {200, ~s({"data":{"items":[]},"pageInfo":{}})} end)

    for filters <- [
          [limit: 0],
          [limit: 101],
          [status: "DONE"],
          [currency: "try"],
          [createdFrom: "yesterday"],
          [unknown: "x"]
        ] do
      assert Payments.list_splits(client, filters) == invalid("SPLIT_LIST_FILTER")
    end

    refute_received {:request, _}

    assert {:ok, _} =
             Payments.list_splits(client,
               status: ["COMPLETED", "VOIDED"],
               createdFrom: "2026-11-01",
               limit: 25
             )

    assert_receive {:request, list}

    assert list.path ==
             "/api/v1/payments/split?status=COMPLETED&status=VOIDED&createdFrom=2026-11-01&limit=25"

    assert {:ok, _} = Payments.list_splits(client)
    assert_receive {:request, %{path: "/api/v1/payments/split"}}
  end

  test "address dictionary" do
    client = start_client(fn _ -> {200, ~s({"data":{"items":[]}})} end)

    for code <- ["6", "00", "82", "6a", nil] do
      assert Reference.list_districts(client, code) == invalid("PROVINCE_CODE")
    end

    for code <- ["", "12a", "1234567890123"] do
      assert Reference.list_neighborhoods(client, code) == invalid("DISTRICT_CODE")
    end

    refute_received {:request, _}

    assert {:ok, _} = Reference.list_provinces(client)
    assert_receive {:request, %{path: "/api/v1/reference/tr-address/provinces"}}
    assert {:ok, _} = Reference.list_districts(client, "06")
    assert_receive {:request, %{path: "/api/v1/reference/tr-address/districts?provinceCode=06"}}
    assert {:ok, _} = Reference.list_neighborhoods(client, "1231")

    assert_receive {:request,
                    %{path: "/api/v1/reference/tr-address/neighborhoods?districtCode=1231"}}
  end

  test "DISPLAY bank transfer instruction reader" do
    transfer = %{
      "bankCode" => "0062",
      "bankName" => "Example Bank",
      "holderName" => "Example Merchant",
      "iban" => "TR000000000000000000000000",
      "amountMinor" => "10000",
      "currency" => "TRY",
      "paymentCode" => "LNX12345",
      "expiresAt" => "2026-11-16T12:00:00Z",
      "otherBank" => false
    }

    data = %{
      "paymentId" => "pay_1",
      "action" => %{"type" => "DISPLAY", "bankTransfer" => transfer}
    }

    assert %BankTransfer.Instruction{
             bank_code: "0062",
             iban: "TR000000000000000000000000",
             amount_minor: "10000",
             payment_code: "LNX12345",
             other_bank: false
           } = BankTransfer.instruction(data)

    assert %BankTransfer.Instruction{holder_name: "Example Merchant"} =
             BankTransfer.instruction(%Lunixi.Response{data: data})

    refute inspect(BankTransfer.instruction(data)) =~ "TR0000"
    otp = %{"action" => %{"type" => "OTP", "bankTransfer" => transfer}}
    assert BankTransfer.instruction(otp) == nil
    assert BankTransfer.instruction(%{"paymentId" => "pay_1"}) == nil
    assert BankTransfer.instruction(nil) == nil
  end

  test "reward reads use signed transport and minor strings" do
    client = start_client()
    body = %{"orderId" => "rewards", "amount" => "10000", "currency" => "TRY"}
    assert {:ok, _} = Payments.list_card_rewards(client, body)
    assert_receive {:request, first}
    assert first.path == "/api/v1/payments/direct/rewards/options"
    assert_signed(first)
    assert {:ok, _} = Payments.query_card_rewards(client, body)
    assert_receive {:request, second}
    assert second.path == "/api/v1/payments/direct/rewards/query"
    assert_signed(second)
    assert Jason.decode!(second.body)["amount"] == "10000"
  end

  test "priced methods and the fee quote token" do
    client = start_client()
    opts = [amount: "100000", currency: "TRY"]
    assert {:ok, _} = Payments.list_payment_methods(client, "MOBILE_BILLING", opts)
    assert_receive {:request, request}

    assert request.path ==
             "/api/v1/payments/methods?paymentMethod=MOBILE_BILLING&amount=100000&currency=TRY"

    assert_signed(request)

    assert Payments.list_payment_methods(client, nil, amount: "100000") == invalid("CURRENCY")

    build = fn -> DirectMethodPayment.new("100000", "TRY", "order-1") end
    token = &DirectMethodPayment.with_method_fee_quote_token/2

    assert build.()
           |> DirectMethodPayment.with_card(%{"cardToken" => "t"})
           |> token.("quote-1")
           |> DirectMethodPayment.to_map() == invalid("METHOD_FEE_QUOTE_TOKEN")

    assert build.() |> token.(" ") |> DirectMethodPayment.to_map() ==
             invalid("METHOD_FEE_QUOTE_TOKEN")

    assert build.()
           |> DirectMethodPayment.with_method_fields("MOBILE_BILLING", nil, %{})
           |> token.("quote-1")
           |> Map.fetch!(:payload)
           |> Map.fetch!("methodFeeQuoteToken") == "quote-1"
  end
end
