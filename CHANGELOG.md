# Changelog

## 2.0.0 — 2026-11-20

- **Breaking — order details required.** Every payment endpoint requires the buyer, the billing address and at least one basket item; a `PHYSICAL` item also requires the shipping address (payment providers do not start a payment without them). `Lunixi.Payments.create_intent/3`, `create_marketplace_intent/3`, `direct_method_payment/3`, `split/3`, `Lunixi.Marketplace.create_checkout_intent/5`, `charge_marketplace_card/4`, `charge_marketplace_card2d/5` / `charge_marketplace_card3d/5` and `store_card/3` (buyer and billing address only) return `{:error, %Lunixi.Error{kind: :invalid, code: "ORDER_DETAILS_REQUIRED", fields: paths}}` naming the missing paths before sending; on the checkout intents `buyer.ip` may be left out (the Lunixi form takes it from the browser). New module `Lunixi.Payment.OrderDetails`: `required_fields/0`, `buyer_required_fields/0`, `checkout_intent_buyer_optional_fields/0`, `address_required_fields/0`, `basket_item_required_fields/0`, `error_codes/0` (`payment.order.field_required`, `payment.order.field_invalid`), `reasons/0`, `missing/2`, `validate/2`.
- `Lunixi.Error` gains `fields`: the missing paths of a local order details check, or the gateway's `details.fields` of a `payment.order.*` / `subscription.customer.*` answer.
- `%Lunixi.Payment.StoreCard{}` gains `buyer` and `billing_address`; a raw stored-card body accepts `buyer` and `billingAddress`.
- Split payment bodies take `buyer`, `billingAddress`, `shippingAddress` and `basketItems` (maps or `%Lunixi.Payment.BasketItem{}` structs); `Lunixi.Payment.Split.fields/0` lists the body fields and another field returns `SPLIT_FIELD`.
- Wallet card top-up (`Lunixi.Wallet.Topups.start_card/3`): `buyer` and `billingAddress` are required (`ORDER_DETAILS_REQUIRED` before sending), `shippingAddress` optional; the gateway answers a missing field with 400 `payment.order.field_required` and `details.fields`.
- **Breaking — subscription customers.** `Lunixi.Subscriptions.Customers.upsert/3` requires `name`, `surname`, `email`, `gsmNumber`, `identityNumber`, `billingAddress`, `billingCity`, `billingCountry`, `billingZipCode` (renewals take the buyer from this record; `billingContactName` and the shipping fields are optional); `phone`, `locale` and `metadata` were never accepted by the gateway and are removed from the route. New `Lunixi.Subscriptions.Values.customer_error_codes/0` (`subscription.customer.field_required`, `subscription.customer.field_invalid`).
- **Breaking — payment link buyer fields.** `Lunixi.Payment.PaymentLink.buyer_field_requirements/0` is `["REQUIRED"]` only: the link page always asks all five buyer fields (the gateway answers `HIDDEN` / `OPTIONAL` with 400).
- The README, the Turkish README and `examples/checkout.exs` send the order details with the intent.

## 1.3.0 — 2026-11-15

