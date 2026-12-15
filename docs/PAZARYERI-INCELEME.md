# Pazaryeri dalı incelemesi (2026-12-15)

İncelenen: `origin/pazaryeri-hizli-teslimat` @ 613671e ("devam ediyor"). Backend testleri o dalda geçiyor (937). Bu belge
dalın **canlıya çıkabilmesi** için gerekenleri sıralar; dalın yazarı için yapılacaklar listesidir. Dal `main`'e
birleşirse migration API açılışında **otomatik olarak canlı veritabanına uygulanır** ve uçlar canlıya açılır: aşağıdaki
"Engelleyici" maddeler kapanmadan birleştirilmemeli.

## Engelleyici (birleşmeden önce)

| # | Bulgu | Neden önemli | Öneri |
|---|---|---|---|
| E1 | **Sahte ödeme sağlayıcısı varsayılan ve imza anahtarı koda gömülü.** `MARKETPLACE_PAYMENT_PROVIDER` varsayılanı `mock`; `MockMarketplacePaymentProvider` webhook anahtarı tanımsızsa `"rebi-mock-webhook-secret"` kullanır | Depo herkese açık. Canlıda herkes bu anahtarla geçerli imzalı `POST /webhooks/marketplace/payment` gönderip ödenmemiş siparişi **"ödendi"** yaptırabilir; satıcı ürünü gönderir, defterde para görünür | Canlıda (`insecure_auth_allowed()` kapalıyken) `mock` sağlayıcı **reddedilsin** (checkout ve webhook 503); gömülü varsayılan anahtar kaldırılsın, anahtar yoksa doğrulama `False` |
| E2 | **Stok fonksiyonları herkese açık.** `marketplace_reserve_stock`, `marketplace_consume_reservation`, `marketplace_release_reservation` `SECURITY DEFINER`; `EXECUTE` yetkisi geri alınmamış (Postgres varsayılanı `PUBLIC`) | Supabase REST'te `/rest/v1/rpc/…` ile **anon anahtarla** çağrılabilir: tüm stok rezerve edilip satış durdurulabilir ya da stok düşürülebilir. Tabloların RLS'i bunu engellemez (fonksiyon tablo sahibi yetkisiyle çalışır) | Migration'a: `revoke execute on function public.marketplace_… from public, anon, authenticated; grant execute … to service_role;` (üç fonksiyon için) |
| E3 | **Veriler yalnızca bellekte.** `get_marketplace_repo()` her zaman `InMemoryMarketplaceRepository` döner; migration'daki 20 tablo hiç kullanılmıyor | Canlıda API 2 işçiyle çalışıyor: bir siparişin bir işçide açılıp diğerinde bulunamaması, her deploy'da tüm satıcı/sipariş/defter kaydının silinmesi demek. Ödenmiş siparişler kaybolur | Supabase deposu yazılmadan pazaryeri uçları canlıda açılmamalı (ör. `MARKETPLACE_ENABLED` bayrağı, varsayılan kapalı; router yalnız açıkken eklenir) |
| E4 | **iyzico webhook biçimi iyzico'nunki değil.** Uç `X-Marketplace-Signature` başlığı ve `event_id / provider_payment_id / status` alanları bekliyor; iyzico kendi imza başlığı ve alan adlarıyla gönderir | Gerçek sağlayıcıyla ödeme onayı hiç gelmez (ya da yanlış doğrulanır) | iyzico'nun pazaryeri/webhook belgesine göre ayrı doğrulayıcı + alan eşlemesi; sandbox'ta uçtan uca deneme |

## Yüksek

| # | Bulgu | Öneri |
|---|---|---|
| Y1 | `POST /merchant/apply` oturumsuz çağrılabiliyor ve `owner_user_id` gövdeden alınıyor: biri başkasının kullanıcı kimliğini **sahip** olarak yazabilir | Başvuru oturum zorunlu olsun; sahip yalnızca JWT `sub` |
| Y2 | Checkout idempotency tekrarında sipariş **kullanıcı kontrolü olmadan** dönüyor (adres anlık görüntüsü dahil) | `existing["user_id"] != req.user_id` ise 409; anahtar kullanıcıya göre kapsamlansın |
| Y3 | Ödeme sonrası `consume_reservation` yalnızca `held` satırları tüketir. Rezervasyon süresi dolup başka bir rezervasyon sırasında `expired` yapılmışsa ödeme alınmış ama stok düşmemiş olur (fazla satış) | `consume` dönen sayıyı sepet satır sayısıyla karşılaştırsın; eksikse sipariş "stok sorunu" durumuna ve iade akışına |
| Y4 | Hesap silme: `orders.user_id`'de yabancı anahtar yok, sipariş adres/telefon anlık görüntüleri hesap silinince kalır | Mevcut hesap silme akışına pazaryeri eklenmeli: fatura için yasal saklama gereken alanlar kalır, kişisel veri anonimleşir (KVKK + VUK saklama süresi) |

## Orta / küçük

- `X-Admin-Key` karşılaştırması sabit zamanlı değil (`==`) → `hmac.compare_digest`.
- Checkout `return_url` yalnızca `https://` ile başlıyor mu diye bakılıyor; mevcut mağazadaki `is_safe_redirect` kullanılmalı (açık yönlendirme).
- `marketplace_sync_branch_location` fonksiyonunda `set search_path` yok (Supabase linter uyarısı).
- `create extension postgis` canlı Supabase'de açık mı? Değilse migration açılışta hata verir; önce panelden açılmalı ya da migration buna dayanıklı olmalı.
- Telefon "şifreli" alanı (`phone_encrypted`) için şifreleme kodu yok; anahtar yönetimi tanımlanmalı.

## Ürün kararları (dal yazarı + ürün sahibi)

1. **Mevcut mağaza (`/store`, tek satıcılı vitrin, şu an kapalı) ile pazaryeri ilişkisi.** Kullanıcıya iki ayrı mağaza
   gösterilmemeli. Öneri: pazaryeri, Rebi'nin kendi ürünlerini (1P) de taşıdığı için vitrinin yerini alsın; `/store`
   uçları geçiş süresince pazaryerine yönlensin.
2. **İlk sürüm kapsamı.** Kurye (hızlı teslimat) + kargo + 3P satıcı + iade hakemliği birlikte büyük bir yüzey. Öneri:
   v1 yalnızca 1P (Rebi ürünleri) + kargo + iyzico; 3P satıcı ve kurye v2.
3. **Arayüz.** Mobil ve web'de hiç ekran yok: ürün listesi, rutin sepeti, adres, ödeme, sipariş takibi, iade; satıcı ve
   yönetici paneli.
4. **Hesaplar ve hukuk.** iyzico pazaryeri sözleşmesi (alt üye işyeri), Geliver, kurye sağlayıcısı; mesafeli satış
   sözleşmesi + ön bilgilendirme metni, iade/cayma, e-fatura/e-arşiv, KVKK aydınlatma güncellemesi.
