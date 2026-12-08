import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SemanticsData, SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:rebi/app.dart' show buildRebiTheme;
import 'package:rebi/core/i18n.dart';
import 'package:rebi/core/local_store.dart';
import 'package:rebi/core/today_plan.dart';
import 'package:rebi/core/story/coach.dart';
import 'package:rebi/core/story/journey_progress.dart';
import 'package:rebi/core/story/seals.dart';
import 'package:rebi/core/story/story_model.dart';
import 'package:rebi/core/story/story_session.dart';
import 'package:rebi/screens/journey/journey_icons.dart';
import 'package:rebi/screens/journey/journey_screen.dart';
import 'package:rebi/screens/journey/story_player_screen.dart';
import 'package:rebi/screens/today/coach_card.dart';
import 'package:rebi/screens/today/today_clock.dart';
import 'package:rebi/state/auth_controller.dart';
import 'package:rebi/state/journey_controller.dart';
import 'package:rebi/state/notifications_controller.dart';
import 'package:rebi/core/notification_prefs.dart';
import 'package:rebi/state/theme_controller.dart';
import 'package:rebi/ui/brand/brand_caps.dart';
import 'package:rebi/ui/brand/mascot.dart';
import 'package:rebi/ui/brand/mascot_mesh.dart';
import 'package:rebi/ui/components/rebi_cheer.dart';
import 'package:rebi/ui/tw.dart';
import 'package:rebi/ui/widgets/common.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/a11y.dart';
import 'helpers/app_harness.dart';
import 'helpers/notification_fakes.dart';
import 'helpers/visual.dart';

Map<String, dynamic> _raw(String lang) =>
    (jsonDecode(File('assets/stories/$lang/journey.json').readAsStringSync()) as Map).cast<String, dynamic>();

Journey _journey(String lang) => Journey.fromJson(_raw(lang));

/// Paketteki içeriği diskten okuyan varlık paketi (testte gerçek dosyalar).
class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    final bytes = await File(key).readAsBytes();
    return ByteData.sublistView(Uint8List.fromList(bytes));
  }
}

/// Koç kartı testlerinde Bugün planı.
TodayPlan? coachPlan;

