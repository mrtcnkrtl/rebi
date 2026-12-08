import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/demo_user.dart';
import '../core/local_store.dart';
import '../core/routine_tracking.dart';
import '../core/story/journey_progress.dart';
import '../core/story/journey_remote.dart';
import '../core/story/seals.dart';
import '../core/story/story_model.dart';
import '../core/story/story_session.dart';

/// Cilt yolculuğu: içerik (dile göre) + hesabın ilerlemesi. Ekranlar [JourneyController.instance]ı dinler.
///
/// İçerik paketin içindedir (`assets/stories/<dil>/journey.json`), dil dosyası yoksa İngilizceye düşer. İlerleme yerelde,
/// hesap kimliğiyle anahtarlanır (`rebi-journey:<uid>`); hesap silinince `privacy_storage` temizliği kapsar.
///
/// [remote] verildiyse (uygulamada `ApiJourneyRemote`) ilerleme hesaba senkronlanır: yüklemede, her kayıtta ve uygulama öne
/// gelince sunucudaki hâl çekilir, [JourneyProgress.merge] ile birleştirilir, fark varsa sürümle geri yazılır (çakışırsa
/// güncel hâlle yeniden birleştirilir). Ağ yoksa yerel ilerleme bozulmadan durur; bir sonraki senkron yetişir. Misafir ve demo
/// hesap senkronlanmaz. Analitik olaylar ([track]) yerel kuyrukta bekler ve aynı anda gönderilir.
class JourneyController extends ChangeNotifier {
  JourneyController({AssetBundle? bundle, DateTime Function()? clock, this.remote})
      : _bundle = bundle ?? rootBundle,
        _clock = clock ?? DateTime.now;

  /// Sunucu (yoksa yalnızca yerel). Uygulama açılışta bağlar.
  JourneyRemote? remote;

  static JourneyController instance = JourneyController();

  final AssetBundle _bundle;
  final DateTime Function() _clock;

  Journey _journey = Journey.empty;
  JourneyProgress _progress = JourneyProgress.empty;
  String? _lang;
  String? _uid;
  bool _loading = false;
  Future<void>? _pending;
  String? _target;

  /// Kullanıcıya göre sıralanmış içerik (bkz. [focus], [Journey.personalized]).
  Journey get journey {
    final f = focus;
    final key = '${identityHashCode(_journey)}|${f.join(',')}';
    if (key != _personalKey) {
      _personalKey = key;
      _personal = _journey.personalized(f);
    }
    return _personal;
  }

  String? _personalKey;
  Journey _personal = Journey.empty;

  /// Kişisel cevaplarda seçilen odak yolunun anahtarı (`acne`, `spots`, `calm`; `none`: öneri istemiyor).
  static const focusKey = 'focus';
  static const focusOptions = ['acne', 'spots', 'calm'];

  /// Analizdeki ana cilt derdinden önerilen odak (yoksa null).
  static String? focusFromConcern(Object? concern) => switch (concern) {
        'acne' || 'oiliness' || 'pores' => 'acne',
        'pigmentation' => 'spots',
        'sensitivity' || 'dryness' => 'calm',
        _ => null,
      };

  /// Kullanıcı odak seçti mi (seçmediyse analizden öneri gösterilir).
  bool get focusChosen => _progress.answers.containsKey(focusKey);

  /// Analizden önerilen odak.
  String? get suggestedFocus => _uid == null ? null : focusFromConcern(getRoutineSnapshot(_uid)?['concern']);

  /// Geçerli odak: seçim varsa o, yoksa analizden öneri.
  Set<String> get focus {
    final chosen = _progress.answers[focusKey];
    if (chosen != null) return focusOptions.contains(chosen) ? {chosen} : const {};
    final s = suggestedFocus;
    return s == null ? const {} : {s};
  }

  /// Odak yolunu seçer ([id] null: öneri istemiyor). Cevap olarak saklanır ve senkronlanır.
  Future<void> setFocus(String? id) async {
    final value = id != null && focusOptions.contains(id) ? id : 'none';
    if (_progress.answers[focusKey] == value) return;
    _progress = _progress.withAnswer(focusKey, value);
    notifyListeners();
    await _save();
    track('focus_chosen', {'kind': value});
    unawaited(sync());
  }
  JourneyProgress get progress => _progress;
  bool get ready => _lang != null && !_loading;
  DateTime get now => _clock();

