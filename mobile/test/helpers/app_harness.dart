import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:rebi/core/ai_sharing.dart';
import 'package:rebi/core/demo_user.dart';
import 'package:rebi/core/api.dart';
import 'package:rebi/core/consent_recovery.dart';
import 'package:rebi/core/event_outbox.dart';
import 'package:rebi/core/notification_ports.dart';
import 'package:rebi/core/i18n.dart';
import 'package:rebi/core/local_store.dart';
import 'package:rebi/core/subscription.dart';
import 'package:rebi/app.dart';
import 'package:rebi/router.dart';
import 'package:rebi/ui/tw.dart';
import 'package:rebi/state/auth_controller.dart';
import 'package:rebi/state/store_controller.dart';
import 'package:rebi/state/home_sync_controller.dart';
import 'package:rebi/state/notifications_controller.dart';
import 'package:rebi/state/outbox_sync_controller.dart';
import 'package:rebi/state/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_fakes.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;

const testUserId = '7c1e2d3a-0000-4000-8000-00000000abcd';

Map<String, dynamic> _json(String path) => (jsonDecode(File(path).readAsStringSync()) as Map).cast<String, dynamic>();

final Map<String, dynamic> routineFixture = _json('test/fixtures/generate_routine_response.json');

/// Backend'e giden istekleri kaydeden sahte istemci.
class FakeBackend {
  final List<http.Request> requests = [];
  int chatCalls = 0;
  int quotaAfter = 999;

  /// Sohbet yanıtındaki kota türü (`free_daily` | `plan_daily` | …).
  String usageKind = 'free_daily';

  /// `POST /chat_general` bu kadar çağrı boyunca başarısız olur (sonra normal yanıt verir): [chatFailOffline] ise
  /// bağlantı hatası, değilse [chatFailStatus] durum koduyla.
  int chatFailTimes = 0;
  bool chatFailOffline = false;
  int chatFailStatus = 503;

  /// Sohbet yanıt metni (boşsa varsayılan).
  String? chatReply;

  /// true: yapay zekâ uçları rıza kaydı yokmuş gibi 403 döner.
  bool consentMissing = false;

  /// `GET /legal-consent/status` yanıtı: sunucuda bu kullanıcının rıza kaydı var mı. [consentStatusFails] doluysa o durum koduyla düşer.
  bool consentRecordedOnServer = false;
  int? consentStatusFails;
  Map<String, dynamic> checkinStatus = {'already_checked_in': false, 'log_date': '2026-10-10'};

  /// `GET /me/snapshot` yanıtı; testler istediği alanı değiştirir.
  Map<String, dynamic> snapshot = {
    'user_id': testUserId,
    'server_time': '2026-10-10T10:00:00Z',
    'log_date': '2026-10-10',
    'profile': <String, dynamic>{},
    'has_routine': false,
    'routine': <dynamic>[],
    'routine_created_at': null,
    'progress': <String, dynamic>{},
    'checkin_done': false,
    'chat_cursor': null,
    'consent': {
      'legal_version': 'v2',
      'legal_accepted': true,
      'ai_processing_allowed': true,
      'location_processing_allowed': false,
      'photo_processing_allowed': false,
    },
    'plus': false,
    'synced': true,
  };

  /// `GET /today/plan` yanıtı; su toplamı `waterMl` ile birlikte güncel tutulur.
  Map<String, dynamic> todayPlan = {
    'user_id': testUserId,
    'log_date': '2026-10-10',
    'has_routine': false,
    'routine': <dynamic>[],
    'weather': {'uv_index': 3, 'humidity': 50, 'temperature': 20},
    'weather_source': 'default',
    'environment_advice': <dynamic>[],
    'reminders': <dynamic>[],
    'progress': <String, dynamic>{},
    'checkin_done': false,
  };

  /// `GET /me/reminder-settings` içeriği; `PUT` gelen alanları buna işler.
  Map<String, dynamic> reminderSettings = {
    'wake_time': '07:30',
    'sleep_time': '23:00',
    'water_every_minutes': 120,
    'enabled': {
      for (final c in const ['routine', 'water', 'makeup', 'nutrition', 'spf', 'lip_balm', 'checkin']) c: true,
    },
  };

  /// Hatırlatıcı ayarı okuma hata döndürsün.
  bool reminderSettingsFails = false;

  /// Doluysa `PUT /me/reminder-settings` bu durum koduyla (ve `reminderSettingsPutDetail` ile) yanıtlanır.
  int? reminderSettingsPutStatus;
  String reminderSettingsPutDetail = 'Geçersiz değer.';

  /// Açılış paketi isteği hata (ör. çevrimdışı sunucu) döndürsün.
  bool snapshotFails = false;

  /// `GET/POST /privacy-preferences`: sunucudaki konum / fotoğraf işleme izinleri. [privacyFails] true ise ikisi de hata verir.
  bool privacyLocation = false;
  bool privacyPhoto = false;
  bool privacyFails = false;

