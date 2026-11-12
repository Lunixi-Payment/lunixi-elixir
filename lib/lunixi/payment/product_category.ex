defmodule Lunixi.Payment.ProductCategory do
  @moduledoc """
  Lunixi product category codes for `Lunixi.Payment.BasketItem.product_category`.

  Used by payment methods with legal installment limits (e.g. shopping loan) and
  other platform features. The dictionary only grows by appending, so the field
  stays a plain string and a newer code can be sent before this SDK lists it.
  Unknown codes are rejected by the API with HTTP 400.
  """

  @codes ~w(MOBILE_PHONE TABLET COMPUTER TV_AUDIO WHITE_GOODS SMALL_APPLIANCE CAMERA GAME_CONSOLE WEARABLE ELECTRONICS_ACCESSORY ELECTRONICS_OTHER GOLD JEWELRY WATCH APPAREL SHOES_BAGS COSMETICS FURNITURE HOME_LIVING GROCERY BOOKS_MEDIA TOYS SPORTS_OUTDOOR PET_SUPPLIES AUTO_PARTS MUSICAL_INSTRUMENT MICROMOBILITY VEHICLE TRANSPORT_TICKET EVENT_TICKET ACCOMMODATION TRAVEL_PACKAGE HEALTH_SERVICE EDUCATION SHIPPING_SERVICE DIGITAL_GOODS GIFT_CARD SUBSCRIPTION SERVICE_OTHER OTHER )

  @doc "The codes known to this SDK version, in dictionary order."
  @spec all() :: [String.t()]
  def all, do: @codes
end
