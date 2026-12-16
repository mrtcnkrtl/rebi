import 'package:flutter_test/flutter_test.dart';
import 'package:rebi/core/crash_reporter.dart';
import 'package:rebi/core/server_crash.dart';

CrashReport _r(String m, {bool fatal = false, String? library}) =>
    CrashReport(type: 'StateError', message: m, stack: '#0 main', fatal: fatal, library: library);

void main() {
  late List<Map<String, Object?>> sent;
  late ServerCrashReporter reporter;

  setUp(() {
    sent = [];
    reporter = ServerCrashReporter(
      sender: (body) async => sent.add(body),
      appVersion: () async => '1.3.1+27',
      platform: 'android',
      osVersion: 'Android 14',
      flushDelay: const Duration(milliseconds: 10),
    );
  });

  test('raporlar toplu ve kimliksiz gönderilir', () async {
    reporter.record(_r('a', fatal: true, library: 'ads init'));
    reporter.record(_r('b'));
    await reporter.flush();
    expect(sent, hasLength(1));
    final body = sent.single;
    expect(body['platform'], 'android');
    expect(body['app_version'], '1.3.1+27');
    expect(body['os_version'], 'Android 14');
    expect(body.keys, isNot(contains('user_id')));
    final errors = body['errors']! as List;
    expect(errors, hasLength(2));
    expect(errors.first, {'type': 'StateError', 'message': 'a', 'stack': '#0 main', 'fatal': true, 'library': 'ads init'});
    expect((errors.last as Map).containsKey('library'), isFalse);
  });

  test('zamanlayıcı bekleyenleri kendisi gönderir', () async {
    reporter.record(_r('x'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(sent, hasLength(1));
  });

  test('parti 10 raporla sınırlı, oturumda en çok 30 rapor', () async {
    for (var i = 0; i < 45; i++) {
      reporter.record(_r('e$i'));
    }
    await reporter.flush();
    final total = sent.fold<int>(0, (n, b) => n + (b['errors']! as List).length);
    expect(total, ServerCrashReporter.maxPerSession);
    expect(sent.every((b) => (b['errors']! as List).length <= ServerCrashReporter.batchSize), isTrue);
  });

  test('gönderim hatası yutulur', () async {
    final failing = ServerCrashReporter(
      sender: (_) async => throw Exception('ağ yok'),
      appVersion: () async => '1.0.0+1',
      platform: 'ios',
    );
    failing.record(_r('z'));
    await expectLater(failing.flush(), completes);
  });

  test('CrashReporting üzerinden bağlanır', () async {
    CrashReporting.reset();
    CrashReporting.reporter = reporter;
    CrashReporting.report(StateError('bozuk'), StackTrace.current, fatal: false);
    await reporter.flush();
    expect(((sent.single['errors']! as List).single as Map)['type'], 'StateError');
    CrashReporting.reset();
  });
}
