defmodule Lunixi.Wallet.Fees do
  @moduledoc "Fee quotes (`/api/v1/wallet/fees`)."
  alias Lunixi.Wallet

  @doc """
  The fee, tax and total charge an operation would cost: `programId`,
  `operationType` (`Lunixi.Wallet.Values.fee_operation_types/0`), `currency`,
  `amount` and optional `at`, `endUserId`, `rail`, `recipientType`,
  `merchantEndUserId`. The answer adds `appliedRuleKey`, `appliedRuleName`,
  `resultKind`, `tariffFee`, `clamp`, `allowance` and, with `endUserId`, a
  signed `feeQuoteToken` to send back when starting the operation.

  Card spending (`operationType` `CARD_AUTH`): the optional `merchantCode` (4
  digits), `spendRegion` (`Lunixi.Wallet.Values.fee_spend_regions/0`) and
  `cardEntryMode` (`Lunixi.Wallet.Values.fee_card_entry_modes/0`) give the fee
  a real card spend would be charged; a field left out counts as not provided
  with the spend. With another `operationType` the gateway refuses them (400
  `WALLET_VALIDATION`).

  Card top-up (`TOPUP_CARD`): `amountTooLow` is `true` when fee + tax is not
  less than the amount; starting that top-up is refused (422
  `WALLET_TOPUP_AMOUNT_TOO_LOW`, the card is not charged).
  """
  @spec quote(Wallet.client(), Wallet.fields()) :: Wallet.result()
  def quote(client, request), do: Wallet.invoke(client, "quoteFees", body: request)
end
