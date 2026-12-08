import 'story_model.dart';
import 'story_session.dart';

String dayKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime _day(String key) {
  final p = key.split('-').map(int.parse).toList();
  return DateTime(p[0], p[1], p[2]);
}

int _daysBetween(String a, String b) => _day(b).difference(_day(a)).inHours ~/ 24;

/// Kabul edilmiş gerçek hayat görevi.
class JourneyQuest {
  const JourneyQuest({required this.id, required this.chapterId, required this.acceptedOn, this.doneOn});

  final String id;
  final String chapterId;
  final String acceptedOn;
  final String? doneOn;

  bool get done => doneOn != null;

  Map<String, dynamic> toJson() => {'id': id, 'chapter': chapterId, 'accepted': acceptedOn, 'done': ?doneOn};

  static JourneyQuest? fromJson(Object? raw) {
    if (raw is! Map || raw['id'] is! String) return null;
    return JourneyQuest(
      id: raw['id'] as String,
      chapterId: '${raw['chapter'] ?? ''}',
      acceptedOn: '${raw['accepted'] ?? ''}',
      doneOn: raw['done'] as String?,
    );
  }
}

/// Bir bölüm kaydedildikten sonra ekranda gösterilecek değişim.
class JourneyGain {
  const JourneyGain({required this.leaves, required this.streak, required this.streakExtended, required this.firstTime});

  final int leaves;
  final int streak;

  /// Bugün serinin ilk etkinliği mi (seri bir gün uzadı / başladı).
  final bool streakExtended;
  final bool firstTime;
}

/// Yolculuk ilerlemesi: değişmez değer nesnesi; her kayıt yeni bir kopya döndürür (test ve geri alma dostu).
///
/// Seri: bölüm bitirilen ya da görev tamamlanan her gün. Tek bir kaçan gün, haftada bir kez "dinlenme günü" sayılır ve seriyi
/// bozmaz (suçluluk dili yok; bkz. plan §6).
class JourneyProgress {
  const JourneyProgress({
    this.completed = const {},
    this.leaves = 0,
    this.streak = 0,
    this.lastActive,
    this.restUsedOn,
    this.activeDays = const [],
    this.answers = const {},
    this.quests = const [],
    this.seals = const [],
  });

  /// Bölüm kimliği → en iyi doğru sayısı.
  final Map<String, int> completed;
  final int leaves;
  final int streak;
  final String? lastActive;

  /// Son dinlenme gününün kullanıldığı gün.
  final String? restUsedOn;

  /// Bölüm tamamlanan günler (en yeni sonda; son 60 gün tutulur) — haftalık hedef için.
  final List<String> activeDays;
  final Map<String, String> answers;
  final List<JourneyQuest> quests;

  /// Kazanılmış mühürlerin kimlikleri, kazanılma sırasıyla (bkz. `seals.dart`). Bir kez kazanılan mühür geri alınmaz.
  final List<String> seals;

  JourneyProgress withSeals(List<String> all) => JourneyProgress(
        completed: completed,
        leaves: leaves,
        streak: streak,
        lastActive: lastActive,
        restUsedOn: restUsedOn,
        activeDays: activeDays,
        answers: answers,
        quests: quests,
        seals: all,
      );

  static const empty = JourneyProgress();

  /// Tek bir kişisel cevabı yazar (ör. seçilen odak yolu); cevaplar senkronla öbür cihazlara da gider.
  JourneyProgress withAnswer(String key, String value) => JourneyProgress(
        completed: completed,
        leaves: leaves,
        streak: streak,
        lastActive: lastActive,
        restUsedOn: restUsedOn,
        activeDays: activeDays,
        answers: {...answers, key: value},
        quests: quests,
        seals: seals,
      );

  bool isDone(String chapterId) => completed.containsKey(chapterId);

  /// Ünitenin bütün bölümleri bitti mi.
  bool unitDone(StoryUnit u) => u.chapters.isNotEmpty && u.chapters.every((c) => isDone(c.id));

  /// Ünite açık mı: ön koşulu yoksa ya da ön koşul ünitesi bittiyse.
  bool unitUnlocked(Journey j, StoryUnit u) {
    final req = u.requires == null ? null : j.unit(u.requires!);
    return req == null || unitDone(req);
  }

