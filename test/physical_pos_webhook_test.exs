defmodule Lunixi.PhysicalPosWebhookTest do
  use ExUnit.Case, async: true
  alias Lunixi.{Error, PhysicalPos}
  alias Lunixi.PhysicalPos.{Events, WebhookEvent}

  @secret "whsec_test_physical_pos_0001"
  @now ~U[2026-11-15 10:00:00Z]

  defp signed(body, id \\ "evt_0001") do
    raw = Jason.encode!(body)
    timestamp = DateTime.to_iso8601(@now)
    mac = :crypto.mac(:hmac, :sha256, @secret, id <> "." <> timestamp <> "." <> raw)

    headers = [
      {"x-lunixi-event-id", id},
      {"x-lunixi-signature-timestamp", timestamp},
      {"x-lunixi-signature", "v2=" <> Base.encode16(mac, case: :lower)}
    ]

    {raw, headers}
  end

  defp parse({raw, headers}),
    do: PhysicalPos.parse_webhook_event(raw, headers, secrets: [@secret], now: @now)

  test "a payment event with cashier and history sequence" do
    body = %{
      "id" => "evt_0001",
      "type" => Events.payment_approved(),
      "environment" => "LIVE",
      "createdAt" => "2026-11-15T09:59:58Z",
      "data" => %{
        "paymentId" => "p1",
        "historySeq" => 4,
        "amountMinor" => "4500",
        "approvedAmountMinor" => nil,
        "cashier" => %{"cashierId" => "c0", "cashierCode" => "K01", "displayName" => "Till 1"},
        "original" => %{"paymentId" => "p0", "origin" => "API"}
      }
    }

    assert {:ok, %WebhookEvent{} = event} = parse(signed(body))
    assert event.id == "evt_0001"
    assert event.category == "payment"
    assert event.environment == "LIVE"
    assert event.created_at == "2026-11-15T09:59:58Z"
    assert event.history_seq == 4
    assert event.cashier == %{"cashierId" => "c0", "cashierCode" => "K01"}
    assert event.original == %{"paymentId" => "p0", "origin" => "API"}
    assert event.device_sale == false
    refute inspect(event) =~ "4500"
  end

  test "a device sale without cashier session" do
    body = %{
      "type" => Events.payment_device_sale(),
      "data" => %{"paymentId" => "p2", "origin" => "DEVICE_DIRECT", "amountMinor" => "100"}
    }

    assert {:ok, %WebhookEvent{device_sale: true, cashier: nil, original: nil}} =
             parse(signed(body))
  end

  test "a settlement event has no history sequence; payloadJson is read the same way" do
    payload = %{
      "deviceId" => "d1",
      "totals" => [%{"saleMinor" => "1000", "netMinor" => "-20"}],
      "difference" => %{"amountMinor" => "-5"}
    }

    body = %{"type" => Events.settlement_completed(), "payloadJson" => Jason.encode!(payload)}

    assert {:ok, %WebhookEvent{category: "settlement", history_seq: nil, data: ^payload}} =
             parse(signed(body))
  end

  test "money is checked after the signature" do
    body = %{"type" => Events.payment_approved(), "data" => %{"amountMinor" => 4500}}

    assert {:error, %Error{kind: :invalid, code: "MONEY_STRING"}} = parse(signed(body))

    {raw, headers} = signed(body)
    tampered = String.replace(raw, "4500", "4501")

    assert {:error, %Error{kind: :webhook, code: "VERIFICATION_FAILED"}} =
             PhysicalPos.parse_webhook_event(tampered, headers, secrets: [@secret], now: @now)
  end

  test "other events and events without data are refused" do
    assert {:error, %Error{code: "PHYSICAL_POS_EVENT"}} =
             parse(signed(%{"type" => "payment.captured", "data" => %{"paymentId" => "p1"}}))

    assert {:error, %Error{code: "PHYSICAL_POS_EVENT_DATA"}} =
             parse(signed(%{"type" => Events.settlement_failed(), "data" => %{}}))
  end
end
