defmodule Lunixi.PhysicalPos.Values do
  @moduledoc """
  Physical POS values, request fields and filters (`/api/v1/physical-pos`).

  Operations and statuses are open sets on the wire: the SDK lists the values
  the gateway sends today and never rejects one it does not know. The field
  and filter lists are closed: the gateway rejects an unknown body field or
  query parameter with 400, so the SDK checks them before sending.
  """

  @payment_operations ~w(SALE PREAUTH_OPEN REFUND_UNMATCHED VOID REFUND PREAUTH_CLOSE PREAUTH_CANCEL)
  @payment_statuses ~w(NOT_STARTED IN_PROGRESS APPROVED PARTIALLY_APPROVED DECLINED CANCELLED EXPIRED FAILED UNKNOWN MANUAL_REVIEW)
  @reversal_statuses ~w(NONE PARTIALLY_REFUNDED REFUNDED VOIDED PREAUTH_CLOSED PREAUTH_CANCELLED PREAUTH_EXPIRED)
  @not_started_codes ~w(physical_pos.presence.unavailable physical_pos.signing.unavailable physical_pos.service.busy physical_pos.service.clock_skew physical_pos.service.not_configured)

  @payment_target_fields ~w(deviceId vendorCode serialNumber externalRef)
  @sale_item_fields ~w(lineNo name quantityMilli unitCode unitPriceMinor taxGroupCode lineTotalMinor barcode)
  @refund_item_fields ~w(lineNo quantityMilli amountMinor)

  # `{field, kind}` in gateway order. Kinds: string, int, money, bool, strings
  # (list of strings), rowVersion, target, saleItems, refundItems. A `*`
  # suffix marks a required field; `?` allows nil (sent as null).
  @request_specs %{
    create_payment: [
      {"operation", "string*"},
      {"target", "target*"},
      {"amountMinor", "money*"},
      {"currency", "string*"},
      {"installmentCount", "int?"},
      {"instrument", "string?"},
      {"merchantReference", "string?"},
      {"allowDuplicateReference", "bool"},
      {"startTimeoutSeconds", "int?"},
      {"terminalAcquirerId", "string?"},
      {"items", "saleItems"},
      {"interaction", "string?"},
      {"terminalProviderId", "string?"}
    ],
    create_reversal: [
      {"operation", "string*"},
      {"amountMinor", "money"},
      {"currency", "string*"},
      {"merchantReference", "string?"},
      {"startTimeoutSeconds", "int?"},
      {"target", "target?"},
      {"items", "refundItems"}
    ],
    create_store: [
      {"code", "string*"},
      {"name", "string*"},
      {"city", "string"},
      {"district", "string"},
      {"addressLine", "string"},
      {"timezone", "string"},
      {"externalRef", "string"}
    ],
    update_store: [
      {"rowVersion", "rowVersion*"},
      {"name", "string"},
      {"city", "string?"},
      {"district", "string?"},
      {"addressLine", "string?"},
      {"timezone", "string"},
      {"externalRef", "string?"}
    ],
    status_change: [{"rowVersion", "rowVersion*"}, {"reasonCode", "string*"}],
    create_register: [{"code", "string*"}, {"name", "string*"}],
    update_register: [{"rowVersion", "rowVersion*"}, {"name", "string"}],
    create_terminal: [
      {"code", "string*"},
      {"displayName", "string*"},
      {"vendorCode", "string"},
      {"virtualSerial", "string"},
      {"vendorTerminalRef", "string"}
    ],
    update_terminal: [
      {"rowVersion", "rowVersion*"},
      {"displayName", "string"},
      {"vendorCode", "string"}
    ],
    add_terminal_acquirer: [
      {"vendorAcquirerRef", "string*"},
      {"merchantNumber", "string*"},
      {"terminalNumber", "string*"},
      {"label", "string"},
      {"currencies", "strings*"}
    ],
    update_terminal_acquirer: [
      {"rowVersion", "rowVersion*"},
      {"label", "string?"},
      {"currencies", "strings"},
      {"status", "string"}
    ],
    add_terminal_provider: [
      {"vendorAccountId", "string*"},
      {"merchantCode", "string*"},
      {"terminalCode", "string*"},
      {"productCode", "string"},
      {"label", "string"}
    ],
    update_terminal_provider: [
      {"rowVersion", "rowVersion*"},
      {"label", "string?"},
      {"status", "string"}
    ],
    change_terminal_device: [
      {"rowVersion", "rowVersion*"},
      {"deviceId", "string*"},
      {"reasonCode", "string*"}
    ],
    create_device: [
      {"vendorCode", "string*"},
      {"deviceModelId", "string*"},
      {"serialNumber", "string*"},
      {"displayName", "string"},
      {"externalRef", "string"},
      {"storeId", "string"},
      {"registerId", "string"},
      {"integrationChannel", "string*"},
      {"channelVariant", "string"},
      {"appMode", "string"}
    ],
    update_device: [
      {"rowVersion", "rowVersion*"},
      {"displayName", "string?"},
      {"externalRef", "string?"},
      {"integrationChannel", "string"},
      {"channelVariant", "string?"},
      {"appMode", "string?"}
    ],
    assign_device: [
      {"rowVersion", "rowVersion*"},
      {"storeId", "string*"},
      {"registerId", "string?"},
      {"reasonCode", "string*"}
    ],
    change_device_lifecycle: [
      {"rowVersion", "rowVersion*"},
      {"target", "string*"},
      {"reasonCode", "string*"}
    ],
    revoke_device_key: [{"rowVersion", "rowVersion*"}, {"reasonCode", "string*"}],
    revert_device_enrollment: [{"reasonCode", "string*"}],
    revoke_activation_code: [{"reasonCode", "string*"}],
    set_settlement_policy: [
      {"mode", "string*"},
      {"scheduleTime", "string"},
      {"timeZone", "string"},
      {"scheduleDays", "strings"},
      {"retryWindowMinutes", "int"},
      {"retryIntervalMinutes", "int"},
      {"offlineBehavior", "string"},
      {"overdueAlertHours", "int"},
      {"expectedRowVersion", "rowVersion"}
    ]
  }

  @page ~w(limit cursor)
  @entity_page @page ++ ~w(includeTotal)
  @report ~w(dateFrom dateTo deviceId storeId)
  @filters %{
    list_payments: @page ++ ~w(deviceId paymentStatus createdFrom createdTo merchantReference),
    list_transactions:
      @page ++
        ~w(deviceId storeId registerId paymentStatus createdFrom createdTo merchantReference amountFromMinor amountToMinor origin operation),
    list_ambiguous_payments: @page ++ ~w(deviceId paymentStatus),
    get_sales_summary: @report ++ ~w(groupBy),
    get_tax_summary: @report,
    list_settlements: @page ++ ~w(deviceId lineStatus createdFrom createdTo),
    list_settlement_runs: @entity_page ++ ~w(deviceId source runStatus createdFrom createdTo),
    list_device_models: ~w(vendorCode deviceType status),
    list_stores: @entity_page ++ ~w(status q),
    list_registers: @entity_page ++ ~w(status),
    list_terminals: @entity_page ++ ~w(status q),
    list_terminal_acquirers: @entity_page,
    list_terminal_providers: @entity_page,
    list_devices:
      @entity_page ++
        ~w(storeId registerId vendorCode deviceModelId deviceType lifecycleStatus ownershipStatus integrationChannel q),
    history: @page
  }

  @doc "Payment operations: `SALE`, `PREAUTH_OPEN`, `REFUND_UNMATCHED` start a payment; `VOID`, `REFUND`, `PREAUTH_CLOSE`, `PREAUTH_CANCEL` reverse one."
  @spec payment_operations() :: [String.t()]
  def payment_operations, do: @payment_operations

  @doc "Payment statuses the gateway sends today (`paymentStatus`)."
  @spec payment_statuses() :: [String.t()]
  def payment_statuses, do: @payment_statuses

  @doc "Reversal statuses the gateway sends today (`reversalStatus`)."
  @spec reversal_statuses() :: [String.t()]
  def reversal_statuses, do: @reversal_statuses

  @doc """
  5xx codes after which the gateway guarantees nothing was written (the payment
  did not start). Any other 5xx, and a request without an HTTP answer, leaves
  the outcome of a payment write unknown.
  """
  @spec not_started_codes() :: [String.t()]
  def not_started_codes, do: @not_started_codes

  @doc "Largest `limit` of a list call (100)."
  @spec max_limit() :: pos_integer()
  def max_limit, do: 100

  @doc "Largest `rowVersion` / `expectedRowVersion` (2147483647)."
  @spec row_version_max() :: pos_integer()
  def row_version_max, do: 2_147_483_647

  @doc "True for a valid `Idempotency-Key`: 8–200 printable ASCII characters, no space."
  @spec idempotency_key?(term()) :: boolean()
  def idempotency_key?(value), do: Lunixi.Guards.link_key?(value)

  @doc "Device selection of a payment: exactly one of `deviceId`, `vendorCode` + `serialNumber` or `externalRef`."
  @spec payment_target_fields() :: [String.t()]
  def payment_target_fields, do: @payment_target_fields

  @doc "Fields of a sale item (`items` of `create_payment`)."
  @spec sale_item_fields() :: [String.t()]
  def sale_item_fields, do: @sale_item_fields

  @doc "Fields of a refund item (`items` of a `REFUND` reversal)."
  @spec refund_item_fields() :: [String.t()]
  def refund_item_fields, do: @refund_item_fields

  @doc """
  Body fields of a request, in gateway order: `:create_payment`,
  `:create_reversal`, `:create_store`, `:update_store`, `:status_change`,
  `:create_register`, `:update_register`, `:create_terminal`,
  `:update_terminal`, `:add_terminal_acquirer`, `:update_terminal_acquirer`,
  `:add_terminal_provider`, `:update_terminal_provider`,
  `:change_terminal_device`, `:create_device`, `:update_device`,
  `:assign_device`, `:change_device_lifecycle`, `:revoke_device_key`,
  `:revert_device_enrollment`, `:revoke_activation_code`,
  `:set_settlement_policy`.
  """
  @spec request_fields(atom()) :: [String.t()]
  def request_fields(request), do: Enum.map(Map.fetch!(@request_specs, request), &elem(&1, 0))

  @doc "Request names accepted by `request_fields/1`."
  @spec requests() :: [atom()]
  def requests, do: Map.keys(@request_specs)

  @doc false
  def request_spec(request), do: Map.fetch!(@request_specs, request)

  @doc """
  Query parameters of a list or report call: `:list_payments`,
  `:list_transactions`, `:list_ambiguous_payments`, `:get_sales_summary`,
  `:get_tax_summary`, `:list_settlements`, `:list_settlement_runs`,
  `:list_device_models`, `:list_stores`, `:list_registers`, `:list_terminals`,
  `:list_terminal_acquirers`, `:list_terminal_providers`, `:list_devices` and
  `:history` (audit, link, assignment and key lists).
  """
  @spec filters(atom()) :: [String.t()]
  def filters(route), do: Map.fetch!(@filters, route)

  @doc "Routes accepted by `filters/1`."
  @spec filter_routes() :: [atom()]
  def filter_routes, do: Map.keys(@filters)
end
