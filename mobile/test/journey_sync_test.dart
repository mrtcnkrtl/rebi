import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rebi/core/api.dart';
import 'package:rebi/core/demo_user.dart';
import 'package:rebi/core/local_store.dart';
import 'package:rebi/core/story/journey_progress.dart';
import 'package:rebi/core/story/journey_remote.dart';
import 'package:rebi/core/story/story_model.dart';
import 'package:rebi/core/story/story_session.dart';
import 'package:rebi/state/journey_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

Journey _journey(String lang) =>
    Journey.fromJson((jsonDecode(File('assets/stories/$lang/journey.json').readAsStringSync()) as Map).cast<String, dynamic>());

class _DiskBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData.sublistView(Uint8List.fromList(await File(key).readAsBytes()));
}

/// Sunucu taklidi: tek sürümlü kayıt + iyimser kilit (backend `journey_sync` ile aynı kural).
class _FakeRemote implements JourneyRemote {
  Map<String, dynamic>? progress;
  int version = 0;
  bool offline = false;
  bool eventsFail = false;
  int fetches = 0;
  final List<int> pushedBases = [];
  final List<Map<String, dynamic>> events = [];

  /// Bir sonraki yazmadan hemen önce "başka cihaz" bu hâli yazar (çakışma sahnesi).
  Map<String, dynamic>? raceWith;

  /// Sunucudaki içerik (dil → JSON); `fetchContent` yalnızca daha yeniyse döndürür.
  final Map<String, Map<String, dynamic>> content = {};
  final List<String> contentAsks = [];

  @override
  Future<Map<String, dynamic>?> fetchContent(String lang, {required int have}) async {
    contentAsks.add('$lang@$have');
    final c = content[lang];
    if (offline || c == null || (c['revision'] as num) <= have) return null;
    return jsonDecode(jsonEncode(c)) as Map<String, dynamic>;
  }

  @override
  Future<RemoteJourney?> fetch(String uid) async {
    fetches++;
    if (offline) return null;
    return RemoteJourney(progress: progress == null ? null : jsonDecode(jsonEncode(progress)) as Map<String, dynamic>, version: version);
  }

  @override
  Future<JourneyPushResult> push(String uid, Map<String, dynamic> p, {required int baseVersion}) async {
    if (offline) return const JourneyPushResult.failed();
    pushedBases.add(baseVersion);
    final race = raceWith;
    if (race != null) {
      raceWith = null;
      progress = race;
      version++;
    }
    if (baseVersion != version) return JourneyPushResult.conflict(RemoteJourney(progress: progress, version: version));
    progress = jsonDecode(jsonEncode(p)) as Map<String, dynamic>;
    version++;
    return JourneyPushResult.ok(version);
  }

  @override
  Future<bool> sendEvents(String uid, List<Map<String, dynamic>> batch) async {
    if (eventsFail) return false;
    events.addAll(batch);
    return true;
  }
}

const uid = '99999999-9999-4999-8999-999999999999';