  /// `POST /account/delete` durum kodu (200: hesap silindi).
  int accountDeleteStatus = 200;

  /// `POST /generate_routine` (analiz sihirbazı) hata döndürsün.
  bool generateFails = false;

  /// Günün planı isteği hata döndürsün.
  bool planFails = false;

  /// `GET /daily_tracking/today` (check-in ön doldurma) hata döndürsün.
  bool trackingTodayFails = false;

  /// Doluysa `GET /today/plan` bu tamamlanana kadar yanıt vermez (yükleniyor durumunu görmek için).
  Completer<void>? planGate;

  /// Dolu ise sohbet yanıtı bu tamamlanana kadar bekler ("Rebi düşünüyor" durumunu denetlemek için).
  Completer<void>? chatGate;

  /// Rafım (`products_out`): bitti işaretlenip yenisi alınmamış ürünler. `product_finished` / `product_restocked` kayıtlarıyla
  /// sunucudaki türetme kuralıyla güncel tutulur (aynı ad iki kez eklenmez, aldım listeden çıkarır).
  List<Map<String, dynamic>> productsOut = [];

  /// Sunucudaki bugünkü su toplamı; `water_intake` kayıtlarıyla artar.
  int waterMl = 0;

  /// `POST /devices/register` yanıtındaki `push_configured` (sunucuda FCM açık mı).
  bool pushConfigured = false;

  /// `POST /devices/register` yanıtındaki `dispatch_alive`: sunucunun push dağıtıcısı çalışıyor mu.
  bool dispatchAlive = true;

  /// Eski sunucu gibi `dispatch_alive` alanını hiç göndermesin.
  bool omitDispatchAlive = false;

  /// Cihaz kaydı uçlarına ağ yokmuş gibi davranır.
  bool devicesOffline = false;

  /// `GET /me/profile` içeriği; `PATCH` gelen alanları buna işler.
  Map<String, dynamic> profile = {
    'full_name': 'Ayşe Test',
    'skin_type': 'dry',
    'age': 29,
    'gender': 'female',
    'city': 'İstanbul',
    'updated_at': '2026-10-01T10:00:00Z',
  };

  /// `GET /weather/search` yanıtındaki şehir adayları; [placesStatus] doluysa o durum koduyla düşer.
  List<Map<String, dynamic>> placeResults = [
    {'name': 'Ankara', 'region': 'Ankara', 'country': 'Türkiye', 'lat': 39.92, 'lon': 32.85},
    {'name': 'Ankara', 'region': null, 'country': 'Türkiye', 'lat': 40.0, 'lon': 33.0},
  ];
  int? placesStatus;

  /// true: konum içeren bir `PATCH /me/profile` sonrası plan, profildeki yerden gelen gerçek havayla döner
  /// (sunucunun `weather_source: "profile"` davranışı).
  bool locationMakesWeatherLive = false;

  /// Profil yanıtlarındaki `synced` (false: kullanıcı verisi sunucuda tutulmuyor).
  bool profileSynced = true;

  /// `GET /me/profile` hata döndürsün.
  bool profileFails = false;

  /// Profil uçlarına ağ yokmuş gibi davranır (bağlantı hatası fırlatır).
  bool profileOffline = false;

  /// Doluysa `PATCH /me/profile` bu durum koduyla (ve `profilePatchDetail` ile) yanıtlanır.
  int? profilePatchStatus;
  String profilePatchDetail = 'Geçersiz değer.';

  /// `GET /me/history` içeriği.
  Map<String, dynamic> history = {
    'user_id': testUserId,
    'from_date': '2026-09-11',
    'to_date': '2026-10-10',
    'days': <dynamic>[],
    'assessments': <dynamic>[],
    'synced': true,
  };

  /// `GET /me/history` hata döndürsün.
  bool historyFails = false;

  /// `GET /me/assessment/last` yanıtı: önceki analizin cevapları (null = analiz yok).
  Map<String, dynamic>? lastAssessment;

  /// `GET /me/assessment/last` hata döndürsün.
  bool lastAssessmentFails = false;

  /// `GET /routine/active` yanıtı: yürürlükteki adımlar + kullanıcının çıkardıkları.
  List<dynamic> activeRoutine = <dynamic>[];
  List<dynamic> skippedSteps = <dynamic>[];

  /// `GET /routine/active` hata döndürsün.
  bool routineActiveFails = false;

  /// `PUT /routine/active` bu durum koduyla yanıtlanır (null = normal).
  int? routineEditStatus;

  /// Gün içi kayıt uçlarına ağ yokmuş gibi davranır (istek atılır, bağlantı hatası döner).
  bool ingestOffline = false;

  /// Doluysa gün içi kayıt bu durum koduyla yanıtlanır (ör. 500 geçici, 422 kalıcı hata).
  int? ingestStatus;

  /// Sunucuya yazılan olayların `client_event_id` değerleri (tekrar gelenler yazılmaz).
  final Set<String> storedEventIds = {};

  /// Sunucuya yazılan olaylar (tip + yük); ilerleme bunlardan hesaplanır.
  final List<Map<String, dynamic>> storedEvents = [];