void main() {
  group('içerik', () {
    test('TR ve EN aynı yapıdadır: üniteler, bölümler, beat türleri, seçenekler, doğrular ve görevler', () {
      final tr = _journey('tr'), en = _journey('en');
      expect(tr.units, isNotEmpty);
      expect(tr.units.map((u) => u.id), en.units.map((u) => u.id));
      expect(tr.chapters.map((c) => c.id), en.chapters.map((c) => c.id));
      for (final c in tr.chapters) {
        final e = en.chapter(c.id)!;
        expect(e.icon, c.icon, reason: c.id);
        expect(e.beats.map((b) => b.type), c.beats.map((b) => b.type), reason: c.id);
        for (var i = 0; i < c.beats.length; i++) {
          final a = c.beats[i], b = e.beats[i];
          expect(b.options.map((o) => '${o.id}:${o.correct}'), a.options.map((o) => '${o.id}:${o.correct}'), reason: '${c.id}#$i');
          expect(b.steps.length, a.steps.length, reason: '${c.id}#$i');
          expect(b.questId, a.questId, reason: '${c.id}#$i');
          expect(b.key, a.key, reason: '${c.id}#$i');
          expect(b.mood, a.mood, reason: '${c.id}#$i');
        }
      }
    });

    test('ham içerikte her beat okunur (hiçbiri sessizce düşmez), ruh hâlleri ve ikonlar tanınır', () {
      for (final lang in ['tr', 'en']) {
        final raw = _raw(lang);
        final parsed = Journey.fromJson(raw);
        final rawChapters = [for (final u in raw['units'] as List) ...((u as Map)['chapters'] as List)];
        expect(parsed.chapters.length, rawChapters.length, reason: lang);
        for (final rc in rawChapters.cast<Map>()) {
          final c = parsed.chapter(rc['id'] as String)!;
          expect(c.beats.length, (rc['beats'] as List).length, reason: '$lang ${c.id}');
          expect(knownJourneyIcon(c.icon), isNotNull, reason: '$lang ${c.id}: bilinmeyen ikon ${c.icon}');
          for (final rb in (rc['beats'] as List).cast<Map>()) {
            if (rb['mood'] != null) expect(MascotMood.values.map((m) => m.name), contains(rb['mood']), reason: '$lang ${c.id}');
            if (rb['icon'] != null) expect(knownJourneyIcon(rb['icon'] as String), isNotNull, reason: '$lang ${rb['icon']}');
          }
        }
      }
    });

    test('her bölüm kısa ve dengelidir: en az bir puanlı soru, son beat bir görev; bilgi sorularında tek doğru', () {
      for (final c in _journey('tr').chapters) {
        expect(c.beats.length, inInclusiveRange(4, 9), reason: c.id);
        expect(c.gradedCount, greaterThanOrEqualTo(1), reason: c.id);
        expect(c.beats.last.type, BeatType.quest, reason: c.id);
        for (final b in c.beats.where((b) => b.type == BeatType.choice)) {
          expect(b.options.where((o) => o.correct).length, 1, reason: '${c.id}: ${b.text}');
        }
      }
    });

    test('içerikte emoji yok (tasarım dili)', () {
      final emoji = RegExp('[\u{1F300}-\u{1FAFF}☀-➿⭐]', unicode: true);
      for (final lang in ['tr', 'en']) {
        expect(emoji.hasMatch(File('assets/stories/$lang/journey.json').readAsStringSync()), isFalse, reason: lang);
      }
    });

    test('bozuk beat ve bölümler içeriği düşürmez, yalnızca atlanır', () {
      final j = Journey.fromJson({
        'units': [
          {
            'id': 'u',
            'chapters': [
              {'id': 'empty', 'beats': []},
              {
                'id': 'ok',
                'beats': [
                  {'type': 'say', 'text': 'Merhaba'},
                  {'type': 'choice', 'text': 'Tek seçenekli', 'options': [{'text': 'a'}]},
                  {'type': 'dance', 'text': 'bilinmeyen tür'},
                  {'type': 'order', 'text': 'tek adım', 'steps': ['a']},
                  'bozuk',
                ],
              },
            ],
          },
          {'title': 'kimliksiz ünite'},
        ],
      });
      expect(j.units.single.chapters.single.id, 'ok');
      expect(j.chapters.single.beats.single.type, BeatType.say);
    });
  });

  group('kişisel yollar (Faz 7)', () {
    final j = _journey('tr');
    ChapterResult res(String id) => ChapterResult(chapterId: id, graded: 1, correct: 1, answers: const {}, acceptedQuests: const []);
    JourneyProgress doneUnit(JourneyProgress p, String unitId) {
      for (final c in j.unit(unitId)!.chapters) {
        p = p.record(res(c.id), DateTime(2026, 12, 1)).$1;
      }
      return p;
    }

    test('TR ve EN: ünite türü, odak, ön koşul, ikon ve koşullu beat\'ler aynı', () {
      final en = _journey('en');
      for (final u in j.units) {
        final e = en.unit(u.id)!;
        expect('${e.kind}|${e.focus}|${e.requires}|${e.icon}', '${u.kind}|${u.focus}|${u.requires}|${u.icon}', reason: u.id);
      }
      for (final c in j.chapters) {
        final e = en.chapter(c.id)!;
        for (var i = 0; i < c.beats.length; i++) {
          final a = c.beats[i].when, b = e.beats[i].when;
          expect('${b?.key}|${b?.values}|${b?.negate}', '${a?.key}|${a?.values}|${a?.negate}', reason: '${c.id}#$i');
        }
      }
    });

    test('içerik kuralları: odaklar bilinen, yollar ön koşullu, görev kimlikleri tekil, koşullar var olan cevaplara bakar', () {
      expect(j.tracks.map((u) => u.focus.single).toSet(), JourneyController.focusOptions.toSet());
      for (final u in j.units.where((u) => u.kind != UnitKind.core)) {
        expect(j.unit(u.requires ?? ''), isNotNull, reason: '${u.id}: ön koşul');
      }
      final quests = [for (final c in j.chapters) for (final b in c.beats) if (b.type == BeatType.quest) b.questId];
      expect(quests.toSet().length, quests.length, reason: 'yinelenen görev kimliği');
      final asks = {for (final c in j.chapters) for (final b in c.beats) if (b.type == BeatType.ask) b.key: {for (final o in b.options) o.id}};
      for (final lang in ['tr', 'en']) {
        for (final u in (_raw(lang)['units'] as List).cast<Map>()) {
          for (final c in (u['chapters'] as List).cast<Map>()) {
            for (final b in (c['beats'] as List).cast<Map>()) {
              final w = b['when'];
              if (w == null) continue;
              expect(['say', 'tip'], contains(b['type']), reason: '$lang ${c['id']}: puanlı/etkileşimli beat koşullu olamaz');
              expect(asks.keys, contains(w['key']), reason: '$lang ${c['id']}');
              expect(asks[w['key']], containsAll(w['in'] as List), reason: '$lang ${c['id']}: bilinmeyen cevap');
            }
          }
        }
      }
    });

    test('kişisel sıra: çekirdek, seçilen yol, aktifler, öbür yollar; kimlikler aynı kalır', () {
      expect(j.personalized({'spots'}).units.map((u) => u.id),
          ['know-your-skin', 'build-routine', 'spots-path', 'actives', 'acne-path', 'calm-path']);
      expect(j.personalized({}).units.map((u) => u.id),
          ['know-your-skin', 'build-routine', 'actives', 'acne-path', 'spots-path', 'calm-path']);
      expect(j.personalized({'calm'}).chapters.map((c) => c.id).toSet(), j.chapters.map((c) => c.id).toSet());
    });

    test('ünite kilitleri: yol "Cildini tanı", aktifler "Rutinini kur" bitince açılır; sıradaki kilide takılmaz', () {
      final acne = j.personalized({'acne'});
      var p = JourneyProgress.empty;
      expect(p.unitUnlocked(acne, acne.unit('acne-path')!), isFalse);
      expect(p.isUnlocked(acne, 'acne-basics'), isFalse);
      p = doneUnit(p, 'know-your-skin');
      expect(p.unitUnlocked(acne, acne.unit('acne-path')!), isTrue);
      expect(p.isUnlocked(acne, 'acne-basics'), isTrue);
      expect(p.isUnlocked(acne, 'acne-routine'), isFalse, reason: 'yol içinde sıra korunur');
      expect(p.isUnlocked(acne, 'vitamin-c'), isFalse);
      expect(p.next(acne)!.id, j.unit('build-routine')!.chapters.first.id);
      p = doneUnit(p, 'build-routine');
      expect(p.next(acne)!.id, 'acne-basics');
      expect(p.isUnlocked(acne, 'vitamin-c'), isTrue);
    });

    test('koşullu beat: önceki cevaba göre gösterilir ya da atlanır (başka bölümdeki cevap da sayılır)', () {
      void answer(StorySession s) {
        final b = s.beat;
        if (b.type == BeatType.choice || b.type == BeatType.ask) s.choose(b.options.firstWhere((o) => o.correct || b.type == BeatType.ask).id);
        if (b.type == BeatType.order) s.submitOrder([...b.steps]);
        if (b.type == BeatType.quest) s.answerQuest(accept: true);
      }

      List<int> walk(StorySession s) {
        final seen = <int>[];
        for (var guard = 0; guard < 20; guard++) {
          seen.add(s.index);
          answer(s);
          if (s.isLast) return seen;
          expect(s.advance(), isTrue);
        }
        fail('bölüm bitmedi');
      }

      final niacinamide = j.chapter('niacinamide')!;
      final oily = walk(StorySession(niacinamide, known: const {'skin_feel': 'oily'}));
      final tight = walk(StorySession(niacinamide, known: const {'skin_feel': 'tight'}));
      final unknown = walk(StorySession(niacinamide));
      expect(oily, contains(2));
      expect(oily, isNot(contains(3)));
      expect(tight, contains(3));
      expect(tight, isNot(contains(2)));
      expect(unknown, isNot(anyOf(contains(2), contains(3))));

      // Aynı bölümde verilen cevap: "döngüyle" ilgili ek açıklama görünür.
      final habits = StorySession(j.chapter('acne-habits')!);
      for (var guard = 0; habits.beat.key != 'acne_when' && guard < 10; guard++) {
        answer(habits);
        habits.advance();
      }
      habits.choose('cycle');
      habits.advance();
      expect(habits.index, 4);
    });

    test('analizdeki dert odağa çevrilir', () {
      expect(JourneyController.focusFromConcern('acne'), 'acne');
      expect(JourneyController.focusFromConcern('pigmentation'), 'spots');
      expect(JourneyController.focusFromConcern('sensitivity'), 'calm');
      expect(JourneyController.focusFromConcern('aging'), isNull);
      expect(JourneyController.focusFromConcern(null), isNull);
    });

    test('denetleyici: odak seçimi saklanır, haritayı yeniden sıralar; "şimdilik yok" öneriyi kapatır', () async {
      SharedPreferences.setMockInitialValues({});
      await LocalStore.init();
      final ctrl = JourneyController(bundle: _DiskBundle(), clock: () => DateTime(2026, 12, 7, 10));
      await ctrl.ensure(lang: 'tr', uid: 'u1');
      await ctrl.settled;
      expect(ctrl.focusChosen, isFalse);
      await ctrl.setFocus('calm');
      expect(ctrl.focus, {'calm'});
      expect(ctrl.journey.units[2].id, 'calm-path');
      expect(JourneyProgress.fromJson(LocalStore.instance.getJson(JourneyController.storageKey('u1'))).answers['focus'], 'calm');
      await ctrl.setFocus(null);
      expect(ctrl.focusChosen, isTrue);
      expect(ctrl.focus, isEmpty);
      expect(ctrl.journey.units[2].id, 'actives');
    });
  });

  group('oynatma', () {
    final hello = _journey('tr').chapter('hello')!;
    final layers = _journey('tr').chapter('layers')!;

    test('etkileşimli beat cevapsız geçilmez; cevaplar kilitlidir', () {
      final s = StorySession(hello);
      expect(s.canAdvance, isTrue); // say
      s.advance();
      s.advance();
      expect(s.beat.type, BeatType.ask);
      expect(s.canAdvance, isFalse);
      expect(s.advance(), isFalse);
      final out = s.choose('tight')!;
      expect(out.correct, isNull);
      expect(out.reply, contains('bariyer'));
      expect(s.choose('oily'), same(out), reason: 'ikinci seçim yok sayılır');
      expect(s.canAdvance, isTrue);
    });

    test('kusursuz oyun +5 bonus; yanlış cevap cezasız ama bonussuz, Rebi endişeli bakar', () {
      ChapterResult play({required bool right}) {
        final s = StorySession(hello);
        while (!s.finished) {
          final b = s.beat;
          switch (b.type) {
            case BeatType.ask:
              s.choose(b.options.first.id);
            case BeatType.choice:
              final o = b.options.firstWhere((o) => o.correct == right);
              final out = s.choose(o.id)!;
              expect(out.correct, right);
              expect(s.mood, right ? MascotMood.cheer : MascotMood.concerned);
            case BeatType.quest:
              s.answerQuest(accept: true);
            default:
          }
          expect(s.advance(), isTrue);
        }
        return s.result;
      }

      final good = play(right: true);
      expect(good.perfect, isTrue);
      expect(good.leaves, JourneyRules.chapterLeaves + JourneyRules.perfectBonus);
      expect(good.answers, {'skin_feel': 'tight'});
      expect(good.acceptedQuests, ['evening_routine']);
      final bad = play(right: false);
      expect(bad.perfect, isFalse);
      expect(bad.leaves, JourneyRules.chapterLeaves);
    });

    test('sıralama: oyuncuya doğru sırayla gösterilmez, doğru dizi doğru sayılır', () {
      for (var seed = 0; seed < 30; seed++) {
        final s = StorySession(layers, random: math.Random(seed));
        s.advance();
        expect(s.beat.type, BeatType.order);
        expect(s.shuffledSteps, isNot(orderedEquals(s.beat.steps)));
        expect(s.shuffledSteps.toSet(), s.beat.steps.toSet());
      }
      final s = StorySession(layers)..advance();
      expect(s.submitOrder(['Serum']), isNull, reason: 'eksik dizi kabul edilmez');
      expect(s.submitOrder(s.beat.steps)!.correct, isTrue);
      final w = StorySession(layers)..advance();
      expect(w.submitOrder(w.beat.steps.reversed.toList())!.correct, isFalse);
    });

    test('ilerleme çubuğu cevapla birlikte dolar ve sonda 1 olur', () {
      final s = StorySession(hello);
      expect(s.progress, closeTo(1 / hello.beats.length, 1e-9));
      while (!s.isLast) {
        if (s.beat.interactive) s.choose(s.beat.options.first.id);
        s.advance();
      }
      s.answerQuest(accept: false);
      expect(s.progress, 1);
      expect(s.result.acceptedQuests, isEmpty);
    });
  });

  group('ilerleme ve seri', () {
    final j = _journey('tr');
    ChapterResult res(String id, {int correct = 1, int graded = 2, List<String> quests = const []}) =>
        ChapterResult(chapterId: id, graded: graded, correct: correct, answers: const {}, acceptedQuests: quests);

    test('ilk bölüm açık, sonrakiler sırayla açılır; sıradaki ilk bitmemiş bölümdür', () {
      var p = JourneyProgress.empty;
      expect(p.isUnlocked(j, 'hello'), isTrue);
      expect(p.isUnlocked(j, 'cleanse'), isFalse);
      expect(p.next(j)!.id, 'hello');
      p = p.record(res('hello'), DateTime(2026, 12, 1)).$1;
      expect(p.isUnlocked(j, 'cleanse'), isTrue);
      expect(p.isUnlocked(j, 'barrier'), isFalse);
      expect(p.next(j)!.id, 'cleanse');
    });

    test('seri: ardışık günler uzatır, aynı gün sabit kalır, tek kaçan gün haftada bir affedilir, fazlası sıfırlar', () {
      var p = JourneyProgress.empty;
      JourneyGain g;
      (p, g) = p.record(res('hello'), DateTime(2026, 12, 1, 9));
      expect((p.streak, g.streakExtended), (1, true));
      (p, g) = p.record(res('cleanse'), DateTime(2026, 12, 1, 21));
      expect((p.streak, g.streakExtended), (1, false));
      (p, g) = p.record(res('barrier'), DateTime(2026, 12, 2));
      expect(p.streak, 2);
      // 3 Aralık kaçtı: dinlenme günü.
      expect(p.streakOn(DateTime(2026, 12, 4)), 2, reason: 'kurtarılabilir seri sıfır görünmez');
      (p, g) = p.record(res('sun'), DateTime(2026, 12, 4));
      expect(p.streak, 3);
      expect(p.restUsedOn, '2026-12-03');
      // 5 Aralık yine kaçtı: bu hafta hak kullanıldı.
      expect(p.streakOn(DateTime(2026, 12, 6)), 0);
      (p, g) = p.record(res('layers'), DateTime(2026, 12, 6));
      expect(p.streak, 1);
      // Üç gün ara: hak olsa da sıfırlanır.
      expect(p.streakOn(DateTime(2026, 12, 10)), 0);
    });

    test('tekrar oynanan bölüm yaprak vermez ama en iyi skoru korur; görev yaprak verir ve seriyi sürdürür', () {
      var p = JourneyProgress.empty;
      JourneyGain g;
      (p, g) = p.record(res('hello', correct: 2, quests: ['evening_routine']), DateTime(2026, 12, 1));
      expect(g.leaves, 15);
      expect(p.leaves, 15);
      expect(p.openQuests.single.id, 'evening_routine');
      (p, g) = p.record(res('hello', correct: 0, quests: ['evening_routine']), DateTime(2026, 12, 1));
      expect(g.leaves, 0);
      expect(g.firstTime, isFalse);
      expect(p.completed['hello'], 2);
      expect(p.quests, hasLength(1), reason: 'açık görev ikinci kez eklenmez');
      final done = p.completeQuest('evening_routine', DateTime(2026, 12, 2))!;
      expect(done.$2.leaves, JourneyRules.questLeaves);
      expect(done.$1.leaves, 25);
      expect(done.$1.streak, 2);
      expect(done.$1.openQuests, isEmpty);
      expect(done.$1.completeQuest('evening_routine', DateTime(2026, 12, 2)), isNull);
    });

    test('haftalık hedef pazartesiden sayılır', () {
      var p = JourneyProgress.empty;
      p = p.record(res('hello'), DateTime(2026, 11, 29)).$1; // pazar
      p = p.record(res('cleanse'), DateTime(2026, 11, 30)).$1; // pazartesi
      p = p.record(res('barrier'), DateTime(2026, 12, 2)).$1;
      expect(p.thisWeek(DateTime(2026, 12, 3)), 2);
    });

    test('JSON gidiş-dönüş; bozuk kayıt boş ilerlemeye düşer', () {
      var p = JourneyProgress.empty;
      p = p.record(
        ChapterResult(chapterId: 'hello', graded: 1, correct: 1, answers: const {'skin_feel': 'oily'}, acceptedQuests: const ['evening_routine']),
        DateTime(2026, 12, 1),
      ).$1;
      final back = JourneyProgress.fromJson(jsonDecode(jsonEncode(p.toJson())));
      expect(back.toJson(), p.toJson());
      expect(back.answers['skin_feel'], 'oily');
      expect(JourneyProgress.fromJson('çöp').leaves, 0);
      expect(JourneyProgress.fromJson({'leaves': 'çok', 'last': 'dün'}).lastActive, isNull);
    });
  });

  group('koç (Bugün)', () {
    final j = _journey('tr');
    ChapterResult res(String id) => ChapterResult(chapterId: id, graded: 1, correct: 1, answers: const {}, acceptedQuests: const []);
    final started = JourneyProgress.empty.record(res('hello'), DateTime(2026, 12, 6, 20)).$1;

    CoachLine at(int hour, {JourneyProgress? progress, bool morningDone = false, bool eveningDone = false, int water = 1500, int? uv, bool refresh = false}) =>
        decideCoach(CoachInput(
          now: DateTime(2026, 12, 7, hour),
          journey: j,
          progress: progress ?? started,
          hasMorning: true,
          hasEvening: true,
          morningDone: morningDone,
          eveningDone: eveningDone,
          waterMl: water,
          waterTarget: 2000,
          uv: uv,
          spfRefresh: refresh,
        ));

    test('ilk kez: Rebi kendini tanıtır ve ilk bölümü önerir', () {
      final l = at(8, progress: JourneyProgress.empty);
      expect((l.kind, l.action, l.chapterId, l.mood), ('intro', CoachAction.chapter, 'hello', MascotMood.wave));
      expect(l.actionKey, 'mobileJourney.coach.meet');
    });

    test('rutin bitince kutlar ve günün bölümünü önerir; bölüm de bittiyse sadece kutlar', () {
      final l = at(21, morningDone: true, eveningDone: true);
      expect((l.kind, l.chapterId, l.mood), ('routineDone', 'cleanse', MascotMood.celebrate));
      final today = started.record(res('cleanse'), DateTime(2026, 12, 7, 20)).$1;
      expect(at(21, progress: today, morningDone: true, eveningDone: true).kind, 'allDone');
    });

    test('akşam seri en az 2 günse ve bugün bölüm yoksa seriyi sürdürmeyi önerir (suçlamadan)', () {
      final two = JourneyProgress.empty.record(res('hello'), DateTime(2026, 12, 5)).$1.record(res('cleanse'), DateTime(2026, 12, 6)).$1;
      final l = at(19, progress: two);
      expect((l.kind, l.vars['count'], l.chapterId), ('keepStreak', 2, 'barrier'));
      expect(at(19).kind, isNot('keepStreak'), reason: 'tek günlük seri için ısrar yok');
    });

    test('gündüz yüksek UV düğmesiz uyarır; gerçek hava yoksa (uv null) susar', () {
      expect((at(13, uv: 8).kind, at(13, uv: 8).action), ('uvHigh', CoachAction.none));
      expect(at(13, uv: 8, refresh: true).kind, 'uvRefresh');
      expect(at(13, uv: 3).kind, isNot(startsWith('uv')));
      expect(at(20, uv: 8).kind, isNot(startsWith('uv')), reason: 'akşam UV konuşulmaz');
    });

    test('sabah rutini, öğleden sonra su, akşam rutini; hepsi düğmesiz (eylem Bugün kartlarında)', () {
      expect(at(8).kind, 'morning');
      expect(at(16, morningDone: true, water: 300).kind, 'water');
      expect(at(16, morningDone: true, water: 1200).kind, 'chapter');
      expect(at(20, morningDone: true).kind, 'evening');
      for (final l in [at(8), at(16, morningDone: true, water: 300), at(20, morningDone: true)]) {
        expect(l.action, CoachAction.none);
        expect(l.actionKey, isNull);
      }
    });

    test('açık görev bölümden önce hatırlatılır; bugün bölüm bittiyse "yarın" der', () {
      final withQuest = JourneyProgress.empty
          .record(const ChapterResult(chapterId: 'hello', graded: 1, correct: 1, answers: {}, acceptedQuests: ['evening_routine']), DateTime(2026, 12, 6))
          .$1;
      final q = at(14, progress: withQuest, morningDone: true);
      expect(q.kind, 'questAuto', reason: 'akşam rutini görevi kayıtla kapanır');
      expect(q.vars['quest'], j.quest('evening_routine')!.text);
      final today = started.record(res('cleanse'), DateTime(2026, 12, 7, 9)).$1;
      expect(at(14, progress: today, morningDone: true).kind, 'doneToday');
    });

    test('her repliğin TR ve EN metni ve eylem etiketi vardır', () {
      for (final lang in ['tr', 'en']) {
        loadTestI18n(lang);
        for (final k in ['questDone', 'questDoneEvening', 'questDoneMorning', 'questDonePhoto', 'questsDone', 'questAuto', 'intro', 'routineDone', 'allDone', 'keepStreak', 'uvHigh', 'uvRefresh', 'morning', 'water', 'evening', 'quest', 'chapter', 'doneToday', 'idle', 'meet', 'startChapter', 'openPath', 'label']) {
          final key = 'mobileJourney.coach.$k';
          expect(I18n.instance.t(key), isNot(key), reason: '$lang $key');
        }
      }
    });
  });

  group('görevler (Faz 3)', () {
    final j = _journey('tr');
    JourneyProgress accepted(List<String> quests, DateTime on, {String chapter = 'hello'}) => JourneyProgress.empty
        .record(ChapterResult(chapterId: chapter, graded: 1, correct: 1, answers: const {}, acceptedQuests: quests), on)
        .$1;

    test('içerikte tetikleyiciler: rutin görevleri kayıtla, elle olanlar "Yaptım"la kapanır', () {
      for (final lang in ['tr', 'en']) {
        final jj = _journey(lang);
        expect(jj.quest('evening_routine')!.trigger, QuestTrigger.eveningDone);
        expect((jj.quest('spf_today')!.trigger, jj.quest('spf_today')!.startOffset), (QuestTrigger.morningDone, 1));
        expect(jj.quest('journal_photo')!.trigger, QuestTrigger.journalPhoto);
        expect(jj.quest('pillowcase')!.trigger, isNull);
      }
      expect(StoryBeat.tryParse({'type': 'quest', 'text': 'x', 'quest': 'q', 'trigger': 'uydurma'})!.trigger, isNull);
    });

    test('akşam rutini aynı gün akşam görevini kapatır; "yarın sabah" görevi bu sabahla değil ertesi sabahla kapanır', () {
      final d = DateTime(2026, 12, 7, 21);
      var p = accepted(['evening_routine', 'spf_today', 'pillowcase'], d);
      expect(p.observe(j, QuestTrigger.morningDone, d), isNull, reason: 'kabul günü sabahı sayılmaz');
      final ev = p.observe(j, QuestTrigger.eveningDone, d)!;
      expect(ev.$2, ['evening_routine']);
      expect(ev.$3, JourneyRules.questLeaves);
      p = ev.$1;
      final morning = p.observe(j, QuestTrigger.morningDone, DateTime(2026, 12, 8, 9))!;
      expect(morning.$2, ['spf_today']);
      expect(morning.$1.openQuests.map((q) => q.id), ['pillowcase'], reason: 'elle görev kayıtla kapanmaz');
      expect(morning.$1.streak, 2, reason: 'görev günü seriyi sürdürür');
      expect(morning.$1.observe(j, QuestTrigger.morningDone, DateTime(2026, 12, 9)), isNull, reason: 'bir kez tamamlanır');
    });

    test('7 günden eski açık görev Bugün\'de hatırlatılmaz', () {
      final p = accepted(['pillowcase'], DateTime(2026, 12, 1));
      expect(p.freshQuests(DateTime(2026, 12, 7)).map((q) => q.id), ['pillowcase']);
      expect(p.freshQuests(DateTime(2026, 12, 8)), isEmpty);
      expect(p.openQuests, hasLength(1), reason: 'haritada durur');
    });

    test('koç: kutlama her şeyden önce; elle görev "Yaptım" düğmesi, kayıtlı görev düğmesiz', () {
      CoachLine line(JourneyProgress p, {List<String> won = const []}) => decideCoach(CoachInput(
            now: DateTime(2026, 12, 8, 14),
            journey: j,
            progress: p,
            hasMorning: true,
            hasEvening: true,
            morningDone: true,
            waterMl: 1500,
            celebratedQuests: won,
            celebratedLeaves: won.length * 10,
          ));
      final manual = line(accepted(['pillowcase'], DateTime(2026, 12, 7)));
      expect((manual.kind, manual.action, manual.questId, manual.actionKey), ('quest', CoachAction.completeQuest, 'pillowcase', 'mobileJourney.questDone'));
      final auto = line(accepted(['evening_routine'], DateTime(2026, 12, 7)));
      expect((auto.kind, auto.action), ('questAuto', CoachAction.journey));
      final won = line(JourneyProgress.empty, won: ['evening_routine']);
      expect((won.kind, won.mood, won.vars['leaves']), ('questDoneEvening', MascotMood.celebrate, 10));
      expect(line(JourneyProgress.empty, won: ['spf_today']).kind, 'questDoneMorning');
      expect(line(JourneyProgress.empty, won: ['journal_photo']).kind, 'questDonePhoto');
      expect(line(JourneyProgress.empty, won: ['pillowcase']).kind, 'questDone');
      expect(line(JourneyProgress.empty, won: ['evening_routine', 'spf_today']).kind, 'questsDone');
    });

    test('denetleyici: olay görevi kapatır, kutlamayı tutar ve kaydeder; kapatılınca kutlama biter', () async {
      SharedPreferences.setMockInitialValues({});
      await LocalStore.init();
      final c = JourneyController(bundle: _DiskBundle(), clock: () => DateTime(2026, 12, 7, 21));
      await c.ensure(lang: 'tr', uid: 'u1');
      await c.complete(const ChapterResult(chapterId: 'hello', graded: 1, correct: 1, answers: {}, acceptedQuests: ['evening_routine']));
      expect(await c.observe(QuestTrigger.morningDone), isNull);
      final won = await c.observe(QuestTrigger.eveningDone);
      expect(won!.questIds, ['evening_routine']);
      expect(c.celebration!.leaves, 10);
      expect((LocalStore.instance.getJson(JourneyController.storageKey('u1')) as Map)['leaves'], 25);
      c.dismissCelebration();
      expect(c.celebration, isNull);
    });
  });

  group('mühürler (Faz 4)', () {
    final j = _journey('tr');
    ChapterResult res(String id, {List<String> quests = const []}) =>
        ChapterResult(chapterId: id, graded: 1, correct: 1, answers: const {}, acceptedQuests: quests);

    test('katalog: her ünite, 3/7/30 günlük seri, 5/20 görev; kimlikler kalıcı biçimde', () {
      expect(sealCatalog(j).map((s) => s.id), [
        'unit:know-your-skin',
        'unit:build-routine',
        'unit:actives',
        'unit:acne-path',
        'unit:spots-path',
        'unit:calm-path',
        'streak:3', 'streak:7', 'streak:30', 'quests:5', 'quests:20']);
    });

    test('ünite bitince ünite mührü, 3. gün seri mührü; bir kez verilir, JSON\'da kalır', () {
      var p = JourneyProgress.empty;
      final ids = ['hello', 'cleanse', 'barrier', 'sun'];
      final fresh = <String>[];
      for (var i = 0; i < ids.length; i++) {
        p = p.record(res(ids[i]), DateTime(2026, 12, 1 + i)).$1;
        final r = awardSeals(p, j);
        if (r != null) {
          p = r.$1;
          fresh.addAll(r.$2);
        }
      }
      expect(fresh, ['streak:3', 'unit:know-your-skin']);
      expect(awardSeals(p, j), isNull, reason: 'ikinci kez verilmez');
      expect(JourneyProgress.fromJson(jsonDecode(jsonEncode(p.toJson()))).seals, p.seals);
      // Seri sonra bozulsa da kazanılmış mühür geri alınmaz.
      p = p.record(res('layers'), DateTime(2026, 12, 20)).$1;
      expect(p.streak, 1);
      expect(p.seals, contains('streak:3'));
    });

    test('5 görev mührü', () {
      var p = JourneyProgress.empty.record(res('hello', quests: ['a', 'b', 'c', 'd', 'e']), DateTime(2026, 12, 1)).$1;
      for (final q in ['a', 'b', 'c', 'd']) {
        p = p.completeQuest(q, DateTime(2026, 12, 1))!.$1;
      }
      expect(awardSeals(p, j)?.$2 ?? const [], isNot(contains('quests:5')));
      p = p.completeQuest('e', DateTime(2026, 12, 1))!.$1;
      expect(awardSeals(p, j)!.$2, contains('quests:5'));
    });

    test('denetleyici: yeni mühür bir kez alınır; eski kayıttaki hak edilmiş mühür yüklemede sessizce verilir', () async {
      final old = JourneyProgress.empty
          .record(res('hello'), DateTime(2026, 12, 1))
          .$1
          .record(res('cleanse'), DateTime(2026, 12, 2))
          .$1
          .record(res('barrier'), DateTime(2026, 12, 3))
          .$1;
      SharedPreferences.setMockInitialValues({JourneyController.storageKey('u2'): jsonEncode(old.toJson())});
      await LocalStore.init();
      final c = JourneyController(bundle: _DiskBundle(), clock: () => DateTime(2026, 12, 4, 10));
      await c.ensure(lang: 'tr', uid: 'u2');
      expect(c.progress.seals, ['streak:3']);
      expect(c.takeNewSeals(), isEmpty, reason: 'geçmiş yeniden kutlanmaz');
      await c.complete(res('sun'));
      expect(c.takeNewSeals(), ['unit:know-your-skin']);
      expect(c.takeNewSeals(), isEmpty);
    });
  });

  group('Rebi (karakter)', () {
    test('her ruh hâli, konuşma, zıplama ve bakış açısında hatasız çizilir', () {
      for (final dark in [false, true]) {
        for (final mood in MascotMood.values) {
          for (final t in [0.0, .07, 1.3, 7.77]) {
            final rec = ui.PictureRecorder();
            MascotPainter(
              mood: mood,
              from: MascotMood.values[(mood.index + 3) % MascotMood.values.length],
              blend: .5,
              time: t,
              hop: t / 8,
              lookAt: Offset(math.sin(t), math.cos(t)),
              talking: t > 1,
              dark: dark,
            ).paint(Canvas(rec), const Size(120, 142));
            rec.endRecording().dispose();
          }
        }
      }
    });

    test('3B gövde: kapalı damla profili, birim normaller, en geniş yer gövdenin alt yarısında', () {
      final b = DropBody.shared;
      expect(b.r.first, closeTo(0, 1e-9), reason: 'uç');
      expect(b.r.last, closeTo(0, 1e-9), reason: 'taban');
      expect(b.h.first, closeTo(88, 1e-9));
      expect(b.h.last, closeTo(0, 1e-9));
      final widest = b.r.indexOf(b.r.reduce(math.max));
      expect(b.r[widest], closeTo(38, .5));
      expect(b.h[widest], inInclusiveRange(25, 40));
      for (var i = 0; i < b.mesh.count; i++) {
        final n = b.mesh.nrm;
        expect(math.sqrt(n[i * 3] * n[i * 3] + n[i * 3 + 1] * n[i * 3 + 1] + n[i * 3 + 2] * n[i * 3 + 2]), closeTo(1, 1e-6));
      }
      expect(b.mesh.tris.reduce(math.max), lessThan(b.mesh.count));
      expect(b.mesh.count, lessThan(65536), reason: 'Uint16 indeks');
    });

    test('3B görünüm: sapma yüzü bakılan yana döndürür; ön yüz göze dönük, arka yüz değil; ışık sol üstten', () {
      final straight = MeshView(yaw: 0, pitch: 0, camera: 0);
      final right = MeshView(yaw: .5, pitch: 0, camera: 0);
      final (fx, fy, fz) = straight.point(0, faceH, 38);
      expect(MeshView.project(fx, fy, fz).dx, closeTo(50, 1e-9));
      final (rx, ry, rz) = right.point(0, faceH, 38);
      expect(MeshView.project(rx, ry, rz).dx, greaterThan(60));
      expect(MeshView.facing(fx, fy, fz, 0, 0, 1), greaterThan(0));
      final (bx, by, bz) = straight.point(0, faceH, -38);
      expect(MeshView.facing(bx, by, bz, 0, 0, -1), lessThan(0));
      // Yakın nokta perspektifte büyür.
      expect(MeshView.project(10, eyeY, 20).dx - 50, greaterThan(MeshView.project(10, eyeY, -20).dx - 50));
      const mat = MeshMaterial(Color(0xFF000000), Color(0xFF808080), Color(0xFFFFFFFF));
      int lum(int c) => ((c >> 16) & 255) + ((c >> 8) & 255) + (c & 255);
      expect(lum(shade(-.6, .6, .5, mat)), greaterThan(lum(shade(.6, -.6, .5, mat))));
    });

    test('3B çizim bir karede 4 ms altında (test makinesinde; telefonda GPU tarafı tek drawVertices)', () {
      final sw = Stopwatch();
      const frames = 120;
      for (var i = 0; i < frames + 10; i++) {
        if (i == 10) sw.start(); // ısınma
        final rec = ui.PictureRecorder();
        MascotPainter(mood: MascotMood.wave, time: i / 60, lookAt: Offset(math.sin(i / 20), 0), talking: true)
            .paint(Canvas(rec), const Size(120, 142));
        rec.endRecording().dispose();
      }
      sw.stop();
      final perFrame = sw.elapsedMicroseconds / frames / 1000;
      // ignore: avoid_print
      print('Rebi 3B: ${perFrame.toStringAsFixed(2)} ms/kare (${DropBody.shared.mesh.count} köşe)');
      expect(perFrame, lessThan(4));
    });

    testWidgets('activeFor: sınırlı süre canlıdır, sonra durur; ruh hâli değişince yeniden canlanır', (tester) async {
      Widget at(MascotMood m) => Directionality(
            textDirection: TextDirection.ltr,
            child: Center(child: RebiMascot(mood: m, activeFor: const Duration(seconds: 2))),
          );
      await tester.pumpWidget(at(MascotMood.idle));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pump(const Duration(milliseconds: 2100));
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pumpWidget(at(MascotMood.happy));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpAndSettle();
    });

    testWidgets('animasyonları azalt açıkken durağandır ve ekran okuyucuya adıyla görünür', (tester) async {
      await tester.pumpWidget(const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(child: RebiMascot(mood: MascotMood.celebrate, semanticLabel: 'Rebi')),
        ),
      ));
      expect(tester.hasRunningAnimations, isFalse);
      expect(find.bySemanticsLabel('Rebi'), findsOneWidget);
      expect(tester.getSize(find.byType(RebiMascot)), Size(120, RebiMascot.heightFor(120)));
    });
  });

  group('ekranlar', () {
    late JourneyController ctrl;
    late AuthController auth;

    Future<void> pumpJourney(
      WidgetTester tester, {
      String start = '/dashboard/journey',
      Future<void> Function(JourneyController c)? before,
      NotificationsController Function(AuthController auth)? notifications,
      bool dark = false,
      Size size = const Size(390, 844),
      double textScale = 1,
    }) async {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      Tw.dark = dark;
      addTearDown(() => Tw.dark = false);
      SharedPreferences.setMockInitialValues({'rebi-lang': 'tr'});
      await tester.runAsync(LocalStore.init);
      loadTestI18n('tr');
      auth = AuthController()..debugSetUser(fakeUser());
      addTearDown(auth.dispose);
      final theme = ThemeController(auth);
      ctrl = JourneyController(bundle: _DiskBundle(), clock: () => DateTime(2026, 12, 7, 10));
      await tester.runAsync(() async {
        await ctrl.ensure(lang: 'tr', uid: testUserId);
        await before?.call(ctrl);
      });
      final router = GoRouter(initialLocation: start, routes: [
        GoRoute(path: '/dashboard/journey', builder: (c, s) => Scaffold(body: JourneyScreen(controller: ctrl))),
        GoRoute(path: '/dashboard/journey/play/:id', builder: (c, s) => StoryPlayerScreen(chapterId: s.pathParameters['id']!, controller: ctrl)),
        GoRoute(path: '/dashboard/profile', builder: (c, s) => const SizedBox()),
        GoRoute(path: '/dashboard/reminders', builder: (c, s) => const Scaffold(body: Text('hatırlatıcı ekranı'))),
        GoRoute(
          path: '/coach',
          builder: (c, s) => Scaffold(
            body: ListView(padding: const EdgeInsets.all(16), children: [
              CoachCard(plan: coachPlan, theme: c.read<ThemeController>().theme, hasMorning: true, hasEvening: true, controller: ctrl),
            ]),
          ),
        ),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<I18n>.value(value: I18n.instance),
          ChangeNotifierProvider<AuthController>.value(value: auth),
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          if (notifications != null) ChangeNotifierProvider<NotificationsController>(create: (_) => notifications(auth)),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          debugShowCheckedModeBanner: false,
          theme: buildRebiTheme(dark ? Brightness.dark : Brightness.light, fonts: screenshotsEnabled),
          locale: const Locale('tr'),
          supportedLocales: [for (final l in supportedLangs) Locale(l)],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true, textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
      ));
      await settle(tester);
    }

    testWidgets('harita: sıradaki bölüm öne çıkar, kilitli bölüm nedenini söyler', (tester) async {
      await pumpJourney(tester);
      expect(find.text(tr('mobileJourney.title')), findsOneWidget);
      expect(find.text('Merhaba, ben Rebi'), findsWidgets);
      await tester.ensureVisible(find.bySemanticsLabel(RegExp('^Nem bariyeri')));
      await tester.tap(find.bySemanticsLabel(RegExp('^Nem bariyeri')));
      await settle(tester, 4);
      expect(find.text(tr('mobileJourney.locked')), findsOneWidget);
    });

    testWidgets('sana özel yol: kart odak seçtirir, yol öne geçer ve rozet alır; kilitli yol nedenini söyler', (tester) async {
      if (screenshotsEnabled) await tester.runAsync(loadBrandFonts);
      await pumpJourney(tester);
      final scroll = find.byType(Scrollable).first;
      final spots = ctrl.journey.unit('spots-path')!.title;
      await tester.scrollUntilVisible(find.text(tr('mobileJourney.focus.title')), 200, scrollable: scroll);
      expect(find.text(tr('mobileJourney.focus.none')), findsOneWidget);
      await tester.tap(find.text(spots).first);
      await settle(tester);
      expect(ctrl.focus, {'spots'});
      expect(ctrl.journey.units[2].id, 'spots-path');
      expect(find.text(tr('mobileJourney.focus.chosen', {'title': spots})), findsOneWidget);
      final badge = find.text(brandCaps(tr('mobileJourney.focus.badge'), 'tr'));
      await tester.scrollUntilVisible(badge, 200, scrollable: scroll);
      expect(badge, findsOneWidget);
      expect(find.text(tr('mobileJourney.lockedUnit', {'unit': ctrl.journey.units.first.title})), findsWidgets);
      await tester.ensureVisible(find.text(tr('mobileJourney.focus.title')));
      await settle(tester);
      await shoot(tester, 'journey-focus');
      unawaited(Scrollable.ensureVisible(tester.element(badge), alignment: 0.04));
      await settle(tester);
      await shoot(tester, 'journey-focus-path');
      await tester.scrollUntilVisible(find.bySemanticsLabel(RegExp('^${ctrl.journey.chapter('spots-why')!.title}')), 200, scrollable: scroll);
      await tester.tap(find.bySemanticsLabel(RegExp('^${ctrl.journey.chapter('spots-why')!.title}')));
      await settle(tester, 4);
      expect(find.text(tr('mobileJourney.lockedUnit', {'unit': ctrl.journey.units.first.title})), findsWidgets);
      expect(find.text(tr('mobileJourney.locked')), findsNothing);
    });

    /// Faz 9: yolculuğun her durumu (harita, koç, oynatıcının her beat türü, ödül) bir adımda.
    Future<void> walkStates(WidgetTester tester, Future<void> Function(String state) check) async {
      Future<void> cont() => tapText(tester, tr('mobileJourney.continue'));
      await check('harita');
      final scroll = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text(tr('mobileJourney.focus.title')), 200, scrollable: scroll);
      await check('harita-odak');
      // Haritanın tamamı (üniteler, kilit satırları, mühürler) tembel kurulur: sona kadar kaydırılarak denetlenir.
      for (var i = 0; i < 40 && tester.state<ScrollableState>(scroll).position.extentAfter > 0; i++) {
        await tester.drag(scroll, const Offset(0, -500));
        await settle(tester);
        await check('harita-kaydırma-$i');
      }
      GoRouter.of(tester.element(find.byType(JourneyScreen))).go('/dashboard/journey/play/hello');
      await settle(tester);
      await check('oynatıcı-konuşma');
      await cont();
      await cont();
      await check('oynatıcı-kişisel-soru');
      await tapText(tester, 'Rahat, dengeli');
      await check('oynatıcı-cevaplandı');
      await cont();
      await cont();
      await check('oynatıcı-ipucu');
      await cont();
      await tapText(tester, 'Evet');
      await check('oynatıcı-bilgi-sorusu');
      await tapText(tester, tr('mobileJourney.check'));
      await check('oynatıcı-doğru');
      await cont();
      await check('oynatıcı-görev');
      await tapText(tester, tr('mobileJourney.questAccept'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await settle(tester);
      await check('ödül');
      GoRouter.of(tester.element(find.byType(StoryPlayerScreen))).go('/coach');
      await settle(tester);
      await check('koç');
      GoRouter.of(tester.element(find.byType(CoachCard))).go('/dashboard/journey/play/layers');
      await settle(tester);
      await cont();
      await check('oynatıcı-sıralama');
    }

    testWidgets('ekran okuyucu: her düğme etkinleştirilebilir; Rebi, ipucu, sonuç ve ödül duyurulur; kilidin nedeni okunur', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpJourney(tester);
      final problems = <String>[];
      List<SemanticsData> nodes() {
        final out = <SemanticsData>[];
        void visit(SemanticsNode n) {
          out.add(n.getSemanticsData());
          n.visitChildren((c) {
            visit(c);
            return true;
          });
        }

        visit(tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
        return out;
      }

      bool live(String text) => nodes().any((d) => d.flagsCollection.isLiveRegion && d.label.contains(text));

      await walkStates(tester, (state) async {
        for (final d in nodes()) {
          final enabled = d.flagsCollection.isEnabled != ui.Tristate.isFalse;
          if (d.flagsCollection.isButton && enabled && !d.hasAction(ui.SemanticsAction.tap)) {
            problems.add('$state: dokunulamayan düğme "${d.label}"');
          }
          if (d.flagsCollection.isButton && d.label.trim().isEmpty && d.tooltip.trim().isEmpty) {
            problems.add('$state: adsız düğme');
          }
        }
        switch (state) {
          case 'harita':
            final kys = ctrl.journey.units.first.title;
            if (!nodes().any((d) => d.label.contains(tr('mobileJourney.lockedUnit', {'unit': kys})) && d.flagsCollection.isButton)) {
              problems.add('harita: kilitli ünitenin ilk bölümü nedenini söylemiyor');
            }
          case 'oynatıcı-konuşma':
            if (!live('Ben Rebi')) problems.add('$state: Rebi konuşması duyurulmuyor');
          case 'oynatıcı-ipucu':
            if (!live(brandCaps(tr('mobileJourney.tipEyebrow'), 'tr'))) problems.add('$state: ipucu duyurulmuyor');
          case 'oynatıcı-doğru':
            if (!live(tr('mobileJourney.correct'))) problems.add('$state: sonuç duyurulmuyor');
            if (!nodes().any((d) => d.label == 'Evet' && d.value == tr('mobileJourney.a11y.right'))) problems.add('$state: doğru seçenek okunmuyor');
          case 'ödül':
            if (!live(tr('mobileJourney.rewardTitle'))) problems.add('$state: ödül duyurulmuyor');
          case 'oynatıcı-sıralama':
            await tester.tap(find.text('Temizleyici'));
            await settle(tester);
            if (!live(tr('mobileJourney.a11y.placed', {'steps': 'Temizleyici'}))) problems.add('$state: dizilen sıra duyurulmuyor');
        }
      });
      semantics.dispose();
      expect(problems, isEmpty, reason: problems.join(' | '));
    });

    for (final dark in [false, true]) {
      testWidgets('erişilebilirlik ${dark ? 'koyu' : 'açık'}: dokunma hedefi, etiket ve kontrast her durumda', (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpJourney(tester, dark: dark);
        final problems = <String>[];
        await walkStates(tester, (state) async {
          for (final f in await a11yFindings(tester)) {
            problems.add('$state: $f');
          }
        });
        semantics.dispose();
        expect(problems, isEmpty, reason: problems.join(' | '));
      });
    }

    for (final dark in [false, true]) {
      testWidgets('%200 yazı, 320 px ${dark ? 'koyu' : 'açık'}: hiçbir durumda taşma yok', (tester) async {
        await pumpJourney(tester, dark: dark, size: const Size(320, 640), textScale: 2);
        final problems = <String>[];
        await walkStates(tester, (state) async {
          final e = tester.takeException();
          if (e != null) problems.add('$state: $e');
        });
        expect(problems, isEmpty, reason: problems.join(' | '));
      });
    }

    testWidgets('bölüm uçtan uca oynanır: kişisel soru, bilgi sorusu, görev, ödül ve kayıt', (tester) async {
      await pumpJourney(tester, start: '/dashboard/journey/play/hello');
      Future<void> cont() => tapText(tester, tr('mobileJourney.continue'));

      expect(find.textContaining('Ben Rebi'), findsWidgets);
      await cont();
      await cont();
      // Kişisel soru: seçmeden geçilmez.
      final disabled = tester.widget<PrimaryButton>(find.byType(PrimaryButton).last);
      expect(disabled.onPressed, isNull);
      await tapText(tester, 'Rahat, dengeli');
      await cont();
      expect(find.textContaining('dengeyi korumak'), findsWidgets, reason: 'Rebi cevaba özel konuşur');
      await cont();
      expect(find.text(brandCaps(tr('mobileJourney.tipEyebrow'), 'tr')), findsOneWidget);
      await cont();
      await tapText(tester, 'Evet');
      await tapText(tester, tr('mobileJourney.check'));
      expect(find.text(tr('mobileJourney.correct')), findsOneWidget);
      await cont();
      await tapText(tester, tr('mobileJourney.questAccept'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await settle(tester);

      expect(find.text(tr('mobileJourney.rewardTitle')), findsOneWidget);
      expect(find.text(tr('mobileJourney.rewardLeaves', {'count': 15})), findsOneWidget);
      expect(find.text(tr('mobileJourney.streakDays', {'count': 1})), findsOneWidget);
      expect(find.text(tr('mobileJourney.nextChapter')), findsOneWidget);
      expect(ctrl.progress.isDone('hello'), isTrue);
      expect(ctrl.progress.leaves, 15);
      expect(ctrl.progress.answers['skin_feel'], 'calm');
      expect(ctrl.progress.openQuests.single.id, 'evening_routine');
      final saved = LocalStore.instance.getJson(JourneyController.storageKey(testUserId)) as Map;
      expect(saved['leaves'], 15);
    });

    testWidgets('yanlış cevap "Neredeyse" der ve açıklar; çıkışta onay sorulur', (tester) async {
      await pumpJourney(tester, start: '/dashboard/journey/play/cleanse');
      await tapText(tester, tr('mobileJourney.continue'));
      await tapText(tester, 'Sıcak');
      await tapText(tester, tr('mobileJourney.check'));
      expect(find.text(tr('mobileJourney.almost')), findsOneWidget);
      expect(find.textContaining('doğal yağlarını'), findsOneWidget);
      await tester.tap(find.byTooltip(tr('mobileJourney.close')));
      await settle(tester, 4);
      expect(find.text(tr('mobileJourney.quitTitle')), findsOneWidget);
      await tapText(tester, tr('mobileJourney.quitStay'));
      expect(find.text(tr('mobileJourney.almost')), findsOneWidget);
    });

    testWidgets('koç kartı: ilk girişte Rebi tanışmayı önerir, düğme ilk bölümü açar', (tester) async {
      todayPanelClock = () => DateTime(2026, 12, 7, 10);
      addTearDown(() => todayPanelClock = DateTime.now);
      await pumpJourney(tester, start: '/coach');
      expect(find.textContaining('Merhaba, ben Rebi!'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^${tr('mobileJourney.coach.label')}:')), findsOneWidget);
      await tapText(tester, tr('mobileJourney.coach.meet'));
      expect(find.textContaining('Ben Rebi. Cildinle'), findsWidgets, reason: 'ilk bölüm açıldı');
    });

    testWidgets('koç kartı: Bugün planında akşam rutini işaretliyse görev kendiliğinden kapanır ve Rebi kutlar', (tester) async {
      todayPanelClock = () => DateTime(2026, 12, 7, 21);
      addTearDown(() => todayPanelClock = DateTime.now);
      coachPlan = TodayPlan.fromJson({
        'log_date': '2026-12-07',
        'has_routine': true,
        'progress': {'routine_morning_done': true, 'routine_evening_done': true, 'water_ml_total': 1800},
      });
      addTearDown(() => coachPlan = null);
      await pumpJourney(tester, start: '/coach', before: (c) async {
        await c.complete(const ChapterResult(chapterId: 'hello', graded: 1, correct: 1, answers: {}, acceptedQuests: ['evening_routine']));
      });
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await settle(tester);
      expect(ctrl.progress.openQuests, isEmpty);
      expect(find.textContaining('Akşam rutinini işaretledin'), findsOneWidget);
      await tester.tap(find.textContaining('Akşam rutinini işaretledin'));
      await settle(tester, 4);
      expect(ctrl.celebration, isNull, reason: 'dokununca kutlama kapanır');
    });

    testWidgets('koç kartı: elle görev "Yaptım"la kapanır ve yaprak kazandırır', (tester) async {
      todayPanelClock = () => DateTime(2026, 12, 7, 14);
      addTearDown(() => todayPanelClock = DateTime.now);
      await pumpJourney(tester, start: '/coach', before: (c) async {
        await c.complete(const ChapterResult(chapterId: 'hello', graded: 1, correct: 1, answers: {}, acceptedQuests: ['pillowcase']));
      });
      expect(find.textContaining('yastık kılıfını'), findsOneWidget);
      final before = ctrl.progress.leaves;
      await tapText(tester, tr('mobileJourney.questDone'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await settle(tester, 4);
      expect(ctrl.progress.leaves, before + JourneyRules.questLeaves);
      expect(ctrl.progress.openQuests, isEmpty);
    });

    testWidgets('ünitenin son bölümü: ödül ekranında yeni mühür basılır; haritada mühür vitrini', (tester) async {
      await pumpJourney(tester, start: '/dashboard/journey/play/sun', before: (c) async {
        for (final id in ['hello', 'cleanse', 'barrier']) {
          await c.complete(ChapterResult(chapterId: id, graded: 1, correct: 1, answers: const {}, acceptedQuests: const []));
        }
        c.takeNewSeals();
      });
      final s = StorySession(ctrl.journey.chapter('sun')!);
      for (final b in ctrl.journey.chapter('sun')!.beats) {
        if (b.type == BeatType.choice) {
          await tapText(tester, b.options.firstWhere((o) => o.correct).text);
          await tapText(tester, tr('mobileJourney.check'));
        }
        if (b.type == BeatType.quest) {
          await tapText(tester, tr('mobileJourney.questLater'));
        } else {
          await tapText(tester, tr('mobileJourney.continue'));
        }
      }
      expect(s.chapter.id, 'sun');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await settle(tester);
      expect(find.text(tr('mobileJourney.rewardTitle')), findsOneWidget);
      expect(find.text(brandCaps(tr('mobileJourney.seals.newSeals'), 'tr')), findsOneWidget);
      expect(find.text('Cildini tanı'), findsOneWidget);
      expect(ctrl.progress.seals, contains('unit:know-your-skin'));
    });

    testWidgets('Rebi bildirimleri kartı: bildirimler açıkken anahtar; kapalıyken hatırlatıcılara yönlendirir', (tester) async {
      NotificationsController make(AuthController a) => NotificationsController(a, notifier: FakeReminderNotifier(), platform: () => 'android');
      if (screenshotsEnabled) await tester.runAsync(loadBrandFonts);
      await pumpJourney(tester, notifications: make, before: (_) => setNotificationsEnabled(testUserId, true));
      final title = tr('mobileJourney.nudges.title');
      await tester.dragUntilVisible(find.text(title), find.byType(Scrollable).first, const Offset(0, -300));
      await settle(tester, 4);
      expect(find.text(tr('mobileJourney.nudges.hint')), findsOneWidget);
      expect(ctrl.nudgesEnabled, isTrue, reason: 'varsayılan açık');
      await shoot(tester, 'journey-nudges');
      await tester.tap(find.byType(Switch));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await settle(tester, 2);
      expect(ctrl.nudgesEnabled, isFalse);
      expect(LocalStore.instance.getString(JourneyController.nudgesKey(testUserId)), '0', reason: 'hesap başına saklanır');

      await pumpJourney(tester, notifications: make, before: (_) => setNotificationsEnabled(testUserId, false));
      await tester.dragUntilVisible(find.text(title), find.byType(Scrollable).first, const Offset(0, -300));
      await settle(tester, 4);
      expect(find.byType(Switch), findsNothing, reason: 'izin tek yerden istenir');
      expect(find.text(tr('mobileJourney.nudges.off')), findsOneWidget);
      await tester.tap(find.byTooltip(tr('mobileReminders.title')));
      await settle(tester, 6);
      expect(find.text('hatırlatıcı ekranı'), findsOneWidget);
    });

    testWidgets('Rebi tepkisi: metni okunur, dokunmayı engellemez, ~3 sn sonra kendiliğinden iner', (tester) async {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () {
                  taps++;
                  RebiCheer.show(context, text: 'Sabah rutini tamam!', bottom: 0);
                },
                child: const Text('dokun'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('dokun'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Sabah rutini tamam!'), findsOneWidget);
      expect(find.bySemanticsLabel('Sabah rutini tamam!'), findsOneWidget);
      await tester.tap(find.text('dokun'), warnIfMissed: false);
      expect(taps, 2, reason: 'yenisi eskisinin yerine geçer, alttakine dokunulabilir');
      await tester.pump();
      expect(find.text('Sabah rutini tamam!'), findsOneWidget, reason: 'tek tepki kalır');
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(find.text('Sabah rutini tamam!'), findsNothing);
      expect(RebiCheer.visible, isFalse);
    });

    // Gözle bakmak için: REBI_SCREENSHOTS=1 flutter test test/journey_test.dart  → build/screenshots/journey-*.png
    testWidgets('görsel galeri: Rebi ruh hâlleri, harita, soru, cevap, ödül', skip: !screenshotsEnabled, (tester) async {
      await tester.runAsync(loadBrandFonts);
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      for (final dark in [false, true]) {
        await tester.pumpWidget(MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: ColoredBox(
              color: dark ? const Color(0xFF071A18) : const Color(0xFFF7F3EC),
              child: Center(
                child: Wrap(spacing: 8, runSpacing: 16, alignment: WrapAlignment.center, children: [
                  for (final m in MascotMood.values)
                    Column(mainAxisSize: MainAxisSize.min, children: [
                      CustomPaint(size: const Size(110, 130), painter: MascotPainter(mood: m, time: 1.0, dark: dark, talking: m == MascotMood.talk)),
                      Text(m.name, style: TextStyle(fontSize: 11, color: dark ? Colors.white : Colors.black)),
                    ]),
                ]),
              ),
            ),
          ),
        ));
        await tester.pump();
        await shoot(tester, 'journey-mascot-${dark ? 'dark' : 'light'}');
        // Gerçek 3B: bakış yönüyle gövde döner, yüz yüzeyde kıvrılır.
        await tester.pumpWidget(Directionality(
          textDirection: TextDirection.ltr,
          child: ColoredBox(
            color: dark ? const Color(0xFF071A18) : const Color(0xFFF7F3EC),
            child: Center(
              child: Wrap(spacing: 4, runSpacing: 16, alignment: WrapAlignment.center, children: [
                for (final look in const [Offset(-1, 0), Offset(-.5, 0), Offset.zero, Offset(.5, 0), Offset(1, 0), Offset(0, -1), Offset(.7, .8)])
                  CustomPaint(size: const Size(120, 142), painter: MascotPainter(mood: MascotMood.idle, time: 1.0, dark: dark, lookAt: look)),
              ]),
            ),
          ),
        ));
        await tester.pump();
        await shoot(tester, 'journey-mascot-turn-${dark ? 'dark' : 'light'}');
      }
      todayPanelClock = () => DateTime(2026, 12, 7, 10);
      addTearDown(() => todayPanelClock = DateTime.now);
      await pumpJourney(tester, start: '/coach');
      await shoot(tester, 'journey-coach');
      todayPanelClock = () => DateTime(2026, 12, 7, 21);
      coachPlan = TodayPlan.fromJson({'log_date': '2026-12-07', 'progress': {'routine_evening_done': true, 'water_ml_total': 1800}});
      addTearDown(() => coachPlan = null);
      await pumpJourney(tester, start: '/coach', before: (c) async {
        await c.complete(const ChapterResult(chapterId: 'hello', graded: 1, correct: 1, answers: {}, acceptedQuests: ['evening_routine']));
      });
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await settle(tester);
      await shoot(tester, 'journey-coach-celebrate');
      coachPlan = null;
      todayPanelClock = () => DateTime(2026, 12, 7, 14);
      await pumpJourney(tester, start: '/coach', before: (c) async {
        await c.complete(const ChapterResult(chapterId: 'hello', graded: 1, correct: 1, answers: {}, acceptedQuests: ['pillowcase']));
      });
      await shoot(tester, 'journey-coach-quest');
      todayPanelClock = () => DateTime(2026, 12, 7, 10);
      await pumpJourney(tester);
      await shoot(tester, 'journey-map');
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
      await settle(tester, 4);
      await shoot(tester, 'journey-map-path');
      await pumpJourney(tester, start: '/dashboard/journey/play/cleanse');
      await shoot(tester, 'journey-play-say');
      await tapText(tester, tr('mobileJourney.continue'));
      await tapText(tester, 'Ilık');
      await shoot(tester, 'journey-play-choice');
      await tapText(tester, tr('mobileJourney.check'));
      await shoot(tester, 'journey-play-correct');
      await pumpJourney(tester, start: '/dashboard/journey/play/layers');
      await tapText(tester, tr('mobileJourney.continue'));
      await tapText(tester, 'Serum');
      await shoot(tester, 'journey-play-order');
      await pumpJourney(tester, start: '/dashboard/journey/play/hello');
      for (var i = 0; i < 2; i++) {
        await tapText(tester, tr('mobileJourney.continue'));
      }
      await tapText(tester, 'Gergin, kuru');
      await tapText(tester, tr('mobileJourney.continue'));
      await tapText(tester, tr('mobileJourney.continue'));
      await shoot(tester, 'journey-play-tip');
      await tapText(tester, tr('mobileJourney.continue'));
      await tapText(tester, 'Evet');
      await tapText(tester, tr('mobileJourney.check'));
      await tapText(tester, tr('mobileJourney.continue'));
      await shoot(tester, 'journey-play-quest');
      await tapText(tester, tr('mobileJourney.questAccept'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await settle(tester);
      await shoot(tester, 'journey-reward');
      await pumpJourney(tester, start: '/dashboard/journey/play/sun', before: (c) async {
        for (final id in ['hello', 'cleanse', 'barrier']) {
          await c.complete(ChapterResult(chapterId: id, graded: 1, correct: 1, answers: const {}, acceptedQuests: const []));
        }
        c.takeNewSeals();
      });
      for (final b in ctrl.journey.chapter('sun')!.beats) {
        if (b.type == BeatType.choice) {
          await tapText(tester, b.options.firstWhere((o) => o.correct).text);
          await tapText(tester, tr('mobileJourney.check'));
        }
        await tapText(tester, tr(b.type == BeatType.quest ? 'mobileJourney.questLater' : 'mobileJourney.continue'));
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await settle(tester, 20);
      await shoot(tester, 'journey-reward-seal');
      await pumpJourney(tester);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -4000));
      await settle(tester, 4);
      await shoot(tester, 'journey-seals');
    });
  });
}