  /// Ünite içinde sırayla: ilk bölüm ünite açıksa, sonrakiler bir öncekini bitirince açılır. Bitmiş bölüm hep açıktır.
  bool isUnlocked(Journey j, String chapterId) {
    if (isDone(chapterId)) return true;
    final u = j.unitOf(chapterId);
    if (u == null) return false;
    final i = u.chapters.indexWhere((c) => c.id == chapterId);
    return i == 0 ? unitUnlocked(j, u) : isDone(u.chapters[i - 1].id);
  }

  /// Sıradaki bölüm: yolculuk sırasıyla (bkz. [Journey.personalized]) ilk açık ve bitmemiş bölüm; açık yoksa ilk bitmemiş.
  /// Hepsi bittiyse null.
  StoryChapter? next(Journey j) {
    final open = j.chapters.where((c) => !isDone(c.id));
    return open.where((c) => isUnlocked(j, c.id)).firstOrNull ?? open.firstOrNull;
  }

  /// Bugün geçerli seri: son etkinlik dün ya da bugünse [streak], dinlenme hakkıyla kurtarılabilirse yine [streak], yoksa 0.
  int streakOn(DateTime now) {
    final last = lastActive;
    if (last == null) return 0;
    final gap = _daysBetween(last, dayKey(now));
    if (gap <= 1) return streak;
    if (gap == 2 && _restAvailable(now)) return streak;
    return 0;
  }

  bool activeOn(DateTime now) => lastActive == dayKey(now);

  bool _restAvailable(DateTime now) => restUsedOn == null || _daysBetween(restUsedOn!, dayKey(now)) >= 7;

  /// Bu hafta (pazartesiden beri) bölüm tamamlanan gün sayısı değil, tamamlanan bölüm sayısı.
  int thisWeek(DateTime now) {
    final monday = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
    return activeDays.where((d) => !_day(d).isBefore(monday)).length;
  }

  List<JourneyQuest> get openQuests => quests.where((q) => !q.done).toList();

  /// Görevin güncel sayıldığı süre: bu kadar gün içinde yapılmayan görev Bugün'de artık hatırlatılmaz (haritada kalır).
  static const questFreshDays = 7;

  /// Bugün hatırlatılacak açık görevler (son [questFreshDays] gün içinde kabul edilenler), en yenisi sonda.
  List<JourneyQuest> freshQuests(DateTime now) =>
      openQuests.where((q) => _validDay(q.acceptedOn) && _daysBetween(q.acceptedOn, dayKey(now)) < questFreshDays).toList();

  /// Bir kayıt olayı ([QuestTrigger]) [day] gününde oldu: o olayı bekleyen açık görevleri tamamlar. Olay, görevin kabul
  /// gününden [StoryBeat.startOffset] gün sonrasından itibaren sayılır ("yarın sabah" görevi bu sabahki rutinle kapanmaz).
  /// Tamamlanan yoksa null.
  (JourneyProgress, List<String>, int)? observe(Journey j, String event, DateTime day) {
    var next = this;
    final done = <String>[];
    var leaves = 0;
    for (final q in openQuests) {
      final beat = j.quest(q.id);
      if (beat == null || beat.trigger != event || !_validDay(q.acceptedOn)) continue;
      if (_daysBetween(q.acceptedOn, dayKey(day)) < beat.startOffset) continue;
      final r = next.completeQuest(q.id, day);
      if (r == null) continue;
      next = r.$1;
      done.add(q.id);
      leaves += r.$2.leaves;
    }
    return done.isEmpty ? null : (next, done, leaves);
  }

  /// Seriyi bugüne göre günceller (bölüm ya da görev).
  ({int streak, String? restUsedOn, bool extended}) _touch(DateTime now) {
    final today = dayKey(now);
    final last = lastActive;
    if (last == today) return (streak: streak, restUsedOn: restUsedOn, extended: false);
    if (last == null) return (streak: 1, restUsedOn: restUsedOn, extended: true);
    final gap = _daysBetween(last, today);
    if (gap == 1) return (streak: streak + 1, restUsedOn: restUsedOn, extended: true);
    if (gap == 2 && _restAvailable(now)) return (streak: streak + 1, restUsedOn: dayKey(now.subtract(const Duration(days: 1))), extended: true);
    return (streak: 1, restUsedOn: restUsedOn, extended: true);
  }

