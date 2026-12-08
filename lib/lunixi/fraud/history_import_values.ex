defmodule Lunixi.Fraud.HistoryImportValues do
  @moduledoc """
  History import: wire values of `/api/v1/fraud/history-imports`.

  A job imports up to 13 months of past events, outcome labels, block /
  trusted list entries and declared customer profiles, in batches. Imported
  rows are not billed and raise no alerts; counters are built once the job is
  sealed. The gateway rejects an unknown body key with 400;
  `Lunixi.Fraud.HistoryImports` checks these lists first and names the
  offending key. Same lists as the Node SDK `fraud/history-import-values.js`.
  """

  @kinds ~w(events labels list_entries customer_profiles)
  @statuses ~w(OPEN SEALED REBUILDING DONE FAILED CANCELLED ROLLED_BACK)
  @label_outcomes ~w(fraud legit loss_non_fraud)
  @list_types ~w(block trusted)
  @create_fields ~w(rangeFrom cutoverAt kinds label)
  @label_fields ~w(eventId paymentId label labeledAt reasonCode)
  @list_entry_fields ~w(ref listType dataType value description expiresAt)
  @customer_profile_fields ~w(ref customerId declaredMonthlyIncome expectedMonthlyVolume declaredAt)

  @limits %{
    events_per_batch: 500,
    labels_per_batch: 1_000,
    list_entries_per_batch: 1_000,
    customer_profiles_per_batch: 1_000,
    max_depth_months: 13,
    label_length: 120,
    batch_seq_max: 2_147_483_647,
    list_page_size_max: 100,
    rejections_page_size_max: 500
  }

  @doc "Kinds of rows a job can import (`kinds` of `create`, `kind` of `upload`)."
  def kinds, do: @kinds
  @doc "`status` of a job."
  def statuses, do: @statuses
  @doc "`label` of an outcome label row."
  def label_outcomes, do: @label_outcomes
  @doc "`listType` of a list entry row."
  def list_types, do: @list_types
  @doc "Fields accepted when opening a job."
  def create_fields, do: @create_fields
  @doc "Fields of an outcome label row."
  def label_fields, do: @label_fields
  @doc "Fields of a list entry row."
  def list_entry_fields, do: @list_entry_fields
  @doc "Fields of a declared customer profile row."
  def customer_profile_fields, do: @customer_profile_fields

  @doc "ISO 8601 with an explicit offset (`Z` or `±hh:mm`); a timestamp without one is rejected."
  def timestamp_pattern,
    do: ~r/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(?::\d{2}(?:\.\d{1,9})?)?(?:Z|[+-]\d{2}:?\d{2})\z/i

  @doc "Batch sizes, import depth, label length, `batchSeq` range and page sizes."
  def limits, do: @limits
end
