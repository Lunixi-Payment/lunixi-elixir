# Lunixi Elixir SDK

1.0.1 kanonik küçük birim string para sözleşmesini kullanır. [Geçiş rehberini](../MIGRATION-1.0.md) uygulayın.

Yeni kaynak yaması mağaza sitesi için somut bir sunum örneği ekler. **Varsayılan gömülü ödemedir**: yalnız resmi Lunixi bundle yüklenir ve mevcut form mount edilir; yöntem ve çoklu kart seçenekleri Lunixi panelinde kalır. İsteğe bağlı yönlendirme yalnız backend `paymentPageUrl` adresini, tam HTTPS `pay.lunixi.com/payment/` doğrulamasından sonra kullanır. Adresin token’ı gömülü token’dan farklı olabilir. Eksik adres gömülü ödemeyi engellemez; yönlendirme aynı deneme/anahtarla inceleme veya uzlaştırmada kalır. Tarayıcı token’ından adres üretmeyin. Formdan önce müşteri/sipariş sahipliğini ve yerel tarayıcı CSRF’yi doğrulayın; `Cache-Control: private, no-store` gönderin, mağazanın CSP nonce değerini koruyun; token, HTML ve yönlendirme adreslerini loglamayın. Genel yanıt verisi `paymentPageUrl` alanını korur (artık her ürünün tipli istemcisi vardır).