  /// Bölüm sonucunu işler. Tekrar oynanan bölüm yaprak vermez (yalnızca daha iyi skor kaydedilir) ama seriyi sürdürür.
  (JourneyProgress, JourneyGain) record(ChapterResult r, DateTime now) {
    final firstTime = !completed.containsKey(r.chapterId);
    final t = _touch(now);
    final gained = firstTime ? r.leaves : 0;
    final today = dayKey(now);
    final days = [...activeDays, if (firstTime) today];
    final quests = [
      ...this.quests,
      for (final id in r.acceptedQuests)
        if (!this.quests.any((q) => q.id == id && !q.done)) JourneyQuest(id: id, chapterId: r.chapterId, acceptedOn: today),
    ];
    final next = JourneyProgress(
      completed: {...completed, r.chapterId: firstTime ? r.correct : (completed[r.chapterId]! > r.correct ? completed[r.chapterId]! : r.correct)},
      leaves: leaves + gained,
      streak: t.streak,
      lastActive: today,
      restUsedOn: t.restUsedOn,
      activeDays: days.length > 60 ? days.sublist(days.length - 60) : days,
      answers: {...answers, ...r.answers},
      quests: quests,
      seals: seals,
    );
    return (next, JourneyGain(leaves: gained, streak: t.streak, streakExtended: t.extended, firstTime: firstTime));
  }

  /// Görevi tamamlar (Faz 3'te kayıtlardan kendiliğinden; şimdilik kullanıcı işaretler).
  (JourneyProgress, JourneyGain)? completeQuest(String questId, DateTime now) {
    final i = quests.indexWhere((q) => q.id == questId && !q.done);
    if (i < 0) return null;
    final t = _touch(now);
    final q = quests[i];
    final list = [...quests]..[i] = JourneyQuest(id: q.id, chapterId: q.chapterId, acceptedOn: q.acceptedOn, doneOn: dayKey(now));
    final next = JourneyProgress(
      completed: completed,
      leaves: leaves + JourneyRules.questLeaves,
      streak: t.streak,
      lastActive: dayKey(now),
      restUsedOn: t.restUsedOn,
      activeDays: activeDays,
      answers: answers,
      quests: list,
      seals: seals,
    );
    return (next, JourneyGain(leaves: JourneyRules.questLeaves, streak: t.streak, streakExtended: t.extended, firstTime: true));
  }