  static String storageKey(String uid) => 'rebi-journey:$uid';
  static String nudgesKey(String uid) => 'rebi-journey-nudges:$uid';
  static String eventsKey(String uid) => 'rebi-journey-events:$uid';

  /// Kuyrukta en çok bu kadar olay bekler (uzun çevrimdışılıkta en eskiler düşer).
  static const maxQueuedEvents = 200;
  static const eventBatch = 50;

  /// Yüklü ilerlemenin hesabı (misafir `guest`); yüklenmediyse null.
  String? get uid => _uid;

  /// Rebi'nin yolculuk bildirimleri açık mı (varsayılan açık; genel bildirim izni ayrıca gerekir). Hesap başınadır.
  bool get nudgesEnabled {
    final uid = _uid;
    return uid == null || LocalStore.instance.getString(nudgesKey(uid)) != '0';
  }

  Future<void> setNudgesEnabled(bool on) async {
    final uid = _uid;
    if (uid == null || on == nudgesEnabled) return;
    await LocalStore.instance.setString(nudgesKey(uid), on ? '1' : '0');
    notifyListeners();
    track('nudges_toggled', {'on': on});
  }

  /// İçeriği [lang] için, ilerlemeyi [uid] için yükler (zaten yüklüyse bir şey yapmaz).
  Future<void> ensure({required String lang, required String? uid}) {
    final id = uid ?? 'guest';
    final target = '$lang|$id';
    if (_target == target) return _pending ?? Future.value();
    _target = target;
    return _pending = _load(lang, id);
  }

  Future<void> _load(String lang, String uid) async {
    _loading = true;
    // Bildirim her zaman bir sonraki mikro görevde: `ensure` bir build içinden çağrılabilir.
    await Future<void>.value();
    if (_uid != uid) {
      _uid = uid;
      _celebration = null;
      _newSeals.clear();
      _progress = JourneyProgress.fromJson(LocalStore.instance.getJson(storageKey(uid)));
    }
    if (_lang != lang) {
      final bundled = await _read(lang) ?? await _read('en') ?? Journey.empty;
      final cached = Journey.tryParseStrict(LocalStore.instance.getJson(contentKey(lang)));
      _journey = cached != null && cached.revision > bundled.revision ? cached : bundled;
      _lang = lang;
      unawaited(_refreshContent(lang));
    }
    // Mühürler sonradan eklendi: önceden hak edilenler sessizce verilir (kutlama yok; geçmişi yeniden kutlamayız).
    final silent = awardSeals(_progress, _journey);
    if (silent != null) _progress = silent.$1;
    _loading = false;
    notifyListeners();
    unawaited(sync());
  }

  /// Testler: yüklemenin bitmesini bekler.
  @visibleForTesting
  Future<void> get settled => _pending ?? Future.value();

  /// Sunucudaki içerik bir dil için uygulama açıkken bir kez sorulur; daha yeniyse doğrulanır, önbelleğe yazılır ve haritaya
  /// hemen yansır. Bölüm kimlikleri ilerlemenin anahtarıdır: içerik güncellemesi mevcut kimlikleri korumalıdır.
  Future<void> _refreshContent(String lang) async {
    final r = remote;
    if (r == null || !_contentChecked.add(lang)) return;
    final json = await r.fetchContent(lang, have: _journey.revision);
    final next = Journey.tryParseStrict(json);
    if (next == null || _lang != lang || next.revision <= _journey.revision) return;
    await LocalStore.instance.setJson(contentKey(lang), json!);
    _journey = next;
    final silent = awardSeals(_progress, _journey);
    if (silent != null) {
      _progress = silent.$1;
      await _save();
    }
    notifyListeners();
  }

  final Set<String> _contentChecked = {};

  static String contentKey(String lang) => 'rebi-journey-content:$lang';

  Future<Journey?> _read(String lang) async {
    try {
      final raw = await _bundle.loadString('assets/stories/$lang/journey.json');
      final j = Journey.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
      return j.units.isEmpty ? null : j;
    } catch (_) {
      return null;
    }
  }

  Future<void> _save() async {
    final uid = _uid;
    if (uid == null) return;
    await LocalStore.instance.setJson(storageKey(uid), _progress.toJson());
  }

