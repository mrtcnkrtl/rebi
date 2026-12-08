import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rebi/core/api.dart';
import 'package:rebi/core/local_store.dart';
import 'package:rebi/core/reminder_settings.dart';
import 'package:rebi/core/story/journey_nudges.dart';
import 'package:rebi/core/story/journey_progress.dart';
import 'package:rebi/core/story/story_model.dart';
import 'package:rebi/core/today_plan.dart';
import 'package:rebi/state/auth_controller.dart';
import 'package:rebi/state/journey_controller.dart';
import 'package:rebi/state/notifications_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/app_harness.dart';
import 'helpers/notification_fakes.dart';

Journey _journey(String lang) =>
    Journey.fromJson((jsonDecode(File('assets/stories/$lang/journey.json').readAsStringSync()) as Map).cast<String, dynamic>());

class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(Uint8List.fromList(await File(key).readAsBytes()));
}

void main() {
  final j = _journey('tr');
  final first = j.chapters.first;
  // 10 Ekim 2026 Cumartesi, 15:30.
  final now = DateTime(2026, 10, 10, 15, 30);
  String day(int offset) => dayKey(DateTime(2026, 10, 10 + offset));

  List<JourneyNudge> plan(
    JourneyProgress p, {
    DateTime? at,
    ClockRange? quiet,
    int? sleep,
    List<DateTime> occupied = const [],
  }) =>
      planJourneyNudges(journey: j, progress: p, now: at ?? now, quiet: quiet, sleepMinute: sleep, occupied: occupied);

  group('karar', () {
    test('hiç başlanmadıysa Rebi bildirim göndermez (tanışma koç kartının işi)', () {
      expect(plan(JourneyProgress.empty), isEmpty);
    });

    test('seri ≥ 2 ve bugün bir şey yok: akşam 20:00 seri bildirimi; dinlenme hakkıyla ertesi gün de', () {
      final p = JourneyProgress(completed: {first.id: 3}, streak: 3, lastActive: day(-1));
      final out = plan(p);
      expect(out.map((n) => n.kind), [NudgeKind.keepStreak, NudgeKind.keepStreak, NudgeKind.comeback],
          reason: 'bugün (ara 1) ve yarın (ara 2, dinlenme günü) seri kurtarılabilir; öbür gün seri bitmiştir, suçlamasız davet');
      expect(out.first.at, DateTime(2026, 10, 10, 20));
      expect(out.first.vars['count'], 3);
      expect(out.first.vars['title'], j.chapters[1].title);
    });

    test('bugün zaten bölüm yapıldıysa bugün bildirim yok, yarın var', () {
      final p = JourneyProgress(completed: {first.id: 3}, streak: 4, lastActive: day(0));
      final out = plan(p);
      expect(out.map((n) => dayKey(n.at)), [day(1), day(2)]);
    });

    test('dün ilk bölüm yapıldı (seri 1): sıradaki bölüm 19:30; sonra 3. günde bir kez "kaldığın yer"', () {
      final p = JourneyProgress(completed: {first.id: 3}, streak: 1, lastActive: day(-1));
      final out = plan(p);
      expect(out.map((n) => (n.kind, dayKey(n.at))), [(NudgeKind.nextChapter, day(0)), (NudgeKind.comeback, day(2))]);
      expect(out.first.at, DateTime(2026, 10, 10, 19, 30));
    });

    test('ara: yalnızca 3. ve 7. günde hatırlatır, araya girmez', () {
      final p = JourneyProgress(completed: {first.id: 3}, streak: 1, lastActive: day(-5));
      expect(plan(p).map((n) => (n.kind, dayKey(n.at))), [(NudgeKind.comeback, day(2))], reason: 'ara 5, 6 sessiz; 7 hatırlatır');
      final later = JourneyProgress(completed: {first.id: 3}, streak: 1, lastActive: day(-10));
      expect(plan(later), isEmpty, reason: 'iki hatırlatmadan sonra Rebi ısrar etmez');
    });

    test('bütün bölümler bitti: seri açık elle göreve dayanır; kayıtla kapanan görevle hatırlatılmaz', () {
      final all = {for (final c in j.chapters) c.id: 3};
      final manual = JourneyProgress(
        completed: all,
        streak: 5,
        lastActive: day(-1),
        quests: [JourneyQuest(id: 'pillowcase', chapterId: 'x', acceptedOn: day(-1))],
      );
      final out = plan(manual);
      expect(out.first.kind, NudgeKind.keepStreakQuest);
      expect(out.first.vars['quest'], j.quest('pillowcase')!.text);

      final auto = JourneyProgress(
        completed: all,
        streak: 5,
        lastActive: day(-1),
        quests: [JourneyQuest(id: 'journal_photo', chapterId: 'x', acceptedOn: day(-1))],
      );
      expect(plan(auto), isEmpty);
    });
  });

  group('sessizlik bütçesi', () {
    final streaky = JourneyProgress(completed: {first.id: 3}, streak: 3, lastActive: day(-1));

    test('sessiz saate denk gelirse en yakın uygun çeyreğe kayar; ±2 saat içinde yer yoksa o gün susar', () {
      expect(plan(streaky, quiet: const ClockRange('19:45', '20:30')).first.at, DateTime(2026, 10, 10, 19, 30));
      expect(plan(streaky, quiet: const ClockRange('17:30', '23:00')).where((n) => dayKey(n.at) == day(0)), isEmpty);
    });

    test('başka hatırlatmaya 20 dk\'dan yakın düşmez', () {
      final out = plan(streaky, occupied: [DateTime(2026, 10, 10, 20, 10)]);
      expect(out.first.at, DateTime(2026, 10, 10, 19, 45));
    });

    test('varsayılan yoğun akşamda (19:00 su, 20:00 beslenme, 21:00 akşam rutini) arada boşluk bulur', () {
      final evening = [DateTime(2026, 10, 10, 19), DateTime(2026, 10, 10, 20), DateTime(2026, 10, 10, 21)];
      expect(plan(streaky, occupied: evening).first.at, DateTime(2026, 10, 10, 19, 30));
    });

    test('o gün zaten 6 hatırlatma varsa Rebi susar; su hatırlatmaları yoğunluğa sayılmaz ama çakışmaya sayılır', () {
      final heavy = [for (var h = 8; h < 14; h++) DateTime(2026, 10, 10, h)];
      expect(plan(streaky, occupied: heavy).map((n) => dayKey(n.at)), [day(1), day(2)]);
      final water = [for (var m = 9 * 60; m <= 21 * 60; m += 90) DateTime(2026, 10, 10, m ~/ 60, m % 60)];
      final out = planJourneyNudges(journey: j, progress: streaky, now: now, occupied: water, busy: const []);
      expect(out.first.at, DateTime(2026, 10, 10, 20), reason: '19:30 ve 21:00 suyuna 30 dk uzak');
      final close = planJourneyNudges(journey: j, progress: streaky, now: now, occupied: [DateTime(2026, 10, 10, 19, 50)], busy: const []);
      expect(close.first.at, DateTime(2026, 10, 10, 20, 15));
    });

    test('uyku saatinden en az 1 saat önce', () {
      expect(plan(streaky, sleep: 21 * 60).first.at, DateTime(2026, 10, 10, 20));
      expect(plan(streaky, sleep: 20 * 60 + 30).first.at, DateTime(2026, 10, 10, 19, 30));
      expect(plan(streaky, sleep: 30).first.at, DateTime(2026, 10, 10, 20), reason: 'gece yarısından sonra yatan için gün sonu sınır');
    });

    test('bugünün saati geçtiyse sonraki uygun saat; çok yakınsa bugün yok', () {
      expect(plan(streaky, at: DateTime(2026, 10, 10, 20, 30)).first.at, DateTime(2026, 10, 10, 20, 45));
      expect(plan(streaky, at: DateTime(2026, 10, 10, 20, 40)).first.at, DateTime(2026, 10, 10, 21));
      expect(dayKey(plan(streaky, at: DateTime(2026, 10, 10, 21, 55)).first.at), day(1));
    });
  });

  group('bildirim listesine bağlanma', () {
    late FakeBackend backend;
    late AuthController auth;
    late FakeReminderNotifier notifier;
    late JourneyController journey;
    NotificationsController? controller;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await LocalStore.init();
      loadTestI18n('tr');
      backend = FakeBackend();
      apiHttpClient = backend.client;
      auth = AuthController()..debugSetUser(fakeUser());
      notifier = FakeReminderNotifier();
      journey = JourneyController(bundle: _DiskBundle(), clock: () => now);
    });

    tearDown(() {
      controller?.dispose();
      controller = null;
      auth.dispose();
    });

    Future<void> flush() => Future<void>.delayed(const Duration(milliseconds: 50));

    Future<NotificationsController> start({FakePushClient? push}) async {
      await LocalStore.instance.setJson(
        JourneyController.storageKey(testUserId),
        JourneyProgress(completed: {first.id: 3}, streak: 3, lastActive: day(-1)).toJson(),
      );
      final c = controller = NotificationsController(
        auth,
        notifier: notifier,
        push: push ?? FakePushClient(available: false),
        platform: () => 'android',
        clock: () => now,
        journey: journey,
      );
      c.syncReminders(TodayPlan.fromJson({'log_date': '2026-10-10', 'reminders': []}));
      await c.enable();
      await flush();
      return c;
    }

    List<String> rebi() => [for (final n in notifier.scheduled) if (n.reminderId == journeyNudgeReminderId) '${n.at.day} ${n.title}'];

    test('Rebi\'nin sesiyle kurulur, dokununca yolculuk açılır', () async {
      await start();
      expect(rebi(), ['10 3 günlük serin sürüyor', '11 3 günlük serin sürüyor', '12 Kaldığın yerdeyim'],
          reason: 'yarının varsayılan yoğun akşamında bile arada yer bulunur');
      final n = notifier.scheduled.firstWhere((n) => n.reminderId == journeyNudgeReminderId);
      expect(n.body, contains(j.chapters[1].title));
      expect(n.route, journeyNudgeRoute);
      expect(n.actions, isEmpty);
    });

    test('bugün bölüm bitince bugünkü bildirim düşer; kapatılınca hepsi', () async {
      await start();
      await journey.completeQuest('none'); // etkisiz: görev yok
      await LocalStore.instance.setJson(
        JourneyController.storageKey(testUserId),
        JourneyProgress(completed: {first.id: 3}, streak: 4, lastActive: day(0)).toJson(),
      );
      journey.reset();
      await journey.ensure(lang: 'tr', uid: testUserId);
      await flush();
      expect(rebi(), ['11 4 günlük serin sürüyor', '12 4 günlük serin sürüyor']);

      await journey.setNudgesEnabled(false);
      await flush();
      expect(rebi(), isEmpty);
      expect(notifier.scheduled, isNotEmpty, reason: 'diğer hatırlatmalar yerinde');
    });

    test('sunucu hatırlatmaları gönderirken de Rebi telefonda kurulur (sunucu onu bilmez)', () async {
      backend.pushConfigured = true;
      await start(push: FakePushClient(available: true));
      expect(controller!.pushActive, isTrue);
      expect(notifier.scheduled.map((n) => n.reminderId).toSet(), {journeyNudgeReminderId});
    });
  });
}
