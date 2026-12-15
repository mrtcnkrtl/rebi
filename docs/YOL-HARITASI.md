# Rebi — güncel durum ve "tam çalışır" yol haritası (2026-12-15)

Bu belge, 2026-12-15 tarihinde `main` (0fb6db8) çekilip yapılan taramanın sonucudur. Amaç: eksik kalan her şeyi
sırayla kapatıp uygulamayı uçtan uca, gerçek kullanıcıyla sorunsuz çalışır hâle getirmek.

## 1. Bugünkü durum (ölçülen)

| Alan | Durum |
|---|---|
| Canlı API `/api/health` | `ok` — supabase bağlı, JWT açık, Redis ok, `db_integrity` ok, **retention: pg_cron (çalışıyor)**, `db_schema` ok, Gemini yapılandırılmış |
| Bildirim (push) | **`push: off`**, `push_dispatch: null` → telefona sunucu bildirimi gitmiyor, yalnızca yerel bildirimler |
| Mağaza `/api/store/status` | `open: false` (ödeme sağlayıcısı tanımlı değil) |
| `/privacy-policy` | Canlı, 200 |
| Backend testleri | **929 geçti** (yerel, Python 3.11) |
| Flutter analiz | Temiz |
| Flutter testleri | **1369 geçti, 3 KIRIK**, 227 atlandı (galeri/mağaza görselleri) |
| GitHub Actions — Mobile CI | **29 Kasım'dan beri kırmızı** (aynı 3 test) |
| GitHub Actions — Deploy | Son çalıştırma (0fb6db8, bugün) **başarısız**: "SSH — pull + docker compose" adımı. Canlı API eski sürümle çalışmaya devam ediyor |
| Mobil sürüm | `1.3.0+26` (Cilt yolculuğu) |
| Firebase dosyaları | `google-services.json` ve `GoogleService-Info.plist` **yok** → push ve Crashlytics kapalı |
| Gerçek cihaz testi | Belgelere göre **hiç yapılmadı** (en büyük risk) |

### Son dönemde yapılanlar

- **08 Ara** — Rebi karakteri ve "Cilt yolculuğu" hikâye modülü (Faz 1–9), erişilebilirlik düzeltmeleri, 1.3.0+26.
- **04 Ara** — Mağaza vitrini: ürünler eczane rafında 3B, gerçekçi şişe silüeti.
- **26–29 Kas** — Kullanıcıya motor jargonu sızmasın (check-in/sohbet), sohbet metni kesilmesi, animasyonlu "özür" hata yüzeyi, Bearer sızıntısı kapatıldı.
- **24 Kas** — Kodlu parola sıfırlama, Plus yeniden tasarımı, hesap silme düzeltmeleri, iOS'ta Apple/Google girişi.
- **18–20 Kas** — Abonelik (RevenueCat) + AdMob, rutin düzenleme/taslak, analiz sihirbazı önceki cevaplarla, sıralı tek odak rutin motoru.
- **15 Ara (yeni, ayrı dal)** — `origin/pazaryeri-hizli-teslimat`: Abdullah Emre'nin **hibrit pazaryeri + hızlı teslimat** backend modülü (~6.900 satır; buybox, sepet bölme, komisyon/KDV/stopaj, çift taraflı defter, iyzico/mock ödeme, kargo/kurye sağlayıcıları, 20 tabloluk migration, testler). Commit "devam ediyor" diyor; o dalda 937 backend testi geçiyor. Mobil/web arayüzü yok.

## 2. Yol haritası

Sıra önemlidir: önce kırmızılar, sonra canlı altyapı, sonra gerçek cihaz. Her fazda "kim" sütunu: **Kod** = ben
yaparım; **Sen** = panel/hesap/cihaz gerektirir, kodla çözülemez.

### Faz 0 — Kırmızıları yeşile çevir (Kod, yarım gün)