  /// Bölüm bitti: ilerlemeyi kaydeder, ekranda gösterilecek kazancı döndürür.
  Future<JourneyGain> complete(ChapterResult result) async {
    final (next, gain) = _progress.record(result, _clock());
    _progress = next;
    _awardSeals();
    notifyListeners();
    await _save();
    track('chapter_completed', {
      'chapter': result.chapterId,
      'correct': result.correct,
      'total': result.graded,
      'leaves': gain.leaves,
      'streak': gain.streak,
      'replay': !gain.firstTime,
    });
    for (final q in result.acceptedQuests) {
      track('quest_accepted', {'quest': q, 'chapter': result.chapterId});
    }
    unawaited(sync());
    return gain;
  }

  Future<JourneyGain?> completeQuest(String questId) async {
    final r = _progress.completeQuest(questId, _clock());
    if (r == null) return null;
    _progress = r.$1;
    _awardSeals();
    notifyListeners();
    await _save();
    track('quest_completed', {'quest': questId, 'auto': false});
    unawaited(sync());
    return r.$2;
  }

  /// Bu oturumda kendiliğinden tamamlanan görevler (koç kartı bir kez kutlar); [dismissCelebration] ile kapanır.
  QuestCelebration? get celebration => _celebration;
  QuestCelebration? _celebration;

  /// Kayıt olayı (rutin işaretlendi, günlüğe fotoğraf eklendi): bekleyen görevleri tamamlar. [day] olayın günü
  /// (Bugün planının `log_date`i); verilmezse bugün. İçerik ya da ilerleme henüz yüklenmediyse yüklenmesini bekler.
  Future<QuestCelebration?> observe(String event, {DateTime? day}) async {
    await settled;
    final r = _progress.observe(_journey, event, day ?? _clock());
    if (r == null) return null;
    _progress = r.$1;
    _awardSeals();
    _celebration = QuestCelebration(questIds: [...?_celebration?.questIds, ...r.$2], leaves: (_celebration?.leaves ?? 0) + r.$3);
    notifyListeners();
    await _save();
    for (final q in r.$2) {
      track('quest_completed', {'quest': q, 'auto': true, 'trigger': event});
    }
    unawaited(sync());
    return _celebration;
  }

  /// Henüz gösterilmemiş yeni mühürler (ödül ekranı ya da kutlama sahnesi alır ve boşaltır).
  final List<String> _newSeals = [];

  List<String> takeNewSeals() {
    final out = List<String>.of(_newSeals);
    _newSeals.clear();
    return out;
  }

  bool get hasNewSeals => _newSeals.isNotEmpty;

  void _awardSeals() {
    final r = awardSeals(_progress, _journey);
    if (r == null) return;
    _progress = r.$1;
    _newSeals.addAll(r.$2);
    for (final s in r.$2) {
      track('seal_earned', {'seal': s});
    }
  }

  void dismissCelebration() {
    if (_celebration == null) return;
    _celebration = null;
    notifyListeners();
  }

  // ── Senkron ──────────────────────────────────────────────────────────────

  Future<void>? _syncing;
  bool _syncAgain = false;

  bool _syncable(String? uid) => remote != null && uid != null && uid != 'guest' && uid != demoUserId;

  /// Sunucuyla birleştirir. Aynı anda tek senkron çalışır; çalışırken istenirse bittiğinde bir kez daha çalışır.
  Future<void> sync() {
    if (!_syncable(_uid)) return Future.value();
    final running = _syncing;
    if (running != null) {
      _syncAgain = true;
      return running;
    }
    final run = _syncing = _runSync().catchError((Object e) => debugPrint('Yolculuk senkronu: $e'));
    return run.whenComplete(() {
      _syncing = null;
      if (_syncAgain) {
        _syncAgain = false;
        unawaited(sync());
      }
    });
  }