  /// İki cihazın ilerlemesini birleştirir (bkz. plan Faz 6). Kazanım bakımından değişmelidir (`a.merge(b)` ile `b.merge(a)`
  /// aynı bölümleri, görevleri, seriyi ve yaprağı verir; yalnızca cevap çakışması ve mühür sırası bu cihazdan yanadır) ve
  /// `a.merge(a)` yine `a`dır. Hiçbir cihazın kazanımı kaybolmaz:
  /// - bölümler birleşir (en iyi skor), cevaplar birleşir (bu cihazınki önce), mühürler birleşir (sıra korunur);
  /// - görevler (kimlik + kabul günü) birleşir, birinde yapıldıysa yapılmış sayılır;
  /// - etkin günler gün başına en yüksek tekrar sayısıyla birleşir (aynı bölüm iki kez sayılmaz);
  /// - seri, son etkinliği daha yeni olanınkidir (aynı günse büyüğü);
  /// - yaprak, iki taraftan büyüğü ile birleşik ilerlemenin hak ettiği yaprağın büyüğüdür ([j] puan kurallarını bilir).
  JourneyProgress merge(JourneyProgress o, Journey j) {
    final best = <String, int>{...completed};
    o.completed.forEach((id, c) => best[id] = best.containsKey(id) && best[id]! > c ? best[id]! : c);

    final byKey = <String, JourneyQuest>{};
    for (final q in [...quests, ...o.quests]) {
      final key = '${q.id}|${q.acceptedOn}';
      final had = byKey[key];
      if (had == null || (!had.done && q.done)) {
        byKey[key] = q;
      } else if (had.done && q.done && q.doneOn!.compareTo(had.doneOn!) < 0) {
        byKey[key] = q;
      }
    }
    final mergedQuests = byKey.values.toList()..sort((a, b) => a.acceptedOn.compareTo(b.acceptedOn));

    Map<String, int> counts(List<String> days) {
      final m = <String, int>{};
      for (final d in days) {
        m[d] = (m[d] ?? 0) + 1;
      }
      return m;
    }

    final ca = counts(activeDays), cb = counts(o.activeDays);
    final days = [
      for (final d in ({...ca.keys, ...cb.keys}.toList()..sort()))
        for (var i = 0; i < ((ca[d] ?? 0) > (cb[d] ?? 0) ? ca[d]! : (cb[d] ?? 0)); i++) d,
    ];

    final la = lastActive, lb = o.lastActive;
    final int streakNow;
    if (la == null) {
      streakNow = o.streak;
    } else if (lb == null) {
      streakNow = streak;
    } else {
      final cmp = la.compareTo(lb);
      streakNow = cmp > 0 ? streak : (cmp < 0 ? o.streak : (streak > o.streak ? streak : o.streak));
    }
    String? later(String? a, String? b) => a == null ? b : (b == null ? a : (a.compareTo(b) >= 0 ? a : b));

    var earned = mergedQuests.where((q) => q.done).length * JourneyRules.questLeaves;
    best.forEach((id, correct) {
      final graded = j.chapter(id)?.gradedCount ?? 0;
      earned += JourneyRules.chapterLeaves + (graded > 0 && correct >= graded ? JourneyRules.perfectBonus : 0);
    });
    var total = leaves > o.leaves ? leaves : o.leaves;
    if (earned > total) total = earned;

    return JourneyProgress(
      completed: best,
      leaves: total,
      streak: streakNow,
      lastActive: later(la, lb),
      restUsedOn: later(restUsedOn, o.restUsedOn),
      activeDays: days.length > 60 ? days.sublist(days.length - 60) : days,
      answers: {...o.answers, ...answers},
      quests: mergedQuests,
      seals: [...seals, for (final s in o.seals) if (!seals.contains(s)) s],
    );
  }

  Map<String, dynamic> toJson() => {
        'v': 1,
        'completed': completed,
        'leaves': leaves,
        'streak': streak,
        'last': ?lastActive,
        'rest': ?restUsedOn,
        'days': activeDays,
        'answers': answers,
        'quests': [for (final q in quests) q.toJson()],
        'seals': seals,
      };

  static JourneyProgress fromJson(Object? raw) {
    if (raw is! Map) return empty;
    try {
      final completed = <String, int>{};
      final c = raw['completed'];
      if (c is Map) {
        c.forEach((k, v) {
          if (k is String && v is num) completed[k] = v.toInt();
        });
      }
      final answers = <String, String>{};
      final a = raw['answers'];
      if (a is Map) {
        a.forEach((k, v) {
          if (k is String && v is String) answers[k] = v;
        });
      }
      final days = [for (final d in (raw['days'] as List? ?? const [])) if (d is String && _validDay(d)) d];
      final last = raw['last'] is String && _validDay(raw['last'] as String) ? raw['last'] as String : null;
      final rest = raw['rest'] is String && _validDay(raw['rest'] as String) ? raw['rest'] as String : null;
      return JourneyProgress(
        completed: completed,
        leaves: (raw['leaves'] as num?)?.toInt() ?? 0,
        streak: (raw['streak'] as num?)?.toInt() ?? 0,
        lastActive: last,
        restUsedOn: rest,
        activeDays: days,
        answers: answers,
        quests: [for (final q in (raw['quests'] as List? ?? const [])) ?JourneyQuest.fromJson(q)],
        seals: [for (final x in (raw['seals'] as List? ?? const [])) if (x is String) x],
      );
    } catch (_) {
      return empty;
    }
  }

  static bool _validDay(String s) => RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s);
}
