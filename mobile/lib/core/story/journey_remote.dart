import '../api.dart';

/// Sunucudaki ilerleme (`GET /me/journey`): kayıt yoksa [progress] null, [version] 0.
class RemoteJourney {
  const RemoteJourney({required this.progress, required this.version});

  final Map<String, dynamic>? progress;
  final int version;
}

/// `PUT /me/journey` sonucu: yazıldı ([version]), çakıştı ([conflict] = sunucudaki güncel hâl) ya da ulaşılamadı (ikisi de null).
class JourneyPushResult {
  const JourneyPushResult.ok(int this.version) : conflict = null;
  const JourneyPushResult.conflict(RemoteJourney this.conflict) : version = null;
  const JourneyPushResult.failed()
      : version = null,
        conflict = null;

  final int? version;
  final RemoteJourney? conflict;

  bool get ok => version != null;
}

/// Yolculuğun sunucu tarafı. Testler sahte bir uygulama verir; uygulama [ApiJourneyRemote] kullanır.
abstract class JourneyRemote {
  /// Ulaşılamazsa ya da sunucu hazır değilse null.
  Future<RemoteJourney?> fetch(String uid);

  Future<JourneyPushResult> push(String uid, Map<String, dynamic> progress, {required int baseVersion});

  /// Olayları gönderir; sunucu kabul ettiyse true (aynı kimlik ikinci kez yazılmaz, yeniden göndermek güvenlidir).
  Future<bool> sendEvents(String uid, List<Map<String, dynamic>> events);

  /// Sunucudaki bölüm içeriği (`GET /journey/content`): yalnızca [have] sürümünden yeniyse içerik JSON'u, değilse null.
  Future<Map<String, dynamic>?> fetchContent(String lang, {required int have});
}

class ApiJourneyRemote implements JourneyRemote {
  const ApiJourneyRemote();

  static RemoteJourney? _parse(Map<String, dynamic> data) {
    final v = data['version'];
    if (v is! num) return null;
    final p = data['progress'];
    return RemoteJourney(progress: p is Map ? p.cast<String, dynamic>() : null, version: v.toInt());
  }

  @override
  Future<RemoteJourney?> fetch(String uid) async {
    try {
      final res = await apiGet('/me/journey', query: {'user_id': uid});
      return res.status == 200 ? _parse(res.data) : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<JourneyPushResult> push(String uid, Map<String, dynamic> progress, {required int baseVersion}) async {
    try {
      final res = await apiPut('/me/journey', {'user_id': uid, 'progress': progress, 'base_version': baseVersion});
      final parsed = _parse(res.data);
      if (res.status == 200 && parsed != null) return JourneyPushResult.ok(parsed.version);
      if (res.status == 409 && parsed != null) return JourneyPushResult.conflict(parsed);
      return const JourneyPushResult.failed();
    } catch (_) {
      return const JourneyPushResult.failed();
    }
  }

  @override
  Future<Map<String, dynamic>?> fetchContent(String lang, {required int have}) async {
    try {
      final res = await apiGet('/journey/content', query: {'lang': lang, 'have': '$have'});
      final content = res.status == 200 ? res.data['content'] : null;
      return content is Map ? content.cast<String, dynamic>() : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> sendEvents(String uid, List<Map<String, dynamic>> events) async {
    try {
      final res = await apiPost('/me/journey/events', {'user_id': uid, 'events': events});
      return res.status == 200;
    } catch (_) {
      return false;
    }
  }
}