  /// Sunucudaki `_aggregate_daily_events` özeti: `todayPlan['progress']` başlangıç durumudur,
  /// yazılan olaylar üstüne işlenir.
  Map<String, dynamic> get progress {
    final base = (todayPlan['progress'] as Map).cast<String, dynamic>();
    final out = <String, dynamic>{...base, 'water_ml_total': waterMl};
    final steps = <String, Set<int>>{
      'morning': {...?(((base['routine_steps'] as Map?)?['morning']) as List?)?.cast<int>()},
      'evening': {...?(((base['routine_steps'] as Map?)?['evening']) as List?)?.cast<int>()},
    };
    var nutrition = <String, dynamic>{...?(base['nutrition'] as Map?)?.cast<String, dynamic>()};
    var nutritionLogged = base['nutrition_logged'] == true;
    var spf = (base['spf_refreshes'] as num?)?.toInt() ?? 0;
    var waterSkips = (base['water_skips'] as num?)?.toInt() ?? 0;
    final makeup = <String, dynamic>{...?(base['makeup'] as Map?)?.cast<String, dynamic>()};
    final finished = <Map<String, dynamic>>[...?(base['products_finished'] as List?)?.cast<Map<String, dynamic>>()];
    for (final e in storedEvents) {
      final p = (e['payload'] as Map).cast<String, dynamic>();
      switch (e['type']) {
        case 'routine_step':
          final block = '${p['block']}';
          if (steps.containsKey(block) && p['step_order'] is num) {
            final step = (p['step_order'] as num).toInt();
            p['done'] == true ? steps[block]!.add(step) : steps[block]!.remove(step);
          }
        case 'routine_completed_block':
          if (p.containsKey('morning')) out['routine_morning_done'] = p['morning'] == true;
          if (p.containsKey('evening')) out['routine_evening_done'] = p['evening'] == true;
        case 'spf_refresh':
          spf++;
        case 'water_skipped':
          waterSkips++;
        case 'nutrition':
          nutritionLogged = true;
          nutrition = {...nutrition, ...p};
        case 'makeup':
          makeup['logged'] = true;
          if (p['used'] != null) makeup['used'] = p['used'] == true;
          if (p['removed'] == true) {
            makeup['used'] = true;
            makeup['removed'] = true;
          }
          final method = '${p['method'] ?? ''}';
          if (const {'double', 'cleanser', 'water', 'wipe', 'none'}.contains(method)) {
            makeup['removal_method'] = method;
            if (method != 'none') {
              makeup['used'] = true;
              makeup['removed'] = true;
            }
          }
        case 'product_finished':
          finished.add({'product': p['product'], 'step_order': p['step_order']});
      }
    }
    return {
      ...out,
      'routine_steps': {for (final b in steps.keys) b: (steps[b]!.toList()..sort())},
      'nutrition': nutrition,
      'nutrition_logged': nutritionLogged,
      'spf_refreshes': spf,
      'water_skips': waterSkips,
      if (makeup.isNotEmpty) 'makeup': makeup,
      'products_finished': finished,
    };
  }

  /// API tabanındaki `/api` öneki atılır (varsayılan taban canlı adres: `…/api`).
  static String pathOf(http.BaseRequest r) => r.url.path.replaceFirst(RegExp('^/api'), '');

  Map<String, dynamic> bodyOf(String path) =>
      (jsonDecode(requests.lastWhere((r) => pathOf(r) == path).body) as Map).cast<String, dynamic>();

  List<http.Request> calls(String path) => requests.where((r) => pathOf(r) == path).toList();

  // ── Mağaza (pazaryeri) ────────────────────────────────────────────────────
  bool marketplaceOpen = false;
  List<Map<String, dynamic>> shopProducts = [];
  final List<Map<String, dynamic>> shopOrders = [];

  /// Bir sonraki `POST /marketplace/checkout` bu hata koduyla (409) reddedilir.
  String? checkoutFailCode;

  static Map<String, dynamic> shopProduct(String slug, {int price = 54900, int stock = 5, String seller = 'Rebi Resmi Mağazası'}) => {
        'slug': slug,
        'name_tr': 'Ürün $slug',
        'name_en': 'Product $slug',
        'size_label': '30 ml',
        'summary_tr': 'Kısa açıklama',
        'buybox_winner': {
          'offer_id': 'offer-$slug',
          'price_minor': price,
          'currency': 'TRY',
          'merchant_name': seller,
          'available_stock': stock,
          'cargo_eligible': true,
        },
      };

