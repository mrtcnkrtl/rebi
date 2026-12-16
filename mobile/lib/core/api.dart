import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/env.dart';
import 'i18n.dart';

/// Supabase yapılandırılmamışsa null (web: `supabase` null).
SupabaseClient? get supabase => Env.supabaseConfigured ? Supabase.instance.client : null;

String get apiUrl => Env.apiUrl;

/// FastAPI yanıtı: durum kodu + gövde (JSON değilse boş map, webdeki `res.json().catch(() => ({}))`).
class ApiResponse {
  const ApiResponse(this.status, this.data);

  final int status;
  final Map<String, dynamic> data;

  bool get ok => status >= 200 && status < 300;
}

/// FastAPI çağrılarında kullanılan Authorization başlığı (web: `lib/apiAuth.js`).
/// Oturumun süresi dolmuşsa önce yeniler; JS SDK `getSession()` bunu kendiliğinden yapar.
Future<Map<String, String>> apiAuthHeaders() async {
  final client = supabase;
  if (client == null) return {};
  var session = client.auth.currentSession;
  if (session == null || session.isExpired) {
    try {
      session = (await client.auth.refreshSession()).session ?? session;
    } catch (_) {
      /* yenilenemedi: aşağıda mevcut anahtarla devam (sunucu 401 döner) */
    }
  }
  final token = session?.accessToken;
  if (token == null || token.isEmpty) return {};
  return {'Authorization': 'Bearer $token'};
}

/// Cihazın UTC farkı (dakika). Sunucu "bugün"ü kullanıcının yerel gününe göre hesaplasın diye
/// gün içi uçlara gönderilir; yoksa gece 00:00-03:00 (TR) arası bir önceki gün görünür.
String localUtcOffsetMinutes([DateTime? now]) => '${(now ?? DateTime.now()).timeZoneOffset.inMinutes}';

/// Okuma, olay kaydı ve ayar uçları: bağlantı kötüyse ekran iki dakika dönmesin, kısa sürede bırakılır
/// (olay kaydı çevrimdışı kuyrukta bekler, ekranlar yerel kopyayla açılır).
const apiTimeout = Duration(seconds: 20);

/// Yapay zekâ ya da toplu işlem yapan uçlar (rutin üretme, sohbet, check-in notu, çeviri, hesap silme).
const apiLongTimeout = Duration(seconds: 120);

http.Client _http = http.Client();

/// Testlerde sahte istemci (ör. `MockClient`) takmak için.
@visibleForTesting
set apiHttpClient(http.Client client) => _http = client;

Uri apiUri(String path, [Map<String, String?>? query]) {
  final q = <String, String>{};
  query?.forEach((k, v) {
    if (v != null) q[k] = v;
  });
  final base = Uri.parse('$apiUrl$path');
  return q.isEmpty ? base : base.replace(queryParameters: {...base.queryParameters, ...q});
}

Map<String, dynamic> _decode(http.Response res) {
  try {
    final body = utf8.decode(res.bodyBytes);
    final v = jsonDecode(body);
    return v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};
  } catch (_) {
    return <String, dynamic>{};
  }
}

Future<ApiResponse> apiGet(String path, {Map<String, String?>? query, bool auth = true, Duration timeout = apiTimeout}) async {
  final headers = auth ? await apiAuthHeaders() : <String, String>{};
  final res = await _http.get(apiUri(path, query), headers: headers).timeout(timeout);
  return ApiResponse(res.statusCode, _decode(res));
}

Future<ApiResponse> apiPost(String path, Object? body, {bool auth = true, Duration timeout = apiTimeout}) async {
  final headers = {
    'Content-Type': 'application/json',
    if (auth) ...await apiAuthHeaders(),
  };
  final res = await _http.post(apiUri(path), headers: headers, body: jsonEncode(body)).timeout(timeout);
  return ApiResponse(res.statusCode, _decode(res));
}

/// Tek dosya yükleme (multipart `file` alanı).
Future<ApiResponse> apiUploadBytes(String path, List<int> bytes, String filename,
    {Map<String, String?>? query, Duration timeout = const Duration(seconds: 60)}) async {
  final req = http.MultipartRequest('POST', apiUri(path, query))
    ..headers.addAll(await apiAuthHeaders())
    ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
  final streamed = await _http.send(req).timeout(timeout);
  final res = await http.Response.fromStream(streamed);
  return ApiResponse(res.statusCode, _decode(res));
}

