# Rebi Mobil — Hikâye Modülü ("Cilt Yolculuğu") Ana Planı

> Duolingo'nun bağımlılık yaratan döngüsünü (karakter + kısa hikâye bölümü + günlük seri + ödül) Rebi'nin "klinik sıcaklık"
> diline çeviren modül. Amaç: kullanıcı uygulamayı **bilgi kaynağı** değil **her gün dönülen bir yol arkadaşı** olarak yaşasın.

## 1. Neden ve ne ölçeceğiz

| Sorun (bugün) | Modülün cevabı | Ölçüt |
|---|---|---|
| Analiz + rutin sonrası kullanıcı "ne yapacağını bildiği" için uygulamayı açmayı bırakıyor | Her gün 2 dakikalık yeni bir bölüm + karakterin bağlama göre repliği | D1 / D7 / D30 tutunma, günlük açılış |
| Rutinin *neden* öyle olduğu anlaşılmıyor → uyum düşük | Bölümler rutindeki adımları hikâyeyle anlatır, sonunda gerçek hayatta "mini görev" verir | Rutin "Yaptım" oranı, görev tamamlama |
| Uygulama soğuk, kişiliksiz | Rebi sohbet asistanı artık bir **yüz** kazanır: aynı karakter her yerde | Oturum süresi, sohbet başlatma |
| Seri/alışkanlık mekaniği yok | Yaprak (puan), günlük seri, haftalık hedef, mühürler | Seri uzunluğu dağılımı |

## 2. Karakter: Rebi

**Karar:** Karakterin adı **Rebi** — sohbetteki "Rebi ile konuş" asistanının bedenlenmiş hâli. Yeni bir marka adı öğretmek yerine
mevcut olanı canlandırır (ad sonradan tek yerden değiştirilebilir: `mobileJourney.mascotName`).

- **Biçim:** bir **çiy damlası** — nem, bakım, tazelik; üstünde iki yapraklı bir filiz (marka zeytin dalı / orman yeşili).
  Gövde nane-deniz yeşili; yanakta pudra allığı; orman yeşili gözler, beyaz ışık noktası. Küçük, yuvarlak kollar.
- **3B hissi (ilk sürüm, kodla):** sol üstten tek ışık (karşılama çizimleriyle aynı), radyal gölgelendirme, speküler parlama,
  sağ-altta krem kenar ışığı, altta ortam gölgesi ve zıplamaya göre küçülen temas gölgesi. Yüz, gövdeden daha çok kayar
  (paralaks) → karakter bakınca yuvarlak bir küre gibi döner. Nefes alma, göz kırpma, filiz salınımı, zıplamada ezilip uzama
  (squash & stretch).
- **Ruh hâlleri (`MascotMood`):** `idle`, `happy`, `talk`, `think`, `cheer`, `celebrate`, `concerned`, `sleepy`, `wave`.
- **Kişilik ve ses:** sıcak, kısa cümleli, yargılamayan bir dermatoloji hemşiresi arkadaş. "Yanlış" yok, "neredeyse" var. Asla
  utandırmaz, korkutmaz, teşhis koymaz; tahriş sürerse dermatoloğa yönlendirir. Emoji kullanmaz (tasarım kuralı).
- **Gerçek 3B (Faz 8, yapıldı):** Rebi artık bir üçgen ağıdır (`lib/ui/brand/mascot_mesh.dart`): gövde damla profilinin dikey
  eksende döndürülmesiyle (41 halka × 40 dilim, 1.640 köşe), kollar elipsoid, yapraklar kıvrık şerit. Her karede sapma
  (bakış sağ/sol), yunuslama (yukarı/aşağı) ve hafif yukarıdan kamera uygulanır, perspektifle izdüşürülür, köşe başına
  ışıklandırılır (sol üstten ana ışık, damlanın içinden geçip sağ altta toplanan ışık, Fresnel kenar ışığı, Blinn-Phong
  parlama, alt yüzde ortam gölgesi) ve tek `drawVertices` çağrısıyla çizilir. Yüz gövde yüzeyine eşlenir: Rebi dönünce yüz
  kürenin üstünde kıvrılır, uzak göz daralır, uzak kol gövdenin arkasına geçer. Varlık, ağ ve paket yok; test makinesinde
  ~0,65 ms/kare. **Neden Rive değil:** Rive dosyası tasarımcı eliyle hazırlanan bir varlık; o gelene kadar beklemek yerine
  aynı arayüzle gerçek 3B'yi kodla kurduk. Rive/glTF varlığı gelirse yine `RebiMascot`un arkasına takılır; ekranlar değişmez.