  Map<String, dynamic> _shopQuote(List items) {
    final byOffer = {for (final p in shopProducts) (p['buybox_winner'] as Map)['offer_id']: p};
    var subtotal = 0;
    final lines = <Map<String, dynamic>>[];
    for (final it in items.cast<Map>()) {
      final p = byOffer[it['offer_id']]!;
      final price = (p['buybox_winner'] as Map)['price_minor'] as int;
      final qty = it['quantity'] as int;
      subtotal += price * qty;
      lines.add({'offer_id': it['offer_id'], 'slug': p['slug'], 'name_tr': p['name_tr'], 'quantity': qty, 'line_gross_minor': price * qty});
    }
    final fee = subtotal >= 75000 ? 0 : 5990;
    return {
      'sub_orders': [
        {'merchant_id': 'm1', 'branch_id': 'b1', 'merchant_name': 'Rebi Resmi Mağazası', 'seller': {'legal_name': 'A3 Biyoteknoloji A.Ş.', 'address': 'Gebze / Kocaeli', 'email': 'sosyal@rebiovil.com'}, 'items': lines, 'delivery_fee_buyer_minor': fee},
      ],
      'unavailable': [],
      'items_subtotal_minor': subtotal,
      'delivery_total_minor': fee,
      'grand_total_minor': subtotal + fee,
      'currency': 'TRY',
    };
  }

  http.Response? _shop(http.Request req, http.Response Function(Object body) ok) {
    final path = pathOf(req);
    final key = '${req.method} $path';
    if (key == 'GET /store/status') return ok({'open': marketplaceOpen, 'marketplace': marketplaceOpen});
    if (key == 'GET /marketplace/products') return ok({'products': shopProducts});
    if (key == 'POST /marketplace/quote') return ok(_shopQuote((jsonDecode(req.body) as Map)['items'] as List));
    if (key == 'POST /marketplace/checkout') {
      final body = jsonDecode(req.body) as Map;
      if (checkoutFailCode != null) {
        final code = checkoutFailCode!;
        checkoutFailCode = null;
        return http.Response.bytes(utf8.encode(jsonEncode({'detail': {'code': code, 'message': 'Stok yok'}})), 409,
            headers: {'content-type': 'application/json'});
      }
      final existing = shopOrders.where((o) => o['idempotency_key'] == body['idempotency_key']);
      if (existing.isNotEmpty) return ok({'order': existing.first});
      final q = _shopQuote(body['items'] as List);
      final id = 'order-${shopOrders.length + 1}';
      final order = <String, dynamic>{
        'id': id,
        'order_no': 'RB-TEST-${shopOrders.length + 1}',
        'idempotency_key': body['idempotency_key'],
        'return_url': body['return_url'],
        'payment_status': 'pending',
        'grand_total_minor': q['grand_total_minor'],
        'currency': 'TRY',
        'checkout_url': 'https://sandbox-cpp.iyzipay.com/?token=$id',
        'created_at': '2026-12-16T10:00:00+00:00',
        'shipping_address_snapshot': body['shipping_address'],
        'sub_orders': [
          {
            'id': 'sub-$id',
            'merchant_name': 'Rebi Resmi Mağazası',
            'status': 'pending_payment',
            'items': [
              for (final l in (q['sub_orders'] as List).first['items'] as List)
                {'id': 'it-${l['offer_id']}', 'quantity': l['quantity'], 'line_gross_minor': l['line_gross_minor'], 'product_snapshot': {'name_tr': l['name_tr']}},
            ],
          },
        ],
      };
      shopOrders.add(order);
      return ok({'order': order});
    }
    if (key == 'GET /marketplace/orders') return ok({'orders': shopOrders.reversed.toList()});
    if (req.method == 'GET' && path.startsWith('/marketplace/orders/')) {
      final id = Uri.decodeComponent(path.substring('/marketplace/orders/'.length));
      final hit = shopOrders.where((o) => o['id'] == id);
      if (hit.isEmpty) return http.Response('{"detail":"Sipariş bulunamadı."}', 404);
      return ok({'order': hit.first});
    }
    if (req.method == 'POST' && path.startsWith('/marketplace/sub-orders/') && path.endsWith('/disputes')) {
      final subId = Uri.decodeComponent(path.split('/')[3]);
      final body = jsonDecode(req.body) as Map;
      for (final o in shopOrders) {
        for (final s in (o['sub_orders'] as List).cast<Map>()) {
          if (s['id'] != subId) continue;
          s['status'] = 'dispute_opened';
          s['disputes'] = [
            {'id': 'd-$subId', 'reason': body['reason'], 'status': 'merchant_review'},
          ];
          return ok({'id': 'd-$subId', 'status': 'merchant_review'});
        }
      }
      return http.Response('{"detail":"Alt sipariş bulunamadı."}', 404);
    }
    return null;
  }

  /// Sahte ödeme sonucu: sipariş ödendi/başarısız olur.
  void settleShopOrder(String id, String status) {
    final o = shopOrders.firstWhere((o) => o['id'] == id);
    o['payment_status'] = status;
    for (final s in (o['sub_orders'] as List).cast<Map>()) {
      s['status'] = status == 'paid' ? 'paid' : 'payment_failed';
    }
  }

