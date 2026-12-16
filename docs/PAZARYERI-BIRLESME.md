# Pazaryeri dalının main'e birleşmesi ve satışın açılması

Dal: `pazaryeri-duzeltme` (Abdullah Emre'nin `pazaryeri-hizli-teslimat` dalı + düzeltmeler). Main'in son hâli (7472577) dala birleşmiş durumda; çakışma yok.

## Birleşince canlıda ne olur (bayrak kapalıyken)

`MARKETPLACE_ENABLED` tanımlı değilse ya da `0` ise:

- **API:** `/marketplace/*`, `/merchant/*`, `/admin/marketplace/*` uçları yüklenmez. `/store/status` `{"open": …, "marketplace": false}` döner; eski vitrin aynen çalışır.
- **Web:** Mağaza eski vitrin olarak kalır (satın alma kapalı). `/magaza/odeme`, `/magaza/siparislerim` ve `/panel` sayfaları açılır ama içleri boştur (`/panel` "yetkin yok" der).
- **Mobil:** Rafım'daki mağaza düğmesi eskisi gibi web vitrinine gider; uygulama içi mağaza yalnız `marketplace: true` iken açılır.
- **Veritabanı:** API açılırken iki dosya **birer kez** uygulanır (`rebi_schema_migrations` kaydı):
  - `20261210100000_marketplace_core.sql`
  - `20261216120000_marketplace_return_photos.sql`: iade fotoğrafları için özel `return-photos` deposu (herkese kapalı; yükleme ve görüntüleme yalnız sunucu üzerinden).

  Sonuç:
  - 20 yeni tablo oluşur; mevcut tablolara dokunulmaz. Hepsinde RLS açık; anon ve authenticated için tüm yetkiler kaldırılmış, yalnız backend (service_role) erişir.
  - `pgcrypto` ve `postgis` (extensions şemasında) eklentileri açılır.
  - Stok fonksiyonları yalnız service_role'e açıktır.
  - Dosyadaki tüm ifadeler tekrar çalıştırılabilir (`if not exists`, `drop trigger if exists`, koşullu insert).
- **Hesap silme:** Pazaryeri tablolarındaki kişisel veriler anonimleştirilir ve iade fotoğrafları silinir; sipariş kayıtları yasal saklama için kalır. Tablo ya da depo yoksa adım atlanır. Başka bir hata olursa hesap silme durur (veri yarım silinmesin diye).

> Uyarı: Migration dosyaları canlıya uygulandıktan sonra **değiştirilemez**; çalıştırıcı sağlama toplamı farkında açılışı durdurur. Sonraki şema değişiklikleri yeni bir migration dosyasıyla yapılır.

Geri alma: Bayrağı kapatmak (`MARKETPLACE_ENABLED=0`) pazaryerini tamamen devre dışı bırakır. Tablolar boş ve erişilemez olarak kalır; silmek gerekmez.

## Satışı açmadan önce

Sunucu `deploy/.env.api`:

| Değişken | Değer |
|---|---|
| `MARKETPLACE_ENABLED` | `1` |
| `MARKETPLACE_PUBLIC_API_URL` | API'nin https kök adresi (iyzico sonucu buraya döner) |
| `MARKETPLACE_PAYMENT_PROVIDER` | `iyzico` |
| `IYZICO_API_KEY`, `IYZICO_SECRET_KEY` | iyzico panelinden. Önce sandbox, sonra canlı. |
| `IYZICO_BASE_URL` | sandbox: `https://sandbox-api.iyzipay.com`, canlı: `https://api.iyzipay.com` |
| `MARKETPLACE_CARGO_PROVIDER` | boş: satıcı takip numarasını elle girer |
| `MARKETPLACE_COURIER_PROVIDER` | boş: hızlı kurye kapalı |
| `MARKETPLACE_ADMIN_USER_IDS` | yönetici Supabase kullanıcı kimlikleri (virgülle) |
| `MARKETPLACE_PIN_PEPPER` | uzun rastgele değer (kurye PIN'i için) |
| `MARKETPLACE_ESCROW_LOOP` | boş bırak (açık). Alıcı teslim onayı vermezse satıcı hak edişi kargoda 72, kuryede 24 saat sonra API içindeki tur (15 dk'da bir) tarafından serbest bırakılır. API birden çok işçiyle çalıştırılırsa yalnız birinde açık bırak (`0` ile kapatılır). |

`MARKETPLACE_ALLOW_MOCK_PAYMENTS` ve `API_ALLOW_INSECURE_AUTH` canlıda **tanımlanmamalı**.

Ayarlardan sonra yapılacaklar:

1. Rebi mağazasını yönetecek hesabı satıcıya ekle: yönetici olarak `POST /admin/marketplace/merchants/{1P satıcı}/members` (`user_id`, `role: owner`).
2. `/panel` → Ürünler sekmesinde gerçek fiyat ve stokları gir.
3. Sandbox kartıyla baştan sona dene:
   - ödeme → Siparişlerim
   - panelde onay → takip numarası → teslim edildi
   - iade talebi (fotoğraflı) → satıcı panelinden kabul / itiraz → itirazsa Yönetim'den sonuçlandırma
4. Mobilde (gerçek telefon) ödeme sonrası uygulamaya dönüşü dene.

## Hâlâ insan kararı/işi gerektirenler

- Ürün ön bilgilendirme ve mesafeli satış metinleri taslak: hukukçu onayı.
- `frontend/src/lib/company.js`: MERSİS ve telefon boş.
- Kargo anlaşması ve e-Arşiv fatura.
- Bildirimler: e-posta yok (kendi SMTP bekleniyor). Yeni sipariş ve iade talepleri için `/panel` düzenli kontrol edilmeli.
- Ödeme kuruluşu tarafında satıcıya aktarım (iyzico alt üye işyeri onayı) yalnız sandbox anahtarlarıyla denenebilir; kod hazır, gerçek deneme bekliyor.
