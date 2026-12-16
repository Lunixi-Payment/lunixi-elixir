<p align="center">
  <a href="https://lunixi.com"><picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/lunixi-logo-dark.svg">
    <img src=".github/assets/lunixi-logo.svg" alt="Lunixi" height="64">
  </picture></a>
</p>

# Lunixi Elixir SDK

**Version 1.0.1 uses canonical minor-unit strings for money.** This is a breaking change from 0.x; update request and response handling together. See [migration](MIGRATION-1.0.md).

Historical release record: Verified Hex.pm release: **0.1.1**. The published archive was downloaded and its checksum verified on 2026-11-01.

The source patch adds a concrete merchant-site presentation example. **Embedded checkout is the default**: load only the official Lunixi bundle and mount the existing form; methods and multi-card choices stay in the Lunixi panel. Optional hosted mode uses the backend `paymentPageUrl` after exact HTTPS `pay.lunixi.com/payment/` validation. Its token may differ from the embedded token. Missing URLs keep embedded available and hosted on hold/reconciliation with the original attempt/key. Never derive a URL from the browser token. Authorize the customer/order and native browser CSRF before rendering, send `Cache-Control: private, no-store`, preserve the merchant CSP nonce and keep tokens/HTML/redirect URLs out of logs. Generic response data preserves `paymentPageUrl` (every product now has a typed client).

