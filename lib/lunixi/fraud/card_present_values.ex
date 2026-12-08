defmodule Lunixi.Fraud.CardPresentValues do
  @moduledoc """
  Card-present (physical POS) wire values.

  Terminal, store, cashier and card-reading details travel with the decision
  request in `"pointOfSale"` (with channel `"card_present"`) and flat on an
  ingested event. Every field is optional. A value outside a dictionary is
  dropped from a decision request (the decision still runs) and is a 400 at
  event ingest. There is no field for a card number, track data, PIN or CVV:
  identify the card with your own digest or token (`payment.cardFingerprint`).
  Ids are letters, digits and `. _ : @ / -` (1-128 characters); amounts are
  minor-unit integer strings with a currency. Same lists as the Node SDK
  `fraud/card-present-values.js`.
  """

  @operation_kinds ~w(pos_sale pos_preauth pos_preauth_close pos_void pos_refund pos_unmatched_refund)
  @payment_instruments ~w(card meal_card gift_card city_card qr wallet cash bank_transfer other)
  @entry_modes ~w(chip contactless swipe manual qr other)
  @cardholder_verifications ~w(pin signature consumer_device none)
  @card_types ~w(credit debit prepaid)
  @terminal_event_types ~w(terminal_relocated terminal_bank_list_changed terminal_software_changed terminal_went_offline terminal_came_online terminal_paired terminal_pairing_rejected terminal_key_rotated)
  @cashier_event_types ~w(cashier_login_failed cashier_locked)
  @settlement_event_type "settlement_reported"
  @point_of_sale_fields ~w(terminalId terminalLocation storeId registerId cashierId timezone paymentInstrument entryMode cardholderVerification offlineApproved fallbackUsed cardType cardDomestic terminalSoftwareVersion original)
  @location_fields ~w(country city district)
  @original_fields ~w(paymentId transactionRef occurredAt amount currency terminalId storeId cashierId cardFingerprint)
  @event_fields ~w(terminalCountry terminalCity terminalDistrict terminalTimezone terminalSoftwareVersion storeId registerId cashierId paymentInstrument entryMode cardholderVerification offlineApproved fallbackUsed cardType cardDomestic cardCountry original settlement)
  @settlement_fields ~w(businessDate bankCount bankAmount systemCount systemAmount currency)

  @doc "Channel of a card-present decision request."
  def channel, do: "card_present"
  @doc "Card-present operation kinds (`operationKind`)."
  def operation_kinds, do: @operation_kinds
  @doc "Payment instrument; separates cards from non-card instruments."
  def payment_instruments, do: @payment_instruments
  @doc "How the card was read at the terminal."
  def entry_modes, do: @entry_modes
  @doc "Cardholder verification method (CVM)."
  def cardholder_verifications, do: @cardholder_verifications
  @doc "Card type."
  def card_types, do: @card_types
  @doc "Terminal events at event ingest; not money movements."
  def terminal_event_types, do: @terminal_event_types
  @doc "Cashier events at event ingest."
  def cashier_event_types, do: @cashier_event_types

  @doc "The bank's end-of-day versus your system; needs `settlement.bankCount` or `settlement.bankAmount`."
  def settlement_event_type, do: @settlement_event_type
  @doc "Every card-present context event type accepted by event ingest."
  def context_event_types,
    do: @terminal_event_types ++ @cashier_event_types ++ [@settlement_event_type]

  @doc "Keys of `pointOfSale`."
  def point_of_sale_fields, do: @point_of_sale_fields
  @doc "Keys of `pointOfSale.terminalLocation`."
  def location_fields, do: @location_fields

  @doc "Keys of `original`: the original transaction of a refund, void or pre-authorization close."
  def original_fields, do: @original_fields
  @doc "Card-present fields that sit flat on an ingested event."
  def event_fields, do: @event_fields
  @doc "Keys of an event's `settlement` object."
  def settlement_fields, do: @settlement_fields

  @doc """
  Checks only the key set of `pointOfSale` (string or atom keys). A value
  outside a dictionary is dropped by the service and the decision still runs;
  an unknown key fails here, which also keeps raw card data out of the request.
  """
  def valid_point_of_sale?(nil), do: true

  def valid_point_of_sale?(pos) when is_map(pos) do
    keys?(pos, @point_of_sale_fields) and
      nested?(Map.get(pos, "terminalLocation", Map.get(pos, :terminalLocation)), @location_fields) and
      nested?(Map.get(pos, "original", Map.get(pos, :original)), @original_fields)
  end

  def valid_point_of_sale?(_), do: false

  defp nested?(nil, _), do: true
  defp nested?(value, allowed) when is_map(value), do: keys?(value, allowed)
  defp nested?(_, _), do: false

  defp keys?(map, allowed), do: Enum.all?(Map.keys(map), &(to_string(&1) in allowed))
end
