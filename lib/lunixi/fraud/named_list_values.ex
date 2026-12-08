defmodule Lunixi.Fraud.NamedListValues do
  @moduledoc """
  Named lists: wire values of `/api/v1/fraud/named-lists`.

  A named list is referenced in a rule value as `@list:<slug>` and resolved at
  decision time. The gateway rejects an unknown body key with 400;
  `Lunixi.Fraud.NamedLists` checks these lists first and names the offending
  key. Same lists as the Node SDK `fraud/named-list-values.js`.
  """

  @value_kinds ~w(country currency mcc bin ip asn customer_id terminal_id text email phone tc_number card_fingerprint)
  @personal_data_kinds ~w(email phone tc_number card_fingerprint)
  @item_verdicts ~w(new duplicate_in_request already_listed invalid)
  @item_reasons ~w(invalid_value note_too_long invalid_expires_at)
  @scopes ~w(platform merchant)
  @statuses ~w(ACTIVE ARCHIVED)
  @create_fields ~w(slug label valueKind description)
  @update_fields ~w(label description)
  @item_fields ~w(value note expiresAt)
  @remove_fields ~w(values itemIds)

  @limits %{
    lists_per_merchant: 200,
    items_per_list: 100_000,
    items_per_call: 5_000,
    label_length: 120,
    description_length: 500,
    note_length: 200,
    value_length: 256,
    page_size_max: 500
  }

  @doc "Value kinds a list can hold; fixed when the list is created."
  def value_kinds, do: @value_kinds
  @doc "Kinds stored only as a keyed digest plus a mask; returned masked."
  def personal_data_kinds, do: @personal_data_kinds
  @doc "Per-row `verdict` of `Lunixi.Fraud.NamedLists.add_items/5`."
  def item_verdicts, do: @item_verdicts
  @doc "`reason` of an `invalid` row."
  def item_reasons, do: @item_reasons
  @doc "`scope` of a list: the platform's ready-made lists or your own."
  def scopes, do: @scopes
  @doc "`status` of a list."
  def statuses, do: @statuses
  @doc "Fields accepted when creating a list."
  def create_fields, do: @create_fields
  @doc "Fields accepted when changing a list."
  def update_fields, do: @update_fields
  @doc "Fields of one value in `add_items`."
  def item_fields, do: @item_fields
  @doc "Keys of a `remove_items` selection."
  def remove_fields, do: @remove_fields
  @doc "Prefix of a list reference in a rule value (`@list:<slug>`)."
  def reference_prefix, do: "@list:"
  @doc "Slug: a lowercase letter, then 1–63 lowercase letters, digits or underscores."
  def slug_pattern, do: ~r/\A[a-z][a-z0-9_]{1,63}\z/
  @doc "Size limits of lists, values and calls."
  def limits, do: @limits
end