  MockClient get client => MockClient((req) async {
        requests.add(req);
        http.Response ok(Object body) =>
            http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});
        final shop = _shop(req, ok);
        if (shop != null) return shop;
        switch ('${req.method} ${pathOf(req)}') {
          case 'GET /me/profile':
            if (profileOffline) throw const SocketException('çevrimdışı');
            if (profileFails) return http.Response('{"detail":"hata"}', 502);
            return ok({'user_id': testUserId, ...profile, 'synced': profileSynced});
          case 'PATCH /me/profile':
            if (profileOffline) throw const SocketException('çevrimdışı');
            if (profilePatchStatus != null) {
              return http.Response.bytes(utf8.encode(jsonEncode({'detail': profilePatchDetail})), profilePatchStatus!,
                  headers: {'content-type': 'application/json'});
            }
            final patch = (jsonDecode(req.body) as Map).cast<String, dynamic>()..remove('user_id');
            profile = {...profile, ...patch};
            if (locationMakesWeatherLive && patch.containsKey('location_lat')) {
              todayPlan = {...todayPlan, 'weather_source': 'profile', 'weather': {'uv_index': 6, 'humidity': 38, 'temperature': 18}};
            }
            return ok({'user_id': testUserId, ...profile, 'synced': profileSynced, 'location_saved': patch.containsKey('location_lat')});
          case 'GET /weather/search':
            if (placesStatus != null) return http.Response('{"detail":"hata"}', placesStatus!);
            return ok({'places': placeResults});
          case 'GET /me/reminder-settings':
            if (reminderSettingsFails) return http.Response('{"detail":"hata"}', 502);
            return ok({'user_id': testUserId, 'settings': reminderSettings, 'synced': true});
          case 'PUT /me/reminder-settings':
            if (reminderSettingsPutStatus != null) {
              return http.Response.bytes(utf8.encode(jsonEncode({'detail': reminderSettingsPutDetail})),
                  reminderSettingsPutStatus!, headers: {'content-type': 'application/json'});
            }
            final put = (jsonDecode(req.body) as Map).cast<String, dynamic>()..remove('user_id');
            // Pencereler hatırlatıcı başına birleşir; null o hatırlatıcıyı varsayılana döndürür (sunucu gibi).
            final windows = {...((reminderSettings['windows'] as Map?)?.cast<String, dynamic>() ?? const {})};
            ((put['windows'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{}).forEach((id, range) {
              range == null ? windows.remove(id) : windows[id] = range;
            });
            reminderSettings = {
              ...reminderSettings,
              ...put,
              'windows': windows,
              'enabled': {
                ...(reminderSettings['enabled'] as Map).cast<String, dynamic>(),
                ...((put['enabled'] as Map?)?.cast<String, dynamic>() ?? const {}),
              },
            };
            return ok({'user_id': testUserId, 'settings': reminderSettings, 'synced': true});
          case 'GET /daily_tracking/today':
            if (trackingTodayFails) return http.Response('{"detail":"hata"}', 502);
            return ok({'user_id': testUserId, 'log_date': '2026-10-10', 'aggregated': progress, 'events': <dynamic>[]});
          case 'GET /me/history':
            if (historyFails) return http.Response('{"detail":"hata"}', 502);
            return ok(history);
          case 'GET /routine/active':
            if (routineActiveFails) return http.Response('{"detail":"hata"}', 502);
            return ok({
              'user_id': testUserId,
              'has_routine': activeRoutine.isNotEmpty,
              'routine': activeRoutine,
              'skipped_steps': skippedSteps,
              'assessment_id': 'a1',
              'created_at': '2026-11-10T06:00:00+00:00',
            });
          case 'PUT /routine/active':
            if (routineEditStatus != null) {
              return http.Response.bytes(utf8.encode(jsonEncode({'detail': 'kaydedilemedi'})), routineEditStatus!,
                  headers: {'content-type': 'application/json'});
            }
            // Sunucu gibi davranır: çıkarılanlar işaretlenir, kullanıcı adımları `source: "user"` ile eklenir.
            final edits = (jsonDecode(req.body) as Map).cast<String, dynamic>();
            final hidden = (edits['hidden'] as List? ?? const []).map((e) => '$e').toSet();
            String keyOf(Map<String, dynamic> i) => '${i['time'] ?? ''}|${i['step_order'] ?? ''}|${i['action'] ?? ''}';
            final engine = [
              for (final raw in [...activeRoutine, ...skippedSteps])
                if (raw is Map && raw['source'] != 'user')
                  () {
                    final item = raw.cast<String, dynamic>();
                    final next = {...item}..remove('skipped_by_user');
                    if (hidden.contains(keyOf(item))) next['skipped_by_user'] = true;
                    return next;
                  }(),
            ];
            final added = [
              for (final raw in (edits['added'] as List? ?? const []).whereType<Map>())
                {
                  'time': raw['time'] ?? 'Sabah',
                  'category': 'Bakım',
                  'icon': '✍️',
                  'step_order': 95,
                  'action': raw['action'] ?? '',
                  'detail': raw['detail'] ?? '',
                  'source': 'user',
                },
            ];
            activeRoutine = [...engine.where((i) => i['skipped_by_user'] != true), ...added];
            skippedSteps = [...engine.where((i) => i['skipped_by_user'] == true)];
            return ok({
              'user_id': testUserId,
              'has_routine': activeRoutine.isNotEmpty,
              'routine': activeRoutine,
              'skipped_steps': skippedSteps,
            });
          case 'GET /me/assessment/last':
            if (lastAssessmentFails) return http.Response('{"detail":"hata"}', 502);
            return ok(lastAssessment ?? {'user_id': testUserId, 'found': false, 'synced': true});
          case 'POST /devices/register':
            if (devicesOffline) throw const SocketException('çevrimdışı');
            return ok({
              'ok': true,
              'push_configured': pushConfigured,
              'synced': true,
              if (!omitDispatchAlive) 'dispatch_alive': dispatchAlive,
            });
          case 'DELETE /devices/register':
            if (devicesOffline) throw const SocketException('çevrimdışı');
            return ok({'ok': true});
          case 'GET /me/snapshot':
            if (snapshotFails) return http.Response('{"detail":"hata"}', 502);
            return ok(snapshot);
          case 'GET /today/plan':
            await planGate?.future;
            if (planFails) return http.Response('{"detail":"hata"}', 502);
            return ok({'reminder_settings': reminderSettings, ...todayPlan, 'progress': progress, 'products_out': productsOut});
          case 'GET /chat_usage':
            return ok({'kind': 'free_daily', 'remaining': 4, 'limit': 5, 'period': 'day'});
          case 'GET /chat/history':
            return ok({'messages': [], 'cursor': null});
          case 'POST /chat_general':
            await chatGate?.future;
            if (chatFailTimes > 0) {
              chatFailTimes--;
              if (chatFailOffline) throw const SocketException('çevrimdışı');
              return http.Response.bytes(utf8.encode(jsonEncode({'detail': 'hata'})), chatFailStatus,
                  headers: {'content-type': 'application/json'});
            }
            if (consentMissing) {
              return http.Response.bytes(utf8.encode(jsonEncode({'detail': 'AI işleme izni gerekli'})), 403,
                  headers: {'content-type': 'application/json'});
            }
            chatCalls++;
            if (chatCalls > quotaAfter) {
              return ok({
                'reply': 'Bugünkü ücretsiz Rebi AI mesaj hakkın doldu.',
                'chat_quota_exceeded': true,
                'usage_kind': usageKind,
                'usage_remaining': 0,
                'usage_limit': 5,
              });
            }
            return ok({
              'reply': chatReply ?? 'Niasinamid bariyeri destekler.\nGünde 1-2 kez kullanılabilir.',
              'chat_quota_exceeded': false,
              'usage_kind': usageKind,
              'usage_remaining': 3,
              'usage_limit': 5,
            });
          case 'POST /account/delete':
            if (accountDeleteStatus != 200) return http.Response('{"detail":"Hesap silinemedi (sunucu)"}', accountDeleteStatus);
            return ok({'ok': true});
          case 'GET /privacy-preferences':
            if (privacyFails) return http.Response('{"detail":"hata"}', 502);
            return ok({'location_processing_allowed': privacyLocation, 'photo_processing_allowed': privacyPhoto});
          case 'POST /privacy-preferences':
            if (privacyFails) return http.Response('{"detail":"hata"}', 502);
            final sent = (jsonDecode(req.body) as Map).cast<String, dynamic>();
            privacyLocation = sent['location_processing_allowed'] == true;
            privacyPhoto = sent['photo_processing_allowed'] == true;
            return ok({'location_processing_allowed': privacyLocation, 'photo_processing_allowed': privacyPhoto});
          case 'POST /generate_routine':
            if (generateFails) return http.Response('{"detail":"hata"}', 502);
            return ok(routineFixture);
          case 'GET /daily_checkin/status':
            return ok(checkinStatus);
          case 'POST /daily_checkin':
            return ok({
              'risk_level': 'orta',
              'adaptation_type': 'major',
              'ai_note': 'Bugün bariyeri dinlendir.',
              'changes': [
                {'item': 'BHA tonik', 'old': 'Haftada 2', 'new': 'Ara ver', 'reason': 'İrritasyon bildirdin.'},
              ],
              'today_routine': routineFixture['routine'],
            });
          case 'POST /daily_tracking/ingest':
            if (ingestOffline) throw const SocketException('çevrimdışı');
            if (ingestStatus != null) return http.Response('{"detail":"hata"}', ingestStatus!);
            final sent = (jsonDecode(req.body) as Map).cast<String, dynamic>();
            // Sunucu aynı client_event_id'yi ikinci kez yazmaz (docs/MOBIL-API.md).
            final fresh = storedEventIds.add('${sent['client_event_id']}');
            if (fresh) {
              final payload = (sent['payload'] as Map).cast<String, dynamic>();
              if (sent['type'] == 'water_intake') waterMl = math.max(0, waterMl + (payload['ml'] as num).toInt());
              storedEvents.add({'type': sent['type'], 'payload': payload});
              final shelfName = '${payload['product'] ?? ''}'.trim();
              String key(String n) => n.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
              if (sent['type'] == 'product_finished' && shelfName.isNotEmpty && !productsOut.any((p) => key('${p['product']}') == key(shelfName))) {
                productsOut = [
                  {'product': shelfName, 'step_order': payload['step_order'], 'finished_at': '2026-10-10T10:00:00+00:00', 'log_date': '2026-10-10', 'days_out': 0},
                  ...productsOut,
                ];
              } else if (sent['type'] == 'product_restocked') {
                productsOut = [for (final p in productsOut) if (key('${p['product']}') != key(shelfName)) p];
              }
            }
            return ok({'ok': true, 'log_date': '2026-10-10', 'aggregated': progress});
          case 'GET /legal-consent/status':
            if (consentStatusFails != null) return http.Response('Internal Server Error', consentStatusFails!);
            return ok({
              'accepted': consentRecordedOnServer,
              'document_version': 'v2',
              'accepted_at': consentRecordedOnServer ? '2026-10-01T09:00:00Z' : null,
              'ai_processing_accepted': consentRecordedOnServer,
              'location_processing_accepted': false,
              'photo_processing_accepted': false,
            });
          case 'POST /legal-consent/accept':
            consentMissing = false;
            return ok({'ok': true, 'accepted_at': '2026-10-10T10:00:00Z'});
        }
        return http.Response('{"detail":"yok"}', 404);
      });
}

