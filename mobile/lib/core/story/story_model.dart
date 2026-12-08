import 'mascot_mood.dart';

/// Hikâye içeriği: yolculuk → üniteler → bölümler → beat'ler. Saf Dart; `assets/stories/<dil>/journey.json`dan okunur.
/// Şema: `docs/MOBIL-HIKAYE-MODULU.md`. Bozuk/eksik alan tüm içeriği düşürmez: o beat ya da bölüm atlanır.
class Journey {
  const Journey({required this.schema, required this.units, this.revision = 0});

  final int schema;
  final List<StoryUnit> units;

  /// İçerik sürümü: uzaktan gelen içerik yalnızca eldeki sürümden yeniyse kullanılır (bkz. `JourneyController.remoteContent`).
  final int revision;

  /// Odak (cilt derdi) yolları: `focus` etiketi olan üniteler.
  List<StoryUnit> get tracks => [for (final u in units) if (u.kind == UnitKind.track) u];

  /// Kullanıcıya göre sıralanmış yolculuk: önce çekirdek üniteler, sonra [focus] yolları, sonra aktifler, sonra öbür yollar.
  /// Bölümlerin kimliği ve kilit kuralları değişmez; yalnızca "sıradaki" önerisi ve harita sırası kişiselleşir.
  Journey personalized(Set<String> focus) {
    int rank(StoryUnit u) => switch (u.kind) {
          UnitKind.core => 0,
          UnitKind.track when u.focus.any(focus.contains) => 1,
          UnitKind.actives => 2,
          UnitKind.track => 3,
        };
    final ordered = [...units];
    // Kararlı sıralama: aynı sınıftaki üniteler içerikteki sırasını korur.
    final index = {for (var i = 0; i < units.length; i++) units[i].id: i};
    ordered.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : index[a.id]!.compareTo(index[b.id]!);
    });
    return Journey(schema: schema, units: ordered, revision: revision);
  }

  StoryUnit? unit(String id) => units.where((u) => u.id == id).firstOrNull;

  /// Tüm bölümler, yol sırasıyla.
  List<StoryChapter> get chapters => [for (final u in units) ...u.chapters];

  StoryChapter? chapter(String id) {
    for (final c in chapters) {
      if (c.id == id) return c;
    }
    return null;
  }

  static const empty = Journey(schema: 1, units: []);

  /// Uygulamanın okuyabildiği içerik şeması.
  static const supportedSchema = 1;

  /// Uzaktan gelen içerik için sıkı ayrıştırma: şema tanıdık, sürüm pozitif ve hiçbir ünite düşmemiş olmalı (paketteki içerik
  /// bozuk bir beat'i atlayıp sürebilir; sunucudan gelen yarım içerik ise eldeki tam içeriğin yerine geçmemeli).
  static Journey? tryParseStrict(Object? json) {
    if (json is! Map) return null;
    try {
      final map = json.cast<String, dynamic>();
      final raw = map['units'];
      if (map['schema'] != supportedSchema || raw is! List || raw.isEmpty) return null;
      final j = Journey.fromJson(map);
      if (j.revision < 1 || j.units.length != raw.length) return null;
      for (var i = 0; i < raw.length; i++) {
        final chapters = (raw[i] as Map)['chapters'];
        if (chapters is! List || chapters.isEmpty || j.units[i].chapters.length != chapters.length) return null;
      }
      return j;
    } catch (_) {
      return null;
    }
  }

  /// Görev kimliğinin beat'i (başlık ve metin için); yoksa null.
  StoryBeat? quest(String id) {
    for (final c in chapters) {
      for (final b in c.beats) {
        if (b.type == BeatType.quest && b.questId == id) return b;
      }
    }
    return null;
  }

  /// Bölümün ünitesi.
  StoryUnit? unitOf(String chapterId) => units.where((u) => u.chapters.any((c) => c.id == chapterId)).firstOrNull;

  factory Journey.fromJson(Map<String, dynamic> json) {
    final units = <StoryUnit>[];
    for (final raw in (json['units'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final u = StoryUnit.tryParse(raw.cast<String, dynamic>());
      if (u != null) units.add(u);
    }
    // Ön koşulu yazılmamış çekirdek ünite bir önceki çekirdek üniteyi ister (yol sırası); bilinmeyen ön koşul düşer.
    final ids = {for (final u in units) u.id};
    String? previousCore;
    final linked = <StoryUnit>[];
    for (final u in units) {
      var requires = u.requires != null && ids.contains(u.requires) && u.requires != u.id ? u.requires : null;
      if (u.requires == null && u.kind == UnitKind.core) requires = previousCore;
      linked.add(u.withRequires(requires));
      if (u.kind == UnitKind.core) previousCore = u.id;
    }
    return Journey(
      schema: (json['schema'] as num?)?.toInt() ?? 1,
      units: linked,
      revision: (json['revision'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Ünite türü: çekirdek yol (herkes, sırayla), aktif maddeler, cilt derdine özel yol.
enum UnitKind { core, actives, track }

class StoryUnit {
  const StoryUnit({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.chapters,
    this.kind = UnitKind.core,
    this.focus = const [],
    this.requires,
    this.icon,
  });

  final String id;
  final String title;
  final String subtitle;
  final List<StoryChapter> chapters;
  final UnitKind kind;

  /// Yolun hitap ettiği odaklar (`acne`, `spots`, `calm`); kişiselleştirme bunlara bakar.
  final List<String> focus;

  /// Açılması için bitmesi gereken ünite (yoksa baştan açık).
  final String? requires;

  /// Yol kartının ikonu (`journeyIcon`).
  final String? icon;

  StoryUnit withRequires(String? r) =>
      StoryUnit(id: id, title: title, subtitle: subtitle, chapters: chapters, kind: kind, focus: focus, requires: r, icon: icon);

  static StoryUnit? tryParse(Map<String, dynamic> json) {
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    final chapters = <StoryChapter>[];
    for (final raw in (json['chapters'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final c = StoryChapter.tryParse(raw.cast<String, dynamic>());
      if (c != null) chapters.add(c);
    }
    return StoryUnit(
      id: id,
      title: '${json['title'] ?? ''}',
      subtitle: '${json['subtitle'] ?? ''}',
      chapters: chapters,
      kind: UnitKind.values.where((k) => k.name == json['kind']).firstOrNull ?? UnitKind.core,
      focus: [for (final f in (json['focus'] as List? ?? const [])) if (f is String) f],
      requires: json['requires'] as String?,
      icon: json['icon'] as String?,
    );
  }
}

class StoryChapter {
  const StoryChapter({
    required this.id,
    required this.title,
    required this.summary,
    required this.icon,
    required this.minutes,
    required this.beats,
  });

  final String id;
  final String title;
  final String summary;

  /// İkon adı (`journeyIcon` ile çizgi ikona çevrilir).
  final String icon;
  final int minutes;
  final List<StoryBeat> beats;

  /// Puanlanan (doğrusu olan) beat sayısı.
  int get gradedCount => beats.where((b) => b.graded).length;

  static StoryChapter? tryParse(Map<String, dynamic> json) {
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    final beats = <StoryBeat>[];
    for (final raw in (json['beats'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final b = StoryBeat.tryParse(raw.cast<String, dynamic>());
      if (b != null) beats.add(b);
    }
    if (beats.isEmpty) return null;
    return StoryChapter(
      id: id,
      title: '${json['title'] ?? ''}',
      summary: '${json['summary'] ?? ''}',
      icon: '${json['icon'] ?? 'sparkle'}',
      minutes: (json['minutes'] as num?)?.toInt() ?? 2,
      beats: beats,
    );
  }
}

/// Görevleri kendiliğinden tamamlayan kayıt olayları.
class QuestTrigger {
  QuestTrigger._();

  /// Akşam rutini "Yaptım" ile işaretlendi.
  static const eveningDone = 'evening_done';

  /// Sabah rutini işaretlendi.
  static const morningDone = 'morning_done';

  /// Cilt günlüğüne fotoğraf eklendi.
  static const journalPhoto = 'journal_photo';

  static const all = {eveningDone, morningDone, journalPhoto};
}

enum BeatType { say, tip, choice, ask, order, quest }

/// Seçenek: bilgi sorusunda [correct] bir tanesinde true; kişisel soruda hiçbiri. [reply] Rebi'nin bu seçeneğe cevabı.
class StoryOption {
  const StoryOption({required this.id, required this.text, this.correct = false, this.reply});

  final String id;
  final String text;
  final bool correct;
  final String? reply;
}

class StoryBeat {
  const StoryBeat({
    required this.type,
    required this.text,
    this.mood = MascotMood.talk,
    this.title,
    this.icon,
    this.options = const [],
    this.explain,
    this.key,
    this.steps = const [],
    this.questId,
    this.trigger,
    this.startOffset = 0,
    this.when,
  });

  final BeatType type;

  /// Rebi'nin söylediği (say/choice/ask/order/quest) ya da kartın metni (tip).
  final String text;
  final MascotMood mood;

  /// tip / quest başlığı.
  final String? title;
  final String? icon;
  final List<StoryOption> options;

  /// choice/order: cevaptan sonra Rebi'nin açıklaması (seçeneğe özel [StoryOption.reply] yoksa).
  final String? explain;

  /// ask: cevabın saklanacağı anahtar (kişiselleştirme).
  final String? key;

  /// order: adımların DOĞRU sırası (oyuncuya karıştırılarak gösterilir).
  final List<String> steps;

  /// quest: gerçek hayattaki görevin kimliği (Faz 3'te kayıtlara bağlanır).
  final String? questId;

  /// quest: görevi kendiliğinden tamamlayan kayıt olayı ([QuestTrigger]); null ise kullanıcı "Yaptım" der.
  final String? trigger;

  /// quest: olayın sayılmaya başladığı gün, kabul gününe göre (0 = aynı gün, 1 = ertesi gün; "yarın sabah" görevleri).
  final int startOffset;

  /// Kişisel dallanma: yalnızca bu koşul tutarsa gösterilir (bkz. [BeatCondition]); null ise herkese.
  final BeatCondition? when;

  /// Doğrusu olan, puanlanan beat.
  bool get graded => type == BeatType.order || (type == BeatType.choice && options.any((o) => o.correct));

  /// Oyuncu bir şey seçmeden geçemez.
  bool get interactive => type == BeatType.choice || type == BeatType.ask || type == BeatType.order || type == BeatType.quest;

  static StoryBeat? tryParse(Map<String, dynamic> json) {
    final type = BeatType.values.where((t) => t.name == json['type']).firstOrNull;
    final text = json['text'];
    if (type == null || text is! String || text.isEmpty) return null;
    final options = <StoryOption>[];
    final rawOptions = json['options'] as List? ?? const [];
    for (var i = 0; i < rawOptions.length; i++) {
      final o = rawOptions[i];
      if (o is! Map || o['text'] is! String) continue;
      options.add(StoryOption(
        id: '${o['id'] ?? 'o$i'}',
        text: o['text'] as String,
        correct: o['correct'] == true,
        reply: o['reply'] as String?,
      ));
    }
    final steps = [for (final s in (json['steps'] as List? ?? const [])) if (s is String) s];
    // Eksik veri: seçeneksiz soru ya da tek adımlı sıralama gösterilemez.
    if ((type == BeatType.choice || type == BeatType.ask) && options.length < 2) return null;
    if (type == BeatType.order && steps.length < 2) return null;
    return StoryBeat(
      type: type,
      text: text,
      mood: MascotMood.values.where((m) => m.name == json['mood']).firstOrNull ?? _defaultMood(type),
      title: json['title'] as String?,
      icon: json['icon'] as String?,
      options: options,
      explain: json['explain'] as String?,
      key: json['key'] as String?,
      steps: steps,
      questId: json['quest'] as String?,
      trigger: QuestTrigger.all.contains(json['trigger']) ? json['trigger'] as String : null,
      startOffset: ((json['after'] as num?)?.toInt() ?? 0).clamp(0, 7),
      // Puanlanan beat koşullu olamaz: herkes aynı soruları görür, kusursuzluk bonusu adil kalır.
      when: _graded(type, options) ? null : BeatCondition.tryParse(json['when']),
    );
  }

  static bool _graded(BeatType t, List<StoryOption> options) =>
      t == BeatType.order || (t == BeatType.choice && options.any((o) => o.correct));

  static MascotMood _defaultMood(BeatType t) => switch (t) {
        BeatType.say => MascotMood.talk,
        BeatType.tip => MascotMood.happy,
        BeatType.choice || BeatType.order => MascotMood.think,
        BeatType.ask => MascotMood.happy,
        BeatType.quest => MascotMood.cheer,
      };
}

/// Beat koşulu: `{"key": "skin_feel", "in": ["oily", "mixed"]}`. Cevap ([key]) verilmemişse koşul tutmaz; `"not": true` ise
/// tersine çevrilir (cevap verilmemişse tutar: "yağlı değilse" metni cevapsız kullanıcıya da gösterilir).
class BeatCondition {
  const BeatCondition({required this.key, required this.values, this.negate = false});

  final String key;
  final Set<String> values;
  final bool negate;

  bool matches(Map<String, String> answers) {
    final hit = values.contains(answers[key]);
    return negate ? !hit : hit;
  }

  static BeatCondition? tryParse(Object? raw) {
    if (raw is! Map || raw['key'] is! String) return null;
    final values = {for (final v in (raw['in'] as List? ?? const [])) if (v is String) v};
    if (values.isEmpty) return null;
    return BeatCondition(key: raw['key'] as String, values: values, negate: raw['not'] == true);
  }
}