void main() {
  final j = _journey('tr');
  final c0 = j.chapters[0], c1 = j.chapters[1], c2 = j.chapters[2];

  group('birleştirme', () {
    final phone = JourneyProgress(
      completed: {c0.id: c0.gradedCount, c1.id: 0},
      leaves: 25,
      streak: 2,
      lastActive: '2026-12-06',
      activeDays: const ['2026-12-05', '2026-12-06'],
      answers: const {'skin_type': 'oily'},
      quests: const [JourneyQuest(id: 'evening_routine', chapterId: 'x', acceptedOn: '2026-12-05')],
      seals: const ['streak:3'],
    );
    final tablet = JourneyProgress(
      completed: {c1.id: c1.gradedCount, c2.id: 1},
      leaves: 20,
      streak: 3,
      lastActive: '2026-12-07',
      restUsedOn: '2026-12-01',
      activeDays: const ['2026-12-06', '2026-12-07'],
      answers: const {'skin_type': 'dry', 'goal': 'calm'},
      quests: const [JourneyQuest(id: 'evening_routine', chapterId: 'x', acceptedOn: '2026-12-05', doneOn: '2026-12-06')],
      seals: const ['unit:x', 'streak:3'],
    );

    test('iki cihazın kazanımları birleşir, hiçbiri kaybolmaz', () {
      final m = phone.merge(tablet, j);
      expect(m.completed, {c0.id: c0.gradedCount, c1.id: c1.gradedCount, c2.id: 1}, reason: 'en iyi skor');
      expect(m.quests.single.done, isTrue, reason: 'bir cihazda yapılan görev yapılmış sayılır');
      expect(m.activeDays, ['2026-12-05', '2026-12-06', '2026-12-07'], reason: 'aynı gün iki kez sayılmaz');
      expect(m.streak, 3, reason: 'son etkinliği yeni olanın serisi');
      expect(m.lastActive, '2026-12-07');
      expect(m.restUsedOn, '2026-12-01');
      expect(m.answers, {'skin_type': 'oily', 'goal': 'calm'}, reason: 'çakışan cevapta bu cihaz');
      expect(m.seals, ['streak:3', 'unit:x']);
      // 3 bölüm (10'ar) + c0 ve c1 kusursuz (+5'er) + 1 görev (10) = 50.
      expect(m.leaves, 50, reason: 'birleşik ilerlemenin hak ettiği yaprak, iki taraftan büyük');
    });

    test('değişmeli (kazanımlar) ve kendisiyle birleşim kendisi', () {
      final ab = phone.merge(tablet, j), ba = tablet.merge(phone, j);
      expect(ba.completed, ab.completed);
      expect(ba.leaves, ab.leaves);
      expect(ba.streak, ab.streak);
      expect(ba.activeDays, ab.activeDays);
      expect([for (final q in ba.quests) q.toJson()], [for (final q in ab.quests) q.toJson()]);
      expect(jsonEncode(ab.merge(ab, j).toJson()), jsonEncode(ab.toJson()));
      expect(jsonEncode(ab.merge(phone, j).toJson()), jsonEncode(ab.toJson()), reason: 'eski hâl geri getirmez');
    });

    test('aynı gün birden çok bölüm: gün başına en yüksek sayı korunur (haftalık hedef şişmez)', () {
      const a = JourneyProgress(activeDays: ['2026-12-07', '2026-12-07']);
      const b = JourneyProgress(activeDays: ['2026-12-07']);
      expect(a.merge(b, j).activeDays, ['2026-12-07', '2026-12-07']);
    });
  });

  group('senkron', () {
    late _FakeRemote remote;
    late JourneyController ctrl;
    final now = DateTime(2026, 12, 7, 10);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await LocalStore.init();
      remote = _FakeRemote();
      ctrl = JourneyController(bundle: _DiskBundle(), clock: () => now, remote: remote);
    });

    Future<void> idle() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      await ctrl.sync();
    }

    Future<void> local(JourneyProgress p) => LocalStore.instance.setJson(JourneyController.storageKey(uid), p.toJson());

    test('sunucu boşsa telefondaki ilerleme ilk kez yazılır', () async {
      await local(JourneyProgress(completed: {c0.id: 3}, leaves: 15, streak: 1, lastActive: '2026-12-06'));
      await ctrl.ensure(lang: 'tr', uid: uid);
      await idle();
      expect(remote.pushedBases.first, 0);
      expect(remote.version, 1);
      expect((remote.progress!['completed'] as Map).keys, [c0.id]);
    });

    test('yeni telefonda hesabın ilerlemesi geri gelir; aynıysa yeniden yazılmaz', () async {
      remote
        ..progress = JourneyProgress(completed: {c0.id: 3, c1.id: 2}, leaves: 30, streak: 2, lastActive: '2026-12-06').toJson()
        ..version = 4;
      await ctrl.ensure(lang: 'tr', uid: uid);
      await idle();
      expect(ctrl.progress.completed.keys, containsAll([c0.id, c1.id]));
      expect(ctrl.progress.leaves, greaterThanOrEqualTo(30));
      expect(JourneyProgress.fromJson(LocalStore.instance.getJson(JourneyController.storageKey(uid))).completed.length, 2,
          reason: 'yerelde de saklanır');
      final writes = remote.pushedBases.length;
      await ctrl.sync();
      expect(remote.pushedBases.length, writes, reason: 'fark yoksa yazma yok');
    });

    test('bölüm bitince birleşik hâl sürümle yazılır', () async {
      remote
        ..progress = JourneyProgress(completed: {c0.id: 3}, leaves: 15, streak: 1, lastActive: '2026-12-06').toJson()
        ..version = 2;
      await ctrl.ensure(lang: 'tr', uid: uid);
      await idle();
      await ctrl.complete(ChapterResult(chapterId: c1.id, graded: c1.gradedCount, correct: c1.gradedCount, answers: const {}, acceptedQuests: const []));
      await idle();
      expect((remote.progress!['completed'] as Map).keys, containsAll([c0.id, c1.id]));
      expect(remote.pushedBases.last, 2);
      expect(remote.version, 3);
    });

    test('çakışma: başka cihaz arada yazdıysa güncel hâlle yeniden birleştirip yazar', () async {
      remote
        ..progress = JourneyProgress(completed: {c0.id: 3}, leaves: 15, lastActive: '2026-12-06', streak: 1).toJson()
        ..version = 1;
      await local(JourneyProgress(completed: {c1.id: 2}, leaves: 10, lastActive: '2026-12-07', streak: 1));
      remote.raceWith = JourneyProgress(completed: {c0.id: 3, c2.id: 1}, leaves: 25, lastActive: '2026-12-06', streak: 1).toJson();
      await ctrl.ensure(lang: 'tr', uid: uid);
      await idle();
      expect(remote.pushedBases, [1, 2], reason: 'ilk yazma çakıştı, güncel sürümle yeniden');
      expect((remote.progress!['completed'] as Map).keys.toSet(), {c0.id, c1.id, c2.id});
      expect(ctrl.progress.completed.keys.toSet(), {c0.id, c1.id, c2.id});
    });

    test('çevrimdışıysa yerel ilerleme bozulmaz; bağlantı gelince yetişir', () async {
      remote.offline = true;
      await local(JourneyProgress(completed: {c0.id: 3}, leaves: 15, streak: 1, lastActive: '2026-12-06'));
      await ctrl.ensure(lang: 'tr', uid: uid);
      await idle();
      expect(ctrl.progress.completed.keys, [c0.id]);
      expect(remote.pushedBases, isEmpty);
      remote.offline = false;
      await ctrl.sync();
      expect(remote.version, 1);
    });

    test('misafir ve demo hesap senkronlanmaz, olay yazılmaz', () async {
      await ctrl.ensure(lang: 'tr', uid: null);
      await idle();
      ctrl.track('coach_shown', {'kind': 'idle'});
      ctrl.reset();
      await ctrl.ensure(lang: 'tr', uid: demoUserId);
      await idle();
      ctrl.track('coach_shown', {'kind': 'idle'});
      expect(remote.fetches, 0);
      expect(remote.events, isEmpty);
      expect(ctrl.queuedEvents(), isEmpty);
    });
  });

  group('analitik', () {
    late _FakeRemote remote;
    late JourneyController ctrl;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await LocalStore.init();
      remote = _FakeRemote();
      ctrl = JourneyController(bundle: _DiskBundle(), clock: () => DateTime(2026, 12, 7, 10), remote: remote);
      await ctrl.ensure(lang: 'tr', uid: uid);
      await ctrl.sync();
    });

    Future<void> drain() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('bölüm bitince olaylar: bitti + kabul edilen görev + kazanılan mühür; içerik metni yok', () async {
      final first = j.units.first;
      for (final c in first.chapters) {
        await ctrl.complete(ChapterResult(chapterId: c.id, graded: c.gradedCount, correct: c.gradedCount, answers: const {'skin_type': 'oily'}, acceptedQuests: c == first.chapters.first ? const ['evening_routine'] : const []));
      }
      await drain();
      await ctrl.sync();
      final names = [for (final e in remote.events) e['name']];
      expect(names.where((n) => n == 'chapter_completed').length, first.chapters.length);
      expect(names, contains('quest_accepted'));
      expect(remote.events.where((e) => e['name'] == 'seal_earned').map((e) => (e['props'] as Map)['seal']), contains('unit:${first.id}'));
      final done = remote.events.firstWhere((e) => e['name'] == 'chapter_completed');
      expect(done['props'], containsPair('chapter', first.chapters.first.id));
      expect(jsonEncode(remote.events), isNot(contains('oily')), reason: 'cevaplar gönderilmez');
      expect(ctrl.queuedEvents(), isEmpty, reason: 'gönderilenler kuyruktan düşer');
      expect(remote.events.map((e) => e['id']).toSet().length, remote.events.length, reason: 'her olayın kimliği tektir');
    });

    test('gönderilemezse kuyrukta bekler (en çok 200), sonra gider', () async {
      remote.eventsFail = true;
      for (var i = 0; i < 210; i++) {
        ctrl.track('coach_shown', {'kind': 'k$i'});
      }
      await drain();
      expect(ctrl.queuedEvents().length, JourneyController.maxQueuedEvents);
      expect((ctrl.queuedEvents().first['props'] as Map)['kind'], 'k10', reason: 'en eskiler düşer');
      remote.eventsFail = false;
      await ctrl.sync();
      expect(remote.events.length, 200);
      expect(ctrl.queuedEvents(), isEmpty);
    });
  });

  group('uzak içerik', () {
    late _FakeRemote remote;
    late JourneyController ctrl;

    Map<String, dynamic> raw(String lang) => (jsonDecode(File('assets/stories/$lang/journey.json').readAsStringSync()) as Map).cast<String, dynamic>();

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await LocalStore.init();
      remote = _FakeRemote();
      ctrl = JourneyController(bundle: _DiskBundle(), clock: () => DateTime(2026, 12, 7, 10), remote: remote);
    });

    Future<void> idle() async {
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('sunucudaki daha yeni içerik haritaya yansır ve önbellekten açılır', () async {
      final bundled = _journey('tr');
      final newer = raw('tr')
        ..['revision'] = bundled.revision + 1;
      ((newer['units'] as List).first as Map)['title'] = 'Yeni başlık';
      remote.content['tr'] = newer;
      await ctrl.ensure(lang: 'tr', uid: uid);
      await idle();
      expect(remote.contentAsks, ['tr@${bundled.revision}']);
      expect(ctrl.journey.revision, bundled.revision + 1);
      expect(ctrl.journey.unit(bundled.units.first.id)!.title, 'Yeni başlık');

      // Yeni açılış: sunucu kapalıyken de önbellekteki sürüm kullanılır.
      final again = JourneyController(bundle: _DiskBundle(), remote: _FakeRemote()..offline = true);
      await again.ensure(lang: 'tr', uid: uid);
      await idle();
      expect(again.journey.revision, bundled.revision + 1);
    });

    test('eski, bozuk ya da yarım içerik yok sayılır; dil başına bir kez sorulur', () async {
      final bundled = _journey('tr');
      final broken = raw('tr')
        ..['revision'] = bundled.revision + 5
        ..['schema'] = 99;
      remote.content['tr'] = broken;
      await ctrl.ensure(lang: 'tr', uid: uid);
      await idle();
      expect(ctrl.journey.revision, bundled.revision);
      expect(LocalStore.instance.getJson(JourneyController.contentKey('tr')), isNull);

      expect(Journey.tryParseStrict(raw('tr')..['units'] = [...(raw('tr')['units'] as List), {'id': 'x'}]), isNull);
      expect(Journey.tryParseStrict(raw('tr')..['revision'] = 0), isNull);
      expect(Journey.tryParseStrict('bozuk'), isNull);
      expect(Journey.tryParseStrict(raw('tr')), isNotNull);

      await ctrl.ensure(lang: 'en', uid: uid);
      await ctrl.ensure(lang: 'tr', uid: uid);
      await idle();
      expect(remote.contentAsks.where((a) => a.startsWith('tr@')).length, 1);
    });
  });

  group('API istemcisi', () {
    tearDown(() => apiHttpClient = http.Client());

    test('200, 409 ve hata yanıtlarını ayırt eder', () async {
      final seen = <String>[];
      apiHttpClient = MockClient((req) async {
        seen.add('${req.method} ${req.url.path.replaceFirst(RegExp(r'^/api'), '')}');
        if (req.method == 'GET') return http.Response(jsonEncode({'user_id': uid, 'progress': null, 'version': 0, 'synced': true}), 200);
        if (req.method == 'POST') return http.Response(jsonEncode({'accepted': 1, 'synced': true}), 200);
        final body = jsonDecode(req.body) as Map;
        if (body['base_version'] == 0) return http.Response(jsonEncode({'version': 1, 'progress': body['progress']}), 200);
        if (body['base_version'] == 1) {
          return http.Response(jsonEncode({'detail': 'x', 'version': 5, 'progress': {'leaves': 9}}), 409);
        }
        return http.Response('{"detail":"hata"}', 502);
      });
      const r = ApiJourneyRemote();
      final got = await r.fetch(uid);
      expect(got!.progress, isNull);
      expect(got.version, 0);
      expect((await r.push(uid, {'v': 1}, baseVersion: 0)).version, 1);
      final conflict = await r.push(uid, {'v': 1}, baseVersion: 1);
      expect(conflict.ok, isFalse);
      expect(conflict.conflict!.version, 5);
      expect(conflict.conflict!.progress, {'leaves': 9});
      final failed = await r.push(uid, {'v': 1}, baseVersion: 2);
      expect(failed.ok, isFalse);
      expect(failed.conflict, isNull);
      expect(await r.sendEvents(uid, [{'id': 'a', 'name': 'coach_shown'}]), isTrue);
      expect(seen, ['GET /me/journey', 'PUT /me/journey', 'PUT /me/journey', 'PUT /me/journey', 'POST /me/journey/events']);
    });

    test('içerik ucu: yeni içerik, güncel sürüm ve 404', () async {
      apiHttpClient = MockClient((req) async {
        final have = int.parse(req.url.queryParameters['have']!);
        if (req.url.queryParameters['lang'] == 'en') return http.Response('{"detail":"İçerik yok."}', 404);
        return http.Response(
          jsonEncode({'lang': 'tr', 'revision': 3, 'content': have < 3 ? {'schema': 1, 'revision': 3, 'units': []} : null}),
          200,
        );
      });
      const r = ApiJourneyRemote();
      expect((await r.fetchContent('tr', have: 1))!['revision'], 3);
      expect(await r.fetchContent('tr', have: 3), isNull);
      expect(await r.fetchContent('en', have: 0), isNull);
    });
  });
}