/// Birim testlerinde (widget çizmeden) çeviri sözlüklerini yükler.
void loadTestI18n([String lang = 'tr']) {
  Map<String, Map<String, dynamic>> read(String dir, String name, List<String> langs) =>
      {for (final l in langs) l: _json('assets/$dir/$l/$name.json')};
  I18n.instance.debugLoad(
    common: read('locales', 'common', ['tr', 'en']),
    analyzeWizard: read('locales', 'analyzeWizard', ['tr', 'en']),
    mobile: read('mobile_locales', 'mobile', ['tr', 'en']),
    lang: lang,
  );
}

/// Tek bir bileşeni (Supabase gerektiren tam ekran olmadan) kullanıcı oturumu, çeviriler ve
/// sahte sunucuyla çizer.
Future<FakeBackend> pumpStandalone(
  WidgetTester tester,
  Widget Function(RebiTheme theme) build, {
  FakeBackend? backend,
  String lang = 'tr',
  Size size = const Size(390, 844),
  Map<String, Object> prefs = const {},
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'rebi-lang': lang, ...prefs});
  await tester.runAsync(() async {
    await LocalStore.init();
    await initializeDateFormatting();
  });
  loadTestI18n(lang);
  final fb = backend ?? FakeBackend();
  apiHttpClient = fb.client;
  final auth = AuthController()..debugSetUser(fakeUser());
  addTearDown(auth.dispose);
  final theme = ThemeController(auth);
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<I18n>.value(value: I18n.instance),
      ChangeNotifierProvider<AuthController>.value(value: auth),
      ChangeNotifierProvider<ThemeController>.value(value: theme),
    ],
    child: MaterialApp(
      locale: Locale(lang),
      supportedLocales: [for (final l in supportedLangs) Locale(l)],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: SingleChildScrollView(child: build(theme.theme))),
    ),
  ));
  await settle(tester);
  return fb;
}