- Payment method values: `Lunixi.Payment.Method` (method codes, `QR` → `QR_CODE`, block names, `block_fields/0`, `direct_payment_fields/0`, `card_only_fields/0`, `confirm_fields/0`, `split_leg_block_fields/0`, `shopping_loan_max_basket_items/0`), `Lunixi.Payment.ActionType`, `Lunixi.Payment.ProviderSelection` and `Lunixi.Payment.ProviderSelectionMode`.
- `Lunixi.Payments.list_payment_methods/2` (same as `methods/2`): the method filter is checked locally (`PAYMENT_METHOD`) and `QR` is sent as `QR_CODE`.
- `Lunixi.Payments.direct_method_payment/3` with the `Lunixi.Payment.DirectMethodPayment` builder or a raw map: known fields only, exactly the chosen method's block, card fields only with `CARD`, block shape limits (`Lunixi.Payment.MethodFields`), promissory-note plan, shopping-loan basket of 1–100 items, boolean `preauth`/`force3D`; the idempotency key is required.
- `confirm_payment_action/4` (`otp`, `consentAccepted`, `fields` only) and `resend_payment_action/3`.
- Promissory notes: `Lunixi.Payment.PromissoryNote` values and plan rules; `get_promissory_notes/2`, `cancel_promissory_notes/4` and `download_promissory_note_document/3` (PDF bytes in `Lunixi.Response.bytes`). `Lunixi.request/4` accepts `accept: "application/pdf, application/json"` for document downloads.
- Bank transfer (`BANK_TRANSFER`): `Lunixi.Payment.BankTransfer` (`other_banks_code/0` `"9999"`, exception kinds/statuses, `instruction/1` reader for the `DISPLAY` action); a provider code in the `bankTransfer` block is refused; `list_bank_transfer_exceptions/2`, `accept_bank_transfer_exception/2`, `mark_bank_transfer_exception_refunded/2`.
- Split payments: `list_splits/2` with checked filters; `split/3` now refuses method blocks that cannot be legs (`SPLIT_LEG_BLOCK`): a non-card leg carries only its own `mobileBilling`, `wallet` or `promissoryNote` block with a `providerCode`.
- `Lunixi.Reference` address dictionary: `list_provinces/1`, `list_districts/2`, `list_neighborhoods/2`.
- `Lunixi.Payment.Events`: `payment.bank_transfer.*`, `payment.promissory_note.*`, `payment.split.*` event types and the `payment.split.leg_events` subscription key.
- Cards and installments: `Lunixi.Payments.bin_info/2` (6–19 digits, `BIN_OR_PAN`), `installment_options/2` with `Lunixi.Payment.InstallmentOptions` or a raw body (`enabledInstallments` follows the intent rule, sent ascending), `card_taxonomy/1`.
- Stored cards: `store_card/3` with `Lunixi.Payment.StoreCard` or a raw body, `list_stored_cards/2`, `get_stored_card/2`, `deactivate_stored_card/3`; storing and deactivating require an idempotency key. Card data is excluded from `inspect/1` and errors.
- `create_marketplace_intent/3`: `sellers[].amountMinor` must add up to `amount` (`MARKETPLACE_TOTAL`) and malformed sellers return `MARKETPLACE_SELLERS` before any request (`Lunixi.Payment.MarketplaceIntent`).
- Analytics: `failover_recovery_analytics/2` and `provider_credential_analytics/3`.
- Fraud: `Lunixi.Fraud.latest_for_payment/2` (the newest decision or `nil`) and `record_batch/3` (up to 500 events, sent as a JSON array).
- Payment links: `Lunixi.PaymentLinks` (`create`, `list`, `get`, `update`, `pause`, `resume`, `deactivate`, `action`, `send`, `qr`, `list_attempts`, `list_payments`, `create_image_upload`, `confirm_image_upload`, `upload_image`) and `Lunixi.Payment.PaymentLink` value sets and field lists. Payment-link routes accept 8–200 character idempotency keys. The image PUT goes to the presigned storage URL with only `uploadHeaders`, never the access token or the signature.
- `Lunixi.request/4` accepts `accept: "image/svg+xml, application/json"` and `"image/png, application/json"` for image downloads.
- Physical POS: `Lunixi.PhysicalPos` (`create_payment`, `create_reversal`, `cancel_payment`, `get_payment`, `list_payments`, `list_transactions`, `get_transaction`, `list_ambiguous_payments`, `get_sales_summary`, `get_tax_summary`, `list_settlements`, `start_settlement`, `list_settlement_runs`, `get_settlement_run`, the `iterate_*` streams, `new_idempotency_key`, `parse_webhook_event`) and `Lunixi.PhysicalPosManagement` (stores, registers, terminals with bank and provider rows and device links, devices, device keys and enrollment revert, activation-code revocation, account / store / device end-of-day policies and the effective policy, catalog, overview). Field and filter lists, row versions and money strings are checked before any request (`Lunixi.PhysicalPos.Values`); card data in field names or values returns `Lunixi.PhysicalPos.CardDataRejectedError` locally (`Lunixi.PhysicalPos.CardData`).
- Physical POS payment writes return `Lunixi.PhysicalPos.PaymentWriteResult` (`payment`, `replayed`, `status_code` 202 new / 200 replay, `idempotency_key`); the key is required for a payment or reversal and sent exactly as given. They make their own attempts with the same key and body; an unknown outcome is `Lunixi.PhysicalPos.OutcomeUnknownError`. Answered errors map to `RateLimitError` (`retry_after`) and `VoidAfterSettlementError` (`allowed_operation`).
- `Lunixi.PhysicalPos.Webhook` / `parse_webhook_event/3`: verifies the signature, then reads `physical_pos.*` events (`Lunixi.PhysicalPos.Events`) with `category`, `history_seq`, `original`, optional `cashier` and `device_sale`, and checks their money fields.
- `Lunixi.Response.retry_after` holds the `Retry-After` header in seconds. Idempotency keys on `/api/v1/physical-pos` routes are 8–200 printable ASCII characters, and request paths may carry a percent-encoded reserved character inside an identifier (`a%2Fb`).
- Wallet: `Lunixi.Wallet` (`ping`) with `Lunixi.Wallet.Programs`, `EndUsers`, `Wallets`, `Deposits`, `Corporate`, `Fees`, `Transfers` (`quote_w2w`, `initiate_w2w`, `complete_w2w`, `quote_w2_iban`, `initiate_w2_iban`, `complete_w2_iban`), `Withdrawals`, `Operations`, `Topups`, `Payments`, `Qr` (`image` returns the SVG/PNG bytes) and `BulkPayouts`. Every call goes through one route table, `Lunixi.Wallet.Values.routes/0` (the shared catalog's `WALLET_ROUTES`): unknown or missing fields, bad nested rows, unknown filters, non-string amounts and a missing `Idempotency-Key` fail before any request (`WALLET_FIELD`, `WALLET_REQUIRED`, `WALLET_VALUE`, `WALLET_FILTER`, `MONEY_STRING`, `IDEMPOTENCY_KEY_REQUIRED`). Complete calls put `operationId` in the body. Wallet keys are 1–128 printable characters.
- Bank connect: `Lunixi.BankConnect` (banks, connections, accounts, balances, transactions, `request_sync`, `iterate_*`) with the read filters of `Lunixi.BankConnect.Values.filters/1` checked locally (value sets, `limit` 1–100, at most 100 account ids, minor-unit amounts, min ≤ max, `bookedTo` needs `bookedFrom`, at most 92 days). `Lunixi.BankConnect.Transfers` and `Lunixi.BankConnect.Fx` use the `transfer_routes/0` table; `create` and `create_order` check a given key (8–200 printable ASCII) or send a new UUID v4, and a network error or 5xx is retried with the same key. Webhooks: `Lunixi.BankConnect.Events` (`bank_account.*`) and `Lunixi.BankConnect.TransferEvents` (`bank_transfer.*`) with allowlisted `data` readers.
- Sanction: `Lunixi.Sanction` (name, wallet, account, transaction, procurement-ban and adverse-media screening, behavioural alerts, history, monitoring, entity intelligence, deny-list reads, `iterate_*`) through `Lunixi.Sanction.Values.routes/0` with nested fields, any-of groups and value sets; a 2xx screening answer that is not `status: "success"` is an error. `clear_screening?/1` implements the clear-reading rule.
- Insurance: `Lunixi.Insurance` (products, reference codes, quotes, orders, payment binding and confirmation, policy issue, cancel, premium refund, leads, policy document / receipt / certificate as PDF bytes, reconciliation summary, orders and CSV export as `Lunixi.Insurance.ReconciliationExport`, `iterate_*`) with `consent_from_quote/2` and `premium_basket_item/2`. Top-level fields and filters are checked locally (`Lunixi.Insurance.Values`); a quote with both `paymentIntentId` and `context.items` is `INSURANCE_BASKET_SOURCE`. Keys are 8–200 printable ASCII characters. Webhooks: `Lunixi.Insurance.Events` with `order_data/1` and `lead_data/1`.
- `Lunixi.Page` for the lists of these products. `Lunixi.request/4` accepts `accept: "text/csv, application/json"`.
- Subscriptions: `Lunixi.Subscriptions` (`create`, `get`, `list`, `cancel`, `pause`, `resume`, `change_plan`, `audit_logs`, `active?`, `terminal?`, `portal_url`) with `Plans`, `Customers`, `Cards`, `Invoices`, `Portal`, `Products`, `Features`, `Addons` and `Usage`, all through `Lunixi.Subscriptions.Values.routes/0` (the shared catalog's `SUBSCRIPTION_ROUTES`). Creating a subscription requires an `Idempotency-Key`, also sent in the body; plan, customer, card, plan-change and charge-retry writes accept one. Plan bodies check the billing rule, counts and currency; card bodies refuse card numbers. Money members of bodies, filters and answers must be minor-unit strings (`"0"` allowed). `Lunixi.Subscriptions.Events` lists the `subscription.*`, `invoice.*` and `card.*` event types.
- KYC: `Lunixi.Kyc` (sessions, evidence requests, document upload, jurisdiction, primary document, submit, manual review, timeline, merchant policy, webhook secret rotation, webhook outbox and retry, erasure requests) through `Lunixi.Kyc.Values.routes/0`; `person` / `company` become `customer`, `metadata` becomes `evidenceContextJson`, `ttlMinutes` is 1–1440, `list_sessions/2` takes only `limit` and `cursor`. Helpers `session_terminal?/1`, `assurance_rank/1`, `assurance_meets?/2`; `Lunixi.Kyc.Events`.
- Identity: `Lunixi.Identity` (`analyze_sync`, `analyze`, `account_links`, `get_session`, `related_sessions`, `timeline`, `top_sources`, `list_sessions`) through `Lunixi.Identity.Values.routes/0`, with `device_shared?/2` and `link_reasons/1`.
- Marketplace: `Lunixi.Marketplace` split checkout and card charges (seller legs as an argument and adding up to `amount`, the commercial context required for a card charge, card data never in an error, a checkout answer without a token is an error), sub-dealer lifecycle, commissions, payouts and the hash-chained audit log, through `Lunixi.Marketplace.Values.routes/0`; `onboarding_url/2`.
- `Lunixi.Page.page_size` (subscription lists). Request paths may target the subscription portal routes under `/api/panel/v1/subscriptions/portal`. Idempotency keys on subscription, KYC and marketplace dealer routes are 1–255 printable ASCII characters.

## 1.2.0 — 2026-11-12

- `Lunixi.Payment.BasketItem.product_category` (sent as `productCategory`): optional Lunixi product category code, used by payment methods with legal installment limits (e.g. shopping loan) and other platform features. `nil` is omitted, so existing requests are unchanged; the API rejects unknown codes with HTTP 400. `Lunixi.Payment.ProductCategory.all/0` lists the codes; the field stays a string because the dictionary only grows by appending.

## 1.1.0 — 2026-11-04

- `Lunixi.Payment.Intent.enabled_installments` (sent as `enabledInstallments`): the installment counts the hosted form may offer for one payment (`[1]` = single payment only). It only narrows the panel settings, the card and the platform maximum; `nil` means no restriction. `create_intent` returns `{:error, %Lunixi.Error{code: "ENABLED_INSTALLMENTS"}}` before any request for an empty list, a count outside 1–36, a non-integer, a duplicate or a list without 1; the list is sent in ascending order.

## 1.0.1 — 2026-11-01

- Apply the release formatting corrections required by CI; preserve the money-string API and update 1.0.1 installation guidance.

## 1.0.0 — 2026-11-01

- Reject explicit null capture/refund amounts; full remaining operations use omission or the dedicated API described in MIGRATION-1.0.md.

- Breaking: public money request/response fields require canonical minor-unit strings; JSON numbers are rejected.
- Exact signed 64-bit fiat arithmetic and currency-aware decimal text conversion preserve values above JavaScript’s safe-integer limit.
- See [MIGRATION-1.0.md](MIGRATION-1.0.md) before upgrading.


## 0.1.1 - 2026-10-31

- Provide a concrete merchant-site renderer/example using the existing official Lunixi checkout form by default, with an explicit optional hosted presentation.
- Use only the validated backend paymentPageUrl for redirects; its opaque token is independent of the embedded token. Missing URL keeps embedded available and requires reconciliation for hosted mode without inventing another key.
- Preserve authentication, customer ownership/CSRF integration boundaries, no-store/token-redaction rules and raw response compatibility. Existing published tags are unchanged.

## 0.1.0 — 2026-10-31

- Initial Elixir/OTP SDK with supervised per-merchant token cache and concurrent protected requests.
- Native OTP Ed25519 PKCS8/seed authentication, canonical JavaScript-compatible JSON and strict integer money.
- Typed payments/fraud, split validation, bounded signed generic merchant transport and redacted diagnostics.
- Strict raw v2 HMAC verification and optional native SQLite transactional replay inbox.
- Safe existing checkout-form HTML helper with fixed official CDN origin and escaped token/CSP nonce.
- Runnable TEST checkout/durable receipt examples, cross-language/TLS/security/concurrency tests and EN/TR guides.