[English README](../README.md) · [Elixir dokümantasyonu](https://docs.lunixi.com/tr/sdks/elixir)

Elixir 1.20+ ve Erlang/OTP 29+ sunucu SDK'sıdır. Phoenix, Plug, LiveView sunucu süreçleri ve OTP uygulamalarında kullanılabilir.

## Hex üzerinden kurulum

Yayımlanan [1.0.1 sürümünü](https://hex.pm/packages/lunixi/1.0.1) uygulamanızın `mix.exs` dosyasındaki `deps/0` listesine ekleyin:

```elixir
{:lunixi, "~> 1.0.1"}
```

Ardından `mix deps.get` çalıştırın.

Kaynaktan kurulum için Hex bağımlılığı yerine GitHub sürüm etiketi kullanılabilir:

```elixir
{:lunixi, github: "Lunixi-Payment/lunixi-elixir", tag: "v1.0.1"}
```

```elixir
config = %Lunixi.Config{
  base_url: "https://api-gateway.lunixi.com",
  key_id: System.fetch_env!("LUNIXI_KEY_ID"),
  private_key: System.fetch_env!("LUNIXI_PRIVATE_KEY_PEM")
}
children = [{Lunixi.Client, name: MyApp.Lunixi, config: config}]
Supervisor.start_link(children, strategy: :one_for_one)
```

Merchant anahtarı başına ayrı isimli supervised istemci kurun. Token önbelleği/sıralı yenileme istemcidedir; ödeme HTTP çağrıları çağıran süreçlerde eşzamanlı yürür. Yeniden başlatmada token güvenle tekrar alınır, diske yazılmaz. Açık Ed25519 anahtarını panelde kaydedin; PKCS8 PEM/base64 DER/32 bayt seed/doğrulanmış 64 bayt keypair özel anahtarı sunucuda tutun. TEST/LIVE ortamını anahtar belirler.

HTTPS ve sertifika/host doğrulaması zorunludur. Yönlendirmeler ve Req tekrarları kapalıdır. Varsayılan HTTP timeout 30 saniye, en çok 120 saniye; yanıt limiti 8 MiB, en çok 32 MiB'dir. `max_retries` varsayılan sıfır, en çok beştir. BaseURL güvenilir kökendir; kullanıcı bilgisi, yol veya sorgu içermez. `allow_insecure_localhost` yalnız açıkça seçilen yerel HTTP testleri içindir. `additional_ca_certificates` güvenilir DER sertifikaları ekler, doğrulamayı kapatmaz.

```elixir
intent = %Lunixi.Payment.Intent{
  amount: "10050", currency: "TRY", order_id: "ORD-1001",
  callback_url: "https://merchant.example/payment/return",
  # Her ödemenin zorunlu sipariş bilgileri (checkout'unuzdan alın, yer tutucu kullanmayın).
  # Intent'te alıcı IP'si isteğe bağlıdır: Lunixi formu tarayıcıdan alır.
  buyer: %{
    "name" => "Ada", "surname" => "Yılmaz", "identityNumber" => "11111111111",
    "email" => "ada@example.com", "gsmNumber" => "+905350000000",
    "city" => "Istanbul", "country" => "Turkey", "zipCode" => "34000"
  },
  billing_address: %{
    "contactName" => "Ada Yılmaz", "address" => "Örnek Sok. No: 1",
    "city" => "Istanbul", "country" => "Turkey", "zipCode" => "34000"
  },
  basket_items: [
    %Lunixi.Payment.BasketItem{id: "line-1", name: "Hediye kartı", category1: "Dijital", item_type: "VIRTUAL", price: "10050"}
  ],
  enabled_installments: [1, 2, 3] # isteğe bağlı: en fazla 3 taksit
}
{:ok, response} = Lunixi.Payments.create_intent(MyApp.Lunixi,intent,kayitli_deneme_anahtari)
{:ok, html} = Lunixi.CheckoutHTML.render(response.data["token"], nonce: sunucu_csp_nonce)
```

Sipariş toplamını sunucudan okuyun; anahtarı çağrıdan önce kaydedin. Token/HTML yalnız ilgili siparişin yetkili müşterisine `Cache-Control: no-store` ile döner. Yardımcı yalnız `https://cdn.lunixi.com/lunixi-checkout.min.js` dosyasını yükler; mevcut formu açar ve token JSON'unu HTML bağlamı için kaçırır. Ham kart toplamaz. Tutarlar kanonik alt birim string değeridir; `"10050"` = 100,50 TRY. Sepet `price` kalem toplamıdır, toplam intent `amount` ile eşleşir. Kaldırılmış kök tutar alanları reddedilir; taksit/vade farkını form yönetir. `enabled_installments` bu ödeme için formun sunacağı taksit sayılarını yalnızca daraltır (`[1]` = yalnız tek çekim); form, panel ayarlarınızın, kartın ve platform üst sınırının da izin verdiği sayıları gösterir, `nil` kısıt yok demektir. Sayılar 1–36 arası tamsayı, tekrarsız olmalı ve 1'i içermelidir; aksi hâlde `create_intent` istek göndermeden `{:error, %Lunixi.Error{code: "ENABLED_INSTALLMENTS"}}` döner. Liste `enabledInstallments` olarak artan sırada gönderilir. İsteğe bağlı `BasketItem.product_category` (`productCategory` olarak gönderilir) Lunixi ürün kategorisidir; yasal taksit sınırı olan ödeme yöntemleri (ör. alışveriş kredisi) ve diğer platform özellikleri tarafından kullanılır. `Lunixi.Payment.ProductCategory.all/0` bu sürümün bildiği kodları listeler. `nil` alanı göndermez ve mevcut davranışı korur; bilinmeyen kod API tarafından HTTP 400 ile reddedilir. Sözlük yalnız sona ekleme ile büyür; alan bu yüzden string'dir. `preauth`/`force_3d` açık false değerini korur.

Her ödeme gövdesi sipariş bilgilerini taşır (`Lunixi.Payment.OrderDetails`): `buyer` (`name`, `surname`, `identityNumber` — T.C. kimlik veya pasaport numarası, `email` — ASCII, `gsmNumber`, `city`, `country`, `zipCode`, `ip` — alıcının tarayıcı IP'si), `billingAddress` (`contactName`, `address`, `city`, `country`, `zipCode`) ve en az bir sepet kalemi (`id`, `name`, `category1`, `itemType`, `price`; fiyatların toplamı tutara eşittir); `PHYSICAL` kalem ayrıca `shippingAddress` ister. `Intent` ve pazaryeri intent'lerinde `ip` verilmeyebilir: Lunixi formu alıcının tarayıcısından alır. `create_intent`, `create_marketplace_intent`, `direct_method_payment`, `split`, `Lunixi.Marketplace` checkout intent'leri ve kart tahsilatları, `store_card` (yalnız alıcı ve fatura adresi) ve cüzdana kartla yükleme, istek göndermeden eksik yolları adlandıran `{:error, %Lunixi.Error{kind: :invalid, code: "ORDER_DETAILS_REQUIRED", fields: yollar}}` döner (`buyer.email`, `basketItems.0.category1`, `shippingAddress` …); `Lunixi.Payment.OrderDetails.missing/2` aynı listeyi verir. Gateway eksik alanı 400 `payment.order.field_required`, geçersiz alanı `payment.order.field_invalid` ile yanıtlar (`OrderDetails.error_codes/0`, `OrderDetails.reasons/0`); hatalı yollar `Lunixi.Error.fields` içindedir.

Finansal mutasyonlar 16–128 boşluksuz yazdırılabilir ASCII anahtar ister. Tekrarda anahtar/gövde değişmez, nonce yenilenir. Anahtarsız mutasyon kör tekrarlanmaz. Token, tarayıcı dönüşü, HTTP 200 veya `AUTHORIZED` tahsilat değildir. Merchant/sipariş/ödeme kimliği, beklenen tutar/para birimi ve nihai tahsilat/uzlaştırma durumu eşleşmeden teslimat yapmayın. Belirsiz sonucu yeni denemeden önce uzlaştırın.

## API kapsamı

| Modül | Metotlar |
|---|---|
| `Lunixi.Payments` | `create_intent`, `get`, `list`, `methods` / `list_payment_methods`, `capture`, `capture_remaining`, `refund`, `refund_remaining`, `void` |
| `Lunixi.Payments` ödeme yöntemleri | `direct_method_payment`, `confirm_payment_action`, `resend_payment_action` |
| `Lunixi.Payments` senet | `get_promissory_notes`, `cancel_promissory_notes`, `download_promissory_note_document` |
| `Lunixi.Payments` Para Transferi | `list_bank_transfer_exceptions`, `accept_bank_transfer_exception`, `mark_bank_transfer_exception_refunded` |
| `Lunixi.Payments` parçalı ödeme | `split`, `get_split`, `list_splits`, `refund_split` |
| `Lunixi.Payments` kartlar ve taksitler | `bin_info`, `installment_options`, `card_taxonomy`, `store_card`, `list_stored_cards`, `get_stored_card`, `deactivate_stored_card` |
| `Lunixi.Payments` pazaryeri ve analizler | `create_marketplace_intent`, `failover_recovery_analytics`, `provider_credential_analytics` |
| `Lunixi.PaymentLinks` | `create`, `list`, `get`, `update`, `pause`, `resume`, `deactivate`, `action`, `send`, `qr`, `list_attempts`, `list_payments`, `create_image_upload`, `confirm_image_upload`, `upload_image` |
| `Lunixi.Reference` | `list_provinces`, `list_districts`, `list_neighborhoods` |
| `Lunixi.PhysicalPos` | `create_payment`, `create_reversal`, `cancel_payment`, `get_payment`, `list_payments`, `list_transactions`, `get_transaction`, `list_ambiguous_payments`, `get_sales_summary`, `get_tax_summary`, `list_settlements`, `start_settlement`, `list_settlement_runs`, `get_settlement_run`, `iterate_*`, `new_idempotency_key`, `parse_webhook_event` |
| `Lunixi.PhysicalPosManagement` | Mağazalar, kasalar, banka ve sağlayıcı satırları ile cihaz bağlantılarıyla terminaller, cihazlar, cihaz anahtarları, aktivasyon kodları, gün sonu politikaları, katalog ve genel görünüm |
| `Lunixi.PhysicalPos.*` değerleri | `Values`, `Events`, `CardData` |
| `Lunixi.Payment.*` değerleri | `Method`, `ActionType`, `ProviderSelection`, `ProviderSelectionMode`, `PromissoryNote`, `BankTransfer`, `Events`, `PaymentLink` |
| `Lunixi.Wallet` | `ping`; `Programs`, `EndUsers`, `Wallets`, `Deposits`, `Corporate`, `Fees`, `Transfers`, `Withdrawals`, `Operations`, `Topups`, `Payments`, `Qr`, `BulkPayouts` |
| `Lunixi.BankConnect` | `list_banks`, `list_connections`, `get_connection`, `list_accounts`, `get_account`, `request_sync`, `list_balances`, `list_transactions`, `get_transaction`, `iterate_*`; `Transfers` (`list_purposes`, `preview`, `create`, `list`, `get`), `TransferRecipients` (`list`, `create`, `update`, `delete`), `Fx` (`list_rates`, `create_quote`, `create_order`, `list_orders`, `get_order`), `PosAccounts` (`list_accounts`, `get_account`, `list_terminals`, `list_transactions`, `list_statement`, `get_day_summary`, `request_sync`) |
| `Lunixi.Sanction` | `screen_name`, `screen_wallet`, `screen_website`, `screen_account`, `screen_transaction`, `screen_public_procurement_ban`, `screen_adverse_media`, `evaluate_behavioral_alert`, `list_screening_history`, `register_monitoring`, `list_monitoring_alerts`, `list_monitored_entities`, `list_monitoring_matches`, `get_dataset_freshness`, `search_entities`, `get_entity_profile`, `get_entity_graph`, `get_indirect_exposure`, `get_ownership_aggregation`, `list_blacklist_entries`, `iterate_*`, `clear_screening?` |
| `Lunixi.Insurance` | `list_products`, `search_products`, `list_reference_values`, `create_quote`, `get_quote`, `create_order`, `list_orders`, `get_order`, `bind_payment`, `confirm_payment`, `issue_policy`, `cancel_order`, `refund_premium`, `create_lead`, `list_leads`, `get_lead`, `get_policy_document`, `get_policy_receipt`, `get_policy_certificate`, `get_reconciliation_summary`, `list_reconciliation_orders`, `export_reconciliation`, `iterate_*`, `consent_from_quote`, `premium_basket_item` |
| `Lunixi.Fraud` | `evaluate`, `record_event`, `record_batch`, `decisions`, `decision`, `latest_for_payment` |
| `Lunixi.Subscriptions` | `create`, `get`, `list`, `cancel`, `pause`, `resume`, `change_plan`, `audit_logs`, `active?`, `terminal?`, `portal_url`; `Plans`, `Customers`, `Cards`, `Invoices`, `Portal`, `Products`, `Features`, `Addons`, `Usage`; `Values`, `Events` |
| `Lunixi.Kyc` | `create_session`, `get_session`, `list_sessions`, `set_jurisdiction`, `set_primary_document`, `upload_document`, `timeline`, `submit`, `manual_review`, `evidence_request`, `merchant_policy`, `update_merchant_policy`, `rotate_webhook_secret`, `webhook_outbox`, `retry_webhook_event`, `erasure_requests`, `session_terminal?`, `assurance_rank`, `assurance_meets?`; `Values`, `Events` |
| `Lunixi.Identity` | `analyze_sync`, `analyze`, `account_links`, `get_session`, `related_sessions`, `timeline`, `top_sources`, `list_sessions`, `device_shared?`, `link_reasons` |
| `Lunixi.Marketplace` | `create_checkout_intent`, `charge_marketplace_card`, `charge_marketplace_card2d`, `charge_marketplace_card3d`, alt bayiler (`create_dealer`, `bulk_create_dealers`, `list_dealers`, `get_dealer`, `update_dealer_status`, `onboarding_token`, `dealer_application`, `submit_dealer_application`, `set_dealer_terms`, `sign_dealer_contract`, `activate_dealer`, `record_dealer_kyc_result`), `payout_ledger`, `transactions`, `commission_rules`, `upsert_commission_rule`, `preview_commission_rule`, `resolve_commission`, `create_payout`, `mark_payout_paid`, `bulk_mark_payouts_paid`, `audit_log`, `verify_audit_log`, `onboarding_url` |
| `Lunixi.request` | Belgelenmiş diğer `/api/v1/` üye işyeri API'lerine imzalı erişim |

Diğer belgelenmiş üye işyeri API'lerine aynı imzalı taşıma ile `Lunixi.request` üzerinden erişebilirsiniz. Zarf, `data`, `page_info` ve ikili `bytes` korunur.

Parçalı ödeme tamsayı toplam/parça tutarlarını, 1–5 parçayı ve tam dengeyi denetler; gövde yalnız `Lunixi.Payment.Split.fields/0` alanlarını taşır (`SPLIT_FIELD`), sipariş bilgileri (`buyer`, `billingAddress`, `basketItems`, `PHYSICAL` kalem için `shippingAddress`) bunlara dahildir ve zorunludur. Kart parçası yöntem bloğu taşımaz; kart dışı parça yalnız kendi `mobileBilling`, `wallet` veya `promissoryNote` bloğunu bir `providerCode` ile taşır (senet parçası `noteCount` kullanır); yemek kartı, açık bankacılık, alışveriş kredisi ve Para Transferi parça olamaz (`SPLIT_LEG_BLOCK`). Yönteme özgü diğer şema doğrulaması gateway'de kalır. `list_splits/2`; `status` ve `currency` (tek değer veya liste), `createdFrom`, `createdTo`, `orderId`, `ownerRef`, `limit` (1–100) ve `after` alır. Bekleyen parçalı ödeme durumunda HTTP 400 içeren yanıt dönebilir; ödeme tamamlanmış sayılmaz. Telafi, kısmi iade ve mutabakat gerektiren durumları açıkça ele alın.

### Ödeme yöntemleri

`list_payment_methods/2` (`methods/2` ile aynı) hesaba açık yöntemleri listeler; her yöntem `blockName`, `providerSelection`, `providerSelectionMode` ve `inputFields` alanlarıyla sağlayıcıları taşır. Sağlayıcı kodunu her zaman bu listeden okuyun. `QR`, `QR_CODE` olarak gönderilir; büyük harfli yöntem kodu olmayan değer yerelde `PAYMENT_METHOD` hatasıyla döner.

`direct_method_payment/3` herhangi bir yöntemle ödemeyi sunucunuzdan başlatır. Gövdeyi `Lunixi.Payment.DirectMethodPayment` ile kurun (ya da aynı kurallarla denetlenen string anahtarlı ham map verin). Idempotency anahtarı zorunludur. Yalnız seçilen yöntemin bloğu gönderilir; kart alanları (`card`, `installment`, `installmentQuoteToken`, `force3D`) yalnız `CARD` yöntemine aittir; blok alanları `Lunixi.Payment.MethodFields` biçim sınırlarını izler; alışveriş kredisi 1–100 sepet kalemi ister. Sipariş bilgileri zorunludur (`with_buyer/2`, `with_billing_address/2`, `with_basket_items/2`, `PHYSICAL` kalem için `with_shipping_address/2`).

```elixir
alias Lunixi.Payment.{DirectMethodPayment, Method}

request =
  DirectMethodPayment.new("10000", "TRY", "order-1001")
  |> DirectMethodPayment.with_method_fields(Method.mobile_billing(), provider_code, %{
    "gsmNumber" => "+905321234567"
  })

{:ok, response} = Lunixi.Payments.direct_method_payment(MyApp.Lunixi, request, persisted_key)
```

`data.action` geldiğinde (`Lunixi.Payment.ActionType`) adımı `confirm_payment_action(client, payment_id, action_id, %{"otp" => "123456"})` ile tamamlayın (yalnız `otp`, `consentAccepted` ve/veya `fields`) ya da `resend_payment_action/3` ile yeni kod isteyin.

### Senetle Ödeme

Planı `with_promissory_note_schedule/2` (tarih sırasında, toplamı `amount` değerine eşit 1–24 satır `%{"amount" => ..., "dueDate" => "YYYY-MM-DD"}`) veya `with_promissory_note_count/2` (1–24) ile verin, ikisini birden değil. `get_promissory_notes/2` senetleri listeler, `cancel_promissory_notes/4` açık senetlerin tümünü ya da verilen seri numaralarını iptal eder, `download_promissory_note_document/3` yazdırılabilir PDF'i `response.bytes` içinde döndürür (`locale` `"tr-TR"` veya `"en-GB"`). Senet olayları `Lunixi.Payment.Events` içindedir (`promissory_note_paid/0`, …).

### Para Transferi

Para Transferi ödemesi yalnız alıcının bankasını taşır: `with_method_fields("BANK_TRANSFER", nil, %{"bankCode" => "0062"})`; sağlayıcı kodu yerelde reddedilir. `Lunixi.Payment.BankTransfer.other_banks_code/0` (`"9999"`) "Diğer bankalar" seçeneğidir. `DISPLAY` adımı alıcıya gösterilecek transfer talimatını taşır:

```elixir
case Lunixi.Payment.BankTransfer.instruction(response) do
  %Lunixi.Payment.BankTransfer.Instruction{} = instruction -> show_transfer(instruction)
  nil -> :no_transfer_instruction
end
```

Transfer, açıklamasındaki ödeme koduyla ödemeye eşleştirilir. Geç, eksik ve fazla gelen transferler istisnadır: `list_bank_transfer_exceptions(client, environment: "LIVE", status: "PENDING_DECISION", limit: 50)` ile listeleyin, ardından istisna UUID'siyle `accept_bank_transfer_exception/2` veya `mark_bank_transfer_exception_refunded/2` çağırın. `payment.bank_transfer.*` olayları (`Lunixi.Payment.Events`) ödeme durumunu değiştirmez; teslimatı yalnız doğrulanmış `payment.captured` olayından sonra yapın.

### Kartlar, taksitler ve saklı kartlar

`bin_info/2` 6/8 haneli bir BIN veya kart numarası önekinin (6–19 hane, aksi hâlde yerelde `BIN_OR_PAN`) kart, banka ve taksit uygunluğunu okur. `installment_options/2` taksit tablosunu döndürür; 1'den büyük `installment` ve bir BIN ile `DirectMethodPayment.with_installment/3` için `quoteToken` değerini de döndürür. `enabled_installments` checkout intent'iyle aynı kuralı izler ve artan sırada gönderilir:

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

`store_card/3` kart sahibinin alıcı ve fatura adresi bilgisini ister (sepet yok); `store_card/3` ve `deactivate_stored_card/3` idempotency anahtarı ister; `list_stored_cards/2` ve `get_stored_card/2` alıcının kartlarını okur. Kart numaraları `inspect/1` çıktısında veya bir hatada hiçbir zaman görünmez. `card_taxonomy/1` marka, aile ve banka referans listelerini döndürür.

### Pazaryeri ve analizler

`create_marketplace_intent/3` intent alanlarına ek olarak `sellers` (`%{"subDealerId" => ..., "amountMinor" => "6000"}`) ve isteğe bağlı `multiSellerPolicy` alır. Satıcıların `amountMinor` değerlerinin toplamı `amount` değerine eşit olmalıdır (yerelde `MARKETPLACE_TOTAL`); idempotency anahtarı zorunludur. `failover_recovery_analytics/2` ve `provider_credential_analytics/3` filtrelerini verildiği gibi gönderir (`from`, `to`, `range`, …).

### Ödeme linkleri

`Lunixi.PaymentLinks` linkleri string anahtarlı gövdelerle yönetir (`Lunixi.Payment.PaymentLink.spec_fields/0`); değer kümeleri, küçük birim tutar string'leri, iç içe nesneler ve `checkout.enabledInstallments` her istekten önce denetlenir. `create/3` ve `send/5` idempotency anahtarı ister (8–200 yazdırılabilir karakter); `update/5` linkin güncel `rowVersion` değerini alır ve `usage`, `amountMode` veya `currency` alanını değiştiremez. `buyerFields` değerleri yalnız `REQUIRED` olabilir (`PaymentLink.buyer_field_requirements/0`): ödeme sağlayıcıları istediği için link sayfası beş alıcı alanının tamamını sorar.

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

Liste sayfalaması `response.page_info` içindedir (`hasMore`, `nextCursor`). `qr/3` görseli `response.bytes` içinde döndürür. Link görseli üç adımda ya da `upload_image/4` ile tek çağrıda yüklenir:

```elixir
{:ok, image} = Lunixi.PaymentLinks.upload_image(MyApp.Lunixi, "cover.png", "image/png", bytes)
image.data["assetId"] # use as "imageAssetId"
```

Görsel PUT isteği, önceden imzalı adresin arkasındaki depolama sunucusuna doğrudan ve yalnız dönen `uploadHeaders` başlıklarıyla gider; erişim token'ını veya istek imzasını asla taşımaz. Başarısız PUT yeniden denenmez; depolama durumunu ve kodunu döndürür (ör. adresin süresi dolduktan sonra `AccessDenied`); `upload_image/4` çağrısını yeniden yapın.

### Fiziki POS

`Lunixi.PhysicalPos` kart terminallerinizde ödeme başlatır; işlemleri, raporları ve gün sonu sonuçlarını okur. `Lunixi.PhysicalPosManagement` mağazaları, kasaları, terminalleri, cihazları ve gün sonu politikalarını yönetir. Gövdeler ve filtreler gateway'in camelCase adlarını kullanır (string veya atom anahtarlar); para küçük birim string'idir, adetler tamsayıdır. Alan ve filtre listeleri kapalıdır (`Lunixi.PhysicalPos.Values`) ve her istekten önce denetlenir. Kart verisi asla gönderilmez: kart cihazda okunur; karta benzeyen bir alan veya kart numarası yerelde `Lunixi.PhysicalPos.CardDataRejectedError` döndürür.

Ödeme yazımı asenkrondur: 202 ödendi değil, kabul edildi demektir. Idempotency anahtarını önce siparişinizle birlikte saklayın; `create_payment/3` ve `create_reversal/4` için zorunludur ve verildiği gibi gönderilir (8–200 yazdırılabilir karakter):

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

Ödeme yazımları aynı anahtar ve gövdeyle kendi `1 + max_retries` denemelerini yapar. Yanıt gelmemesi, ödeme içermeyen 2xx ya da "başlamadı" demeyen 5xx `OutcomeUnknownError` ile biter; o ödeme için asla yeni anahtar kullanmayın. `RateLimitError` `retry_after` taşır; `VoidAfterSettlementError` ödemenin gün sonuna girdiğini gösterir, bu durumda `REFUND` ile iade edin. Listeler `%Lunixi.PhysicalPos.Page{items, has_more, next_cursor, total_count}` döndürür; `iterate_*` fonksiyonları her sayfayı akış olarak verir. Anahtar gerektiren yönetim yazımları isteğe bağlı anahtar alır (nil ise yeni UUID) ve gönderilen anahtarla `%Lunixi.PhysicalPos.WriteResult{}` döndürür.

`Lunixi.PhysicalPos.parse_webhook_event(raw, headers, secrets: [secret])` önce imzayı doğrular, ardından bir `physical_pos.*` olayını okur (`Lunixi.PhysicalPos.Events`): `category`, `history_seq` (gün sonu olaylarında nil), `original`, `cashier` (kasiyer oturumu yoksa nil) ve `device_sale`.

### Cüzdan, banka bağlantısı, yaptırım ve sigorta

Bu modüller tek bir kalıbı izler. Gövdeler ve filtreler gateway'in camelCase adlarıyla map veya keyword listesidir; para küçük birim string'idir. Cüzdan, yaptırım ve banka transferi / FX çağrılarının her biri tek bir rota tablosundan geçer (`Lunixi.Wallet.Values.routes/0`, `Lunixi.Sanction.Values.routes/0`, `Lunixi.BankConnect.Values.transfer_routes/0`; diğer Lunixi SDK'larıyla aynı tablolar); bu yüzden bilinmeyen alan, eksik alan, kümesi dışındaki değer veya eksik idempotency anahtarı her istekten önce `{:error, %Lunixi.Error{kind: :invalid}}` döndürür. Listeler `%Lunixi.Page{items, has_more, next_cursor, total_count, data}` döndürür; `iterate*` fonksiyonları her sayfayı akış olarak verir.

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

Para hareket ettiren veya kayıt oluşturan cüzdan yazımları sabit bir anahtar ister (1–128 yazdırılabilir karakter). Banka transferleri ve döviz emirleri anahtar vermediğinizde yeni bir UUID v4 gönderir; ağ hatasını veya 5xx yanıtı aynı anahtarla yeniden dener. Süreçler arasında yeniden denemek için kendi ödeme kimliğinizi verin. Sonucu bilinmeyen transfer `outcomeUnknown: true` ile `SUBMITTED` durumunda kalır: onu yeni anahtarla yeniden göndermeyin.

Yaptırım taraması karar değil eşleşme döndürür. `Lunixi.Sanction.clear_screening?/1` yalnız hiçbir şey bulunmadıysa ve kapsam bildirildiği yerde `coverageStatus` değeri `COMPLETE` ise true döner; çalıştırılamayan tarama hata olarak döner, asla boş sonuç olarak dönmez.

Ülke riski: isim taraması ayrıca `nationality`, `residenceCountry` (kişi) ve `registrationCountry` (kurum) alanlarını ISO 3166-1 alpha-2 kodla alır. Bu alanlar yalnız ülke riski listeleriyle karşılaştırılır, isim eşleştirmesini etkilemez. Yanıttaki `jurisdictionRisk` nesnesi `ruleVersion`, `status` (`ASSESSED`, `NO_COUNTRY`, `UNAVAILABLE`), `subjectCountries`, `matches`, `lists`, `effect` (`REVIEW`, `INFO`, `NONE`) ve `decisionRaised` alanlarını taşır. FATF karşı tedbir çağrısı listesindeki (`FATF_CALL_FOR_ACTION`) ülke "izin ver" kararını incelemeye çevirir (`REVIEW_HIGH_RISK_JURISDICTION`); FATF artırılmış izleme listesi (`FATF_INCREASED_MONITORING`) ve AB yüksek riskli üçüncü ülkeler (`EU_HIGH_RISK_THIRD_COUNTRIES`) yalnız bilgidir. Ülke tek başına engelleme üretmez. Kişi ya da kuruma uymayan alan ve geçersiz kod 400 `sanction.screen_name.failed` ile reddedilir (`details.issues[].code`: `FIELD_NOT_APPLICABLE_FOR_SUBJECT_TYPE`, `NATIONALITY_INVALID`, `RESIDENCE_COUNTRY_INVALID`, `REGISTRATION_COUNTRY_INVALID`). Toplu taramada satırlar ve sütun eşlemesi aynı üç alanı alır.

```elixir
{:ok, result} =
  Lunixi.Sanction.screen_name(MyApp.Lunixi, %{name: "Customer Name", subjectType: "person", nationality: "TR"})

# result["jurisdictionRisk"]: nil on older screenings; effect "REVIEW" | "INFO" | "NONE"
{:ok, site} = Lunixi.Sanction.screen_website(MyApp.Lunixi, %{website: "https://www.example.com/path"},
    idempotency_key: "site-check-cust-42"
  )
# site["domain"], site["hits"] (matchType in Lunixi.Sanction.Values.website_match_types/0), site["decision"]
```

Web sitesi taraması host'u kanonik biçimde listelerdeki web siteleriyle karşılaştırır: listelenen host'un kendisi (`EXACT_HOST`) ya da onun alt alan adı (`PARENT_DOMAIN`). Karar `review` ya da `allow` olur, engelleme yoktur. Webhook `sanction.monitoring.jurisdiction_risk_found`: izlediğiniz kişi ya da kurumun ülkesi FATF karşı tedbir çağrısı listesine girdi.

İsim, cüzdan, web sitesi, hesap, işlem ve kamu ihalesi yasağı taramaları isteğe bağlı bir idempotency anahtarı alır; anahtar `Idempotency-Key` başlığıyla gider (boşluksuz 8–120 yazdırılabilir ASCII karakter; aksi hâlde 400 `sanction.idempotency_key.invalid`). Anahtar vermezseniz başlık gönderilmez. Toplu taramada tek tek okunan satır sonucu `jurisdictionRisk[]` (`field`, `country`, `listCode`, `listName`, `effect`, `listDate`) taşıyabilir; satır listesinde bu alan yoktur.

Sigorta siparişleri, ödeme onayı, poliçe düzenleme, iptal, prim iadesi ve potansiyel müşteriler anahtar ister (8–200 yazdırılabilir ASCII karakter); teklif sepetini `paymentIntentId` veya `context.items` alanından alır, ikisinden birden değil. `consent_from_quote/2` sipariş onayını, `premium_basket_item/2` primi tahsil eden ödemenin prim satırını kurar. Poliçe dosyaları `Lunixi.Response.bytes` içinde PDF baytları olarak döner; mutabakat dışa aktarımı `%Lunixi.Insurance.ReconciliationExport{truncated, next_cursor, aborted}` değeridir.

Webhook veri okuyucuları `Lunixi.Webhook.verify/3` ile doğrulanmış bir olay alır ve yalnız teslim edilen alanları döndürür: `Lunixi.BankConnect.Events.transaction_received/1`, `Lunixi.BankConnect.TransferEvents.data/1` (`bank_transfer.*`; `payment.bank_transfer.*` ödeme olayları değil), `Lunixi.BankConnect.PosEvents.data/1` (`bank_pos.day_closed`), `Lunixi.Insurance.Events.order_data/1` ve `lead_data/1`.

#### Cüzdan ücret kuralları

Ücret kuralları: teklifi müşteriyle alın (`endUserId`; kural bunlara bakıyorsa `rail` / `recipientType` / `merchantEndUserId`) ve ücreti nedeniyle gösterin: `appliedRuleName` (kurala panelde verdiğiniz ad, müşteriye dönük metin), `resultKind` ve kalan ücretsiz hak (`allowance`: `unit`, `period`, `limit`, `remaining`). İşlemi başlatırken teklifteki `feeQuoteToken` değerini geri gönderin: müşteri onaylamadan önce ücret değiştiyse (kural ya da tarife değişti, hak kullanıldı ya da belge 10 dakikadan eski) gateway başlatmayı reddeder (400 `WALLET_VALIDATION` "… re-quote required"; değiştirilmiş belgede `WALLET_INTEGRITY_INVALID`) ve para hareket etmez. Yeniden teklif alın, yeni ücreti gösterin ve müşteriden yeni anahtarla yeniden onay isteyin; sessizce yeniden denemeyin. İşlemler `initiationChannel`, `feeRuleName` ve `feeResultKind` taşır. `Lunixi.Error` gateway mesajını yine taşımaz: SDK mesajı yalnız bu reddi sınıflamak için okur (`reason: "fee_requote_required"`); `Lunixi.Wallet.Values.fee_requote_required?/1` iki kodu da tanır. 422 `WALLET_BULK_INSUFFICIENT_FUNDS` tutarları `details` içindedir.

Kart harcaması teklifi (`operationType` `CARD_AUTH`): gerçek bir kart harcamasında alınacak ücreti görmek için isteğe bağlı `merchantCode` (işyeri kodu, 4 rakam), `spendRegion` (`DOMESTIC`, `INTERNATIONAL`) ve `cardEntryMode` (`CONTACTLESS`, `CHIP`, `ECOMMERCE`, `OTHER`) alanlarını gönderin. Göndermediğiniz alan harcamada bilgi gelmemiş sayılır: o alana bakan ücret kuralı uygulanmaz. Başka bir `operationType` ile gateway bu alanları reddeder (400 `WALLET_VALIDATION`). Değerler: `Lunixi.Wallet.Values.fee_spend_regions/0`, `fee_card_entry_modes/0`.

Kartla yükleme teklifi (`operationType` `TOPUP_CARD`): karttan yükleme tutarı çekilir, ücret ve vergisi cüzdana geçen tutardan düşer. Ücret + vergi tutardan küçük değilse teklif `amountTooLow: true` taşır ve bu tutarla yükleme, kart çekilmeden reddedilir (422 `WALLET_TOPUP_AMOUNT_TOO_LOW`, `Lunixi.Wallet.Values.fee_error_codes().topup_amount_too_low`): müşteriden daha yüksek bir tutar isteyin. Diğer hareketlerde `amountTooLow` her zaman `false` olur; alanı henüz göndermeyen gateway için `false` sayın.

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


### Abonelik, KYC, kimlik ve pazaryeri

Bu modüllerin her biri tek bir rota tablosunu çağırır (`Lunixi.Subscriptions.Values.routes/0`, `Lunixi.Kyc.Values.routes/0`, `Lunixi.Identity.Values.routes/0`, `Lunixi.Marketplace.Values.routes/0`; diğer Lunixi SDK'larıyla aynı tablolar). Bir rota gövde alanlarını listeler ya da gateway'in doğruladığı serbest bir map alır; filtrelerini ve `Idempotency-Key` kuralını da tanımlar. Bilinmeyen alan veya filtre, eksik alan, kümesi dışındaki değer ya da rotanın almadığı bir anahtar her istekten önce `{:error, %Lunixi.Error{kind: :invalid}}` döndürür (`SUBSCRIPTION_FIELD`, `KYC_FILTER`, `MARKETPLACE_VALUE`, `IDEMPOTENCY_KEY_NOT_ACCEPTED` …). Abonelik ve pazaryeri tutarları gövdelerde, filtrelerde ve yanıtlarda küçük birim string'idir (`"0"` ücretsiz plandır). Listeler `%Lunixi.Page{}` döndürür; abonelik, plan, müşteri, kart, fatura ve denetim kaydı listelerinde `next_cursor` değerini `pageToken` olarak geri gönderin.

```elixir
# Yenilemeler alıcıyı bu kayıttan alır: kimlik ve fatura bilgileri zorunludur.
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

`Customers.upsert/3` `name`, `surname`, `email`, `gsmNumber`, `identityNumber`, `billingAddress`, `billingCity`, `billingCountry` ve `billingZipCode` ister (`billingContactName` ve teslimat alanları isteğe bağlıdır; `phone`, `locale` ve `metadata` kabul edilmez); gateway eksik veya geçersiz alanı `Lunixi.Subscriptions.Values.customer_error_codes/0` ile yanıtlar. Abonelik oluşturmak, başlıkta ve gövdede gönderilen sabit bir anahtar ister; plan, müşteri, kart, plan değişikliği ve tahsilat yeniden denemesi yazımları ile KYC oturumları isteğe bağlı anahtar alır (1–255 yazdırılabilir karakter). Kartlar checkout SDK'sının `paymentMethodToken` değeriyle eklenir; kart numarası alanı reddedilir. `Lunixi.Subscriptions.Portal.create_sdk_session/4` tarayıcı portal SDK'sının ihtiyaç duyduğu dört değeri, `Lunixi.Subscriptions.portal_url/2` ise bir linkin barındırılan portal adresini döndürür.

`Lunixi.Kyc.create_session/3` `person` veya `company` (`customerType` ile birlikte `customer` olarak gönderilir) ve `metadata` (`evidenceContextJson` olarak gönderilir) alır; `list_sessions/2` yalnız `limit` ve `cursor` kabul eder. Sonucun belirleyicisi `kyc.*` webhook'udur (`Lunixi.Kyc.Events`); `Lunixi.Kyc.assurance_meets?/2` güvence seviyelerini karşılaştırır. `Lunixi.Identity` bir `traceId` için karar değil, cihaz ve hesap ilişkilendirme sinyalleri döndürür; `Lunixi.Identity.device_shared?/2` birden fazla hesabın kullandığı cihazı işaretler.

```elixir
sellers = [
  %{subDealerId: "d_alice", amountMinor: "60000"},
  %{subDealerId: "d_bob", amountMinor: "40000"}
]

{:ok, response} =
  Lunixi.Marketplace.create_checkout_intent(MyApp.Lunixi, intent, sellers, "ALL_OR_NOTHING", stored_key)
```

Satıcı parçalarının toplamı `amount` değerine eşit olmalıdır (`MARKETPLACE_TOTAL`); parçalar gövdenin içinde değil, argüman olarak verilir. Token içermeyen checkout yanıtı boş sayfa yerine hata döner. `charge_marketplace_card2d/5` ve `charge_marketplace_card3d/5` tam ticari bağlamı ister (`amount`, `currency`, `orderId`, `card`, `ip` ile `buyer`, `billingAddress`, `basketItems`, `PHYSICAL` kalem için `shippingAddress`; eksik sipariş alanları yollarıyla `ORDER_DETAILS_REQUIRED` döner); kart verisi asla loglanmaz ve hatanın parçası olmaz. Bölünmüş checkout idempotency anahtarı ister, kart tahsilatları isteğe bağlı anahtar alır (ödemelerde olduğu gibi boşluksuz 16–128 yazdırılabilir karakter).

### Adres sözlüğü

`Lunixi.Reference.list_provinces/1`, `list_districts/2` (`"01"`–`"81"`) ve `list_neighborhoods/2` `ADDRESS` giriş alanlarının kodlarını döndürür. Boş liste o seviyenin henüz yayımlanmadığını gösterir.
## Webhook ve kalıcı tekrar koruması

```elixir
{:ok, event} = Lunixi.Webhook.verify(ham_govde, baslik_ciftleri,
  secrets: [System.fetch_env!("LUNIXI_WEBHOOK_SECRET")])
```

Ham baytları JSON middleware'den önce doğrulayın; yinelenen başlıkları gizlemeden çift listesi olarak aktarın. OTP HMAC ve sabit zamanlı karşılaştırma kullanılır. İmza event ID, zaman damgasının birebir metni ve ham gövdeyi kapsar. Varsayılan tolerans 5 dakika, aralık 1–900 saniyedir; kapatılamaz. `now` yalnız güvenilir test saatidir. İmzalı gövdede `type` gerekir; başlık/JSON tekrarları ve ID/tür uyuşmazlığı reddedilir. En fazla üç secret rotasyon sağlar.

İmza doğrulama olay kaydı oluşturmaz. SQLite için uygulamanıza ayrıca `{:exqlite,"~> 0.43.0"}` ekleyin:

```elixir
:ok = Lunixi.SqliteInbox.ensure_schema(connection)
{:ok, uygulandi} = Lunixi.SqliteInbox.process(connection,merchant_scope,event,fn transaction ->
  dogrulanmis_siparisi_isle(transaction,event)
end)
```

Sipariş/outbox güncellemesi ve tekrar kaydı aynı transaction içinde commit edilir. Callback hata verirse marker da geri alınır. Tekrar callback'i çalıştırmaz; aynı ID farklı gövdeyle gelirse reddedilir. Bağlantı transaction boyunca tek sürecin olmalıdır; süreçler ayrı bağlantı kullanır. Native busy timeout'u kısa tutun (örnek 100 ms); kilit/depolama hatasında sağlayıcı tekrarına izin veren HTTP hatası dönün. Merchant scope ayırın, marker'ları replay politikanız boyunca saklayın. Harici yan etkiler outbox worker'da yürür. Depolama hatasına 2xx dönmeyin. Örnek yalnız doğrulanmış bildirim kaydeder, siparişi tamamlamaz.

Inspect/JSON ve OTP süreç durumunda secret/gövde gizlenir; açık veri/ham gövde erişimcileri ve ham map'ler yine müşteri bilgisi içerebilir, loglanmaz. BEAM belleği için sıfırlama garantisi verilmez.

```sh
mix format --check-formatted
mix compile --warnings-as-errors
mix test
mix credo --strict --only warning
mix deps.audit
mix hex.audit
mix hex.build
```

Testler gerçek TLS, sentetik çapraz dil vektörleri, eşzamanlı token, form enjeksiyonu, SQLite geri alma/yeniden başlatma/tekrar senaryolarını kapsar. OpenSSL yalnız test sertifikası üretmek için kullanılır. Credo uyarı/güvenlik kontrolleri çalışır; Dialyzer analizi iddia edilmez. [Güvenlik](../SECURITY.md) · [Katkı](../CONTRIBUTING.md) · [MIT](../LICENSE)

## Mağaza içi entegrasyon örneği

Kaynak [CheckoutPresentation adaptörü](https://github.com/Lunixi-Payment/lunixi-elixir/blob/main/examples/checkout_presentation.exs), mevcut `Lunixi.CheckoutHTML.render/2` yöntemini çağırır. `present(response.data, nonce: nonce)` varsayılan olarak `{:ok, {:html, fragment}}`; açık `mode: :hosted` ise yalnız doğrulanmış `{:ok, {:redirect, url}}` döndürür. Örneği kendi yetkili mağaza controller’ınızda yükleyip yerel CSRF ve no-store denetimini uygulayın. Mevcut yanıt zaten `paymentPageUrl` alanını korur; tarayıcı ve yönlendirme token’ları bağımsızdır.