| # | İş | Kim | Not |
|---|---|---|---|
| 0.1 | `web_sync_test`: mobildeki çeviri kopyasına web'e eklenen `sorry` bloğunu taşı | Kod | 29 Kas "özür yüzeyi" commit'i web'i güncellemiş, mobil kopya geride kalmış |
| 0.2 | `chat_screen_test` (503/401 hata kartı): yeni özür yüzeyi durum kodunu göstermiyor → testleri yeni davranışa göre güncelle (ya da kodu geri getir; karar: kullanıcıya ham kod göstermemek doğru) | Kod | |
| 0.3 | Bugünkü Deploy hatasını teşhis et | Sen + Kod | Ayrıntılı günlük oturum ister: GitHub → Actions → "Deploy rebiovil" → son çalıştırma → günlüğü bana yapıştır ya da "Re-run". Commit yalnız `.gitignore` değiştiriyor → büyük olasılıkla sunucu tarafı (disk dolu, docker build, git reset). Sunucuda `df -h`, `docker system df` bak |
| 0.4 | Actions'ta Node 20 uyarısı: `actions/checkout@v4` → `@v5` vb. | Kod | Uyarı şimdilik zorla Node 24'te çalışıyor; ileride kırılır |
| 0.5 | Commit edilmemiş demo video işi (`mobile/test/demo_video_test.dart`, `journey_video_test.dart`, `helpers/demo_recorder.dart`, `tool/demo_video/`) | Karar | Bitir ve commit et ya da sil |

### Faz 1 — Canlı altyapıyı tamamla (çoğu Sen, 1–3 gün, paralel yürür)

| # | İş | Kim | Neden kritik |
|---|---|---|---|
| 1.1 | **Kendi SMTP** (Resend/Brevo) + `rebiovil.com` SPF/DKIM + Supabase SMTP ayarı + e-posta hız sınırı ≥300/sa | Sen (ben panelde eşlik ederim) | Yerleşik servis saatte birkaç e-posta → kampanyada kayıt onay kodları gelmez. `docs/KAMPANYA-ONCESI.md` §1 |
| 1.2 | **Firebase projesi**: Android `google-services.json`, iOS `GoogleService-Info.plist`, `FIREBASE_ENABLED=true` derlemesi | Sen dosyaları verir, Kod bağlar | Push + Crashlytics; şu an çökme görünürlüğü sıfır |
| 1.3 | VPS `deploy/.env.api`: `FCM_SERVICE_ACCOUNT_JSON`, `PUSH_DISPATCH_SECRET` → `/health` `push: on` | Sen | Hatırlatıcılar uygulama kapalıyken sunucudan gitsin. `docs/MOBIL-CANLIYA-ALMA.md` |
| 1.4 | **RevenueCat tamamlanması**: webhook + `REVENUECAT_SECRET_API_KEY`/`WEBHOOK_AUTH` (GitHub Secrets), Android uygulaması + Play hizmet hesabı JSON, Apple `.p8` + bildirim URL'si, `REVENUECAT_APPLE_KEY`, lisans test kullanıcıları | Sen | Bunlar olmadan ödeme alınır ama Plus açılmaz. Durum tablosu `docs/MOBIL-ABONELIK.md` (son güncelleme 16 Kas — hangisinin yapıldığını teyit edelim) |
| 1.5 | Gemini ücretli katman doğrulaması + Google Cloud bütçe uyarısı + `GEMINI_DAILY_BUDGET_USD` | Sen | Ücretsiz katman dakikalık sınırı birkaç düzine kullanıcıda dolar |
| 1.6 | Kesinti izleme (UptimeRobot → `/api/health`) | Sen | Ücretsiz, 5 dk |
| 1.7 | Canlı yük testi (`docs/YUK-TESTI.md`, 50 sanal kullanıcı, sonra `cleanup --yes`) + VPS çekirdek/RAM → `WEB_CONCURRENCY` | Sen çalıştırır, Kod yorumlar | Ölçek varsayımları hiç canlıda ölçülmedi |

### Faz 2 — Gerçek cihazda uçtan uca test (Sen telefonda, Kod düzeltir; en büyük risk)

Uygulama ~1.400 otomatik testle korunuyor ama **hiçbir zaman gerçek telefonda sistematik denenmedi**. Kamera,
paylaşım menüsü, titreşim, bildirim düğmeleri, arka plan izolatı, Google/Apple girişi, satın alma — bunlar
yalnız cihazda ortaya çıkar.