## 3. Deneyim haritası

```
Bugün ekranı ── Koç kartı (Rebi + bağlama göre tek cümle + "Bugünkü bölüm")  ─┐
Ben menüsü  ── "Cilt yolculuğu"                                               ├─► Yolculuk haritası (/dashboard/journey)
Bildirim    ── Rebi'nin sesiyle hatırlatma ("Serin 4 gün, bugünkü bölüm 2 dk") ┘        │ düğüm
                                                                                        ▼
                                                     Hikâye oynatıcı (/dashboard/journey/play/:id, tam ekran)
                                                     say → choice/ask/order/tip → quest → ödül ekranı
                                                                                        │
                                       Gerçek hayat: görev Bugün'e düşer, rutin "Yaptım"la kapanır, yaprak kazanılır
```

### 3.1 Yolculuk haritası
- Üstte tema sahnesi: başlık, yaprak sayısı, seri (gün), haftalık hedef halkası; sağda oturan Rebi.
- Altta zikzak **yol**: üniteler (Fraunces başlık + kısa açıklama), düğümler 64 dp daire. Tamamlanan = dolu + tik; sıradaki =
  tema rengi + nefes alan halka + yanında Rebi; kilitli = soluk + kilit. Düğümler arası kesik çizgi eğri.
- Düğüme dokun → alt sayfa: bölüm adı, süre, kazanılacak yaprak, "Başla" / "Tekrar oyna".

### 3.2 Hikâye oynatıcı
- Üstte kapat + ilerleme çubuğu (düz renk). Ortada Rebi + konuşma balonu (daktilo efekti, dokununca tamamlanır).
- **Beat türleri:**
  - `say` — Rebi konuşur (ruh hâliyle).
  - `tip` — "Biliyor muydun?" bilgi kartı (ikon + kısa metin).
  - `choice` — bilgi sorusu; doğru/yanlış alt şeridi (adaçayı / kil tonu), Rebi'nin açıklaması. Ceza yok, kalp yok.
  - `ask` — kişisel soru (doğrusu yok); cevap kişiselleştirme için saklanır (`answers`), Rebi cevaba özel tepki verir.
  - `order` — adımları doğru sıraya diz (ör. sabah katman sırası); yanlışsa doğru sıra gösterilir.
  - `quest` — gerçek hayatta mini görev önerisi; kabul edilirse Bugün'e düşer.
- Bitiş: Rebi kutlar (sakin zıplama + mühür), kazanılan yaprak sayacı, seri günü, kabul edilen görev.
- "Animasyonları azalt" açıkken: daktilo yok, zıplama yok, karakter durağan.

### 3.3 Oyunlaştırma (sakin)
- **Yaprak:** bölüm = 10, tam doğru = +5, görev tamamlama = +10. "XP" yerine markaya ait bir birim.
- **Seri:** bölüm bitirilen ya da görev tamamlanan her gün. Kaçan güne bir "dinlenme günü" hakkı (haftada 1) — suçluluk yok.
- **Haftalık hedef:** 3 bölüm (ayarlanabilir).
- **Mühürler:** ünite bitirme, 7/30 günlük seri (mevcut mühür dili yeniden kullanılır).
- Tasarım kuralı: kutlama bağırmaz — konfeti yok, parıltı yok; zıplama + tek dokunsal vuruş + mühür.

## 4. Mimari

```
lib/ui/brand/mascot.dart              RebiMascot (widget) + MascotPainter (3B sahne: gövde, kollar, filiz, yüzeye oturan yüz)
lib/ui/brand/mascot_mesh.dart         3B motor: dönel yüzey/elipsoid ağları, görünüm dönüşümü, perspektif, ışıklandırma
lib/core/story/story_model.dart       Journey/Unit/Chapter/Beat — JSON'dan, saf Dart
lib/core/story/story_content.dart     assets/stories/<dil>/journey.json yükleyici (dile göre, İngilizceye düşer)
lib/core/story/story_session.dart     Bir bölümün oynatılması: saf durum makinesi (testlenebilir, UI'sız)
lib/core/story/journey_progress.dart  Yaprak, seri, tamamlananlar, cevaplar, görevler (LocalStore, hesap anahtarlı)
lib/state/journey_controller.dart     ChangeNotifier: içerik + ilerleme; ekranlar bunu dinler
lib/screens/journey/journey_screen.dart    Harita
lib/screens/journey/story_player_screen.dart Oynatıcı + ödül
assets/stories/{tr,en}/journey.json   İçerik (kod değişmeden yeni bölüm eklenir)
```