User fakeUser({Map<String, dynamic> appMetadata = const {}, String id = testUserId}) => User(
      id: id,
      appMetadata: appMetadata,
      userMetadata: const {'full_name': 'Ayşe Test'},
      aud: 'authenticated',
      createdAt: '2026-09-01T10:00:00Z',
      email: 'test@rebi.app',
    );

class Harness {
  Harness(this.auth, this.theme, this.router, this.backend, this.sync, this.outbox, this.notifications, this.notifier);

  final AuthController auth;
  final ThemeController theme;
  final GoRouter router;
  final FakeBackend backend;
  final HomeSyncController sync;
  final OutboxSyncController outbox;
  final NotificationsController notifications;
  final FakeReminderNotifier notifier;
}

/// Uygulamanın gerçek yönlendirme + kabuk + ekranlarını telefon boyutunda (390×844) kurar.
Future<Harness> pumpApp(
  WidgetTester tester, {
  required String location,
  Object? extra,
  bool loggedIn = true,
  User? user,
  Map<String, Object> prefs = const {},
  bool acknowledgeAi = true,
  String lang = 'tr',
  FakeBackend? backend,
  FakeReminderNotifier? notifier,
  PushClient? push,
  Size size = const Size(390, 844),

  /// true: Inter yazı tipi isteğe bağlı (görsel testler `loadBrandFonts` ile gerçek yazı tiplerini yükler).
  bool realFonts = false,

  /// Giriş/kayıt çağrılarını Supabase'siz yanıtlayan sahte denetleyici (`AuthController`'ı genişletir).
  AuthController? authController,
  StoreController? storeController,

  /// false: ilk kare çizilir çizilmez döner (açılış sekansının ilk karesi gibi, zamanla değişen ilk anları denetlemek için).
  bool settleAfter = true,
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  resetConsentRecovery();
  EventOutbox.instance.debugReset();
  SharedPreferences.setMockInitialValues({
    // Yapay zekâ ile veri paylaşım izni: test kullanıcısı, özel kullanıcı ve demo için önceden verilmiş sayılır.
    if (acknowledgeAi) ...{
      aiSharingKey(testUserId): '1',
      aiSharingKey(demoUserId): '1',
      if (user != null) aiSharingKey(user.id): '1',
    },
    'rebi-lang': lang,
    ...prefs,
  });
  final fb = backend ?? FakeBackend();
  apiHttpClient = fb.client;
  await tester.runAsync(() async {
    await LocalStore.init();
    await initializeDateFormatting();
    Map<String, Map<String, dynamic>> ns(String name) => {
          for (final l in supportedLangs) l: _json('assets/locales/$l/$name.json'),
        };
    I18n.instance.debugLoad(
      common: ns('common'),
      analyzeWizard: ns('analyzeWizard'),
      severityTests: ns('severityTests'),
      mobile: {
        for (final l in const ['tr', 'en']) l: _json('assets/mobile_locales/$l/mobile.json'),
      },
      lang: lang,
    );
  });

  final auth = authController ?? AuthController();
  if (loggedIn) auth.debugSetUser(user ?? fakeUser());
  final theme = ThemeController(auth);
  final sync = HomeSyncController(auth);
  addTearDown(sync.dispose);
  final outbox = OutboxSyncController(auth, retryDelays: const []);
  addTearDown(outbox.dispose);
  // Varsayılan: bildirimler bu platformda desteklenmiyor (öneri kartı çıkmaz); ilgili testler destekli sahte verir.
  final fakeNotifier = notifier ?? FakeReminderNotifier(supported: false);
  final notifications = NotificationsController(
    auth,
    notifier: fakeNotifier,
    push: push ?? const NoPushClient(),
    platform: () => 'android',
  );
  addTearDown(notifications.dispose);
  final router = buildRouter(auth);
  final store = storeController ?? StoreController(auth);
  addTearDown(store.dispose);

  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<I18n>.value(value: I18n.instance),
      ChangeNotifierProvider<AuthController>.value(value: auth),
      ChangeNotifierProvider<ThemeController>.value(value: theme),
      ChangeNotifierProvider<HomeSyncController>.value(value: sync),
      ChangeNotifierProvider<OutboxSyncController>.value(value: outbox),
      ChangeNotifierProvider<NotificationsController>.value(value: notifications),
      ChangeNotifierProvider<StoreController>.value(value: store),
    ],
    child: Consumer<I18n>(
      builder: (context, i18n, _) => MaterialApp.router(
        debugShowCheckedModeBanner: false,
        routerConfig: router,
        locale: Locale(i18n.lang),
        supportedLocales: [for (final l in supportedLangs) Locale(l)],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildRebiTheme(Tw.dark ? Brightness.dark : Brightness.light, fonts: realFonts),
      ),
    ),
  ));
  router.go(location, extra: extra);
  if (settleAfter) await settle(tester);
  return Harness(auth, theme, router, fb, sync, outbox, notifications, fakeNotifier);
}

