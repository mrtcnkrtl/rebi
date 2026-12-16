# Mağaza varlıkları (Faz G4)

Google Play ve App Store formlarına yapıştırılacak metinler ve ekran görüntüleri. Hesaplar ve gönderim sizde
(`MOBIL-YAYIN.md`); burada **hazır, karakter sınırı doğrulanmış** içerik var. Metinler taslaktır: yayından önce sorumlu
kişi (ve KVKK danışmanı) okuyup onaylamalıdır. Tıbbi iddia yoktur ("tedavi eder", "teşhis koyar" geçmez; App Store
1.4.1 ve Play sağlık politikası).

## 1. Temel bilgiler

| Alan | Değer |
| --- | --- |
| Paket / bundle | Android ve iOS `com.rebiovil.mobile` |
| Sürüm | 1.3.1 (derleme 27) — kesin konum izni kaldırıldı, hata raporları kendi sunucumuzda, makyaj → temizleme hatırlatması düzeltmesi (1.3.0 (26): Cilt yolculuğu) |
| Kategori (öneri) | **Play:** Güzellik (Beauty). **App Store:** Yaşam Tarzı (Lifestyle). "Sağlık ve Fitness" seçmek sağlık incelemesini ağırlaştırır; Rebi tanı koymadığı için gerekmez |
| Fiyat | Ücretsiz, **reklam içerir** (ücretsiz kullanıcıya AdMob banner). **Uygulama içi satın alma var**: Rebi Plus / Pro / Max, aylık ve yıllık abonelik (RevenueCat; `MOBIL-ABONELIK.md`). Play "Reklam içerir" beyanı **Evet** olmalı |
| Yaş derecelendirmesi | Çocuklara yönelik değil; sağlık / sohbet içerikli, kullanıcı içeriği yok (`MOBIL-YAYIN.md` §8) |
| Gizlilik politikası URL'si | `https://rebiovil.com/privacy-policy` (canlı) |
| Destek e-postası / URL | **sizden** |
| Hesap silme | Uygulama içinde: Ben → Hesap ve gizlilik → "Hesabı kalıcı olarak sil". Play ayrıca **web'de silme talebi URL'si** ister (**sizden**) |

## 2. Türkçe

- **Ad** (≤30): `Rebi: Cilt Bakım Asistanı`
- **Alt başlık, iOS** (≤30): `Kişisel cilt bakım rutini`
- **Kısa açıklama, Play** (≤80): `Yapay zekâ ile kişisel cilt rutini, günlük takip ve zamanında hatırlatmalar.`
- **Anahtar kelimeler, iOS** (≤100): `cilt bakımı,cilt rutini,yüz bakımı,güneş kremi,SPF,nemlendirici,su takibi,cilt analizi,dermokozmetik`
- **Tanıtım metni, iOS** (≤170): `Cildini tanıyan bakım asistanı: kişisel rutin, bugünün hava durumuna göre güneş kremi kararı ve zamanında hatırlatmalar.`
- **Tam açıklama** (≤4000): [`play-tam-aciklama-tr.txt`](play-tam-aciklama-tr.txt) (~3.500 karakter, 1.3.0 ile
  güncellendi: Cilt yolculuğu, cilt günlüğü, haftalık paylaşım, Rebi Plus, reklam). App Store'da da aynı metin
  kullanılır; yalnız iki satırı değiştirin: "E-postayla ya da Google ile" → "E-postayla, Google ya da Apple ile" ve
  "Google Play hesabından" → "App Store hesabından".

- **Yenilikler / sürüm notu** (Play ≤500, iOS ≤4000):

```text
1.3.1: Makyaj yaptım dediğin akşam temizleme hatırlatması artık uygulama kapalıyken de kuruluyor. Konum yalnızca yaklaşık (~1 km) kullanılıyor; kesin konum izni kaldırıldı. Daha hızlı hata düzeltmeleri için iyileştirmeler.

(1.3.0) Yeni: Rebi ile Cilt yolculuğu! Günde iki dakikalık bölümlerle cildini tanı, gerçek hayatta minik görevlerle seri yap; cilt sorununa göre sana özel yol açılır.
```

## 3. English

- **Name** (≤30): `Rebi: Skincare Assistant`
- **Subtitle, iOS** (≤30): `Your personal skincare routine`
- **Short description, Play** (≤80): `AI-guided skincare routine, daily tracking and well-timed reminders.`
- **Keywords, iOS** (≤100): `skincare,skin routine,face care,sunscreen,SPF,moisturizer,water tracker,skin analysis,dermocosmetic`
- **Promotional text, iOS** (≤170): `A skincare assistant that knows your skin: a personal routine, a sunscreen call based on today's weather, and reminders at the right time.`
- **Full description** (≤4000): [`play-tam-aciklama-en.txt`](play-tam-aciklama-en.txt) (~3,500 characters). For the
  App Store change "email or Google" → "email, Google or Apple" and "Google Play account" → "App Store account".

