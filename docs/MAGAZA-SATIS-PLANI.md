# Mağaza: satışa açılma durumu ve plan (2026-12-15)

Soru: "Platformumuzdan (web + mobil) ürün satışı için gereken işler ne seviyede?" Kısa cevap: **vitrin hazır, satış
zinciri hiç yok.** Ödeme, sipariş, adres, kargo, fatura ve satış sözleşmeleri kodda ve hesaplarda eksik.

## 1. Bugünkü durum (main @ 7472577, canlı)

| Katman | Var | Yok |
|---|---|---|
| **Katalog** | `store_products` tablosu (fiyat, KDV, stok bayrağı, görsel, `external_ref`), `/store/products`, ürün detayı, sorun/rutin/Rafım filtresi | **Gerçek ürün yok.** Tablo boş; canlıda görünen 82 kalem, içerik doz tablosundan üretilen yedek katalog (ör. "Meyan · glabridin %0.03-0.1"). Hepsi `coming_soon`, hiçbirinde fiyat yok |
| **Sepet** | Web: tarayıcıda sepet, `/store/quote` sunucu fiyatıyla doğrulama, 20 satır / 10 adet sınırı | Mobil sepet yok (bilinçli: satış web'de) |
| **Ödeme** | `CommerceProvider` arayüzü + `/store/checkout` (bağdaştırıcı yoksa 503) | **Hiçbir bağdaştırıcı kayıtlı değil** → `/store/status` `open:false`; ödeme dönüşü (callback) ucu yok |
| **Sipariş** | — | Sipariş tablosu, durumlar (ödendi / hazırlanıyor / kargoda / teslim / iade), "Siparişlerim" sayfası, stok düşümü |
| **Adres ve teslimat** | — | Teslimat/fatura adresi formu, kargo ücreti kuralı, kargo firması, takip numarası |
| **Fatura** | — | e-Arşiv fatura (entegratör) |
| **Hukuk** | KVKK, çerez, Plus (dijital abonelik) satış sözleşmesi, cayma/iade sayfası | **Fiziksel ürün** için ön bilgilendirme formu + mesafeli satış sözleşmesi, 14 gün cayma, ürün iade adımları; satıcı künyesi (unvan, VKN, MERSİS) |
| **Web arayüzü** | `/magaza` vitrin + ürün sayfası + sepet çekmecesi | Sepette "Satın al" kalıcı devre dışı; ödeme adımı, sonuç sayfası, sipariş takibi yok |
| **Mobil arayüz** | Rafım, rutin adımına uyan ürünü bulup web'deki `/magaza`'yı açıyor | Uygulama içinde mağaza sekmesi/ürün sayfası yok; sipariş takibi yok. Fiziksel üründe mağaza kuralları kendi ödememize izin verir (IAP gerekmez) |
| **Yönetim** | Ürünler Supabase panelinden elle | Sipariş yönetimi (hazırlandı, kargoya verildi, iade), fiyat/stok düzenleme ekranı |

Ek bulgu: `/store/checkout` dönüş adresi yalnız `https://` ile başlıyor mu diye bakılıyor; herhangi bir siteye
yönlendirmeye açık. Kendi alan adımızla sınırlanmalı.

Arkadaşın `pazaryeri-hizli-teslimat` dalı aynı işin çok satıcılı ve kuryeli büyük sürümü; birleşmeye hazır değil
([PAZARYERI-INCELEME.md](PAZARYERI-INCELEME.md)).

## 2. Kodla yapılacaklar (hesap gerekmeden yazılır, sandbox/sahte sağlayıcıyla test edilir)

| Adım | İş | Bitti sayılır |
|---|---|---|
| M1 | **Sipariş modeli:** `store_orders` + `store_order_items` (fiyat ve adres anlık görüntüsü, durum makinesi, idempotency, RLS kapalı, yalnız service_role); hesap silmede kişisel alanların anonimleşmesi | Migration + birim testleri |
| M2 | **Ödeme bağdaştırıcısı (iyzico Checkout Form):** ödeme başlat → iyzico sayfası → dönüşte sunucu iyzico'dan sonucu **kendisi sorgular** (sahte "ödendi" bildirimi kabul edilmez); tutar eşleşmesi; tekrar dönüşe dayanıklı. Anahtar yoksa mağaza kapalı kalır | Sahte HTTP ile testler; sandbox anahtarıyla elle deneme |
| M3 | **Checkout akışı (web):** adres formu, ön bilgilendirme + mesafeli satış onayı, kargo ücreti, toplam; ödeme sonrası `/magaza/siparis/:id` sonuç sayfası | Uçtan uca sandbox ödeme |
| M4 | **Siparişlerim (web + mobil):** liste + detay + kargo takip bağlantısı; mobilde "Ben" altında | Testler |
| M5 | **Mobil mağaza:** uygulama içi vitrin + ürün sayfası; satın alma adımı uygulama içi tarayıcıda (Custom Tab / SFSafariViewController) web checkout'u açar, dönüşte sipariş ekranına döner | Widget testleri |
| M6 | **Yönetim:** sipariş listesi, durum değiştirme (hazırlandı / kargoya verildi + takip no / iptal / iade), fiyat ve stok düzenleme; yönetici anahtarıyla korunur | Testler |
| M7 | **Bildirimler:** sipariş alındı / kargoya verildi e-postası (SMTP Faz 1'e bağlı), mobil bildirim | — |
| M8 | **Satış metinleri:** fiziksel ürün ön bilgilendirme + mesafeli satış + iade taslakları (hukukçu onayı gerekir) | Taslaklar sitede, "taslak" işaretli |
| M9 | Dönüş adresini kendi alan adına sınırla (açık yönlendirme) | Test |

## 3. Senden gerekenler (kodla çözülmez)

1. **Satılacak ürünler:** gerçek ürün listesi, fotoğraflar, INCI, fiyat, KDV oranı, stok. (Rebi'nin kendi ürünleri mi,
   başka markaların ürünleri mi?)
2. **Şirket bilgileri:** satış yapacak tüzel/şahıs şirketi, vergi levhası, MERSİS, adres (künye ve sözleşmeler için).
3. **Ödeme hesabı:** iyzico üye işyeri başvurusu (açılışı ücretsiz; satış başına komisyon kesilir). Önce **sandbox**
   anahtarıyla, para hareketi olmadan geliştiririz.
4. **Kargo:** anlaşmalı kargo (ya da toplu kargo hizmeti) ve kargo ücreti kuralı (ör. X TL üstü ücretsiz).
5. **e-Arşiv fatura:** entegratör hesabı (ilk sürümde faturayı elle kesmek de mümkün).
6. **Hukuk onayı:** M8 taslakları.

## 4. Karar noktaları

**Karar (2026-12-15):** altyapı **pazaryeri dalı**, ödeme **iyzico**. Çalışma `pazaryeri-duzeltme` dalında
(`origin/pazaryeri-hizli-teslimat` üzerine) yürür: önce [PAZARYERI-INCELEME.md](PAZARYERI-INCELEME.md) engelleyicileri,
sonra §2'deki M3–M8 karşılıkları pazaryeri uçları üzerine kurulur. Main'deki `/store` vitrini geçişte pazaryerine yönlenir.

- **Hangi altyapı?** (a) Main'deki basit tek satıcılı mağazayı M1–M9 ile tamamlamak (öneri: en kısa yol, Rebi'nin kendi
  ürünleri için yeterli) ya da (b) arkadaşın pazaryeri dalını düzeltip onun üzerinden gitmek (çok satıcı + kurye; çok
  daha büyük iş). (a) seçilirse pazaryeri ileride üstüne kurulabilir; iki ayrı mağaza gösterilmemeli.
- **Ödeme sağlayıcısı:** iyzico (öneri; Türkiye'de yaygın, sandbox ücretsiz) ya da PayTR.