/// Sonsuz animasyonlar (landing) yüzünden `pumpAndSettle` yerine sabit kare ilerletir.
Future<void> settle(WidgetTester tester, [int frames = 12]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  // Ağ yanıtları gerçek zamanlı Future; kısa bekleyip tekrar çiz.
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Kaydırılabilir alanda bir metni görünür kılıp dokunur.
/// Testin süresince Plus'a geçmenin bir yolu varmış gibi davranır (varsayılan: v1 mağaza sürümü, yol yok).
void withPlusPurchasable() {
  plusPurchasableOverride = true;
  addTearDown(() => plusPurchasableOverride = null);
}

Future<void> tapText(WidgetTester tester, String text, {bool exact = true}) async {
  final f = exact ? find.text(text) : find.textContaining(text);
  expect(f, findsWidgets, reason: '"$text" bulunamadı');
  await tester.ensureVisible(f.first);
  await tester.pump();
  await tester.tap(f.first, warnIfMissed: false);
  await settle(tester, 4);
}

String tr(String key, [Map<String, Object?> vars = const {}]) => I18n.instance.t(key, vars);

Map<String, dynamic> pack(String path) {
  final v = Pack(I18n.instance.analyzeWizardPack).raw(path);
  return v is Map ? v.cast<String, dynamic>() : {};
}

String packS(String path) => Pack(I18n.instance.analyzeWizardPack).s(path);

List<Map> severityQuestions(String concern) =>
    ((I18n.instance.severityTestsPack[concern] as Map)['questions'] as List).cast<Map>();

/// Bulucuyu görünür kılıp dokunur (kaydırılabilir formlarda ekran dışı dokunuşları önler).
Future<void> tapFinder(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester, 3);
}
