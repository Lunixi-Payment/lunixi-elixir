defmodule Lunixi.Page do
  @moduledoc """
  One page of a wallet, bank-connect, sanction, insurance, subscription, KYC,
  identity or marketplace list.

  - `items`: the rows of this page.
  - `has_more` / `next_cursor`: pass `next_cursor` back as the `cursor` filter
    for the next page (`pageToken` on the subscription, plan, customer, card,
    invoice and audit-log lists); it is nil on the last page.
  - `total_count`: filled only where the answer counts rows (sanction lists
    with `includeTotal: true`; subscription, KYC, identity and marketplace
    lists whose answer carries a total), otherwise nil.
  - `page_size`: the page size the subscription lists report, otherwise nil.
  - `data`: the whole `data` of the answer (wallet and sanction lists carry
    summary fields next to the rows).
  """
  @derive {Inspect, only: [:has_more, :total_count]}
  defstruct items: [],
            has_more: false,
            next_cursor: nil,
            total_count: nil,
            page_size: nil,
            data: %{}

  @type t :: %__MODULE__{
          items: [map()],
          has_more: boolean(),
          next_cursor: String.t() | nil,
          total_count: non_neg_integer() | nil,
          page_size: non_neg_integer() | nil,
          data: map() | list()
        }
end
