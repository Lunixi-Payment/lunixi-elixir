defmodule Lunixi.PhysicalPosManagement do
  @moduledoc """
  Physical POS management: stores, registers, logical terminals with their
  bank rows, payment-provider rows and device links, devices with their
  identity keys, the end-of-day policy, the catalog and the overview
  (`/api/v1/physical-pos`).

  Reads need `physical_pos:view`, writes `physical_pos:manage`, device
  identity writes (key revocation, enrollment revert, activation-code
  revocation) `physical_pos:identity`; a TEST key can only read. Activation
  codes are issued in the panel only.

  Bodies and filters follow the rules of `Lunixi.PhysicalPos` (closed field
  and filter lists in `Lunixi.PhysicalPos.Values`, card data refused, checks
  before anything is sent). Updates and status changes take the `rowVersion`
  you last read (409 `physical_pos.version_conflict` when the record changed).
  Reason codes are closed sets checked by the gateway (400
  `physical_pos.input.reason_code_invalid`).

  Routes that require an `Idempotency-Key` take an optional `key`: nil sends a
  new UUID; a key you pass is sent exactly as given (8–200 printable ASCII
  characters, never trimmed). They return
  `{:ok, %Lunixi.PhysicalPos.WriteResult{}}` with the key sent. A key belongs
  to one operation: reusing it for another body or route is 409
  `physical_pos.idempotency_mismatch`.

  Lists return `{:ok, %Lunixi.PhysicalPos.Page{}}`; `total_count` is filled
  only with `includeTotal: true` on entity lists. Other reads and writes
  return the record (`{:ok, store}`) or the payload map.
  """

  alias Lunixi.PhysicalPos.{Page, Request, WriteResult}

  @type client :: GenServer.server()
  @type fields :: Lunixi.PhysicalPos.fields()
  @type error :: Lunixi.PhysicalPos.error()
  @type result :: {:ok, map() | list()} | {:error, error()}
  @type page :: {:ok, Page.t()} | {:error, error()}
  @type keyed :: {:ok, WriteResult.t()} | {:error, error()}

  @doc "Store, register, terminal and device counts (`GET /overview`)."
  @spec get_overview(client()) :: result()
  def get_overview(client),
    do: client |> Request.call(:get, "/overview") |> Request.record("overview")

  # ── Catalog ───────────────────────────────────────────────────────────────

  @doc "Device vendors (`GET /catalog/vendors`)."
  @spec list_vendors(client()) :: result()
  def list_vendors(client), do: client |> Request.call(:get, "/catalog/vendors") |> Request.data()

  @doc "Device models (`GET /catalog/device-models`). Filters: `vendorCode`, `deviceType`, `status`."
  @spec list_device_models(client(), fields()) :: result()
  def list_device_models(client, filters \\ []) do
    with {:ok, query} <- Request.query(filters, :list_device_models),
         do:
           client |> Request.call(:get, "/catalog/device-models", query: query) |> Request.data()
  end

  @doc "Banks a terminal row can belong to (`GET /catalog/acquirers`)."
  @spec list_acquirers(client()) :: result()
  def list_acquirers(client),
    do: client |> Request.call(:get, "/catalog/acquirers") |> Request.data()

  # ── Stores ────────────────────────────────────────────────────────────────

  @doc "Stores (`GET /stores`). Filters: `limit`, `cursor`, `includeTotal`, `status`, `q`."
  @spec list_stores(client(), fields()) :: page()
  def list_stores(client, filters \\ []), do: list(client, "/stores", filters, :list_stores)

  @doc "Every store of `list_stores/2` (a lazy `Stream`; a failed page raises its error)."
  @spec iterate_stores(client(), fields()) :: Enumerable.t()
  def iterate_stores(client, filters \\ []), do: Request.stream(&list_stores(client, &1), filters)

  @doc """
  Creates a store (`POST /stores`): `code`, `name` and optional `city`,
  `district`, `addressLine`, `timezone`, `externalRef`. `data` is
  `%{"store" => ...}`; `status_code` 201 new / 200 replay.
  """
  @spec create_store(client(), fields(), String.t() | nil) :: keyed()
  def create_store(client, request, key \\ nil),
    do: keyed(client, "/stores", request, :create_store, key)

  @doc "`%{\"store\", \"registerSummary\" => %{\"activeCount\", \"archivedCount\"}, \"assignedDeviceCount\"}` (`GET /stores/{storeId}`)."
  @spec get_store(client(), String.t()) :: result()
  def get_store(client, store_id),
    do: with_id(store_id, &(client |> Request.call(:get, "/stores/" <> &1) |> Request.data()))

  @doc "Changes a store (`PATCH /stores/{storeId}`): `rowVersion` and the fields to change; nil clears `city`, `district`, `addressLine`, `externalRef`."
  @spec update_store(client(), String.t(), fields()) :: result()
  def update_store(client, store_id, request),
    do:
      with_id(
        store_id,
        &record(client, :patch, "/stores/" <> &1, request, :update_store, "store")
      )

  @doc "Archives a store with its active registers (`POST /stores/{storeId}/archive`): `rowVersion`, `reasonCode`. `%{\"store\", \"archivedRegisterCount\"}`."
  @spec archive_store(client(), String.t(), fields()) :: result()
  def archive_store(client, store_id, request),
    do: with_id(store_id, &post(client, "/stores/" <> &1 <> "/archive", request, :status_change))

  @doc "Restores an archived store (`POST /stores/{storeId}/restore`): `rowVersion`, `reasonCode`."
  @spec restore_store(client(), String.t(), fields()) :: result()
  def restore_store(client, store_id, request),
    do:
      with_id(
        store_id,
        &record(client, :post, "/stores/" <> &1 <> "/restore", request, :status_change, "store")
      )

  @doc "The store's change history (`GET /stores/{storeId}/audit`). Filters: `limit`, `cursor`."
  @spec list_store_audit(client(), String.t(), fields()) :: page()
  def list_store_audit(client, store_id, filters \\ []),
    do: with_id(store_id, &list(client, "/stores/" <> &1 <> "/audit", filters, :history))

  @doc "Every entry of `list_store_audit/3` (a lazy `Stream`)."
  @spec iterate_store_audit(client(), String.t(), fields()) :: Enumerable.t()
  def iterate_store_audit(client, store_id, filters \\ []),
    do: Request.stream(&list_store_audit(client, store_id, &1), filters)

  # ── Registers ─────────────────────────────────────────────────────────────

  @doc "Registers of a store (`GET /stores/{storeId}/registers`). Filters: `limit`, `cursor`, `includeTotal`, `status`."
  @spec list_registers(client(), String.t(), fields()) :: page()
  def list_registers(client, store_id, filters \\ []),
    do:
      with_id(store_id, &list(client, "/stores/" <> &1 <> "/registers", filters, :list_registers))

  @doc "Every register of `list_registers/3` (a lazy `Stream`)."
  @spec iterate_registers(client(), String.t(), fields()) :: Enumerable.t()
  def iterate_registers(client, store_id, filters \\ []),
    do: Request.stream(&list_registers(client, store_id, &1), filters)

  @doc "Creates a register (`POST /stores/{storeId}/registers`): `code`, `name`. `data` is `%{\"register\" => ...}`."
  @spec create_register(client(), String.t(), fields(), String.t() | nil) :: keyed()
  def create_register(client, store_id, request, key \\ nil),
    do:
      with_id(
        store_id,
        &keyed(client, "/stores/" <> &1 <> "/registers", request, :create_register, key)
      )

  @doc "Renames a register (`PATCH /registers/{registerId}`): `rowVersion`, `name`."
  @spec update_register(client(), String.t(), fields()) :: result()
  def update_register(client, register_id, request),
    do:
      with_id(
        register_id,
        &record(client, :patch, "/registers/" <> &1, request, :update_register, "register")
      )

  @doc "Archives a register (`POST /registers/{registerId}/archive`): `rowVersion`, `reasonCode`."
  @spec archive_register(client(), String.t(), fields()) :: result()
  def archive_register(client, register_id, request),
    do: register_status(client, register_id, "/archive", request)

  @doc "Restores an archived register (`POST /registers/{registerId}/restore`): `rowVersion`, `reasonCode`."
  @spec restore_register(client(), String.t(), fields()) :: result()
  def restore_register(client, register_id, request),
    do: register_status(client, register_id, "/restore", request)

  @doc "The register's change history (`GET /registers/{registerId}/audit`). Filters: `limit`, `cursor`."
  @spec list_register_audit(client(), String.t(), fields()) :: page()
  def list_register_audit(client, register_id, filters \\ []),
    do: with_id(register_id, &list(client, "/registers/" <> &1 <> "/audit", filters, :history))

  @doc "Every entry of `list_register_audit/3` (a lazy `Stream`)."
  @spec iterate_register_audit(client(), String.t(), fields()) :: Enumerable.t()
  def iterate_register_audit(client, register_id, filters \\ []),
    do: Request.stream(&list_register_audit(client, register_id, &1), filters)

  # ── Logical terminals ─────────────────────────────────────────────────────

  @doc "Logical terminals (`GET /terminals`). Filters: `limit`, `cursor`, `includeTotal`, `status`, `q`."
  @spec list_terminals(client(), fields()) :: page()
  def list_terminals(client, filters \\ []),
    do: list(client, "/terminals", filters, :list_terminals)

  @doc "Every terminal of `list_terminals/2` (a lazy `Stream`)."
  @spec iterate_terminals(client(), fields()) :: Enumerable.t()
  def iterate_terminals(client, filters \\ []),
    do: Request.stream(&list_terminals(client, &1), filters)

  @doc """
  Creates a logical terminal (`POST /terminals`): `code`, `displayName` and
  optional `vendorCode`, `virtualSerial`, `vendorTerminalRef`. `data` is
  `%{"terminal" => ...}`.
  """
  @spec create_terminal(client(), fields(), String.t() | nil) :: keyed()
  def create_terminal(client, request, key \\ nil),
    do: keyed(client, "/terminals", request, :create_terminal, key)

  @doc "`%{\"terminal\", \"acquirers\" => %{\"items\", \"pageInfo\"}}` (`GET /terminals/{terminalId}`)."
  @spec get_terminal(client(), String.t()) :: result()
  def get_terminal(client, terminal_id),
    do:
      with_id(terminal_id, &(client |> Request.call(:get, "/terminals/" <> &1) |> Request.data()))

  @doc "Changes a terminal (`PATCH /terminals/{terminalId}`): `rowVersion`, `displayName`, `vendorCode`."
  @spec update_terminal(client(), String.t(), fields()) :: result()
  def update_terminal(client, terminal_id, request),
    do:
      with_id(
        terminal_id,
        &record(client, :patch, "/terminals/" <> &1, request, :update_terminal, "terminal")
      )

  @doc "Closes a terminal (`POST /terminals/{terminalId}/close`): `rowVersion`, `reasonCode`."
  @spec close_terminal(client(), String.t(), fields()) :: result()
  def close_terminal(client, terminal_id, request),
    do:
      with_id(
        terminal_id,
        &record(
          client,
          :post,
          "/terminals/" <> &1 <> "/close",
          request,
          :status_change,
          "terminal"
        )
      )

  @doc "Bank rows of a terminal (`GET /terminals/{terminalId}/acquirers`); a row's `id` is the payment's `terminalAcquirerId`. Filters: `limit`, `cursor`, `includeTotal`."
  @spec list_terminal_acquirers(client(), String.t(), fields()) :: page()
  def list_terminal_acquirers(client, terminal_id, filters \\ []),
    do:
      with_id(
        terminal_id,
        &list(client, "/terminals/" <> &1 <> "/acquirers", filters, :list_terminal_acquirers)
      )

  @doc "Every bank row of `list_terminal_acquirers/3` (a lazy `Stream`)."
  @spec iterate_terminal_acquirers(client(), String.t(), fields()) :: Enumerable.t()
  def iterate_terminal_acquirers(client, terminal_id, filters \\ []),
    do: Request.stream(&list_terminal_acquirers(client, terminal_id, &1), filters)

  @doc """
  Adds a bank row (`POST /terminals/{terminalId}/acquirers`):
  `vendorAcquirerRef`, `merchantNumber`, `terminalNumber`, `currencies` and an
  optional `label`. `data` is `%{"acquirer" => ...}`.
  """
  @spec add_terminal_acquirer(client(), String.t(), fields(), String.t() | nil) :: keyed()
  def add_terminal_acquirer(client, terminal_id, request, key \\ nil),
    do:
      with_id(
        terminal_id,
        &keyed(client, "/terminals/" <> &1 <> "/acquirers", request, :add_terminal_acquirer, key)
      )

  @doc "Changes a bank row (`PATCH /terminal-acquirers/{terminalAcquirerId}`): `rowVersion`, `label` (nil clears), `currencies`, `status`."
  @spec update_terminal_acquirer(client(), String.t(), fields()) :: result()
  def update_terminal_acquirer(client, terminal_acquirer_id, request),
    do:
      with_id(
        terminal_acquirer_id,
        &record(
          client,
          :patch,
          "/terminal-acquirers/" <> &1,
          request,
          :update_terminal_acquirer,
          "acquirer"
        )
      )

  @doc """
  Payment-provider rows of a terminal (`GET /terminals/{terminalId}/providers`),
  e.g. a meal card provider's merchant / terminal / product code. A row's `id`
  is the payment's `terminalProviderId`. Filters: `limit`, `cursor`,
  `includeTotal`.
  """
  @spec list_terminal_providers(client(), String.t(), fields()) :: page()
  def list_terminal_providers(client, terminal_id, filters \\ []),
    do:
      with_id(
        terminal_id,
        &list(client, "/terminals/" <> &1 <> "/providers", filters, :list_terminal_providers)
      )

  @doc "Every provider row of `list_terminal_providers/3` (a lazy `Stream`)."
  @spec iterate_terminal_providers(client(), String.t(), fields()) :: Enumerable.t()
  def iterate_terminal_providers(client, terminal_id, filters \\ []),
    do: Request.stream(&list_terminal_providers(client, terminal_id, &1), filters)

  @doc """
  Adds a provider row (`POST /terminals/{terminalId}/providers`):
  `vendorAccountId`, `merchantCode`, `terminalCode` and optional
  `productCode`, `label`; the provider comes from the vendor account. `data`
  is `%{"provider" => ...}`; `status_code` 201 new / 200 replay.
  """
  @spec add_terminal_provider(client(), String.t(), fields(), String.t() | nil) :: keyed()
  def add_terminal_provider(client, terminal_id, request, key \\ nil),
    do:
      with_id(
        terminal_id,
        &keyed(client, "/terminals/" <> &1 <> "/providers", request, :add_terminal_provider, key)
      )

  @doc "Changes a provider row (`PATCH /terminal-providers/{terminalProviderId}`): `rowVersion`, `label` (nil clears), `status` (`ACTIVE` or `DISABLED`)."
  @spec update_terminal_provider(client(), String.t(), fields()) :: result()
  def update_terminal_provider(client, terminal_provider_id, request),
    do:
      with_id(
        terminal_provider_id,
        &record(
          client,
          :patch,
          "/terminal-providers/" <> &1,
          request,
          :update_terminal_provider,
          "provider"
        )
      )

  @doc "Links the terminal to a device, closing the previous link (`POST /terminals/{terminalId}/device-link`): `rowVersion`, `deviceId`, `reasonCode`. `%{\"terminal\", \"link\"}`."
  @spec change_terminal_device(client(), String.t(), fields()) :: result()
  def change_terminal_device(client, terminal_id, request),
    do:
      with_id(
        terminal_id,
        &post(client, "/terminals/" <> &1 <> "/device-link", request, :change_terminal_device)
      )

  @doc "Closes the terminal's device link (`POST /terminals/{terminalId}/device-link/close`): `rowVersion`, `reasonCode`. `data` is `%{\"terminal\", \"link\"}` (`link` = the closed link or nil)."
  @spec close_terminal_device_link(client(), String.t(), fields(), String.t() | nil) :: keyed()
  def close_terminal_device_link(client, terminal_id, request, key \\ nil),
    do:
      with_id(
        terminal_id,
        &keyed(client, "/terminals/" <> &1 <> "/device-link/close", request, :status_change, key)
      )

  @doc "The terminal's device links (`GET /terminals/{terminalId}/links`). Filters: `limit`, `cursor`."
  @spec list_terminal_links(client(), String.t(), fields()) :: page()
  def list_terminal_links(client, terminal_id, filters \\ []),
    do: with_id(terminal_id, &list(client, "/terminals/" <> &1 <> "/links", filters, :history))

  @doc "Every link of `list_terminal_links/3` (a lazy `Stream`)."
  @spec iterate_terminal_links(client(), String.t(), fields()) :: Enumerable.t()
  def iterate_terminal_links(client, terminal_id, filters \\ []),
    do: Request.stream(&list_terminal_links(client, terminal_id, &1), filters)

  @doc "The terminal's change history (`GET /terminals/{terminalId}/audit`). Filters: `limit`, `cursor`."
  @spec list_terminal_audit(client(), String.t(), fields()) :: page()
  def list_terminal_audit(client, terminal_id, filters \\ []),
    do: with_id(terminal_id, &list(client, "/terminals/" <> &1 <> "/audit", filters, :history))

  @doc "Every entry of `list_terminal_audit/3` (a lazy `Stream`)."
  @spec iterate_terminal_audit(client(), String.t(), fields()) :: Enumerable.t()
  def iterate_terminal_audit(client, terminal_id, filters \\ []),
    do: Request.stream(&list_terminal_audit(client, terminal_id, &1), filters)

  # ── Devices ───────────────────────────────────────────────────────────────

  @doc """
  Devices (`GET /devices`). Filters: `limit`, `cursor`, `includeTotal`,
  `storeId`, `registerId`, `vendorCode`, `deviceModelId`, `deviceType`,
  `lifecycleStatus`, `ownershipStatus`, `integrationChannel`, `q`.
  """
  @spec list_devices(client(), fields()) :: page()
  def list_devices(client, filters \\ []), do: list(client, "/devices", filters, :list_devices)

  @doc "Every device of `list_devices/2` (a lazy `Stream`)."
  @spec iterate_devices(client(), fields()) :: Enumerable.t()
  def iterate_devices(client, filters \\ []),
    do: Request.stream(&list_devices(client, &1), filters)

  @doc """
  Registers a device (`POST /devices`): `vendorCode`, `deviceModelId`,
  `serialNumber`, `integrationChannel` and optional `displayName`,
  `externalRef`, `storeId`, `registerId`, `channelVariant`, `appMode`. `data`
  is `%{"device" => ...}`.
  """
  @spec create_device(client(), fields(), String.t() | nil) :: keyed()
  def create_device(client, request, key \\ nil),
    do: keyed(client, "/devices", request, :create_device, key)

  @doc "One device (`GET /devices/{deviceId}`)."
  @spec get_device(client(), String.t()) :: result()
  def get_device(client, device_id),
    do:
      with_id(
        device_id,
        &(client |> Request.call(:get, "/devices/" <> &1) |> Request.record("device"))
      )

  @doc "Changes a device (`PATCH /devices/{deviceId}`): `rowVersion` and `displayName`, `externalRef`, `integrationChannel`, `channelVariant`, `appMode` (nil clears the nullable ones)."
  @spec update_device(client(), String.t(), fields()) :: result()
  def update_device(client, device_id, request),
    do:
      with_id(
        device_id,
        &record(client, :patch, "/devices/" <> &1, request, :update_device, "device")
      )

  @doc "Assigns the device to a store and register (`POST /devices/{deviceId}/assignment`): `rowVersion`, `storeId`, `registerId`, `reasonCode`. `%{\"device\", \"assignment\", \"previousAssignmentId\"}`."
  @spec assign_device(client(), String.t(), fields()) :: result()
  def assign_device(client, device_id, request),
    do:
      with_id(
        device_id,
        &post(client, "/devices/" <> &1 <> "/assignment", request, :assign_device)
      )

  @doc "Moves the device to storage (`POST /devices/{deviceId}/assignment/close`): `rowVersion`, `reasonCode`. `data` is `%{\"device\", \"closedAssignment\"}`."
  @spec close_device_assignment(client(), String.t(), fields(), String.t() | nil) :: keyed()
  def close_device_assignment(client, device_id, request, key \\ nil),
    do:
      with_id(
        device_id,
        &keyed(client, "/devices/" <> &1 <> "/assignment/close", request, :status_change, key)
      )

  @doc "Changes the device lifecycle (`POST /devices/{deviceId}/lifecycle`): `rowVersion`, `target` (`ACTIVE`, `SUSPENDED` or `MAINTENANCE`), `reasonCode`."
  @spec change_device_lifecycle(client(), String.t(), fields()) :: result()
  def change_device_lifecycle(client, device_id, request),
    do:
      with_id(
        device_id,
        &record(
          client,
          :post,
          "/devices/" <> &1 <> "/lifecycle",
          request,
          :change_device_lifecycle,
          "device"
        )
      )

  @doc "Retires the device; retirement is final (`POST /devices/{deviceId}/retire`): `rowVersion`, `reasonCode`. `data` is `%{\"device\"}`."
  @spec retire_device(client(), String.t(), fields(), String.t() | nil) :: keyed()
  def retire_device(client, device_id, request, key \\ nil),
    do:
      with_id(
        device_id,
        &keyed(client, "/devices/" <> &1 <> "/retire", request, :status_change, key)
      )

  @doc "The device's assignments (`GET /devices/{deviceId}/assignments`). Filters: `limit`, `cursor`."
  @spec list_device_assignments(client(), String.t(), fields()) :: page()
  def list_device_assignments(client, device_id, filters \\ []),
    do: with_id(device_id, &list(client, "/devices/" <> &1 <> "/assignments", filters, :history))

  @doc "Every assignment of `list_device_assignments/3` (a lazy `Stream`)."
  @spec iterate_device_assignments(client(), String.t(), fields()) :: Enumerable.t()
  def iterate_device_assignments(client, device_id, filters \\ []),
    do: Request.stream(&list_device_assignments(client, device_id, &1), filters)

  @doc "The device's change history (`GET /devices/{deviceId}/audit`). Filters: `limit`, `cursor`."
  @spec list_device_audit(client(), String.t(), fields()) :: page()
  def list_device_audit(client, device_id, filters \\ []),
    do: with_id(device_id, &list(client, "/devices/" <> &1 <> "/audit", filters, :history))

  @doc "Every entry of `list_device_audit/3` (a lazy `Stream`)."
  @spec iterate_device_audit(client(), String.t(), fields()) :: Enumerable.t()
  def iterate_device_audit(client, device_id, filters \\ []),
    do: Request.stream(&list_device_audit(client, device_id, &1), filters)

  # ── Device identity (`physical_pos:identity` for writes) ─────────────────

  @doc """
  The device's identity keys, fingerprints only (`GET /devices/{deviceId}/keys`).
  Each key: `keyId`, `algorithm`, `keyStatus` (`ACTIVE`, `SUPERSEDED`,
  `REVOKED`), `enrolledVia` (`PAIRING`, `ACTIVATION_CODE`, `ROTATION`),
  `fingerprint`, `lineageRootKeyId`, `rotatedFromKeyId`, `activatedAt`,
  `supersededAt`, `revokedAt`, `revokeReason`, `rowVersion`. Filters:
  `limit`, `cursor`.
  """
  @spec list_device_keys(client(), String.t(), fields()) :: page()
  def list_device_keys(client, device_id, filters \\ []),
    do: with_id(device_id, &list(client, "/devices/" <> &1 <> "/keys", filters, :history))

  @doc "Every key of `list_device_keys/3` (a lazy `Stream`)."
  @spec iterate_device_keys(client(), String.t(), fields()) :: Enumerable.t()
  def iterate_device_keys(client, device_id, filters \\ []),
    do: Request.stream(&list_device_keys(client, device_id, &1), filters)

  @doc """
  Revokes a device key (`POST /devices/{deviceId}/keys/{keyId}/revoke`):
  `rowVersion` (the key's) and `reasonCode` (`DEVICE_LOST`, `DEVICE_STOLEN`,
  `KEY_COMPROMISED`, `DEVICE_REPLACED`, `MERCHANT_REQUEST` or `OTHER`).
  `%{"key", "lifecycleStatus", "replayed"}`.
  """
  @spec revoke_device_key(client(), String.t(), String.t(), fields()) :: result()
  def revoke_device_key(client, device_id, key_id, request),
    do: with_key(device_id, key_id, &post(client, &1 <> "/revoke", request, :revoke_device_key))

  @doc """
  Reverts an activation-code enrollment: revokes the key and suspends the
  device (`POST /devices/{deviceId}/keys/{keyId}/revert-enrollment`).
  `reasonCode`: `NOT_MY_DEVICE`, `SUSPECTED_PHISHING`, `WRONG_DEVICE` or
  `OTHER`. `%{"key", "lifecycleStatus", "replayed"}`.
  """
  @spec revert_device_enrollment(client(), String.t(), String.t(), fields()) :: result()
  def revert_device_enrollment(client, device_id, key_id, request),
    do:
      with_key(
        device_id,
        key_id,
        &post(client, &1 <> "/revert-enrollment", request, :revert_device_enrollment)
      )

  @doc """
  Revokes the device's open activation code
  (`POST /devices/{deviceId}/activation-code/revoke`). `reasonCode`:
  `MERCHANT_REVOKED`, `DEVICE_LOST`, `DEVICE_STOLEN` or `OTHER`.
  `%{"deviceId", "revokedAt", "revokeReason"}`.
  """
  @spec revoke_activation_code(client(), String.t(), fields()) :: result()
  def revoke_activation_code(client, device_id, request),
    do:
      with_id(
        device_id,
        &post(
          client,
          "/devices/" <> &1 <> "/activation-code/revoke",
          request,
          :revoke_activation_code
        )
      )

  # ── End-of-day policy (account → store → device) ──────────────────────────
  #
  # A level's policy replaces the level above it entirely.

  @doc "The account's end-of-day policy (`GET /settlement-policy`)."
  @spec get_account_settlement_policy(client()) :: result()
  def get_account_settlement_policy(client), do: policy(client, :get, "/settlement-policy")

  @doc """
  Sets the account's end-of-day policy (`PUT /settlement-policy`) with the
  full setting: `mode` (`MANUAL`, `SCHEDULED` or `DEVICE_AUTO`) and optional
  `scheduleTime`, `timeZone`, `scheduleDays`, `retryWindowMinutes`,
  `retryIntervalMinutes`, `offlineBehavior`, `overdueAlertHours`,
  `expectedRowVersion` (the policy's `rowVersion` you read; 409
  `physical_pos.version_conflict` when it changed; leave it out for last write
  wins). Returns the policy.
  """
  @spec set_account_settlement_policy(client(), fields()) :: result()
  def set_account_settlement_policy(client, request),
    do: set_policy(client, "/settlement-policy", request)

  @doc "Resets the account's policy to `MANUAL` (`DELETE /settlement-policy`); `expected_row_version` as in `set_account_settlement_policy/2`."
  @spec clear_account_settlement_policy(client(), pos_integer() | nil) :: result()
  def clear_account_settlement_policy(client, expected_row_version \\ nil),
    do: clear_policy(client, "/settlement-policy", expected_row_version)

  @doc "The store's own end-of-day policy (`GET /stores/{storeId}/settlement-policy`)."
  @spec get_store_settlement_policy(client(), String.t()) :: result()
  def get_store_settlement_policy(client, store_id),
    do: with_id(store_id, &policy(client, :get, store_policy(&1)))

  @doc "Sets the store's policy (`PUT /stores/{storeId}/settlement-policy`); fields as in `set_account_settlement_policy/2`."
  @spec set_store_settlement_policy(client(), String.t(), fields()) :: result()
  def set_store_settlement_policy(client, store_id, request),
    do: with_id(store_id, &set_policy(client, store_policy(&1), request))

  @doc "Removes the store's policy; the store then follows the account (`DELETE /stores/{storeId}/settlement-policy`)."
  @spec clear_store_settlement_policy(client(), String.t(), pos_integer() | nil) :: result()
  def clear_store_settlement_policy(client, store_id, expected_row_version \\ nil),
    do: with_id(store_id, &clear_policy(client, store_policy(&1), expected_row_version))

  @doc "The device's own end-of-day policy (`GET /devices/{deviceId}/settlement-policy`)."
  @spec get_device_settlement_policy(client(), String.t()) :: result()
  def get_device_settlement_policy(client, device_id),
    do: with_id(device_id, &policy(client, :get, device_policy(&1)))

  @doc "Sets the device's policy (`PUT /devices/{deviceId}/settlement-policy`); `DEVICE_AUTO` only on devices that report their end-of-day results."
  @spec set_device_settlement_policy(client(), String.t(), fields()) :: result()
  def set_device_settlement_policy(client, device_id, request),
    do: with_id(device_id, &set_policy(client, device_policy(&1), request))

  @doc "Removes the device's policy; the device then follows its store or the account (`DELETE /devices/{deviceId}/settlement-policy`)."
  @spec clear_device_settlement_policy(client(), String.t(), pos_integer() | nil) :: result()
  def clear_device_settlement_policy(client, device_id, expected_row_version \\ nil),
    do: with_id(device_id, &clear_policy(client, device_policy(&1), expected_row_version))

  @doc """
  The policy a device follows (`GET /devices/{deviceId}/settlement-policy/effective`):
  `%{"deviceId", "sourceScopeType" (ACCOUNT, STORE or DEVICE), "policy",
  "serverSettlementSupported", "deviceAutoSupported", "nextScheduledAt",
  "lastSettlementAt", "overdue", "scheduleWarning"}`.
  """
  @spec get_effective_settlement_policy(client(), String.t()) :: result()
  def get_effective_settlement_policy(client, device_id),
    do:
      with_id(
        device_id,
        &(client
          |> Request.call(:get, device_policy(&1) <> "/effective")
          |> Request.record("effective"))
      )

  # ── Helpers ───────────────────────────────────────────────────────────────

  defp with_id(id, fun) do
    with {:ok, id} <- Request.path_id(id), do: fun.(id)
  end

  defp with_key(device_id, key_id, fun) do
    with {:ok, device} <- Request.path_id(device_id),
         {:ok, key} <- Request.path_id(key_id),
         do: fun.("/devices/" <> device <> "/keys/" <> key)
  end

  defp list(client, path, filters, route) do
    with {:ok, query} <- Request.query(filters, route),
         do: client |> Request.call(:get, path, query: query) |> Request.page()
  end

  defp post(client, path, request, name) do
    with {:ok, body} <- Request.body(request, name),
         do: client |> Request.call(:post, path, body: body) |> Request.data()
  end

  defp record(client, method, path, request, name, record) do
    with {:ok, body} <- Request.body(request, name),
         do: client |> Request.call(method, path, body: body) |> Request.record(record)
  end

  defp keyed(client, path, request, name, key) do
    with {:ok, body} <- Request.body(request, name),
         {:ok, key} <- Request.idempotency_key(key) do
      client
      |> Request.call(:post, path, body: body, idempotency_key: key)
      |> Request.write_result(key)
    end
  end

  defp register_status(client, register_id, action, request),
    do:
      with_id(
        register_id,
        &record(client, :post, "/registers/" <> &1 <> action, request, :status_change, "register")
      )

  defp store_policy(id), do: "/stores/" <> id <> "/settlement-policy"
  defp device_policy(id), do: "/devices/" <> id <> "/settlement-policy"

  defp policy(client, method, path, opts \\ []),
    do: client |> Request.call(method, path, opts) |> Request.record("policy")

  defp set_policy(client, path, request) do
    with {:ok, body} <- Request.body(request, :set_settlement_policy),
         do: policy(client, :put, path, body: body)
  end

  defp clear_policy(client, path, expected_row_version) do
    with {:ok, query} <- Request.expected_row_version(expected_row_version),
         do: policy(client, :delete, path, query: query)
  end
end