  Future<void> _runSync() async {
    await settled;
    final uid = _uid;
    final r = remote;
    if (r == null || !_syncable(uid)) return;
    var server = await r.fetch(uid!);
    if (server == null || uid != _uid) return;
    // Çakışmada güncel hâlle yeniden birleştirilir; sonsuz döngüye girmesin diye en çok üç deneme.
    for (var attempt = 0; attempt < 3; attempt++) {
      final theirs = server!.progress == null ? null : JourneyProgress.fromJson(server.progress);
      if (theirs != null) _adopt(theirs);
      final mine = _progress.toJson();
      if (server.progress != null && _canonical(server.progress) == _canonical(mine)) break;
      final res = await r.push(uid, mine, baseVersion: server.version);
      if (uid != _uid) return;
      if (res.ok) break;
      if (res.conflict == null) return;
      server = res.conflict;
    }
    await _flushEvents(uid);
  }

  /// Sunucudaki ilerlemeyi yerelle birleştirir; değiştiyse kaydeder. Öbür cihazda kazanılan mühürler kutlanmaz.
  void _adopt(JourneyProgress theirs) {
    var merged = _progress.merge(theirs, _journey);
    final silent = awardSeals(merged, _journey);
    if (silent != null) merged = silent.$1;
    if (_canonical(merged.toJson()) == _canonical(_progress.toJson())) return;
    _progress = merged;
    notifyListeners();
    unawaited(_save());
  }

  /// Anahtar sırasından bağımsız karşılaştırma için.
  static String _canonical(Object? v) {
    Object? sort(Object? x) {
      if (x is Map) {
        final keys = x.keys.map((k) => '$k').toList()..sort();
        return {for (final k in keys) k: sort(x[k])};
      }
      if (x is List) return [for (final e in x) sort(e)];
      return x;
    }

    return jsonEncode(sort(v));
  }

  // ── Analitik ─────────────────────────────────────────────────────────────

  static final math.Random _rand = math.Random();

  /// Ürün analitiği olayı (bkz. `backend/journey_sync.py`: ad listesi ve izinli özellikler sabittir). İçerik metni ya da cevap
  /// gönderilmez. Senkronlanmayan hesapta (misafir, demo, sunucusuz test) hiçbir şey yazılmaz.
  void track(String name, [Map<String, Object?> props = const {}]) {
    final uid = _uid;
    if (!_syncable(uid)) return;
    final now = _clock();
    final id = '${now.microsecondsSinceEpoch.toRadixString(36)}-${_rand.nextInt(1 << 30).toRadixString(36)}';
    final queue = _queue(uid!)..add({'id': id, 'name': name, 'at': now.toUtc().toIso8601String(), 'props': props});
    final kept = queue.length > maxQueuedEvents ? queue.sublist(queue.length - maxQueuedEvents) : queue;
    unawaited(LocalStore.instance.setJson(eventsKey(uid), kept));
    if (_syncing == null) unawaited(_flushEvents(uid));
  }

  List<Map<String, dynamic>> _queue(String uid) {
    final raw = LocalStore.instance.getJson(eventsKey(uid));
    return [if (raw is List) for (final e in raw) if (e is Map) e.cast<String, dynamic>()];
  }

  @visibleForTesting
  List<Map<String, dynamic>> queuedEvents() => _uid == null ? const [] : _queue(_uid!);

  bool _flushing = false;

  Future<void> _flushEvents(String uid) async {
    final r = remote;
    if (r == null || _flushing) return;
    _flushing = true;
    try {
      while (uid == _uid) {
        final batch = _queue(uid).take(eventBatch).toList();
        if (batch.isEmpty || !await r.sendEvents(uid, batch)) return;
        final sent = {for (final e in batch) e['id']};
        // Gönderim sürerken eklenenler kalsın: kuyruk yeniden okunur.
        await LocalStore.instance.setJson(eventsKey(uid), [for (final e in _queue(uid)) if (!sent.contains(e['id'])) e]);
      }
    } finally {
      _flushing = false;
    }
  }

  /// Testler ve oturum kapanışı için.
  @visibleForTesting
  void reset() {
    _contentChecked.clear();
    _journey = Journey.empty;
    _progress = JourneyProgress.empty;
    _lang = null;
    _uid = null;
    _pending = null;
    _target = null;
    _celebration = null;
    _newSeals.clear();
    _syncAgain = false;
    notifyListeners();
  }
}

/// Kendiliğinden tamamlanan görev(ler) ve kazandırdığı yaprak.
class QuestCelebration {
  const QuestCelebration({required this.questIds, required this.leaves});

  final List<String> questIds;
  final int leaves;
}