| # | Senaryo | Belge |
|---|---|---|
| 2.1 | Kayıt → e-posta kodu → analiz → ilk gün → rutin (Android + iOS) | `docs/MOBIL-CIHAZ-TESTI.md` |
| 2.2 | Google ile giriş (Android yerel), Apple/Google (iOS), parola sıfırlama kodu | `docs/MOBIL-GIRIS-SUPABASE.md` A1–A8 |
| 2.3 | Bildirimler: yerel + push, eylem düğmeleri (Yaptım / 30 dk sonra), sessiz saatler, pil optimizasyonu | `docs/MOBIL-BILDIRIM-TEST.md` |
| 2.4 | Satın alma (sandbox / lisans testi): Plus aktif → reklam kalkar → 50/80/120 soru sınırı | `docs/MOBIL-ABONELIK.md` |
| 2.5 | Cilt günlüğü (kamera, izin), haftalık paylaşım PNG, odak modu, Cilt yolculuğu + Rebi 3B performansı | |
| 2.6 | TalkBack/VoiceOver ile bir tur, %200 yazı | `docs/MOBIL-KALITE.md` |
| 2.7 | Ölçüm: soğuk açılış süresi, takılan kare oranı, pil | |

Çıktı: hata listesi → ben sırayla düzeltirim → yeni sürüm (+27).

### Faz 3 — Bilinen kod borçları (Kod, 1–2 gün)

| # | İş | Durum |
|---|---|---|
| 3.1 | Erişilebilirlik: `excludeSemantics` + dokunma eylemi olmayan kalıp | **Yapılmıştı** (26cf31e, 8 Ara; koruma testi `test/a11y_tap_actions_test.dart`) |
| 3.2 | Uygulama kapalıyken bildirimden "makyaj yaptım" → akşam temizleme hatırlatması kurulmuyordu | **Yapıldı**: plan kurulurken temizleme bildirimi (saat, metin, düğmeler) gün gün diske yazılır (`core/makeup_follow_up.dart`); arka plan izolatı "Makyaj yaptım"da onu kurar (Android). Telefonda denenmeli |
| 3.3 | Kullanılmayan çeviri anahtarları + yinelenen anahtar denetimi | **Yapıldı**: tamamen kullanılmayan `mobileCheckinForm` (75 anahtar) silindi (`mobileMisc` kullanılıyor); `test/locale_keys_test.dart` yinelenen anahtarı ve TR/EN farkını yakalar |
| 3.4 | `daily_events` büyümesi | **Önce ölçüm**: 400 günlük temizlik pg_cron ile canlıda çalışıyor. Özetleme kullanıcı verisi silen, açılışta otomatik uygulanan bir migration olur ve eski olaylara dayanan Rafım'ı etkiler. Supabase SQL Editor'da `scripts/db_checks.sql` (tablo boyutu + kullanıcı başına günlük olay) çalıştırılıp sonuca göre karar verilecek. Kaba tahmin: kullanıcı başına günde ~15 olayla 1.000 kullanıcı ≈ 400 günde ~6 M satır |
| 3.5 | Android'de `ACCESS_FINE_LOCATION` | **Yapıldı**: `tools:node="remove"` (birleştirilmiş manifestte yok); uygulama zaten `LocationAccuracy.low` istiyor |
| 3.6 | Gizlilik/KVKK metni mobil gerçeğe göre güncellensin: ~1 km konum yuvarlama, push cihaz kimliği, Crashlytics, uygulama içi kullanım olayları (yolculuk analitiği), reklam (AdMob) | Metin hukuki onayla (Sen/danışman); web ve mobil aynı metni kullanır (`web_sync_test`) |

### Faz 4 — Mağaza yayını ve içerik onayı (Sen + Kod)

**Kodda hazırlananlar (2026-12-15):** Play tam açıklaması TR + EN 1.3.0'a göre yeniden yazıldı
(`docs/play-tam-aciklama-{tr,en}.txt`); eski metin "reklam ve izleme yoktur" diyordu, artık yanlıştı. Mağaza varlıkları
belgesi (`docs/MOBIL-MAGAZA-VARLIKLARI.md`) sürüm, abonelik, reklam, 1.3.0 sürüm notu (TR/EN), gizlilik formları ve
inceleme notuyla güncellendi. Play telefon seti 10 → 8 görsele indirildi (Play sınırı; betik artık aşan seti üretmez).
Görseller: `mobile/build/store/framed/{tr,en}/…`, öne çıkan görsel `mobile/build/store/play-feature/…`.

