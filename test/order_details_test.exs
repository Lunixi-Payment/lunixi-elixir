defmodule Lunixi.Payment.OrderDetailsTest do
  use ExUnit.Case, async: true
  alias Lunixi.Error
  alias Lunixi.Payment.{BasketItem, Intent, OrderDetails}
  alias Lunixi.Test.OrderFixture

  defp complete, do: OrderFixture.details("100")

  test "the field lists, error codes and reasons" do
    assert OrderDetails.required_fields() == ~w(buyer billingAddress basketItems)

    assert OrderDetails.buyer_required_fields() ==
             ~w(name surname identityNumber email gsmNumber city country zipCode ip)

    assert OrderDetails.checkout_intent_buyer_optional_fields() == ~w(ip)
    assert OrderDetails.address_required_fields() == ~w(contactName address city country zipCode)
    assert OrderDetails.basket_item_required_fields() == ~w(id name category1 itemType price)

    assert OrderDetails.error_codes() == %{
             field_required: "payment.order.field_required",
             field_invalid: "payment.order.field_invalid"
           }

    assert OrderDetails.reasons().required_when_physical == "required_when_physical"
    assert map_size(OrderDetails.reasons()) == 6
  end

  test "complete order details have no missing paths" do
    assert OrderDetails.missing(complete()) == []
    assert OrderDetails.validate(complete()) == :ok
  end

  test "missing objects and fields are named with the gateway's paths" do
    assert OrderDetails.missing(%{}) == ["buyer", "billingAddress", "basketItems"]

    body =
      complete()
      |> put_in(["buyer", "email"], "")
      |> Map.update!("billingAddress", &Map.delete(&1, "zipCode"))
      |> Map.put("basketItems", [%{"id" => "1", "name" => "A", "itemType" => "VIRTUAL"}, "x"])

    assert OrderDetails.missing(body) == [
             "buyer.email",
             "billingAddress.zipCode",
             "basketItems.0.category1",
             "basketItems.0.price",
             "basketItems.1"
           ]

    assert OrderDetails.missing(Map.put(complete(), "buyer", "Ada")) == ["buyer"]
  end

  test "a PHYSICAL item requires the shipping address; a given one is checked" do
    physical =
      put_in(complete(), ["basketItems"], [
        %{hd(OrderFixture.basket("100")) | "itemType" => "PHYSICAL"}
      ])

    assert OrderDetails.missing(physical) == ["shippingAddress"]

    assert OrderDetails.missing(Map.put(physical, "shippingAddress", OrderFixture.address())) ==
             []

    assert OrderDetails.missing(Map.put(complete(), "shippingAddress", %{"city" => "Izmir"})) == [
             "shippingAddress.contactName",
             "shippingAddress.address",
             "shippingAddress.country",
             "shippingAddress.zipCode"
           ]
  end

  test "buyer ip is optional only on checkout intents; basket: false skips the basket" do
    no_ip = put_in(complete(), ["buyer"], Map.delete(OrderFixture.buyer(), "ip"))
    assert OrderDetails.missing(no_ip) == ["buyer.ip"]
    assert OrderDetails.missing(no_ip, checkout_intent: true) == []
    assert OrderDetails.missing(OrderFixture.parties(), basket: false) == []
    assert OrderDetails.missing(%{}, basket: false) == ["buyer", "billingAddress"]
  end

  test "atom keys, keyword lists, basket item structs and intents are accepted" do
    atoms = %{
      buyer: Map.new(OrderFixture.buyer(), fn {k, v} -> {String.to_atom(k), v} end),
      billingAddress: Map.new(OrderFixture.address(), fn {k, v} -> {String.to_atom(k), v} end),
      basketItems: [
        %BasketItem{id: "1", name: "A", category1: "C", item_type: "VIRTUAL", price: "100"}
      ]
    }

    assert OrderDetails.missing(atoms) == []
    assert OrderDetails.missing(Map.to_list(atoms)) == []

    intent =
      struct!(
        Intent,
        [amount: "100", currency: "TRY", order_id: "o-1", callback_url: "https://shop.example/r"] ++
          OrderFixture.intent_fields("100")
      )

    assert OrderDetails.missing(intent, checkout_intent: true) == []

    assert OrderDetails.missing(%{intent | billing_address: nil}, checkout_intent: true) == [
             "billingAddress"
           ]
  end

  test "validate returns the invalid error with the paths" do
    assert {:error,
            %Error{kind: :invalid, code: "ORDER_DETAILS_REQUIRED", fields: fields} = error} =
             OrderDetails.validate(%{"buyer" => OrderFixture.buyer()})

    assert fields == ["billingAddress", "basketItems"]
    assert Exception.message(error) =~ "billingAddress, basketItems"
  end
end