- **İçerik kodsuz büyür:** JSON şeması sürümlüdür (`"schema": 1`). İleride Supabase'den uzak içerik (`story_content` tablosu)
  indirilip yerel kopyanın üstüne yazılır; çevrimdışı her zaman paketteki içerik çalışır.
- **İlerleme anahtarı:** `rebi-journey:<userId>` — hesap silinince mevcut `removeWhere(key.contains(userId))` temizliği kapsar.
- **Olaylar (Faz 6):** `journey_chapter_started/completed`, `journey_beat_answered`, `journey_quest_accepted/done` →
  mevcut `event_outbox` ile sunucuya.

## 5. Fazlar

| Faz | Kapsam | Çıktı / bitti tanımı |
|---|---|---|
| **0** | Bu plan, karakter kimliği, içerik sesi | Bu belge |
| **1** ✅ | Karakter motoru + hikâye motoru + harita + oynatıcı + 2 ünitelik içerik (TR/EN) + Ben menüsü girişi | Uçtan uca oynanır; birim + widget testleri; `flutter analyze` temiz |
| **2** ✅ | Bugün ekranında **Koç kartı** (`screens/today/coach_card.dart`, karar: `core/story/coach.dart`): rutin kartının hemen altında | Bağlam → replik saf fonksiyonu + testler; ekran görüntüsü `journey-coach` |
| **3** ✅ | **Görevler kayıtlara bağlandı:** içerikte `trigger` (`evening_done`, `morning_done`, `journal_photo`) + `after` (gün kaydırma); Bugün planı ve günlük yüklemesi görevleri kendiliğinden kapatır, koç kartı kutlar; elle görevler koç kartında "Yaptım" | `journey_test` görev grubu; ekran görüntüleri `journey-coach-celebrate/quest` |
| **4** ✅ | **Anlık tepkiler ve mühürler:** rutin bloğu bitince alttan yükselen Rebi tepkisi (`ui/components/rebi_cheer.dart`), mühürler (`core/story/seals.dart`: ünite, 3/7/30 gün seri, 5/20 görev), ödül ekranında yeni mühür, haritada mühür kartı | `journey_test` mühür grubu + tepki testi, `today_week_test`; ekran görüntüleri `bugun-rebi-tepki`, `journey-reward-seal`, `journey-seals` |
| **5** ✅ | **Bildirimler Rebi'nin sesiyle:** seri koruma, sıradaki bölüm, ara sonrası davet (`core/story/journey_nudges.dart`); mevcut zamanlama hattına ek olarak kurulur (`planNotifications(companions:)`), sessizlik bütçesine uyar; Yolculuk ekranında aç/kapa | `journey_nudges_test` (karar, bütçe, bağlanma), `journey_test` kart testi; ekran görüntüsü `journey-nudges` |
| **6** ✅ | **Sunucu senkronu + analitik:** `journey_progress` (sürümlü JSON, RLS) ve `journey_events` (huni görünümüyle); uçlar `/me/journey`, `/me/journey/events`; birleştirme telefonda (`JourneyProgress.merge`), çakışmada 409 → yeniden birleştir; olay kuyruğu telefonda. Uzaktan içerik Faz 7'ye kaydı | `test_journey_sync.py` (14), `journey_sync_test.dart` (birleştirme, senkron, çakışma, çevrimdışı, analitik, API) |
| **7** ✅ | **İçerik genişlemesi:** Aktifler (C vitamini, niasinamid, retinoid, asitler), dertlere özel yollar (sivilce, leke, hassasiyet) — analizdeki dertten önerilen, haritada seçilebilen yol; kişisel cevaplarla dallanan beat'ler (`when`); ünite ön koşulları; uzaktan içerik (`GET /journey/content`) | `journey_test` Faz 7 grubu (içerik kuralları, sıra, kilitler, dallanma, odak, harita), `journey_sync_test` uzak içerik, `test_journey_sync.py` (24); ekran görüntüleri `journey-focus`, `journey-focus-path`. **İçerik dermatolog okumasından geçmeli** |
| **8** ✅ | **Gerçek 3B karakter:** bağımlılıksız üçgen ağı işleyicisi (`mascot_mesh.dart`), aynı `RebiMascot` arayüzü; bakış yönüyle gerçek dönme, yüzeye oturan yüz, köşe başına ışık | `journey_test` karakter grubu (ağ, görünüm, ışık, kare süresi < 4 ms; ölçülen ~0,65 ms); ekran görüntüleri `journey-mascot-{light,dark}`, `journey-mascot-turn-{light,dark}` |
| **9** ✅ | **Cila:** ekran okuyucu (her düğme etkinleştirilebilir, Rebi/ipucu/sonuç/ödül/dizilen sıra duyurulur, kilit nedeni okunur), %200 yazı 320 px, koyu mod, dokunma hedefi 48 dp, mağaza görselleri `09-yolculuk`, `10-rebi` | `journey_test`: tüm durumlarda (harita sonuna kadar, oynatıcının her beat türü, ödül, koç) erişilebilirlik kuralları açık/koyu, %200 yazıda taşma yok, ekran okuyucu denetimi |

