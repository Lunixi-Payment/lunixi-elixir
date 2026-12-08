defmodule Lunixi.FraudCardPresentTest do
  use ExUnit.Case, async: true
  alias Lunixi.Fraud.CardPresentValues

  test "pointOfSale keys are checked; values are left to the service" do
    assert CardPresentValues.valid_point_of_sale?(%{
             "terminalId" => "T-0042",
             "terminalLocation" => %{"country" => "TR", "city" => "Istanbul"},
             "entryMode" => "fallback_swipe",
             "original" => %{"paymentId" => "pay_1", "amount" => "125000", "currency" => "TRY"}
           })

    assert CardPresentValues.valid_point_of_sale?(%{
             terminalId: "T-1",
             terminalLocation: %{country: "TR"}
           })

    assert CardPresentValues.valid_point_of_sale?(nil)
    refute CardPresentValues.valid_point_of_sale?(%{"cardNumber" => "4111"})
    refute CardPresentValues.valid_point_of_sale?(%{"terminalLocation" => %{"street" => "x"}})
    refute CardPresentValues.valid_point_of_sale?(%{"original" => %{"pan" => "x"}})
    refute CardPresentValues.valid_point_of_sale?("T-1")
  end

  test "an unknown pointOfSale key fails before any request" do
    assert {:error, %Lunixi.Error{code: "FRAUD_POINT_OF_SALE"}} =
             Lunixi.Fraud.evaluate(:no_client, %{"pointOfSale" => %{"pin" => "1234"}})
  end

  test "card-present values match the gateway" do
    assert length(CardPresentValues.context_event_types()) == 11
    assert List.last(CardPresentValues.context_event_types()) == "settlement_reported"
    assert CardPresentValues.entry_modes() == ~w(chip contactless swipe manual qr other)
    assert Enum.all?(CardPresentValues.operation_kinds(), &String.starts_with?(&1, "pos_"))
  end
end
