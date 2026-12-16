import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'api.dart';
import 'crash_reporter.dart';

/// Hata raporlarını gönderen işlev (testlerde sahtesi verilir). Gövde `POST /client/errors` biçimindedir.
typedef CrashSender = Future<void> Function(Map<String, Object?> body);

Future<void> _postToApi(Map<String, Object?> body) async {
  await apiPost('/client/errors', body, auth: false, timeout: const Duration(seconds: 10));
}

/// Firebase Crashlytics yerine: hatalar kendi API'mize, oradan Supabase `app_error_reports` tablosuna gider.
/// Kullanıcı kimliği gönderilmez (istek oturumsuz). Raporlar kısa süre biriktirilip toplu gönderilir; bir
/// oturumda en çok [maxPerSession] rapor gider, gönderim hatası yutulur ve yeniden raporlanmaz.
class ServerCrashReporter implements CrashReporter {
  ServerCrashReporter({
    CrashSender? sender,
    Future<String> Function()? appVersion,
    this.platform,
    this.osVersion,
    this.flushDelay = const Duration(seconds: 3),
  })  : _send = sender ?? _postToApi,
        _appVersion = appVersion ?? _packageVersion;

  static const maxPerSession = 30;
  static const batchSize = 10;

  final CrashSender _send;
  final Future<String> Function() _appVersion;
  final String? platform;
  final String? osVersion;
  final Duration flushDelay;

  final List<CrashReport> _pending = [];
  Timer? _timer;
  int _accepted = 0;
  String? _version;

  static Future<String> _packageVersion() async {
    final info = await PackageInfo.fromPlatform();
    return '${info.version}+${info.buildNumber}';
  }

  static String _platformName() {
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'android';
      case TargetPlatform.iOS:
        return 'ios';
      default:
        return 'other';
    }
  }

  static String? _osVersion() {
    if (kIsWeb) return null;
    try {
      final v = Platform.operatingSystemVersion;
      return v.length <= 80 ? v : v.substring(0, 80);
    } catch (_) {
      return null;
    }
  }

  @override
  void record(CrashReport report) {
    if (_accepted >= maxPerSession) return;
    _accepted++;
    _pending.add(report);
    if (_pending.length >= batchSize) {
      unawaited(flush());
    } else {
      _timer ??= Timer(flushDelay, () => unawaited(flush()));
    }
  }

  /// Bekleyen raporları gönderir (testler doğrudan çağırabilir).
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    if (_pending.isEmpty) return;
    final batch = List<CrashReport>.of(_pending.take(batchSize));
    _pending.removeRange(0, batch.length);
    try {
      _version ??= await _appVersion();
      await _send({
        'platform': platform ?? _platformName(),
        'app_version': _version,
        'os_version': osVersion ?? _osVersion(),
        'errors': [
          for (final r in batch)
            {
              'type': r.type,
              'message': r.message,
              'stack': r.stack,
              'fatal': r.fatal,
              if (r.library != null) 'library': r.library,
            },
        ],
      });
    } catch (e) {
      debugPrint('Hata raporu gönderilemedi: $e');
    }
    if (_pending.isNotEmpty) await flush();
  }
}
