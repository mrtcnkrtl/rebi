import 'journey_progress.dart';
import 'mascot_mood.dart';
import 'story_model.dart';

/// Koç kartının eylemi.
enum CoachAction {
  /// Belirli bir bölümü aç ([CoachLine.chapterId]).
  chapter,

  /// Yolculuk haritasını aç.
  journey,

  /// Elle tamamlanan görevi "Yaptım" ile kapat ([CoachLine.questId]).
  completeQuest,

  /// Ayrı düğme yok (eylem zaten ekranın başka yerinde, ör. rutin kartı).
  none,
}

/// Rebi'nin Bugün ekranında söylediği tek cümle: metin anahtarı (`mobileJourney.coach.<kind>`), değişkenler, ruh hâli ve eylem.
class CoachLine {
  const CoachLine(
    this.kind, {
    this.mood = MascotMood.happy,
    this.vars = const {},
    this.action = CoachAction.journey,
    this.chapterId,
    this.questId,
  });

  final String kind;
  final MascotMood mood;
  final Map<String, Object?> vars;
  final CoachAction action;
  final String? chapterId;
  final String? questId;

  String get textKey => 'mobileJourney.coach.$kind';

  /// Düğme metninin anahtarı (eylemsizse null).
  String? get actionKey => switch (action) {
        CoachAction.chapter => kind == 'intro' ? 'mobileJourney.coach.meet' : 'mobileJourney.coach.startChapter',
        CoachAction.journey => 'mobileJourney.coach.openPath',
        CoachAction.completeQuest => 'mobileJourney.questDone',
        CoachAction.none => null,
      };
}

/// Karar için gereken her şey (Bugün planından ve yolculuktan). Saf veri: testte elle kurulur.
class CoachInput {
  const CoachInput({
    required this.now,
    required this.journey,
    required this.progress,
    this.hasMorning = false,
    this.hasEvening = false,
    this.morningDone = false,
    this.eveningDone = false,
    this.waterMl = 0,
    this.waterTarget = 2000,
    this.uv,
    this.spfRefresh = false,
    this.celebratedQuests = const [],
    this.celebratedLeaves = 0,
  });

  final DateTime now;
  final Journey journey;
  final JourneyProgress progress;
  final bool hasMorning;
  final bool hasEvening;
  final bool morningDone;
  final bool eveningDone;
  final int waterMl;
  final int waterTarget;

  /// Gerçek hava varsa UV indeksi (uydurma varsayılan hava için null verilir).
  final int? uv;
  final bool spfRefresh;

  /// Bu oturumda kayıtlardan kendiliğinden tamamlanan görevler (varsa önce onlar kutlanır).
  final List<String> celebratedQuests;
  final int celebratedLeaves;
}

/// Rebi'nin bugünkü repliğini seçer. Öncelik sırası bilinçlidir (bkz. `docs/MOBIL-HIKAYE-MODULU.md` §5 Faz 2):
/// görev kutlaması → tanışma → kutlama → seri koruma (akşam) → yüksek UV (gündüz) → sabah rutini → su → akşam rutini → açık görev → günün
/// bölümü → bugün bitti → varsayılan. Suçluluk dili yok: seri "korunur", "kaybedilmez" demez.
/// Rutin, su ve güneş için düğme yoktur (eylemleri Bugün'de zaten var; aynı iş iki yerde tekrarlanmaz) — kart dokunulunca haritaya gider.
CoachLine decideCoach(CoachInput c) {
  final p = c.progress;
  final j = c.journey;
  final hour = c.now.hour;
  final next = p.next(j);
  final activeToday = p.activeOn(c.now);
  final streak = p.streakOn(c.now);
  final fresh = p.completed.isEmpty && p.leaves == 0;
  final routineDone = (c.hasMorning || c.hasEvening) && (!c.hasMorning || c.morningDone) && (!c.hasEvening || c.eveningDone);

  CoachLine chapter(String kind, StoryChapter n, {MascotMood mood = MascotMood.happy, Map<String, Object?> vars = const {}}) =>
      CoachLine(kind, mood: mood, action: CoachAction.chapter, chapterId: n.id, vars: {'title': n.title, 'minutes': n.minutes, ...vars});

  if (c.celebratedQuests.isNotEmpty) {
    // Tek görevde Rebi neyi gördüğünü söyler (akşam rutini, sabah rutini, günlük fotoğrafı).
    final q = j.quest(c.celebratedQuests.last);
    final kind = c.celebratedQuests.length > 1
        ? 'questsDone'
        : switch (q?.trigger) {
            QuestTrigger.eveningDone => 'questDoneEvening',
            QuestTrigger.morningDone => 'questDoneMorning',
            QuestTrigger.journalPhoto => 'questDonePhoto',
            _ => 'questDone',
          };
    return CoachLine(
      kind,
      mood: MascotMood.celebrate,
      vars: {'quest': q?.title ?? '', 'count': c.celebratedQuests.length, 'leaves': c.celebratedLeaves},
    );
  }
  if (fresh && next != null) return chapter('intro', next, mood: MascotMood.wave);
  if (routineDone && !activeToday && next != null) return chapter('routineDone', next, mood: MascotMood.celebrate);
  if (routineDone && activeToday) return const CoachLine('allDone', mood: MascotMood.celebrate);
  if (hour >= 18 && streak >= 2 && !activeToday && next != null) {
    return chapter('keepStreak', next, vars: {'count': streak});
  }
  final uv = c.uv;
  if (uv != null && uv >= 6 && hour >= 9 && hour < 17) {
    return CoachLine(c.spfRefresh ? 'uvRefresh' : 'uvHigh', mood: MascotMood.think, vars: {'uv': uv}, action: CoachAction.none);
  }
  if (hour >= 5 && hour < 12 && c.hasMorning && !c.morningDone) {
    return const CoachLine('morning', mood: MascotMood.wave, action: CoachAction.none);
  }
  if (hour >= 15 && hour < 21 && c.waterTarget > 0 && c.waterMl < c.waterTarget * .4) {
    return const CoachLine('water', mood: MascotMood.concerned, action: CoachAction.none);
  }
  if (hour >= 19 && c.hasEvening && !c.eveningDone) {
    return const CoachLine('evening', mood: MascotMood.sleepy, action: CoachAction.none);
  }
  final fresh7 = p.freshQuests(c.now);
  final quest = fresh7.isEmpty ? null : j.quest(fresh7.last.id);
  if (quest != null) {
    // Kayıtla kapanan görev için düğme yok (rutin işaretlenince kendiliğinden biter); elle olan "Yaptım" ister.
    return quest.trigger == null
        ? CoachLine('quest', mood: MascotMood.cheer, vars: {'quest': quest.text}, action: CoachAction.completeQuest, questId: quest.questId)
        : CoachLine('questAuto', mood: MascotMood.cheer, vars: {'quest': quest.text});
  }
  if (next != null && !activeToday) return chapter('chapter', next);
  if (activeToday) return CoachLine('doneToday', vars: {'count': streak});
  return const CoachLine('idle', mood: MascotMood.idle);
}