Future<ApiResponse> apiPatch(String path, Object? body, {Duration timeout = apiTimeout}) async {
  final headers = {'Content-Type': 'application/json', ...await apiAuthHeaders()};
  final res = await _http.patch(apiUri(path), headers: headers, body: jsonEncode(body)).timeout(timeout);
  return ApiResponse(res.statusCode, _decode(res));
}

Future<ApiResponse> apiPut(String path, Object? body, {Duration timeout = apiTimeout}) async {
  final headers = {'Content-Type': 'application/json', ...await apiAuthHeaders()};
  final res = await _http.put(apiUri(path), headers: headers, body: jsonEncode(body)).timeout(timeout);
  return ApiResponse(res.statusCode, _decode(res));
}

Future<ApiResponse> apiDelete(String path, {Map<String, String?>? query, Duration timeout = apiTimeout}) async {
  final headers = await apiAuthHeaders();
  final res = await _http.delete(apiUri(path, query), headers: headers).timeout(timeout);
  return ApiResponse(res.statusCode, _decode(res));
}

final _technicalLeak = RegExp(
  r'authorization\s*:\s*bearer|access_token|bearer\s+<|internal server error|traceback|stack trace|jwt|jwks',
  caseSensitive: false,
);

bool _looksTechnical(String text) {
  final s = text.trim();
  if (s.isEmpty) return true;
  if (_technicalLeak.hasMatch(s)) return true;
  if (s.length > 220 && (s.contains('{') || s.contains('[') || s.contains('|'))) return true;
  return false;
}

String _rawDetail(Map<String, dynamic>? data) {
  if (data == null) return '';
  final d = data['detail'];
  if (d is String) return d.trim();
  if (d is List) {
    return d
        .map((e) {
          if (e is String) return e;
          if (e is Map) return (e['msg'] ?? e['message'] ?? '').toString();
          return '';
        })
        .where((s) => s.isNotEmpty)
        .join(' ')
        .trim();
  }
  if (d is Map && d['msg'] is String) return (d['msg'] as String).trim();
  if (data['message'] is String) return (data['message'] as String).trim();
  return '';
}

/// FastAPI / Starlette hata gövdesi: { detail: string | { msg }[] | ... } (web: `lib/apiErrors.js`).
/// Teknik sızıntı (Bearer, access_token vb.) kullanıcıya iletilmez.
String formatApiErrorDetail(Map<String, dynamic>? data) {
  final i18n = I18n.instance;
  final fallback = i18n.t('mobileCommon.errors.incomplete', const {}, 'İşlem tamamlanamadı. Bir süre sonra tekrar dene.');
  if (data == null) {
    return i18n.t('mobileCommon.errors.noResponse', const {}, 'Sunucudan anlamlı bir yanıt alınamadı.');
  }
  final raw = _rawDetail(data);
  if (raw.isEmpty || _looksTechnical(raw)) return fallback;
  return raw;
}

/// Kullanıcıya gösterilecek hata cümlesi (durum koduna göre). Sunucu hatasında (5xx) ham ayrıntı ("Internal Server Error" gibi)
/// yerine sakin bir cümle; 401/429 için ne yapacağını söyleyen cümle; diğer istemci hatalarında sunucunun kendi açıklaması.
String apiErrorMessage(ApiResponse res) {
  final i18n = I18n.instance;
  final s = res.status;
  if (s == 401) return i18n.t('mobileCommon.errors.session');
  if (s == 429) return i18n.t('mobileCommon.errors.rateLimited');
  if (s == 408 || s == 502 || s == 503 || s == 504) return i18n.t('mobileCommon.errors.busy');
  if (s >= 500) return i18n.t('mobileCommon.errors.server');
  return formatApiErrorDetail(res.data);
}

/// Web `isNetworkError`: "Failed to fetch" karşılığı bağlantı hataları.
bool isNetworkError(Object err) =>
    err is SocketException ||
    err is http.ClientException ||
    err is TimeoutException ||
    err is HandshakeException ||
    err is HttpException;

/// `data?.detail || fallback` — hata mesajını istisna olarak fırlatmak için.
String detailOr(Map<String, dynamic> data, String fallback) {
  final d = data['detail'];
  if (d == null) return fallback;
  if (d is String) return d.isEmpty ? fallback : d;
  return formatApiErrorDetail(data);
}