| # | İş | Kim | Nerede |
|---|---|---|---|
| 4.1 | **Play beyanlarını reklam/aboneliğe göre düzelt** — Reklam içerir: Evet; Reklam kimliği: Evet (AdMob, paket `AD_ID` içeriyor); Veri güvenliği: cihaz kimliği → reklam + AdMob ile paylaşım, satın alma geçmişi, uygulama etkinliği | ✅ | 2026-12-15 Konsol'da kontrol edildi: üçü de 17 Kas 2026'da doğru doldurulmuş. Bekleyen **Konum izinleri** beyanı eski paketlerdeki `ACCESS_FINE_LOCATION` yüzünden; aade2ae'de kaldırıldı → beyan **gönderilmeyecek**, 1.3.0 (26) yüklenince kalkar (son tarih 28 Oca 2027) |
| 4.2 | Play mağaza girişi: TR tam açıklamayı yeni dosyayla değiştir, **İngilizce giriş ekle** (ad, kısa + tam açıklama, 8 görsel, öne çıkan görsel); "Yenilikler" 1.3.0 notu | Sen | §2–§4 |
| 4.3 | 1.3.0+26 Play'de yüklü/yayında mı teyit et; "Oturum açma bilgileri"ne güncel demo hesap + yeni inceleme notu | Sen (demo hesabı sen açarsın, parola belgeye yazılmaz) | §6 |
| 4.4 | App Store: 1.3.0 + ilk abonelikler aynı incelemede; App Privacy'ye reklam/izleme; abonelik ekranı inceleme görseli; 10 görsellik set | Abdullah Emre | §4–§5, `MOBIL-ABONELIK.md` |
| 4.5 | AdMob uygulamalarını yayındaki mağaza girişlerine bağla (`app-ads.txt` hazır) | Sen | AdMob paneli |
| 4.6 | Cilt yolculuğunun 13 yeni bölümü **dermatolog okuması** | Sen/uzman | `mobile/assets/stories/tr/journey.json` |
| 4.7 | "Balsam = dudak balsamı" varsayımının müşteriden teyidi | Sen | |

### Faz 5 — Pazaryeri ve hızlı teslimat (Abdullah Emre'nin dalı; karar gerektirir)

Dal backend olarak ileri seviyede ve testleri geçiyor, ama "çalışır ürün" olması için şunlar eksik. **2026-12-15 kod incelemesi: [`PAZARYERI-INCELEME.md`](PAZARYERI-INCELEME.md)** — 4 engelleyici bulgu (gömülü anahtarlı sahte ödeme varsayılanı, herkese açık stok fonksiyonları, verinin yalnızca bellekte tutulması, iyzico webhook biçimi); bunlar kapanmadan dal `main`'e birleştirilmemeli.

| # | İş | Not |
|---|---|---|
| 5.1 | **Ürün kararı**: mevcut `/store` (tek satıcılı vitrin, kapalı) ile `/marketplace` nasıl ilişkilenecek? İkisi paralel mi, biri diğerinin yerine mi? | Kullanıcıya iki ayrı "mağaza" gösterilmemeli |
| 5.2 | **Uyarı — migration otomatik canlıya gider**: API açılışta `supabase/migrations` dosyalarını kendisi uygular. Dal `main`'e birleştiği an 20 tablo canlı veritabanında açılır. Birleşmeden önce migration gözden geçirilmeli (RLS politikaları, geri alınabilirlik) | |
| 5.3 | Kod incelemesi (ödeme, defter, webhook imzası, yetki) | Kod |
| 5.4 | Mobil + web arayüzü: ürün listesi, rutin sepeti, ödeme, sipariş takibi, satıcı başvurusu, satıcı/kurye/yönetici paneli | Kod (büyük iş) |
| 5.5 | Gerçek hesaplar: iyzico (pazaryeri/alt üye işyeri), Geliver kargo, kurye (Vigo/Paket Taxi) | Sen |
| 5.6 | Hukuk: 6197 (eczane ürünü yasağı), mesafeli satış sözleşmesi + ön bilgilendirme formu, iade/cayma, KVKK aydınlatma, e-fatura/e-arşiv, stopaj | Sen/danışman |

## 3. Önerilen başlangıç

1. **Hemen (bugün, Kod):** Faz 0.1, 0.2, 0.4 → Mobile CI yeşil.
2. **Senden:** Faz 0.3 için Deploy günlüğü; Faz 1.1 (SMTP) ve 1.2 (Firebase) için hesapları aç — ben paneldeki adımlarda eşlik ederim.
3. **Ardından:** Faz 3 (kod borçları) ben yaparken sen Faz 2 cihaz testine başla.
4. **Pazaryeri:** Abdullah Emre ile 5.1 kararını verin; o netleşmeden dalı `main`'e birleştirmeyelim.