- **What's new:**

```text
1.3.1: When you log makeup, the evening cleansing reminder is now set even if the app is closed. Location is approximate only (~1 km); the precise location permission has been removed. Improvements for faster bug fixes.

(1.3.0) New: Skin Journey with Rebi! Get to know your skin in two-minute chapters, keep a streak with tiny real-life tasks, and unlock a path tailored to your skin concern.
```

## 4. Ekran görüntüleri

Üretim (gerçek yazı tipleri ve gerçek ekran koduyla), her arayüz dili (TR, EN) için ayrı:

```bash
cd mobile
REBI_STORE_SHOTS=1 flutter test test/store_screenshots_test.dart   # ham: build/store/<dil>/{apple-6.9,play-telefon}
python3 tool/store_frames.py                                       # çerçeveli: build/store/framed/<dil>/ (Pillow gerekir)
```

Çerçeveli görseller (1320×2868, App Store iPhone 6,9") başlık + alt satır + telefon içinde ekran görüntüsüdür; başlıklar
`tool/store_frames.py` içindeki `SHOTS` tablosundadır. Sıra (App Store, 10 görsel): 01 Bugün · 02 Rutin · 03 Rebi sohbet ·
04 Cilt yolculuğu · 05 Rebi · 06 Hatırlatıcılar · 07 Su · 08 Geçmiş · 09 Rafım · 10 Karanlık mod. **Play en fazla 8 telefon
görseli** kabul eder: Play setinde Rafım ve karanlık mod yoktur (01–08), betik sınırı aşan seti üretmez. Mağaza verisinde son 30 günün düzenli kayıtları vardır. Mağaza görüntülerinde
örnek gün "dengeli" risk düzeyindedir (vitrinde kırmızı kriz uyarısı görünmesin); İngilizce örnek kişi "Emma".
Play telefon görüntüleri iki biçimde vardır: ham, çerçevesiz `build/store/<dil>/play-telefon/` (1080×2160) ve başlıklı,
çerçeveli `build/store/framed/<dil>/play-telefon/` (1080×1920, 9:16, 24 bit PNG, alfasız, 8 görsel).
Play Console'a **çerçeveli seti** yükleyin (Play en az 2, en çok 8 telefon görüntüsü ister); sıra yukarıdaki gibidir ve
yükleme sırası mağazadaki sıradır. Türkçe set varsayılan dil, İngilizce set İngilizce mağaza girişi içindir.

Dikkat:

- Veri **örnek hesaptır** ("Ayşe", dolu bir gün; sözleşme örnek yanıtlarından). Sohbet yanıtı örnek metindir: gerçek
  cihazdan alınmış gerçek bir yanıt isterseniz, kişisel veri göstermeyen bir demo hesapla telefondan çekin
  (`MOBIL-MUSTERI-DEMOSU.md`'deki hazırlıkla).
- Mağazalar ekran görüntüsünün uygulamayı **gerçekten gösterdiğini** ister: çerçeveye yazı eklemek serbesttir, olmayan
  bir özelliği göstermek değildir. Hepsi bu sürümde vardır.
- Biçimler: iPhone 6,9" (1320×2868), iPhone Duo dış (1398×2034) ve iç ekran (2007×2853), iPad 13" (2064×2752).
  App Store Connect'te Duo için tek yuva (`APP_IPHONE_DUO`) var; iç ekran seti yüklendi. iPad setinde su kaydı yerine
  yoktur (alttan açılan pencere çerçevede kesilir).
- Ürün sayfası başlığı (3840×1646) ve arama sonucu görseli (3840×2560), iOS 27: `python3 tool/store_creatives.py` →
  `build/store/creatives/<dil>/`. Önemli içerik Apple'ın güvenli alanındadır.
- Apple Watch görüntüsü yoktur: Rebi'nin watchOS uygulaması yok; App Store yalnızca Watch uygulaması olanlara izin verir.
- **Play öne çıkan görsel** (özellik grafiği, 1024×500, PNG, ≤ 15 MB): `python3 tool/play_feature_graphic.py` →
  `build/store/play-feature/<dil>/feature-graphic-1024x500.png`. Sol tarafta ikon + ad + slogan + tek satır özellik,
  sağda iki telefon (Bugün, Rebi sohbet; süs). Metin sola toplanır, orta üst bölge boştur: Play'e tanıtım videosu eklenirse
  oynat düğmesi oraya biner. Türkçe sürümü varsayılan dil, İngilizce sürümü İngilizce mağaza girişi içindir.
  **Uygulama ikonları** hazır: Play Console için `mobile/assets/icon/play-store-512.png` (512×512), App Store için
  `mobile/ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png` (1024×1024, alfasız). İkisi de
  uygulama içindeki logodan üretilir; yeniden üretme: `mobile/README.md`.

## 5. Gizlilik formları

Veri tablosu ve işleyiciler [`MOBIL-YAYIN.md` §8](MOBIL-YAYIN.md)'dedir ve `PrivacyInfo.xcprivacy` ile aynıdır.
**1.2.0'dan beri reklam ve abonelik var**, formlar buna göre olmalı:

- **Play → Reklamlar:** "Uygulamada reklam var" = Evet. **Play → Reklam kimliği:** AdMob SDK reklam kimliğini kullanır →
  "Evet, reklam amaçlı" (manifestte `AD_ID` izni Google Mobile Ads ile birleşir; birleştirilmiş manifestte kontrol edin).
- **Play → Veri güvenliği:** mevcut beyana ekle: Cihaz veya diğer kimlikler → **Reklam veya pazarlama** amacı, üçüncü
  taraf **Google AdMob ile paylaşılır**; Satın alma geçmişi (abonelik) → uygulama işlevi. Uygulama içi kullanım olayları
  (Cilt yolculuğu analitiği) → Uygulama etkinliği.
- **App Store → App Privacy:** Identifiers → Device ID (Third-Party Advertising, **Used for Tracking**), Usage Data →
  Advertising Data, Purchases → Purchase History (App Functionality). ATT izni istendiği için izleme beyanı şarttır.
- **2026-12-15 Konsol kontrolü:** Reklam, Reklam kimliği ve Veri güvenliği (paylaşılan: yaklaşık konum, uygulama
  işlemleri, cihaz kimlikleri → reklam; toplanan: ad, e-posta, kimlikler, işlem geçmişi, mesajlar, fotoğraflar, sağlık,
  kilitlenme/teşhis, uygulama etkinliği; silme bağlantısı `/destek`) güncel. "Konum izinleri" beyanı istenirse
  **doldurmayın**: neden eski paketlerdeki `ACCESS_FINE_LOCATION`; 1.3.1 (27) paketinde yalnız yaklaşık konum var, paket yüklenince kalkar.
- **1.3.1'den beri kilitlenme/teşhis** Firebase Crashlytics'e değil kendi API'mize (Supabase `app_error_reports`, kullanıcı kimliği yok, 90 gün) gider. Veri güvenliğinde "Kilitlenme günlükleri / Teşhis" = **toplanır, paylaşılmaz** olarak kalır; değişiklik gerekmez.
- Mağaza metninde "Reklam ve izleme yoktur" geçmemeli (eski metinde vardı, 2026-12-15'te kaldırıldı).

## 6. İnceleme notu (yapıştırılacak)

```text
Demo hesabı: <e-posta> / <parola> (e-posta onaylı, rıza adımları tamamlanmış, bir rutini olan hesap).
Giriş: e-posta + parola; ayrıca Google ile giriş (iOS'ta Apple ile giriş de). İnceleme için demo hesabı yeterlidir.
Konum izni isteğe bağlıdır: yalnızca hava / UV'ye göre öneri için, yaklaşık konum (~1 km) gönderilir.
Fotoğraf isteğe bağlıdır: cilt fotoğrafı analizi ve cilt günlüğü için; günlük fotoğrafları kullanıcı izin verirse saklanır.
Bildirimler: kullanıcı hatırlatma saatlerini kendisi ayarlar.
Yapay zekâ: rutin ve sohbet yapay zekâ ile üretilir, tıbbi tanı değildir; uygulama içinde açıklama gösterilir.
Reklam: ücretsiz kullanıcıya AdMob banner gösterilir; AB/İngiltere'de onay formu, iOS'ta ATT izni istenir.
Abonelik: Rebi Plus / Pro / Max (aylık, yıllık) — Ben → Rebi Plus. Reklamı kaldırır, günlük soru hakkını artırır.
Hesap silme: Ben → Hesap ve gizlilik → Hesabı kalıcı olarak sil.
```

Demo hesabını **siz** açarsınız (parolayı belgeye yazmayın).
