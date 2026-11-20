defmodule Lunixi.Payment.IntentTest do
  use ExUnit.Case, async: true
  alias Lunixi.Payment.Intent

  defp intent(counts) do
    %Intent{
      amount: "10050",
      currency: "TRY",
      order_id: "order-123",
      callback_url: "https://merchant.example/payments/return",
      enabled_installments: counts
    }
  end

  test "enabled installments are sent in ascending order" do
    request = intent([3, 1, 2])
    assert Intent.validate(request) == :ok
    assert Intent.to_map(request)["enabledInstallments"] == [1, 2, 3]
    assert request.enabled_installments == [3, 1, 2]
  end

  test "single payment only and the bounds are accepted" do
    assert Intent.validate(intent([1])) == :ok
    assert Intent.validate(intent([36, 1])) == :ok
  end

  test "nil sends no field" do
    assert Intent.validate(intent(nil)) == :ok
    refute Map.has_key?(Intent.to_map(intent(nil)), "enabledInstallments")
  end

  test "broken lists are refused" do
    for counts <- [[], [2, 3], [1, 2, 2], [0, 1], [1, -3], [1, 37], [1, 2.0], [1, "3"], "1,2,3"] do
      assert {:error, %Lunixi.Error{kind: :invalid, code: "ENABLED_INSTALLMENTS"}} =
               Intent.validate(intent(counts))
    end
  end

  test "other intent rules still apply with a valid list" do
    assert {:error, %Lunixi.Error{code: "INTENT"}} =
             Intent.validate(%{intent([1, 2]) | callback_url: "http://merchant.example/return"})
  end

  test "product category is optional and sent as productCategory" do
    item = %Lunixi.Payment.BasketItem{
      id: "sku-1",
      name: "Example",
      item_type: "PHYSICAL",
      price: "10050"
    }

    refute Map.has_key?(Lunixi.Payment.BasketItem.to_map(item), "productCategory")

    assert Lunixi.Payment.BasketItem.to_map(%{item | product_category: "MOBILE_PHONE"})[
             "productCategory"
           ] ==
             "MOBILE_PHONE"
  end

  test "product category dictionary follows the documented order" do
    codes = Lunixi.Payment.ProductCategory.all()
    assert length(codes) == 40
    assert hd(codes) == "MOBILE_PHONE"
    assert List.last(codes) == "OTHER"
  end

  test "create_intent requires the order details before any request; buyer ip is optional" do
    bare = intent(nil)

    assert {:error,
            %Lunixi.Error{
              kind: :invalid,
              code: "ORDER_DETAILS_REQUIRED",
              fields: ["buyer", "billingAddress", "basketItems"]
            }} = Lunixi.Payments.create_intent(:no_client, bare, "attempt-0000000001")

    complete = struct!(bare, Lunixi.Test.OrderFixture.intent_fields("10050"))
    refute Map.has_key?(complete.buyer, "ip")
    assert Lunixi.Payment.OrderDetails.missing(complete, checkout_intent: true) == []
    assert Lunixi.Payment.OrderDetails.missing(complete) == ["buyer.ip"]
  end
end
