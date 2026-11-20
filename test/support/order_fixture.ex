defmodule Lunixi.Test.OrderFixture do
  @moduledoc false
  # Synthetic order details every payment body requires (no real person).

  def buyer,
    do: %{
      "name" => "Ada",
      "surname" => "Yilmaz",
      "identityNumber" => "11111111111",
      "email" => "ada@example.com",
      "gsmNumber" => "+905350000000",
      "city" => "Istanbul",
      "country" => "Turkey",
      "zipCode" => "34000",
      "ip" => "198.51.100.7"
    }

  def address,
    do: %{
      "contactName" => "Ada Yilmaz",
      "address" => "Example Street 1",
      "city" => "Istanbul",
      "country" => "Turkey",
      "zipCode" => "34000"
    }

  def basket(price),
    do: [
      %{
        "id" => "SKU-1",
        "name" => "Gift card",
        "category1" => "Digital",
        "itemType" => "VIRTUAL",
        "price" => price
      }
    ]

  @doc "Buyer, billing address and one virtual basket item of `price`."
  def details(price),
    do: %{"buyer" => buyer(), "billingAddress" => address(), "basketItems" => basket(price)}

  @doc "`%Lunixi.Payment.Intent{}` order fields: buyer without `ip` (optional on an intent) and one basket item."
  def intent_fields(price),
    do: [
      buyer: Map.delete(buyer(), "ip"),
      billing_address: address(),
      basket_items: [
        %Lunixi.Payment.BasketItem{
          id: "SKU-1",
          name: "Gift card",
          category1: "Digital",
          item_type: "VIRTUAL",
          price: price
        }
      ]
    ]

  @doc "Buyer and billing address only (card storage, wallet card top-up)."
  def parties, do: %{"buyer" => buyer(), "billingAddress" => address()}
end