[![CI](https://github.com/Lunixi-Payment/lunixi-elixir/actions/workflows/ci.yml/badge.svg)](https://github.com/Lunixi-Payment/lunixi-elixir/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

**[Documentation](https://docs.lunixi.com/sdks/elixir) · [Türkçe](docs/README.tr.md) · [Changelog](CHANGELOG.md) · [Security](SECURITY.md)**

Server-side Elixir SDK for Lunixi payments and merchant APIs. Uses OTP's vetted Ed25519/HMAC primitives and Req's verified TLS transport. Works with Phoenix, Plug, LiveView server processes and ordinary supervised OTP applications. Requires Elixir 1.20+ and Erlang/OTP 29+.

## Installation

Install the published [1.0.1 release](https://hex.pm/packages/lunixi/1.0.1): add the dependency to `deps/0`, then run `mix deps.get`:

```elixir
{:lunixi, "~> 1.0.1"}
```

For the optional native SQLite inbox, also add `{:exqlite, "~> 0.43.0"}` to your application dependencies. Exqlite provides a native SQLite driver; a C compiler is required if a precompiled NIF is unavailable. No database driver is required for payments, signing or webhook verification.

## Supervise one client per merchant key

```elixir
config = %Lunixi.Config{
  base_url: "https://api-gateway.lunixi.com",
  key_id: System.fetch_env!("LUNIXI_KEY_ID"),
  private_key: System.fetch_env!("LUNIXI_PRIVATE_KEY_PEM"),
  max_retries: 2
}

children = [{Lunixi.Client, name: MyApp.Lunixi, config: config}]
Supervisor.start_link(children, strategy: :one_for_one)
```

Register the Ed25519 public key in the dashboard; keep the private key on your server/secret manager. PKCS8 PEM, base64 PKCS8 DER, base64 32-byte seed and validated base64 64-byte keypair encodings are supported. The key selects TEST/LIVE; there is no environment flag. Never send private credentials to the browser.

Each supervised client owns exactly one merchant credential and token cache. Use distinct names or Registry entries for separate merchants. Token acquisition is lazy, coalesced and renewed before expiry. Signing/token refresh run in the client process; protected HTTP calls run concurrently in caller processes. A supervised restart discards the token and safely reacquires it. Access tokens are never persisted.

Config `Inspect`/JSON, response `Inspect`/JSON and OTP client status redact credentials/bodies; client crash status also redacts state/message fields. Raw maps, explicit response data and event raw accessors can contain sensitive information. Do not log them or expose process state/debugging to untrusted callers. BEAM immutable memory is garbage-collected; the SDK does not promise memory zeroization.

| Configuration | Default | Bounds / behavior |
|---|---|---|
| `timeout` | 30,000 ms | Positive, up to 120,000 ms; connect is at most 10 seconds |
| `max_retries` | 0 | 0–5; GET or caller-persisted key only |
| `max_response_bytes` | 8 MiB | Up to 32 MiB; streaming accumulation stops at this bound |
| `allow_insecure_localhost` | false | Explicit HTTP tests on localhost/literal loopback only |
| `additional_ca_certificates` | empty | Trusted DER CA certificates; verification stays enabled |

BaseURL is a trusted HTTPS origin without path, credentials or query. Redirects and Req automatic retries are disabled. Certificate and hostname verification remain enabled; caller-supplied transport options cannot disable them. Use an application-level deadline for an overall workflow containing authentication/retries. Client process unavailability returns a redacted error.

## Checkout: embedded by default, optional hosted mode

Read the order and basket from your server-side records. Persist the attempt key before the call and reuse the same key/body after an uncertain result.

```elixir
alias Lunixi.Payment.{Intent, BasketItem}

intent = %Intent{
  amount: "10050",
  currency: "TRY",
  order_id: "ORD-1001",
  callback_url: "https://merchant.example/payment/return",
  # Order details every payment requires (take them from your checkout, never a placeholder).
  # The buyer IP is optional on an intent: the Lunixi form takes it from the browser.
  buyer: %{
    "name" => "Ada", "surname" => "Yilmaz", "identityNumber" => "11111111111",
    "email" => "ada@example.com", "gsmNumber" => "+905350000000",
    "city" => "Istanbul", "country" => "Turkey", "zipCode" => "34000"
  },
  billing_address: %{
    "contactName" => "Ada Yilmaz", "address" => "Example Street 1",
    "city" => "Istanbul", "country" => "Turkey", "zipCode" => "34000"
  },
  basket_items: [
    %BasketItem{id: "line-1", name: "Gift card", category1: "Digital", item_type: "VIRTUAL", price: "10050"}
  ],
  # Optional: the form offers at most 3 installments for this order.
  enabled_installments: [1, 2, 3]
}

with {:ok, response} <- Lunixi.Payments.create_intent(MyApp.Lunixi, intent, persisted_attempt_key),
     %{"token" => token} when is_binary(token) and token != "" <- response.data do
  Lunixi.CheckoutHTML.render(token, nonce: server_generated_csp_nonce)
end
```

Authenticate the order's customer before returning the HTML/token and send `Cache-Control: no-store`. `CheckoutHTML` loads only `https://cdn.lunixi.com/lunixi-checkout.min.js`, mounts the existing Lunixi form, HTML-escapes token JSON and validates an optional CSP nonce. Serve the fragment within your merchant page; never construct custom script URLs or echo arbitrary returned HTML. The form handles enabled card/alternative methods. No default sample collects PAN/CVV.

Money is positive canonical minor-unit strings up to `9223372036854775807`: `10050` = 100.50 TRY. Basket `price` is the line total and must sum to intent `amount`. Removed root fields `price`, `paidPrice`, `autoCapture` fail locally, including through generic requests. Installment selection and fees belong to the form; `enabled_installments` only narrows the installment counts the form offers for this payment (`[1]` = single payment only). The form shows only the counts your panel settings, the card and the platform maximum also allow; `nil` means no restriction. Counts are integers 1–36, distinct and include 1, otherwise `create_intent` returns `{:error, %Lunixi.Error{code: "ENABLED_INSTALLMENTS"}}` before any request; the list is sent as `enabledInstallments` in ascending order. Buyer/address and documented insurance basket details are passed as public string-keyed gateway schemas. Optional `BasketItem.product_category` (sent as `productCategory`) is the Lunixi product category, used by payment methods with legal installment limits (e.g. shopping loan) and other platform features; `Lunixi.Payment.ProductCategory.all/0` lists the codes known to this version. `nil` omits the field and keeps today's behaviour; an unknown code is rejected by the API with HTTP 400. The dictionary only grows, so the field stays a string. `preauth`/`force_3d` preserve explicit boolean false. Method restrictions only narrow methods already enabled in the Lunixi panel.

Every payment body carries the order details (`Lunixi.Payment.OrderDetails`): `buyer` (`name`, `surname`, `identityNumber` — Turkish ID or passport number, `email` — ASCII, `gsmNumber`, `city`, `country`, `zipCode`, `ip` — the buyer's browser IP), `billingAddress` (`contactName`, `address`, `city`, `country`, `zipCode`) and at least one basket item (`id`, `name`, `category1`, `itemType`, `price`; the prices add up to the amount); a `PHYSICAL` item also needs `shippingAddress`. On `Intent` and the marketplace intents `ip` may be left out: the Lunixi form takes it from the buyer's browser. `create_intent`, `create_marketplace_intent`, `direct_method_payment`, `split`, `Lunixi.Marketplace` checkout intents and card charges, `store_card` (buyer and billing address only) and the wallet card top-up return `{:error, %Lunixi.Error{kind: :invalid, code: "ORDER_DETAILS_REQUIRED", fields: paths}}` naming the missing paths (`buyer.email`, `basketItems.0.category1`, `shippingAddress` …) before sending; `Lunixi.Payment.OrderDetails.missing/2` returns the same list. The gateway answers a missing field with 400 `payment.order.field_required` and an invalid one with `payment.order.field_invalid` (`OrderDetails.error_codes/0`, `OrderDetails.reasons/0`); the failing paths are in `Lunixi.Error.fields`.

A token, browser completion, HTTP success or `AUTHORIZED` status is **not proof of capture**. Fulfill only after authenticating the gateway result and matching stored merchant/order/payment ID, expected amount/currency and final capture/reconciliation state. Handle refund, void and dispute transitions separately.

## API coverage

| Module | Methods |
|---|---|
| `Lunixi.Payments` | `create_intent`, `get`, `list`, `methods` / `list_payment_methods`, `capture`, `capture_remaining`, `refund`, `refund_remaining`, `refund_to_wallet`, `refund_to_wallet_eligibility`, `void` |
| `Lunixi.Payments` payment methods | `direct_method_payment`, `confirm_payment_action`, `resend_payment_action` |
| `Lunixi.Payments` promissory notes | `get_promissory_notes`, `cancel_promissory_notes`, `download_promissory_note_document` |
| `Lunixi.Payments` bank transfer | `list_bank_transfer_exceptions`, `accept_bank_transfer_exception`, `mark_bank_transfer_exception_refunded` |
| `Lunixi.Payments` split | `split`, `get_split`, `list_splits`, `refund_split` |
| `Lunixi.Payments` cards and installments | `bin_info`, `installment_options`, `card_taxonomy`, `store_card`, `list_stored_cards`, `get_stored_card`, `deactivate_stored_card` |
| `Lunixi.Payments` marketplace and analytics | `create_marketplace_intent`, `failover_recovery_analytics`, `provider_credential_analytics` |
| `Lunixi.PaymentLinks` | `create`, `list`, `get`, `update`, `pause`, `resume`, `deactivate`, `action`, `send`, `qr`, `list_attempts`, `list_payments`, `create_image_upload`, `confirm_image_upload`, `upload_image` |
| `Lunixi.Reference` | `list_provinces`, `list_districts`, `list_neighborhoods` |
| `Lunixi.PhysicalPos` | `create_payment`, `create_reversal`, `cancel_payment`, `get_payment`, `list_payments`, `list_transactions`, `get_transaction`, `list_ambiguous_payments`, `get_sales_summary`, `get_tax_summary`, `list_settlements`, `start_settlement`, `list_settlement_runs`, `get_settlement_run`, `iterate_*`, `new_idempotency_key`, `parse_webhook_event` |
| `Lunixi.PhysicalPosManagement` | Stores, registers, terminals with bank and provider rows and device links, devices, device keys, activation codes, end-of-day policies, catalog and overview |
| `Lunixi.PhysicalPos.*` values | `Values`, `Events`, `CardData` |
| `Lunixi.Payment.*` values | `Method`, `ActionType`, `ProviderSelection`, `ProviderSelectionMode`, `PromissoryNote`, `BankTransfer`, `Events`, `PaymentLink` |
| `Lunixi.Wallet` | `ping`, `portal`; `Programs`, `EndUsers`, `Wallets`, `Deposits`, `Corporate`, `Fees`, `Transfers`, `Withdrawals`, `Operations`, `Topups`, `Payments`, `Qr`, `BulkPayouts`, `CustomerSessions`, `Portal` |
| `Lunixi.BankConnect` | `list_banks`, `list_connections`, `get_connection`, `list_accounts`, `get_account`, `request_sync`, `list_balances`, `list_transactions`, `get_transaction`, `iterate_*`; `Transfers` (`list_purposes`, `preview`, `create`, `list`, `get`), `TransferRecipients` (`list`, `create`, `update`, `delete`), `Fx` (`list_rates`, `create_quote`, `create_order`, `list_orders`, `get_order`), `PosAccounts` (`list_accounts`, `get_account`, `list_terminals`, `list_transactions`, `list_statement`, `get_day_summary`, `request_sync`) |
| `Lunixi.Sanction` | `screen_name`, `screen_wallet`, `screen_website`, `screen_account`, `screen_transaction`, `screen_public_procurement_ban`, `screen_adverse_media`, `evaluate_behavioral_alert`, `list_screening_history`, `register_monitoring`, `list_monitoring_alerts`, `list_monitored_entities`, `list_monitoring_matches`, `get_dataset_freshness`, `search_entities`, `get_entity_profile`, `get_entity_graph`, `get_indirect_exposure`, `get_ownership_aggregation`, `list_blacklist_entries`, `iterate_*`, `clear_screening?` |
| `Lunixi.Insurance` | `list_products`, `search_products`, `list_reference_values`, `create_quote`, `get_quote`, `create_order`, `list_orders`, `get_order`, `bind_payment`, `confirm_payment`, `issue_policy`, `cancel_order`, `refund_premium`, `create_lead`, `list_leads`, `get_lead`, `get_policy_document`, `get_policy_receipt`, `get_policy_certificate`, `get_reconciliation_summary`, `list_reconciliation_orders`, `export_reconciliation`, `iterate_*`, `consent_from_quote`, `premium_basket_item` |
| `Lunixi.Fraud` | `evaluate`, `record_event`, `record_batch`, `decisions`, `decision`, `latest_for_payment` |
| `Lunixi.Subscriptions` | `create`, `get`, `list`, `cancel`, `pause`, `resume`, `change_plan`, `audit_logs`, `active?`, `terminal?`, `portal_url`; `Plans`, `Customers`, `Cards`, `Invoices`, `Portal`, `Products`, `Features`, `Addons`, `Usage`; `Values`, `Events` |
| `Lunixi.Kyc` | `create_session`, `get_session`, `list_sessions`, `set_jurisdiction`, `set_primary_document`, `upload_document`, `timeline`, `submit`, `manual_review`, `evidence_request`, `merchant_policy`, `update_merchant_policy`, `rotate_webhook_secret`, `webhook_outbox`, `retry_webhook_event`, `erasure_requests`, `session_terminal?`, `assurance_rank`, `assurance_meets?`; `Values`, `Events` |
| `Lunixi.Identity` | `analyze_sync`, `analyze`, `account_links`, `get_session`, `related_sessions`, `timeline`, `top_sources`, `list_sessions`, `device_shared?`, `link_reasons` |
| `Lunixi.Identity.Agents`, `Lunixi.Identity.AgentMandates`, `Lunixi.Identity.AgentConfirmationKeys` | `verify`, `commit_reservation`, `release_reservation`, `create_reservation_confirmation_challenge`, `get_reservation_receipt`, `verify_confirmation_challenge`, `list_verifications`, `get_verification`, `get_policy`, `arguments_digest`, `content_digest`; `create`, `create_confirmation_challenge`, `get`, `list`, `list_reservations`, `revoke`; `register`, `list`, `revoke` |
| `Lunixi.Marketplace` | `create_checkout_intent`, `charge_marketplace_card`, `charge_marketplace_card2d`, `charge_marketplace_card3d`, sub-dealers (`create_dealer`, `bulk_create_dealers`, `list_dealers`, `get_dealer`, `update_dealer_status`, `onboarding_token`, `dealer_application`, `submit_dealer_application`, `set_dealer_terms`, `sign_dealer_contract`, `activate_dealer`, `record_dealer_kyc_result`), `payout_ledger`, `transactions`, `commission_rules`, `upsert_commission_rule`, `preview_commission_rule`, `resolve_commission`, `create_payout`, `mark_payout_paid`, `bulk_mark_payouts_paid`, `audit_log`, `verify_audit_log`, `onboarding_url` |
| `Lunixi.request` | Signed access to other documented `/api/v1/` merchant APIs |
| `Lunixi.Webhook` | Raw v2 verification, rotation, freshness and ID/type binding |
| `Lunixi.SqliteInbox` | Optional transactional durable replay processing |

```elixir
Lunixi.Payments.get(MyApp.Lunixi, payment_id)
Lunixi.Payments.refund(MyApp.Lunixi, payment_id, "2500", "Customer return", persisted_refund_key)
Lunixi.Payments.capture_remaining(MyApp.Lunixi, payment_id, persisted_capture_key)
Lunixi.Payments.refund_remaining(MyApp.Lunixi, payment_id, "Customer return", persisted_refund_key)
# Explicit nil amounts are invalid. void releases an authorization.
```

**Refund to wallet.** `Lunixi.Payments.refund_to_wallet(MyApp.Lunixi, payment_id, %{"amount" => "1500", "customerId" => "cust_10241"}, persisted_key)` refunds a captured LIVE payment to the buyer's wallet in your wallet program instead of the card (`POST /api/v1/payments/{id}/refund-to-wallet`, permission `payment:refund-to-wallet`, signed, key required as for `refund/5`). The request takes only `Lunixi.Payment.RefundToWallet.fields/0` (`amount`, `reason`, `programId`, `customerId`; atom keys and `:program_id` / `:customer_id` work too); leave `amount` out (or pass `%{}` / `nil`) to refund the remaining refundable amount, and no body is sent. `customerId` (your own id of the buyer) is a STRONG match; without it only the phone on the order is tried (WEAK). When no wallet user is found the refund goes to the card; marketplace / split payments are refused. The read-only `refund_to_wallet_eligibility(MyApp.Lunixi, payment_id, %{"customerId" => "cust_10241"})` (`POST …/refund-to-wallet/eligibility`, no key, `Lunixi.Payment.RefundToWallet.eligibility_fields/0`; an empty request sends `{}`) answers `data` `%{"eligible", "matchedBy", "matchStrength", "maskedTarget", "defaultDestination" => "CARD", "reason"}` (`Lunixi.Payment.RefundToWalletMatchedBy`, `RefundToWalletMatchStrength`, `RefundToWalletEligibilityReason`); nothing moves until `refund_to_wallet/4` is called. Other fields return `REFUND_TO_WALLET_FIELD` before sending (`REFUND_TO_WALLET_AMOUNT`, `REFUND_TO_WALLET_TEXT` for bad values). A payment paid with the wallet is refunded with `refund/5` and only in full (`Lunixi.Payment.RefundToWallet.wallet_partial_refund_unsupported/0`).

Split validates integer total/leg amounts, 1–5 legs and exact balance; the body carries only `Lunixi.Payment.Split.fields/0` (`SPLIT_FIELD`), the order details (`buyer`, `billingAddress`, `basketItems`, `shippingAddress` for a `PHYSICAL` item) included and required. A card leg carries no method block; a non-card leg carries only its own `mobileBilling`, `wallet` or `promissoryNote` block with a `providerCode` (a promissory-note leg uses `noteCount`); meal card, open banking, shopping loan and bank transfer cannot be legs (`SPLIT_LEG_BLOCK`). Other method-specific schema validation stays in the gateway. `list_splits/2` takes `status` and `currency` (a value or a list), `createdFrom`, `createdTo`, `orderId`, `ownerRef`, `limit` (1–100) and `after`. Pending split states can return a response with HTTP 400 and must remain unpaid. Compensation, partial refunds and reconciliation-required states need explicit handling.

### Payment methods

`list_payment_methods/2` (same as `methods/2`) lists the methods open for the account, each with its `blockName`, `providerSelection`, `providerSelectionMode` and providers with their `inputFields`. Always read the provider code from this list. `QR` is sent as `QR_CODE`; a value that is not an upper-case method code fails locally with `PAYMENT_METHOD`.

`direct_method_payment/3` starts a payment with any method from your server. Build the body with `Lunixi.Payment.DirectMethodPayment` (or pass a raw string-keyed map, checked with the same rules). The idempotency key is required. Only the chosen method's block is sent; card fields (`card`, `installment`, `installmentQuoteToken`, `force3D`) belong to `CARD` only; block fields follow the shape limits of `Lunixi.Payment.MethodFields`; a shopping loan needs 1–100 basket items. The order details are required (`with_buyer/2`, `with_billing_address/2`, `with_basket_items/2`, `with_shipping_address/2` for a `PHYSICAL` item).

```elixir
alias Lunixi.Payment.{DirectMethodPayment, Method}

request =
  DirectMethodPayment.new("10000", "TRY", "order-1001")
  |> DirectMethodPayment.with_method_fields(Method.mobile_billing(), provider_code, %{
    "gsmNumber" => "+905321234567"
  })

{:ok, response} = Lunixi.Payments.direct_method_payment(MyApp.Lunixi, request, persisted_key)
```

When `data.action` is present (`Lunixi.Payment.ActionType`), complete it with `confirm_payment_action(client, payment_id, action_id, %{"otp" => "123456"})` (`otp`, `consentAccepted` and/or `fields` only) or request a new code with `resend_payment_action/3`.

### Promissory notes

Give the plan with `with_promissory_note_schedule/2` (1–24 rows `%{"amount" => ..., "dueDate" => "YYYY-MM-DD"}` in date order, adding up to `amount`) or `with_promissory_note_count/2` (1–24), never both. `get_promissory_notes/2` lists the notes, `cancel_promissory_notes/4` cancels all open notes or the given serial numbers, and `download_promissory_note_document/3` returns the printable PDF in `response.bytes` (`locale` `"tr-TR"` or `"en-GB"`). Note events are in `Lunixi.Payment.Events` (`promissory_note_paid/0`, …).

### Bank transfer

A bank transfer payment carries only the buyer's bank: `with_method_fields("BANK_TRANSFER", nil, %{"bankCode" => "0062"})`; a provider code is refused locally. `Lunixi.Payment.BankTransfer.other_banks_code/0` (`"9999"`) is the "Other banks" option. The `DISPLAY` action holds the transfer instruction to show the buyer:

```elixir
case Lunixi.Payment.BankTransfer.instruction(response) do
  %Lunixi.Payment.BankTransfer.Instruction{} = instruction -> show_transfer(instruction)
  nil -> :no_transfer_instruction
end
```

The transfer is matched to the payment by the payment code in its description. Late, short and excess transfers are exceptions: `list_bank_transfer_exceptions(client, environment: "LIVE", status: "PENDING_DECISION", limit: 50)`, then `accept_bank_transfer_exception/2` or `mark_bank_transfer_exception_refunded/2` with the exception UUID. The `payment.bank_transfer.*` events (`Lunixi.Payment.Events`) do not change the payment status; fulfill only on an authenticated `payment.captured`.

### Cards, installments and stored cards

`bin_info/2` reads card, bank and installment eligibility of a 6/8-digit BIN or a card number prefix (6–19 digits, otherwise `BIN_OR_PAN` locally). `installment_options/2` returns the installment table; with `installment` above 1 and a BIN it also returns the `quoteToken` for `DirectMethodPayment.with_installment/3`. `enabled_installments` follows the same rule as the checkout intent and is sent in ascending order:

```elixir
alias Lunixi.Payment.{InstallmentOptions, StoreCard}

{:ok, table} =
  Lunixi.Payments.installment_options(MyApp.Lunixi, %InstallmentOptions{
    amount: "150000",
    currency: "TRY",
    bin_or_pan: "45431100",
    enabled_installments: [1, 3, 6]
  })

{:ok, stored} =
  Lunixi.Payments.store_card(
    MyApp.Lunixi,
    %StoreCard{
      card: card_fields,
      card_user_key: buyer_card_key,
      callback_url: callback_url,
      buyer: buyer,
      billing_address: billing_address
    },
    persisted_key
  )
```

`store_card/3` requires the card holder's buyer and billing address (no basket) and, like `deactivate_stored_card/3`, an idempotency key; `list_stored_cards/2` and `get_stored_card/2` read the buyer's cards. Card numbers never appear in `inspect/1` output or in an error. `card_taxonomy/1` returns the brand, family and bank reference lists.

### Marketplace and analytics

`create_marketplace_intent/3` takes the intent fields (order details included) plus `sellers` (`%{"subDealerId" => ..., "amountMinor" => "6000"}`) and an optional `multiSellerPolicy`. The sellers' `amountMinor` values must add up to `amount` (`MARKETPLACE_TOTAL` locally); the idempotency key is required. `failover_recovery_analytics/2` and `provider_credential_analytics/3` send their filters as given (`from`, `to`, `range`, …).

### Payment links

`Lunixi.PaymentLinks` manages links with string-keyed bodies (`Lunixi.Payment.PaymentLink.spec_fields/0`); value sets, minor-unit amount strings, nested objects and `checkout.enabledInstallments` are checked before any request. `create/3` and `send/5` require an idempotency key (8–200 printable characters); `update/5` takes the link's current `rowVersion` and cannot change `usage`, `amountMode` or `currency`. `buyerFields` values are `REQUIRED` only (`PaymentLink.buyer_field_requirements/0`): the link page always asks all five buyer fields, as payment providers require them.

```elixir
{:ok, link} =
  Lunixi.PaymentLinks.create(
    MyApp.Lunixi,
    %{
      "usage" => "SINGLE_USE",
      "amountMode" => "FIXED",
      "currency" => "TRY",
      "title" => "Invoice 1001",
      "amountMinor" => "150000"
    },
    persisted_key
  )

{:ok, page} = Lunixi.PaymentLinks.list(MyApp.Lunixi, state: ["ACTIVE", "PAUSED"], limit: 20)
{:ok, qr} = Lunixi.PaymentLinks.qr(MyApp.Lunixi, link.data["id"], format: "png", size: 512)
```

List paging is in `response.page_info` (`hasMore`, `nextCursor`). `qr/3` returns the image in `response.bytes`. A link image is uploaded in three steps, or in one call with `upload_image/4`:

```elixir
{:ok, image} = Lunixi.PaymentLinks.upload_image(MyApp.Lunixi, "cover.png", "image/png", bytes)
image.data["assetId"] # use as "imageAssetId"
```

The image PUT goes straight to the storage host behind the presigned URL with only the returned `uploadHeaders`; it never carries the access token or the request signature. A failed PUT is not retried and returns the storage status and code (for example `AccessDenied` after the URL expired); call `upload_image/4` again.

### Physical POS

`Lunixi.PhysicalPos` starts payments on your card terminals and reads transactions, reports and end-of-day results; `Lunixi.PhysicalPosManagement` manages stores, registers, terminals, devices and end-of-day policies. Bodies and filters use the gateway's camelCase names (string or atom keys); money is a minor-unit string, counts are integers. The field and filter lists are closed (`Lunixi.PhysicalPos.Values`) and checked before any request. Card data is never sent: the card is read on the device, and a card-looking field or card number returns `Lunixi.PhysicalPos.CardDataRejectedError` locally.

A payment write is asynchronous: 202 means accepted, not paid. Store the idempotency key with your order first; it is required for `create_payment/3` and `create_reversal/4` and is sent exactly as given (8–200 printable characters):

```elixir
key = Lunixi.PhysicalPos.new_idempotency_key()
:ok = save_pos_key(order, key)

request = %{
  "operation" => "SALE",
  "target" => %{"deviceId" => device_id},
  "amountMinor" => "4500",
  "currency" => "TRY",
  "merchantReference" => order.reference,
  "allowDuplicateReference" => false
}

case Lunixi.PhysicalPos.create_payment(MyApp.Lunixi, request, key) do
  {:ok, %Lunixi.PhysicalPos.PaymentWriteResult{payment: payment, replayed: replayed}} ->
    {:accepted, payment, replayed}

  {:error, %Lunixi.PhysicalPos.OutcomeUnknownError{}} ->
    # The payment may exist: call again later with the SAME key and body.
    :retry_with_same_key
end
```

Payment writes make their own `1 + max_retries` attempts with the same key and body. No answer, a 2xx without a payment or a 5xx that does not say "not started" ends in `OutcomeUnknownError`; never use a new key for that payment. `RateLimitError` carries `retry_after`; `VoidAfterSettlementError` means the payment is in an end-of-day, so return it with a `REFUND`. Lists return `%Lunixi.PhysicalPos.Page{items, has_more, next_cursor, total_count}`; the `iterate_*` functions stream every page. Management writes that need a key take an optional one (a new UUID when nil) and return `%Lunixi.PhysicalPos.WriteResult{}` with the key sent.

`Lunixi.PhysicalPos.parse_webhook_event(raw, headers, secrets: [secret])` verifies the signature first, then reads a `physical_pos.*` event (`Lunixi.PhysicalPos.Events`): `category`, `history_seq` (nil for end-of-day events), `original`, `cashier` (nil without a cashier session) and `device_sale`.

### Wallet, bank connect, sanction and insurance

These modules follow one pattern. Bodies and filters are maps or keyword lists with the gateway's camelCase names; money is a minor-unit string. Wallet, sanction and bank transfer / FX calls go through a single route table each (`Lunixi.Wallet.Values.routes/0`, `Lunixi.Sanction.Values.routes/0`, `Lunixi.BankConnect.Values.transfer_routes/0`, the same tables as the other Lunixi SDKs), so an unknown field, a missing field, a value outside its set or a missing idempotency key returns `{:error, %Lunixi.Error{kind: :invalid}}` before any request. Lists return `%Lunixi.Page{items, has_more, next_cursor, total_count, data}`; the `iterate*` functions stream every page.

```elixir
transfer = %{
  endUserId: end_user_id,
  sourceWalletAccountId: account_id,
  destinationWalletNo: wallet_no,
  amount: "12550",
  currency: "TRY"
}

{:ok, fee} = Lunixi.Wallet.Transfers.quote_w2w(MyApp.Lunixi, transfer)
transfer = Map.put(transfer, :feeQuoteToken, fee["feeQuoteToken"])
{:ok, started} = Lunixi.Wallet.Transfers.initiate_w2w(MyApp.Lunixi, transfer, stored_key)

{:ok, _} =
  Lunixi.Wallet.Transfers.complete_w2w(MyApp.Lunixi, started["operationId"], %{
    endUserId: end_user_id,
    integrityHash: started["integrityHash"],
    nonce: started["nonce"]
  }, stored_complete_key)
```

Wallet writes that move money or create records require a stable key (1–128 printable characters). Bank transfers and exchange orders send a new UUID v4 when you pass no key, and retry a network error or 5xx with the same key; pass your own payout id to retry across processes. A transfer whose outcome is unknown stays `SUBMITTED` with `outcomeUnknown: true`: do not send it again with a new key.

#### Wallet basket

`Lunixi.Wallet.Payments.request/3` and `collect/3` require `basketItems`: what the buyer pays for, line by line. `Lunixi.Wallet.Qr.create/3` requires it on a `MERCHANT_DYNAMIC` QR (kept with the QR and copied to the payment) and refuses it on the other QR types. An item carries the card basket item fields (`Lunixi.Wallet.Values.basket_item_required/0`: `id`, `name`, `price`, `category1`, `itemType`) and the optional ones (`basket_item_optional/0`: `category2`, `productCategory`, `quantity`, `unit` (`basket_units/0`), `unitPrice`, `discountAmount`, `vatRate`, `vatAmount`, `sku`, `barcode`, `description`, `imageUrl`, `productUrl`). `price` is the line total in minor units, and the prices add up to `amount`; shipping is an item too. With `unitPrice`, `price` = `unitPrice` × `quantity` − `discountAmount`. At most 200 items. `orderDescription` (at most 140 characters) is the order title the buyer sees.

```elixir
{:ok, requested} =
  Lunixi.Wallet.Payments.request(MyApp.Lunixi, %{
    buyerWalletNo: buyer_wallet_no,
    amount: "9900",
    currency: "TRY",
    paymentPurpose: "ORDER",
    orderRef: order_ref,
    orderDescription: "2 items — Coffee, Shipping",
    basketItems: [
      %{id: "COFFEE-250", name: "Filter Coffee 250 g", price: "8900", category1: "Food", itemType: "PHYSICAL", quantity: "2", unitPrice: "4450"},
      %{id: "SHIPPING", name: "Shipping", price: "1000", category1: "Shipping", itemType: "VIRTUAL", unit: "SERVICE"}
    ]
  }, "wallet-pay-" <> order_ref)
```

The gateway answers a basket error with 400 and books nothing (`basket_error_codes/0`: `WALLET_BASKET_REQUIRED`, `WALLET_BASKET_INVALID`, `WALLET_BASKET_TOTAL_MISMATCH`, `WALLET_BASKET_TOO_LARGE`). `Payments.get/2` and `Operations.get/2` return the basket on `operation`: `basketItems` (each with `lineNo`), `orderDescription`, `basketItemCount`, `basketDigest` (all `nil` without a basket); lists carry `orderDescription` and `basketItemCount`. The `wallet.payment.*` webhooks carry the basket; above 32 KB only the summary with `basketTruncated: true`.

#### Wallet fee rules

Fee rules: quote with the customer (`endUserId`, and `rail` / `recipientType` / `merchantEndUserId` when the rule depends on them) and show the fee with its reason: `appliedRuleName` (the name you gave the rule in the panel, customer-facing), `resultKind` and the remaining free allowance (`allowance`: `unit`, `period`, `limit`, `remaining`). Send the quote's `feeQuoteToken` back when starting the operation: if the fee changed before the customer confirmed (a rule or schedule changed, the allowance was used, or the token is older than 10 minutes), the gateway refuses the start (400 `WALLET_VALIDATION` "… re-quote required", or `WALLET_INTEGRITY_INVALID` for an altered token) and no money moves. Quote again, show the new fee and ask the customer to confirm again with a new key; never retry silently. Operations carry `initiationChannel`, `feeRuleName` and `feeResultKind`. `Lunixi.Error` still carries no gateway message: the SDK reads it only to set `reason: "fee_requote_required"` for this refusal, and `Lunixi.Wallet.Values.fee_requote_required?/1` checks both codes. A 422 `WALLET_BULK_INSUFFICIENT_FUNDS` keeps its amounts in `details`.

Card spending quote (`operationType` `CARD_AUTH`): send the optional `merchantCode` (the merchant's 4-digit category code), `spendRegion` (`DOMESTIC`, `INTERNATIONAL`) and `cardEntryMode` (`CONTACTLESS`, `CHIP`, `ECOMMERCE`, `OTHER`) to get the fee a real card spend would be charged. A field you leave out counts as not provided with the spend: a fee rule that looks at it does not apply. With any other `operationType` the gateway refuses these fields (400 `WALLET_VALIDATION`). Values: `Lunixi.Wallet.Values.fee_spend_regions/0`, `fee_card_entry_modes/0`.

Card top-up quote (`operationType` `TOPUP_CARD`): the card is charged the amount, and the fee and its tax come out of the money added to the wallet. When fee + tax is not less than the amount the quote carries `amountTooLow: true`, and starting that top-up is refused before the card is charged (422 `WALLET_TOPUP_AMOUNT_TOO_LOW`, `Lunixi.Wallet.Values.fee_error_codes().topup_amount_too_low`): ask the customer for a higher amount. `amountTooLow` is `false` for every other movement; a gateway that does not send it yet means `false`.

```elixir
alias Lunixi.Wallet.{Fees, Transfers}

{:ok, quote} =
  Fees.quote(MyApp.Lunixi, %{
    programId: program_id,
    operationType: "W2IBAN_WITHDRAW",
    currency: "TRY",
    amount: "50000",
    endUserId: end_user_id,
    rail: "FAST"
  })

# show feeAmount + taxTotal, appliedRuleName, allowance
case Transfers.initiate_w2_iban(MyApp.Lunixi, Map.put(iban_transfer, :feeQuoteToken, quote["feeQuoteToken"]), init_key) do
  {:error, error} = refused ->
    if Lunixi.Wallet.Values.fee_requote_required?(error),
      # the fee changed: quote again, show the new fee, ask again (new key)
      do: :requote,
      else: refused

  other ->
    other
end

# what a card spend would cost (card spending only)
{:ok, card_quote} =
  Fees.quote(MyApp.Lunixi, %{
    programId: program_id,
    operationType: "CARD_AUTH",
    currency: "TRY",
    amount: "50000",
    endUserId: end_user_id,
    merchantCode: "5411",
    spendRegion: "INTERNATIONAL",
    cardEntryMode: "CONTACTLESS"
  })
```


### Wallet customer session and portal

An end user created with `customerContact: %{"email" => ...}` (requires `externalCustomerId` and `accountType: "PERSONAL"`; the address is pinned for good) can open a merchant-vouched customer session with `Lunixi.Wallet.CustomerSessions` (permission `wallet:customer-session:create`; a missing permission is 403 `auth.permission.forbidden`). The code goes to the pinned contact over the channel the platform picks: there is no channel parameter.

```elixir
alias Lunixi.Wallet.{CustomerSessions, Portal}

target = %{"programId" => program_id, "externalCustomerId" => customer_id, "clientInstanceId" => installation_id}

{:ok, started} =
  CustomerSessions.start(MyApp.Lunixi, Map.merge(target, %{"clientLabel" => "Mağaza: example.com", "locale" => "tr"}),
    login_key, end_user_ip: remote_ip)

{:ok, tokens} =
  CustomerSessions.complete(MyApp.Lunixi, Map.merge(target, %{"challengeId" => started["challengeId"], "code" => code}))

{:ok, portal} = Portal.new(MyApp.Lunixi, "#{program_id}:#{customer_id}", {MyApp.WalletTokenStore, []}, end_user_ip: remote_ip)
{:ok, _} = Portal.save_session(portal, tokens)
{:ok, balances} = Portal.get_balances(portal)
```

`start/4` requires a key; `resend/4` and `complete/4` send one only when given; `refresh/3` and `revoke/3` take none (`revoke` is a signed `DELETE` with the target in the query). All five calls are sent once (no automatic retry after a 5xx or a network error) and none answers a 401 by sending again; `end_user_ip:` is sent as `X-Lunixi-End-User-Ip`. Fields are checked before sending (`Lunixi.Wallet.Values.customer_session_rules/0`): a refused value is `WALLET_VALUE` naming the field in `Lunixi.Error.fields`, never its value.

`Lunixi.Wallet.Portal` calls `/api/portal/v1/wallet/me/*` and `/api/portal/v1/wallet/auth/email-change` (`Lunixi.Wallet.PortalValues.routes/0`) with `Authorization: Bearer <accessToken>` and the signature of the same key; the merchant token is never sent. Bodies are taken whole and checked against the table: an unknown field, or a key on a route that takes none, is an `:invalid` error. The wallet e-mail change runs `start_email_change/3` (wallet password, a key of 16–64 `[A-Za-z0-9_-]`) → `verify_current_email_change/4` → `complete_email_change/4`; its `reauthRequired: true` answer deletes the stored session (sign in again). Implement `Lunixi.Wallet.CustomerTokenStore` (`get/2`, `set/3`, `delete/2`, and `with_lock/3` when several nodes share the store; encrypt the records yourself); `Lunixi.Wallet.InMemoryCustomerTokenStore` is for tests and single nodes. The access token is refreshed 30 s (`refresh_skew_seconds`) before it expires or after a 401 `AUTH_CUSTOMER_SESSION_INVALID`, one refresh at a time per customer for every portal of the same client; a 409 `AUTH_REFRESH_IN_PROGRESS` waits for the other process instead of sending the refresh token again. Error kinds: `:wallet_customer_session_expired` and `:wallet_customer_refresh_reused` (`session_ended: true`: the record is deleted, start a new session), `:wallet_customer_session_binding` (signed with another key; the record is kept), `:wallet_customer_session_not_issued` (start again), `:wallet_customer_revoke_incomplete` (send the same revoke again). Codes: `Lunixi.Wallet.Values.customer_session_error_codes/0`.

Sanction screening returns matches, not verdicts. `Lunixi.Sanction.clear_screening?/1` is true only when nothing was found and, where coverage is reported, `coverageStatus` is `COMPLETE`; a screening that could not run is an error, never an empty result.

Country risk: name screening also takes `nationality`, `residenceCountry` (a person) and `registrationCountry` (an organization), ISO 3166-1 alpha-2, compared only with the country risk lists and never read by name matching. The answer's `jurisdictionRisk` holds `ruleVersion`, `status` (`ASSESSED`, `NO_COUNTRY`, `UNAVAILABLE`), `subjectCountries`, `matches`, `lists`, `effect` (`REVIEW`, `INFO`, `NONE`) and `decisionRaised`. A country on the FATF call-for-action list (`FATF_CALL_FOR_ACTION`) turns an `allow` into a `review` (`REVIEW_HIGH_RISK_JURISDICTION`); the FATF increased-monitoring list (`FATF_INCREASED_MONITORING`) and the EU high-risk third countries (`EU_HIGH_RISK_THIRD_COUNTRIES`) are information only; a country never blocks. A field that does not apply to the subject type, or an invalid code, is refused with 400 `sanction.screen_name.failed` (`details.issues[].code`: `FIELD_NOT_APPLICABLE_FOR_SUBJECT_TYPE`, `NATIONALITY_INVALID`, `RESIDENCE_COUNTRY_INVALID`, `REGISTRATION_COUNTRY_INVALID`). Bulk rows and column mapping take the same three fields.

```elixir
{:ok, result} =
  Lunixi.Sanction.screen_name(MyApp.Lunixi, %{name: "Customer Name", subjectType: "person", nationality: "TR"})

# result["jurisdictionRisk"]: nil on older screenings; effect "REVIEW" | "INFO" | "NONE"
{:ok, site} = Lunixi.Sanction.screen_website(MyApp.Lunixi, %{website: "https://www.example.com/path"},
    idempotency_key: "site-check-cust-42"
  )
# site["domain"], site["hits"] (matchType in Lunixi.Sanction.Values.website_match_types/0), site["decision"]
```

Website screening compares the host in canonical form with the websites on the lists: the listed host itself (`EXACT_HOST`) or a subdomain of it (`PARENT_DOMAIN`). The decision is `review` or `allow`, never a block. Webhook `sanction.monitoring.jurisdiction_risk_found`: a monitored subject's country entered the FATF call-for-action list.

The name, wallet, website, account, transaction and public procurement ban screenings take an optional idempotency key, sent as the `Idempotency-Key` header (8–120 printable ASCII characters without spaces; otherwise 400 `sanction.idempotency_key.invalid`); without one no header is sent. A bulk result row read one by one may carry `jurisdictionRisk[]` (`field`, `country`, `listCode`, `listName`, `effect`, `listDate`); the row list does not.

Insurance orders, payment confirmation, policy issue, cancel, premium refund and leads require a key (8–200 printable ASCII characters); a quote takes its basket from `paymentIntentId` or `context.items`, never both. `consent_from_quote/2` builds the order consent and `premium_basket_item/2` the premium line of a payment that collects it. Policy files come back as PDF bytes in `Lunixi.Response.bytes`; the reconciliation export is `%Lunixi.Insurance.ReconciliationExport{truncated, next_cursor, aborted}`.

Webhook data readers take an event verified with `Lunixi.Webhook.verify/3` and return only the delivered fields: `Lunixi.BankConnect.Events.transaction_received/1`, `Lunixi.BankConnect.TransferEvents.data/1` (`bank_transfer.*`, not the `payment.bank_transfer.*` payment events), `Lunixi.BankConnect.PosEvents.data/1` (`bank_pos.day_closed`), `Lunixi.Insurance.Events.order_data/1` and `lead_data/1`.

### Subscriptions, KYC, identity and marketplace

These modules call one route table each (`Lunixi.Subscriptions.Values.routes/0`, `Lunixi.Kyc.Values.routes/0`, `Lunixi.Identity.Values.routes/0`, `Lunixi.Marketplace.Values.routes/0`, the same tables as the other Lunixi SDKs). A route lists its body fields or takes a free map the gateway validates, its filters and its `Idempotency-Key` rule; an unknown field or filter, a missing field, a value outside its set or a key the route does not take returns `{:error, %Lunixi.Error{kind: :invalid}}` before any request (`SUBSCRIPTION_FIELD`, `KYC_FILTER`, `MARKETPLACE_VALUE`, `IDEMPOTENCY_KEY_NOT_ACCEPTED` …). Subscription and marketplace amounts are minor-unit strings in bodies, filters and answers (`"0"` is a free plan). Lists return `%Lunixi.Page{}`; on the subscription, plan, customer, card, invoice and audit-log lists send `next_cursor` back as `pageToken`.

```elixir
# Renewals take the buyer from this record: identity and billing details are required.
{:ok, customer} =
  Lunixi.Subscriptions.Customers.upsert(MyApp.Lunixi, %{
    externalId: user.id,
    name: user.first_name,
    surname: user.last_name,
    email: user.email,
    gsmNumber: user.phone,
    identityNumber: user.identity_number,
    billingAddress: user.billing.address,
    billingCity: user.billing.city,
    billingCountry: user.billing.country,
    billingZipCode: user.billing.zip_code
  })

{:ok, subscription} =
  Lunixi.Subscriptions.create(
    MyApp.Lunixi,
    %{customerId: customer["id"], planId: plan_id, paymentCardId: card_id},
    stored_subscription_key
  )

Lunixi.Subscriptions.active?(subscription)
{:ok, _} = Lunixi.Subscriptions.cancel(MyApp.Lunixi, subscription["id"], atPeriodEnd: true)
```

`Customers.upsert/3` requires `name`, `surname`, `email`, `gsmNumber`, `identityNumber`, `billingAddress`, `billingCity`, `billingCountry` and `billingZipCode` (`billingContactName` and the shipping fields are optional; `phone`, `locale` and `metadata` are not accepted); the gateway answers a missing or invalid field with `Lunixi.Subscriptions.Values.customer_error_codes/0`. Creating a subscription requires a stable key, sent in the header and the body; plan, customer, card, plan-change and charge-retry writes and KYC sessions accept one (1–255 printable characters). Cards are added from the checkout SDK's `paymentMethodToken`; a card number field is refused. `Lunixi.Subscriptions.Portal.create_sdk_session/4` returns the four values the browser portal SDK needs, and `Lunixi.Subscriptions.portal_url/2` the hosted portal URL of a link.

`Lunixi.Kyc.create_session/3` takes `person` or `company` (sent as `customer` with its `customerType`) and `metadata` (sent as `evidenceContextJson`); `list_sessions/2` accepts only `limit` and `cursor`. The `kyc.*` webhook (`Lunixi.Kyc.Events`) is the authority for the result; `Lunixi.Kyc.assurance_meets?/2` compares assurance levels. `Lunixi.Identity` returns device and account-linking signals for a `traceId`, not a verdict; `Lunixi.Identity.device_shared?/2` flags a device used by several accounts. `analyze_sync/2` / `analyze/2` send a replay-protection `requestNonce` (1-200 characters); the SDK generates one per call when you give none (the server refuses a synchronous analysis without it, `identity.analysis.nonce_required`). A repeated attempt of the same call carries the same nonce and gets the stored result; a nonce reused with a different body is refused (`identity.analysis.nonce_reuse`).

**Agent verification** (`Lunixi.Identity.Agents`, API key only). When an AI agent calls your API or MCP tool without a browser, forward the HTTP message signature exactly as it reached your server and get evidence back, not a decision; your own rule decides and no payment is started:

```elixir
{:ok, evidence} =
  Lunixi.Identity.Agents.verify(client, %{
    agentProof: %{
      httpSignature: %{
        signature: signature_header,
        signatureInput: signature_input_header,
        signatureAgent: signature_agent_header,
        method: "POST",
        authority: "shop.example.com",
        path: "/mcp"
      }
    },
    surface: "mcp",
    idempotencyKey: "order-7f3a-0001",
    mandateId: mandate_id,
    amount: "12500",
    currency: "TRY",
    subjectRef: "customer-42",
    consume: true
  })

# evidence["agent"]["classification"]: "verified_agent", "verification_failed", "none", ...
```

An agent that cannot be verified is an answer (`verification_failed` or `none`), not an error. Only HTTP message signatures are accepted: `agentProof.botTrust` returns `IDENTITY_AGENT_PROOF_TYPE_UNSUPPORTED` before sending; a missing `agentProof` is sent as `{}`. The idempotency key goes in the body (8–128 of `A-Z a-z 0-9 . _ : -`), not in a header: the same key returns the first answer (`replayed: true`) and never debits a mandate twice; the same key with another request is 409 `identity.agent_verify.idempotency_conflict`. `mandateId` needs `amount`; `amount` and `currency` go together; amounts are canonical minor-unit text. `proof.token` is present only when `proof.verifiable` is true.

**Agent mandates** (`Lunixi.Identity.AgentMandates`) record what a user allowed an agent to do: `create(client, %{subject: %{type: "account", id: ...}, agent: %{issuerId: ...}, limits: %{perTransactionMax: "50000", totalMax: "200000", currency: "TRY"}, validUntil: ~U[2027-01-08 00:00:00Z]})`, `get(client, mandate_id)`, `list(client, limit: 20, status: "active")` (`%Lunixi.Page{}`, newest first; send `next_cursor` back as `cursor`) and `revoke(client, mandate_id, reason: "user_request")`. `perTransactionMax` cannot exceed `totalMax`. A mandate that is not found (or another merchant's) is `{:error, %Lunixi.Error{kind: :api, status: 404, code: "identity.agent_mandate.not_found"}}` (the gateway answers HTTP 404). Requests are checked before sending; `Lunixi.Error.fields` names the field, never its value. Values: `Lunixi.Identity.Values` (`agent_surfaces/0`, `agent_product_contexts/0`, `agent_classifications/0`, `agent_error_codes/0` …).

**Action scope and two-step reservation.** A mandate can list the actions an agent may take (`actions`, each with its own limits and a `requiresConfirmation` flag), the tools (`tools`), the host (`audience`), limits per time window (`velocity`) and a confirmation threshold (`confirmationAbove`, minor-unit text; `"0"` is valid). Action codes of catalog version 2 (`Lunixi.Identity.Values.agent_action_catalog_version/0`) are in `Lunixi.Identity.Values.agent_actions/0` (`transfer.fast`, `account.transactions_read`, …); an unknown `<family>.<type>` code or `custom:<name>` is accepted too. Mandates without these fields behave as before. With `reserve: true`, `verify/2` holds the amount (or count) instead of debiting it; confirm the hold once your tool succeeded, give it back when it failed:

```elixir
args = %{amount: "12500", currency: "TRY", iban: "TR000000000000000000000001"}
# "sha256:..."; integers only: pass amounts and decimals as strings
{:ok, digest} = Lunixi.Identity.Agents.arguments_digest(args)

{:ok, evidence} =
  Lunixi.Identity.Agents.verify(client, %{
    agentProof: %{httpSignature: forwarded_signature},
    surface: "mcp",
    idempotencyKey: "transfer-42-verify",
    mandateId: mandate_id,
    amount: "12500",
    currency: "TRY",
    subjectRef: "customer-42",
    action: "transfer.fast",
    argumentsDigest: digest,
    reserve: true,
    reserveTtlSeconds: 120
  })

case evidence["mandateReservation"] do
  %{"performed" => true, "reservationId" => reservation_id} ->
    case run_transfer(args) do
      :ok ->
        Lunixi.Identity.Agents.commit_reservation(client, reservation_id,
          amount: "12500",
          argumentsDigest: digest,
          idempotencyKey: "transfer-42-commit"
        )

      {:error, _} ->
        Lunixi.Identity.Agents.release_reservation(client, reservation_id,
          idempotencyKey: "transfer-42-release"
        )
    end

  _not_held ->
    # outcome / skippedReason say why; your own rule decides
    :skip
end
```

`reserve` and `consume` cannot both be true; `reserveTtlSeconds` (10–900, default 300) only with `reserve`. A hold that is neither committed nor released is given back when it expires. `amount` is not needed with `mandateId` when `action` is given (actions that move no money); `context` also takes `accountRef`, `lookbackDays`, `instrumentRef` and `institutionRef` for actions limited by data scope or an allow-list. Commit needs the same amount and digest as the hold; a hold that was not committed or released is `{:ok, %{"applied" => false, "outcome" => ...}}` (`Lunixi.Identity.Values.agent_reservation_outcomes/0`), not an error. A reservation that is not found is `{:error, %Lunixi.Error{kind: :api, status: 404, code: "identity.agent_mandate.reservation_not_found"}}`. The mandate is evidence: it does not start or stop a payment.

**Integrity.** `integrity: %{requireBodyBound: true}` on create makes the mandate refuse a call whose agent signature does not cover the request body (send `contentDigest` and `bodyDigest`, see below): nothing is debited or held and the reason is `body_not_bound`. `requireBodyBound` on an action overrides it for that action type. The mandate answer shows `integrity` and `actions[].requireBodyBound` when set.

**User confirmation with a passkey.** A mandate (or an action of it, or an amount above `confirmationAbove`) can ask for the user's own confirmation. The user confirms with a passkey on your domain; Lunixi verifies the assertion against the public key you registered:

```elixir
# Once per passkey: after your own registration ceremony, register its public key (JWK).
{:ok, _key} =
  Lunixi.Identity.AgentConfirmationKeys.register(client, %{
    subject: %{type: "account", id: "customer-42"},
    credentialId: credential_id,
    publicKey: %{kty: "EC", crv: "P-256", x: x, y: y},
    algorithm: "ES256",
    rpId: "shop.example.com"
  })

alias Lunixi.Identity.Agents
# 1. verify/2 with reserve: true held the amount (reservation_id = its reservationId)

# 2. The user confirms the held amount: get a single-use challenge (5 minutes), derived from
#    this transaction. The recipient is masked by you (at most 6 digits) and not stored.
{:ok, challenge} =
  Agents.create_reservation_confirmation_challenge(client, reservation_id,
    recipientDisplay: "TR** **** **** **** **** **26"
  )

# Never prompt for a challenge that is not bound to its context, or not to your transaction.
true = Agents.verify_confirmation_challenge(challenge)
%{"reservationId" => ^reservation_id, "amount" => "12500"} = challenge["context"]

# ... your page first shows challenge["statement"] exactly as returned (action, amount,
# currency, recipient, agentPublisher); only when the user accepts it does it run the passkey
# prompt with challenge["challenge"] (navigator.credentials.get) and post the assertion back,
# base64url as the browser returned it.
{:ok, %{"userConfirmed" => true}} =
  Agents.confirm_reservation(client, reservation_id,
    idempotencyKey: "transfer-42-confirm",
    confirmation: %{
      type: "webauthn",
      challengeId: challenge["challengeId"],
      credentialId: assertion.credential_id,
      clientDataJSON: assertion.client_data_json,
      authenticatorData: assertion.authenticator_data,
      signature: assertion.signature
    }
  )

# 3. Your tool runs; 4. commit without an assertion, or release on failure (the amount comes back).
case run_transfer(args) do
  :ok ->
    # The binding fields are optional; each is compared with the confirmed hold only when given.
    Agents.commit_reservation(client, reservation_id,
      amount: "12500",
      argumentsDigest: digest,
      idempotencyKey: "transfer-42-commit",
      currency: "TRY",
      action: "transfer.fast",
      recipientRef: "payee-001",
      agentKeyId: "agent-key-2026-01"
    )

    # 5. The receipt stored at commit.
    {:ok, _receipt} = Agents.get_reservation_receipt(client, reservation_id)

  {:error, _} ->
    Agents.release_reservation(client, reservation_id, idempotencyKey: "transfer-42-release")
end
```

The reservation challenge is derived: `challenge` = base64url(SHA-256(`serverNonce` bytes ‖ `contextDigest` bytes)) and `contextDigest` = SHA-256 of the canonical JSON of `context` (mandate, reservation, action, amount, currency, recipient hash when the hold has one, arguments digest, agent publisher, agent key, expiry). `Agents.verify_confirmation_challenge/1` recomputes both and compares them in constant time; a context whose `typ` is not `agent_confirmation_context`, whose `v` is not 1 or with a member that is not a string or null does not verify, and `contextDigest` may be left out. It does not check that the context is your transaction, so compare `context` with your own record. `Agents.confirmation_context_digest/1` and `Agents.derive_confirmation_challenge/2` compute the two values on their own. Show `statement` (`action`, `amount`, `currency`, `recipient` when you sent one, `agentPublisher`) to the user before the passkey prompt, exactly as returned. A `recipientDisplay` is sent as given (the server trims it). One that is longer than 128 characters, blank, carries a control character or more than 6 digits is `{:error, %Lunixi.Error{kind: :invalid, code: "IDENTITY_VALUE", fields: ["recipientDisplay"]}}` before sending (never the value).

Commit binding: `currency`, `action`, `recipientRef` (hashed by the server, never stored) and `agentKeyId` (the `keyid` of the agent call that runs the tool) are checked only when given. A mismatch is `{:ok, %{"applied" => false, "outcome" => "currency_mismatch" | "action_mismatch" | "recipient_mismatch" | "agent_key_mismatch"}}`; the hold stays open.

Receipt: `Agents.get_reservation_receipt/2` returns the receipt stored at commit: `receipt` (the agent verification with `verificationId`, `bodyBound` and the signature digest; the hold; the user's confirmation with the credential hash, challenge, context and statement digests; the commit time), `receiptDigest` (SHA-256 of its canonical JSON), `signingAlg`, `verifiable`, and `receiptJws` / `signingKid` only when `verifiable` (asymmetric signature). After the customer's data was erased `receipt` is `nil` and `subjectErasedAt` is set. A hold without a receipt (not committed) is an `:api` error with status 404 and code `identity.agent_mandate.receipt_not_found`.

`confirm_reservation/3` verifies the assertion and records it on the hold; the hold stays `reserved` until you commit or release it (or it expires). Outcomes: `confirmed`, `confirmation_invalid` (with `confirmationReason`; the hold stays open), `reservation_expired`, `reservation_committed`, `reservation_released`; a hold that is already confirmed answers `confirmed` with `"applied" => false`. Every step answer (commit, confirm, release) carries `userConfirmed`. `commit_reservation/3` also takes `confirmation` directly, for a one-call commit. A mandate is confirmed the same way: `Lunixi.Identity.AgentMandates.create_confirmation_challenge(client, request)` with the create request you are about to send (its `confirmation` is not sent), then `create(client, Map.put(request, :confirmation, ...))` with exactly the same request; an assertion that is not accepted creates no mandate (`:api` error, 400, `identity.agent_mandate.confirmation_invalid`, `details.reason`). Without `confirmation`, a commit of a hold that needs it answers `outcome: "confirmation_required"` and the hold stays open; a one-step debit (`consume: true`) is refused with `confirmation_required`. `confirmationReason` of `confirmation_invalid` is one of `Lunixi.Identity.Values.agent_confirmation_reason_codes/0`. The SDK checks the shape and sizes of the assertion only. `AgentConfirmationKeys.list(client, subject: ..., status: "active")` (the customer id travels in the body) and `revoke(client, key_id)` manage the keys; a key never carries the public key or the raw credential id. `AgentMandates.list_reservations(client, mandate_id, status: "reserved")` lists the holds of a mandate. A mandate carries `userConfirmation` (`method`, `confirmed`, `confirmedAt`, `credentialIdHash`); after the customer's data was erased `subject.hash` is `nil` and `subjectErasedAt` is set. A mandate is granted to the publisher's agent (`agent.issuerId`); `agent.actorId` is not accepted on create (`IDENTITY_AGENT_ACTOR_NOT_SUPPORTED`; the server refuses it). Mandates created earlier with an actor still show `agent.actorId` and refuse a call that does not present that actor (`agent_mismatch`).

**Request body, policy recommendation and verification records.** When the agent's signature covers its request body, send the agent's `Content-Digest` header and your own digest of the body you received; `bodyBound` in the answer tells whether the body is the one the agent signed:

```elixir
{:ok, body_digest} = Lunixi.Identity.Agents.content_digest(raw_body) # exactly as received, before decoding

{:ok, evidence} =
  Lunixi.Identity.Agents.verify(client, %{
    agentProof: %{
      httpSignature:
        Map.merge(forwarded_signature, %{contentDigest: content_digest_header, bodyDigest: body_digest})
    },
    surface: "api",
    idempotencyKey: "order-42-verify"
  })

# evidence["bodyBound"]: signature verified, covers content-digest, and the digests match
case evidence["recommendation"] do # only when you chose an agent policy in the panel
  %{"decision" => "deny"} -> refuse_call()
  _ -> :ok
end
```

`content_digest/1` returns `{:ok, "sha-256=:<base64>:"}` over the body bytes; the raw body is never sent. `recommendation` (`decision`: `allow`, `deny`, `require_confirmation`; `reasonCodes`; `policy`; `policyVersion`; with the `observe` policy also `wouldDecide`) is advice about the agent's call: it never starts or stops a payment and is not a fraud decision; your own rule still decides. A hold made by the same call stays held even when the decision is `deny`: release it yourself. `Agents.get_policy(client)` returns the policy you chose (`policy` is `nil` when none). `Agents.list_verifications(client, classification: ..., mandateId: ..., action: ..., recommendation: ..., createdFrom: ..., createdTo: ...)` and `Agents.get_verification(client, verification_id)` read the durable record of every verification; a record that is not found is `{:error, %Lunixi.Error{kind: :api, status: 404, code: "identity.agent_verification.not_found"}}`.

**Agent sessions.** An agent can log in with the user's mandate instead of the user's password. `open_session/2` verifies the agent's signature, debits one `auth.login` from the mandate and opens a short-lived session bound to the mandate, the customer and the agent (publisher and signing key). On each later call, `introspect_session/2` (or `verify/2` with `sessionToken`) tells whether the session is still valid and whether the calling agent is the one that opened it. Lunixi only records the session and reports its state: whether to let the agent in is your decision, and your own site session is not touched.

```elixir
alias Lunixi.Identity.Agents

# Login: the agent signed its login request to your server.
{:ok, %{"session" => session}} =
  Agents.open_session(client, %{
    agentProof: %{httpSignature: login_signature},
    surface: "mcp",
    mandateId: mandate_id,
    subjectRef: "customer-42",
    idempotencyKey: "login-42-0001",
    ttlSeconds: 900,
    idleTimeoutSeconds: 300,
    context: %{toolName: "login"}
  })

# Gate on session["opened"], not on HTTP 200.
case session do
  %{"opened" => true, "tokenReturned" => true, "id" => id, "token" => token} ->
    # The token is returned once. Keep it on your server (encrypted at rest), never in a URL or a log.
    :ok = MyApp.AgentSessions.save("customer-42", id, token)

  %{"opened" => true} ->
    # A replay of the same idempotencyKey: no token; use the one from the first answer.
    :ok

  %{"opened" => false, "reason" => reason} ->
    refuse_login(reason)
end

# Each later agent call: the agent presents the token; check it with the signature of this call.
{:ok, %{"session" => state}} =
  Agents.introspect_session(client, %{
    sessionToken: presented_token,
    agentProof: %{httpSignature: call_signature}
  })

case state do
  %{"status" => "active", "binding" => "matched"} -> :ok
  # ended, expired, not_found, or another agent presented the token
  _ -> refuse_call()
end

# Logout.
{:ok, _} = Agents.end_session(client, session["id"], endReason: "logout")
```

The mandate must be created with action catalog version 2 or later and allow `auth.login` (`Lunixi.Identity.Values.agent_actions/0`: `auth.login`, `auth.token_refresh`, `auth.logout`, `auth.signup`, `auth.password_reset`, `auth.session_list`; nature `access`); a mandate created earlier answers `"opened" => false` with `catalog_version_unsupported`, a mandate with 10 open sessions `session_limit`. A replay with the same `idempotencyKey` returns the same session id with `"tokenReturned" => false` and no `token` (`"replayed" => true`). `ttlSeconds` is 60–86400 (default 900, never past the mandate's `validUntil`); `idleTimeoutSeconds` is 60–3600 and is renewed on every valid use. `verify/2` with `sessionToken` answers `session` (`status`, `binding`) and does not debit or hold when the session is not active (`session_not_active`) or the calling agent did not open it (`session_binding_mismatch`); with an agent policy these are also recommendation reason codes. `Agents.list_verifications(client, sessionId: id)` filters the records, and each record carries `sessionId`. `introspect_session/2` answers `not_found` for an unknown token and for another merchant's token alike; `binding` (`Lunixi.Identity.Values.agent_session_bindings/0`) is present only when you sent `agentProof`. `Agents.refresh_session(client, session_id, idempotencyKey: ..., ttlSeconds: ...)` extends an active session (the token does not change; the mandate must allow `auth.token_refresh`); `"refreshed" => false` is an answer with a `reason`. `Agents.end_session(client, session_id)` is idempotent (`"ended" => false` when already over); `endReason` is `logout` (default) or `ended_by_merchant`. Revoking the mandate or erasing the customer ends its sessions at once. `Lunixi.Identity.AgentMandates.list_sessions(client, mandate_id, status: "active")` lists the sessions of a mandate (never the token). A bad token is `IDENTITY_VALUE` with `fields: ["sessionToken"]`: the token never appears in an error or a URL; the answer of `open_session/2` is a plain map that holds it: do not log it.

**One customer's mandates.** `Lunixi.Identity.AgentMandates.search(client, subjectRef: ..., status: ..., issuerId: ..., limit: ..., cursor: ...)` lists every mandate one customer granted (delegated mandates of the same customer included), newest first, as `%Lunixi.Page{}` like `list/2`. The customer id travels in the request body, never in a URL, and Lunixi does not store it; `subjectRef` is checked like `revoke_all/2`. For the next page send the same request with `cursor: page.next_cursor` while `page.has_more`.

```elixir
{:ok, page} = Lunixi.Identity.AgentMandates.search(client, subjectRef: "customer-42", status: "active", limit: 50)
Enum.each(page.items, fn mandate -> IO.puts(mandate["id"]) end)
```

**Emergency stop and bulk revoke.** The emergency stop suspends every agent operation of your account at once; bulk revoke withdraws every mandate of one customer or of one agent publisher.

```elixir
alias Lunixi.Identity.{AgentMandates, Agents}

# Stop: no agent debit, hold, confirmation, commit, session opening or refresh until you resume.
{:ok, _} = Agents.set_emergency_stop(client, suspended: true, reason: "suspected agent abuse")

# Revoke every mandate of one customer (or issuerId: every mandate granted to one publisher), 500 per call.
revoke_all = fn revoke_all ->
  case AgentMandates.revoke_all(client, subjectRef: "customer-42", reason: "customer_request") do
    {:ok, %{"hasMore" => true}} -> revoke_all.(revoke_all) # the same request again while hasMore is true
    other -> other
  end
end

{:ok, _} = revoke_all.(revoke_all)

# Resume.
{:ok, _} = Agents.set_emergency_stop(client, suspended: false)
```

While the stop is on, a debit or hold answers `agent_operations_suspended` (mandate outcome, `mandateConsumption.skippedReason`), commit and confirm answer the outcome `agent_operations_suspended` with the hold left open, and opening or refreshing a session is refused with the same reason. `verify/2` still returns evidence about who the agent is; with an agent policy the recommendation is `deny` with `agent_operations_suspended`. Ending sessions, revoking mandates and releasing holds keep working. `reason` is required when turning the stop on (`IDENTITY_REQUIRED` with `fields: ["reason"]`; at most 256 characters; a blank reason is not sent when turning the stop off); setting the current state again changes nothing (`"changed" => false`). `Agents.get_emergency_stop(client)` answers who changed it, when and why, with recent changes; policy history entries written by the stop carry `"change" => "emergency_stop"`. `revoke_all/2` takes exactly one of `subjectRef` and `issuerId` (refused before sending otherwise); each mandate is revoked like `revoke/3`: its open holds are released (`releaseReason` `mandate_revoked`), its sessions end and its delegated mandates are revoked too, at most `Lunixi.Identity.Values.agent_revoke_all_batch_limit/0` (500) per call.

**Delegation chains.** A mandate created with `delegation: %{allowed: true, maxDepth: 2}` lets its agent hand a narrower mandate to another publisher's agent. You create the delegated mandate on behalf of the delegating agent, forwarding that agent's signature:

```elixir
{:ok, child} =
  AgentMandates.create_delegation(client, parent_mandate_id, %{
    subject: %{type: "account", id: "customer-42"},
    agent: %{issuerId: "partner-agent.example"}, # the publisher receiving the delegation
    limits: %{perTransactionMax: "10000", totalMax: "50000", currency: "TRY"},
    validUntil: "2027-01-15T00:00:00Z",
    agentProof: %{httpSignature: delegating_agent_signature}, # verified like verify/2, replay-protected
    idempotencyKey: "deleg-42-0001"
  })

# child: "parentMandateId", "rootMandateId", "depth", "delegatedByIssuerId", "replayed"
```

The delegated mandate must fit inside its parent: same customer and currency, scope a subset, every limit at most the parent's, validity inside the parent's, depth at most `delegation.maxDepth` (1–3; the root is depth 0). Constraints you leave out (count, lists, tools, actions, windows, confirmation threshold, body rule) are inherited from the parent by the server; the money limits follow the same rule as a create (left out only for catalog actions alone). Every use of the delegated mandate also counts against every ancestor; a refusal anywhere in the chain carries `refusedByMandateId` (and reasons `parent_not_active`, `issuer_inactive`). A refusal is an `:api` error 400 `identity.agent_mandate.delegation_refused` with `details.field` and `details.reason` (`Lunixi.Identity.Values.agent_delegation_refusal_reasons/0`); a delegated mandate takes no passkey `confirmation`. `AgentMandates.get_chain(client, mandate_id)` answers the ancestors (root first) and the direct delegated mandates (ids, depth, status, publishers only); `AgentMandates.list(client, parentMandateId: id)` pages through the direct delegated mandates. The receipt of a hold committed under a delegated mandate carries `chain`; an ancestor's reservation list shows the mirror of that hold with `delegatedFromMandateId`.

**Mandates that move no money.** When every action of a mandate moves no amount (data reads, access, settings), `limits` may be left out: `AgentMandates.create(client, %{subject: ..., agent: ..., actions: [%{code: "account.balance_read"}], validUntil: ...})`. Leaving the money limits out needs `actions` made of catalog codes only (`Lunixi.Identity.Values.agent_actions/0`, no `custom:` or unknown code; otherwise `IDENTITY_REQUIRED` with `fields: ["limits"]`), and then `confirmationAbove` and `velocity[].maxAmount` are refused before sending; which catalog actions carry no amount is the server's decision. Such a mandate refuses any use with an amount (`amount_not_allowed`), and its answer has `limits.perTransactionMax`, `totalMax` and `currency` `nil`: match on `nil` before reading them.

**Trust layers and agent history.** "Verified" is not the same as "trusted": a verified publisher signature says who the agent is, not that it behaves well. Add `include: ["trust", "agentHistory"]` to `verify/2`: the answer then names the layers separately (`trust`: `publisher` — `verified`, `unverified` or `failed` —, `session`, `bodyBound`, `userConfirmed`, `history`) and adds the facts your account has about the publisher (`agentHistory`, `nil` when unknown). History is facts, not a score: first and last seen, verifications and failed proofs for the last 24 hours and 30 days (this call excluded); no customer data, and it does not change the recommendation. With more than 10,000 verifications in 30 days `windowCapped` is true and the 30-day counts are a lower bound. `Agents.get_issuer_history(client, "agent.example", keyId: "agent-key-2026-01")` answers the full facts of one publisher registered for your account (also mandate refusals by reason, invalid confirmations, ended sessions by reason); the issuer id is percent-encoded in the path, and a publisher that is not registered is an `:api` error 404 `identity.agent_history.issuer_not_found`.

**Agent endpoint domains and the publisher directory.** If your MCP or API server answers on a host that is not one of the origins of your identity publishable keys, register it as an agent endpoint domain; the agent signature's `@authority` may then be that host. Passkey origins are not affected.

```elixir
{:ok, _} = Agents.add_endpoint_domain(client, domain: "mcp.shop.example")
{:ok, %{"items" => _domains, "maxItems" => 50}} = Agents.list_endpoint_domains(client)
{:ok, _} = Agents.remove_endpoint_domain(client, domain_id)

# Known agent publishers curated by Lunixi: enable one instead of registering it by hand.
{:ok, %{"items" => _entries}} = Agents.list_publisher_directory(client)
{:ok, _} = Agents.enable_publisher_directory_entry(client, "example-agent")
{:ok, _} = Agents.disable_publisher_directory_entry(client, "example-agent")
```

A domain is a host with an optional port (`api.shop.example:8443`): no scheme, path, wildcard, user info, whitespace or IP address, at least two labels; one the server would refuse is `IDENTITY_VALUE` with `fields: ["domain"]` before sending (`Lunixi.Identity.Values.agent_endpoint_domain_rejections/0` lists the server's reasons). Adding a registered domain again answers `"added" => false`; at most 50 per account (one more is 409 `identity.agent_endpoint_domain.limit_reached`). Enabling a directory entry is idempotent (`"changed" => false`); a suspended entry is 409 `identity.agent_publisher_directory.entry_suspended`, a publisher you registered by hand 409 `identity.agent_publisher_directory.issuer_conflict`, an unknown entry 404. When Lunixi suspends an entry, the publisher becomes inactive for every account that enabled it (no verification, mandate debits stop with `issuer_inactive`).

```elixir
sellers = [
  %{subDealerId: "d_alice", amountMinor: "60000"},
  %{subDealerId: "d_bob", amountMinor: "40000"}
]

{:ok, response} =
  Lunixi.Marketplace.create_checkout_intent(MyApp.Lunixi, intent, sellers, "ALL_OR_NOTHING", stored_key)
```

The seller legs must add up to `amount` (`MARKETPLACE_TOTAL`) and are passed as an argument, never inside the body. A checkout answer without a token is an error instead of an empty page. `charge_marketplace_card2d/5` and `charge_marketplace_card3d/5` need the full commercial context (`amount`, `currency`, `orderId`, `card`, `buyer` with `ip`, `billingAddress`, `basketItems`, `shippingAddress` for a `PHYSICAL` item; missing order fields return `ORDER_DETAILS_REQUIRED` with the paths); card data is never logged or part of an error. The split checkout requires an idempotency key, the card charges accept one (16–128 printable characters without spaces, as for payments).

### Address dictionary

`Lunixi.Reference.list_provinces/1`, `list_districts/2` (`"01"`–`"81"`) and `list_neighborhoods/2` return the codes for `ADDRESS` input fields. An empty list means that level is not published yet.

Responses preserve `envelope`, `data`, `page_info`, content type, request ID and binary `bytes`. JSON money amounts remain canonical minor-unit strings and unknown fields/states remain available. `{:error, %Lunixi.Error{}}` retains safe kind/code/status/request ID without upstream messages, bodies, URLs or credentials. Do not log returned data/raw bodies.

Other documented merchant APIs are reachable with the generic signed transport:

```elixir
Lunixi.request(MyApp.Lunixi, :get, "/api/v1/payments", query: [{"limit", "20"}])
```

Canonical bodies match JavaScript numeric-index key order, UTF-8 escaping and ECMAScript-style shortest number formatting. Duplicate keys, excessive nesting and unsafe integer numbers fail locally. Queries are encoded separately and included in the signature. Authentication has no body/Digest header.

Known payment mutations and financial helpers require a saved 16–128 character non-space printable ASCII idempotency key. GET/keyed requests may retry bounded transient transport/read failures or 429/500/502/503/504, preserving body/key with fresh nonce. Safe calls may refresh a rejected token once. Unkeyed mutations never automatically retry. Reconcile an unknown outcome before opening another payment attempt.

## Raw webhooks and durable processing

Read the bounded raw bytes before JSON middleware. Keep all delivery header pairs so duplicates can be rejected:

```elixir
{:ok, event} = Lunixi.Webhook.verify(raw_body, request_headers,
  secrets: [System.fetch_env!("LUNIXI_WEBHOOK_SECRET")])
```

The v2 HMAC binds event ID, exact ISO timestamp and raw bytes; OTP `:crypto.hash_equals` compares fixed-length MACs in constant time. Timestamp tolerance defaults to five minutes, can be 1–900 seconds and cannot be disabled. `:now` is a trusted test-clock option, never the caller's timestamp. A signed body `type` is required; an unsigned type header cannot authorize an action. Duplicate JSON/header fields and ID/type mismatches fail closed. Up to three current/previous secrets support rotation.

Verification does not consume an event ID. With optional Exqlite:

```elixir
:ok = Lunixi.SqliteInbox.ensure_schema(connection) # startup/migration only
{:ok, applied} = Lunixi.SqliteInbox.process(connection, merchant_scope, event, fn transaction ->
  apply_verified_order_transition(transaction, event)
end)
```

`apply_verified_order_transition` is your application adapter that matches financial fields and uses the supplied connection for order/outbox updates. The connection must be exclusively owned for the whole transaction; independent processes use separate connections. Keep native busy timeouts modest (the sample uses 100 ms) and return a retryable HTTP failure on storage/lock errors. Do not block all NIF workers with long SQLite busy waits.

Marker and state commit together. Duplicates skip the callback; reused IDs with changed payload fail closed. Callback/commit/storage failure rolls back the marker for safe retry. Scope by merchant, retain markers for your replay policy and send external effects through an outbox. Do not acknowledge failed persistence with 2xx. For another database implement the same unique event/hash + financial update transaction contract. Use only authenticated events returned by `verify`.

The [durable receipt example](examples/durable_webhook.exs) consumes authentic stdin/header data and records only event IDs/types; it does not fulfill orders. The [TEST checkout example](examples/checkout.exs) omits tokens from console output. Request a fresh dashboard replay for old deliveries rather than disabling freshness.

## Examples and verification

```sh
mix run examples/checkout.exs
mix run examples/durable_webhook.exs < raw-webhook.json
```

Checkout requires `LUNIXI_BASE_URL`, TEST-only `LUNIXI_KEY_ID`, `LUNIXI_PRIVATE_KEY_PEM`, and saved `LUNIXI_ORDER_ID` / `LUNIXI_ATTEMPT_KEY`. The receipt requires `LUNIXI_WEBHOOK_SECRET`, `LUNIXI_EVENT_ID`, `LUNIXI_SIGNATURE_TIMESTAMP`, `LUNIXI_SIGNATURE` from an authentic delivery. Supply secrets securely; `.env` is not loaded automatically.

```sh
mix deps.get --check-locked
mix format --check-formatted
mix compile --warnings-as-errors
mix test
mix credo --strict --only warning
mix deps.audit
mix hex.audit
mix hex.build
```

Tests use real TLS with a generated synthetic CA, Node.js JSON/Ed25519/HMAC golden vectors, concurrent token acquisition, malicious form data and persistent SQLite rollback/restart/concurrency. OpenSSL CLI is used only to generate test certificates. Fixture credentials are deliberately synthetic; no live payment calls are needed. Credo runs its warning/security checks; this is not a Dialyzer type proof. [Contributing](CONTRIBUTING.md) · [MIT](LICENSE).

## Merchant-page integration example

The source [CheckoutPresentation adapter](https://github.com/Lunixi-Payment/lunixi-elixir/blob/main/examples/checkout_presentation.exs) calls the existing `Lunixi.CheckoutHTML.render/2`. `present(response.data, nonce: nonce)` defaults to `{:ok, {:html, fragment}}`; explicit `mode: :hosted` returns only a validated `{:ok, {:redirect, url}}`. Require this example from your authorized merchant controller and enforce native CSRF/no-store there. The existing client response already preserves `paymentPageUrl`; its browser and hosted tokens are independent.

Before upgrading from 0.x, follow [the money-string migration](MIGRATION-1.0.md).

### Card rewards

See [Card rewards](docs/card-rewards.md) for signed balance queries, approved reward selections on direct or split payments, and allocation reporting.