### Faz 2 — koç repliği önceliği

`decideCoach` ilk eşleşeni seçer: **tanışma** (hiç bölüm yok) → **rutin bitti** (bölüm öner / ikisi de bittiyse kutla) →
**seri** (18:00 sonrası, seri ≥ 2, bugün bölüm yok) → **yüksek UV** (09–17, UV ≥ 6, yalnızca gerçek hava) → **sabah rutini**
(05–12) → **su** (15–21, hedefin %40'ı altı) → **akşam rutini** (19 sonrası) → **açık görev** → **günün bölümü** → **bugün
bitti** → varsayılan. Rutin/su/güneş repliklerinde düğme yoktur (eylem Bugün'ün kendi kartlarında); bölüm öneren repliklerde
tek düğme bölümü açar; kartın tamamı haritaya gider. Rebi kart görününce ~1,6 sn konuşur. Düğme 48 dp, %150 yazıda taşmaz.

### Faz 3 — görevler

| Görev | Kapanış |
|---|---|
| `evening_routine` | Akşam rutini işaretlenince (aynı gün) |
| `spf_today`, `routine_order` | Sabah rutini işaretlenince, **kabulün ertesi günü** ve sonrası (`after: 1`); sabah rutini güneş koruyucuyu içerdiği için vekil sinyal |
| `journal_photo` | Cilt günlüğüne fotoğraf yüklenince |
| `lukewarm_wash`, `damp_moisturize`, `patch_test`, `pillowcase` | Elle: koç kartında ya da haritada "Yaptım" (kayıtla ölçülemez; dürüst olsun diye tahmin edilmez) |

- Olaylar `JourneyController.observe` ile gelir: Bugün'de `CoachCard` plan değişince (çizimden sonra), günlükte yükleme sonrası.
- Kayıtla kapanan görev koç kartında önce kutlanır (Rebi kutlar, hangi kaydı gördüğünü söyler: "Akşam rutinini işaretledin…");
  karta dokununca kutlama kapanır. Kutlama yalnızca oturum içindedir (yeniden açılışta tekrar etmez).
- 7 günden eski açık görev Bugün'de hatırlatılmaz, haritadaki listede kalır. Her görev +10 yaprak ve seriyi sürdürür.

### Faz 4 — tepkiler ve mühürler

- **Rebi tepkisi** (`RebiCheer.show`): kök kaplamada, alt çubukların üstünde orman zeminli hap + taşan kutlayan Rebi + tek
  cümle; ~3,4 sn kalır ve kendiliğinden iner. Dokunmayı engellemez (alttaki dock çalışır), ekran okuyucuya bir kez okunur
  (`liveRegion`). "Animasyonları azalt" açıkken kayma yoktur ama süre kısalmaz (`AnimationBehavior.preserve`). Yenisi eskisinin
  yerine geçer; ekranda tek tepki olur.
- Bugün'de: sabah ya da akşam bloğu **bu oturumda** işaretlenince ("Sabah rutini tamam!"); ikisi de bittiyse ortak cümle. Ekran
  açıldığında zaten bitmiş blok için tepki yok.
- **Mühürler**: kimlik kalıcı (`unit:<id>`, `streak:N`, `quests:N`), bir kez kazanılan geri alınmaz. Her kayıtta
  (`complete`, `completeQuest`, `observe`) ve yüklemede sessizce verilir; yeni olanlar ödül ekranında ("Yeni mühür") ya da koç
  kartında tepkiyle gösterilir. Haritanın altında tüm mühürler ızgarada (telefonda 4 sütun); kazanılmamış olan kesik çizgili gri.
- Sayılar ılımlı: ilk seri mührü 3 gün (erken bir "başardım" anı), sonrakiler alışkanlığı ödüllendirir. Konfeti yok.

### Faz 5 — Rebi'nin bildirimleri

| Tür | Ne zaman | Tercih saati |
|---|---|---|
| Seri (`keepStreak`) | Seri ≥ 2, o gün henüz bölüm/görev yok, sıradaki bölüm var | 20:00 |
| Seri, görevle (`keepStreakQuest`) | Bölümler bitti, son 7 günde kabul edilmiş elle görev var | 20:00 |
| Sıradaki bölüm (`nextChapter`) | Dün bölüm yapıldı, seri henüz 1 | 19:30 |
| Kaldığın yer (`comeback`) | Son etkinlikten tam 3 ya da 7 gün sonra; sonrasında ısrar yok | 19:30 |

- Hiç başlanmadıysa bildirim yok (tanışma Bugün'deki koç kartının işi). Bugün + 2 gün planlanır; aradaki günlerde bir şey
  yapılmayacağı varsayılır, bölüm/görev bitince (`JourneyController` değişince) liste baştan kurulur.
- **Sessizlik bütçesi** (`NudgeBudget`): günde en fazla 1; o gün 6+ hatırlatma (su hariç) varsa Rebi susar; sessiz saatlere ve
  uyku saatinin 1 saat öncesine uyar; başka bir hatırlatmaya 20 dk'dan yakın düşmez. Tercih saatinden 15'er dk önce/sonra en
  çok ±2 sa kayar (varsayılan akşamda 19:00 su, 20:00 beslenme, 21:00 akşam rutini arasında 19:30'a düşer); yer yoksa o gün
  susar. 12:00'den önce gelmez.
- Sunucu hatırlatmaları gönderirken de Rebi'ninkiler telefonda kurulur (sunucu yolculuğu bilmez). Bildirime dokununca yolculuk
  haritası açılır; düğme yoktur.
- Genel bildirim izni tek yerden (Hatırlatıcılar) istenir. Yolculuk ekranındaki kart, bildirimler açıksa Rebi'ninkileri aç/kapa
  anahtarıdır (hesap başına, varsayılan açık), kapalıysa Hatırlatıcılar'a götürür.
- Ton: suçlama yok ("serin bozulacak" denmez), Rebi birinci tekil konuşur, emoji yok.

### Faz 6 — senkron ve analitik

- **Ne zaman:** ilerleme yüklenince, her kayıtta (bölüm, görev, kayıtla kapanan görev) ve uygulama öne gelince. Aynı anda tek
  senkron; çalışırken yenisi istenirse bitince bir kez daha. Misafir ve demo hesap senkronlanmaz.
- **Nasıl:** sunucudaki hâl çekilir → yerelle birleştirilir → fark varsa `base_version` ile yazılır. 409 gelirse güncel hâlle
  yeniden birleştirip yazılır (en çok 3 deneme). Ağ yoksa yerel ilerleme olduğu gibi kalır; bir sonraki senkron yetişir.
- **Birleştirme kuralları** (`JourneyProgress.merge`): bölümlerde en iyi skor; görevler kimlik+kabul günüyle, birinde yapıldıysa
  yapılmış; etkin günler gün başına en yüksek sayı; seri son etkinliği yeni olanınki; yaprak iki taraftan büyük olan ile
  birleşik ilerlemenin hak ettiği yaprağın büyüğü; mühürler ve cevaplar birleşir. Öbür cihazda kazanılan mühür kutlanmaz.
- **Analitik:** olaylar telefonda kuyruğa yazılır (en çok 200, en eskiler düşer), 50'lik parçalarla gönderilir; içerik metni ve
  kullanıcının cevapları gönderilmez. Ölçülecekler: bölüm hunisi (başladı → bitti / yarıda), görev kabul ve tamamlama oranı
  (elle mi kayıtla mı), mühürler, koç kartı gösterim → dokunma, Rebi bildirimi → açılış, bildirim kapatma.
- **Açık:** gizlilik metnine (aydınlatma) uygulama içi kullanım olaylarının eklenmesi.

### Faz 9 — cila

- **Ekran okuyucu:** `excludeSemantics` ile birleştirilen düğmeler dokunma eylemini alt ağaçla birlikte kaybediyordu (harita
  düğümleri, sahne başlığındaki "Geri" ve sekmeler): eylem artık `Semantics(onTap:)` ile düğümün kendisinde. Ortak
  `PrimaryButton`/`SecondaryButton` "düğme" olarak (kapalıyken de) okunur. Seçenek sonucu (`doğru cevap` / `senin cevabın, doğru
  değil`), dizilen sıra ve ipucu kartı canlı bölge; ödül başlığı başlık + canlı bölge. Kilitli ünitenin ilk bölümü nedenini
  ("“Cildini tanı” bitince açılır") okur.
- **Yazı ve yerleşim:** %200 yazı, 320 px genişlikte hiçbir durumda taşma yok (ipucu başlığı esnek); odak çipleri 48 dp.
- **Denetim:** `walkStates` yolculuğun her durumunu tek akışta gezer; aynı akış erişilebilirlik kuralları (açık/koyu), yazı
  ölçeği (açık/koyu) ve ekran okuyucu testinde kullanılır. Yeni bir durum eklenince oraya eklenmeli.
- **Mağaza:** `REBI_STORE_SHOTS=1 flutter test test/store_screenshots_test.dart` artık `09-yolculuk` (dolu harita, seçili odak)
  ve `10-rebi` (kişisel soru) karelerini de üretir; başlıklar `tool/store_frames.py`.
- **Açık (uygulama geneli):** aynı "dışlanmış düğme" kalıbı başka ekranlarda da var (sohbet, giriş, Bugün başlığı, analiz);
  yolculuk dışında düzeltilmedi.

### Faz 7 — kişisel yollar ve içerik

- **Ünite türleri** (`kind`): `core` (herkes, sırayla; ön koşulu yazılmamışsa bir önceki çekirdek ünite), `actives`
  ("Aktifleri tanı", "Rutinini kur" bitince), `track` (`focus`: `acne` | `spots` | `calm`; "Cildini tanı" bitince).
  `requires` ile ünite kilidi: ünitenin ilk bölümü ön koşul ünitesi bitmeden açılmaz, haritada neden yazılır.
- **Odak:** seçim kişisel cevap olarak `answers.focus`ta durur (senkronlanır; `none` = "şimdilik yok"). Seçim yoksa analizdeki
  ana dert öneri olur (`acne`/`oiliness`/`pores` → sivilce, `pigmentation` → leke, `sensitivity`/`dryness` → hassasiyet).
  Harita sırası: çekirdek → seçilen yol → aktifler → öbür yollar. Sıralama yalnızca görünüm ve "sıradaki"; kimlik ve kilit aynı.
- **Dallanma:** puansız beat'lerde `"when": {"key": "skin_feel", "in": ["oily", "mixed"], "not": false}`; cevap bu bölümden ya da
  önceki bölümlerden gelebilir. Cevap yoksa koşullu beat atlanır. Puanlı beat'te `when` yok sayılır (skor herkes için aynı).
- **İçerik üretimi:** `mobile/tool/journey_content/faz7_units.py` TR/EN çiftlerinden üniteleri yazar ve `revision`'ı artırır.
  Testler: TR/EN yapı eşliği (tür, odak, ön koşul, koşullar), tekil görev kimlikleri, koşulların var olan cevaplara bakması.
- **Uzaktan içerik:** sunucudaki daha yeni `revision` telefonda sıkı doğrulanır ve önbelleğe yazılır; bir sonraki açılışta da
  kullanılır. Bölüm kimlikleri değişmez. Ayrıntı: `docs/MOBIL-API.md` → "Cilt yolculuğu".
- **Açık:** yeni 13 bölümün dermatolog okuması (özellikle retinoid, asitler, sivilce "ne zaman doktora").
 (kırmızı çizgiler)

1. **Tıbbi sorumluluk:** içerik genel bilgidir; teşhis/tedavi yok. Tahriş, ağrı, yayılan döküntüde "dermatoloğa görün" cümlesi.
2. **Suçluluk yok:** kaçırılan gün için üzgün karakter yok, kalp/can sistemi yok, "seni hayal kırıklığına uğrattın" dili yok.
3. **Tasarım dili korunur:** emoji yok, neon yok, konfeti yok; gradyan yalnızca karakter çiziminde (`lib/ui/brand/`).
4. **Her şey çevrimdışı çalışır;** ilerleme yerelde, sunucu yalnızca yedek/çok cihaz.
5. **İki dil eşit:** TR/EN içerik anahtar ve beat sayısı olarak eşleşir (testle korunur).
