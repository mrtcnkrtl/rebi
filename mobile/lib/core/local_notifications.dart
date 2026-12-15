import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import 'i18n.dart';
import 'local_store.dart';
import 'makeup_follow_up.dart';
import 'notification_actions.dart';
import 'notification_snooze.dart';
import 'notification_ports.dart';
import 'notification_sound.dart';
import 'push_reminder.dart';
import 'reminder_schedule.dart';
import 'silence_budget.dart';

const _channelId = reminderChannelId;

/// Test bildirimi: gerçek hatırlatıcı kimlikleriyle (1..56) çakışmaz.
const _testNotificationId = 9001;

/// Uygulama kapalıyken kurulan "30 dk sonra" bildirimleri (hatırlatıcı başına bir tane). Uygulama açılınca liste baştan
/// kurulur ve erteleme normal kimlikle yeniden yer alır.
int _snoozeNotificationId(String reminderId) => 9100 + (_actionReminderIds.indexOf(reminderId) + 1);

/// Uygulama kapalıyken "Makyaj yaptım" denince kurulan temizleme bildirimleri (gün başına birkaç an). Uygulama açılınca
/// liste baştan kurulur ve temizleme hatırlatması normal kimlikle yer alır.
const _makeupFollowUpBaseId = 9200;

/// Bildirimdeki eylem düğmeleri olan hatırlatıcılar (iOS'ta kategori olarak baştan tanıtılır).
const _actionReminderIds = [
  'routine_morning',
  'routine_evening',
  'makeup_log',
  'makeup_removal',
  'water_intake',
  'spf_refresh',
  'nutrition_log',
];

String _iosCategory(String reminderId) => 'rebi_$reminderId';

/// Uygulama kapalıyken (ya da arka planda) bildirimdeki düğmeye dokunulunca çalışır. Ayrı bir
/// izolatta çalıştığı için oturum yoktur: olay gönderilmez, yalnızca cihazdaki kuyruğa yazılır ve
/// uygulama bir sonraki açılışta gönderir.
@pragma('vm:entry-point')
Future<void> rebiNotificationBackground(NotificationResponse response) async {
  final actionId = response.actionId;
  if (actionId == null || actionId.isEmpty) return;
  final payload = NotificationPayload.decode(response.payload);
  if (payload == null) return;
  try {
    DartPluginRegistrant.ensureInitialized();
    await LocalStore.init();
    final tap = NotificationActionTap(reminderId: payload.reminderId, actionId: actionId, userId: payload.userId);
    final action = resolveNotificationAction(tap.reminderId, actionId);
    if (action?.snoozeMinutes case final minutes?) {
      await _snoozeInBackground(payload, minutes);
      return;
    }
    await queueNotificationAction(tap);
    if (action != null && actionClosesReminder(action)) await SnoozeStore.remove(payload.userId, payload.reminderId);
    if (isMakeupUsedAction(payload.reminderId, action)) await _scheduleMakeupFollowUp(payload);
    // Hedef doldu mu (su) ya da günlük sınıra ulaşıldı mı (güneş kremi)? O günün kalan bildirimleri gelmesin.
    final silenced = await silenceAfterAction(tap, day: payload.day);
    if (silenced.isNotEmpty) await _cancelPending(userId: payload.userId, day: payload.day, reminderIds: silenced);
  } catch (e) {
    debugPrint('Bildirim düğmesi kuyruğa alınamadı: $e');
  }
}

/// "30 dk sonra": ertelemeyi diske yazar (uygulama açılınca listeye geri eklenir) ve bildirimi hemen kurar. Eski sürümün
/// bildiriminde metin yoksa yalnızca yazılır; uygulama bir sonraki açılışta kurar.
Future<void> _snoozeInBackground(NotificationPayload payload, int minutes) async {
  if (payload.userId.isEmpty || payload.reminderId.isEmpty) return;
  final at = DateTime.now().add(Duration(minutes: minutes));
  await SnoozeStore.add(NotificationSnooze(
    userId: payload.userId,
    reminderId: payload.reminderId,
    day: payload.day,
    at: at,
    title: payload.title,
    body: payload.body,
    actions: payload.actions,
  ));
  if (payload.title.isEmpty || !Platform.isAndroid) return;
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(
    settings: const InitializationSettings(android: AndroidInitializationSettings('@drawable/ic_stat_rebi')),
    onDidReceiveBackgroundNotificationResponse: rebiNotificationBackground,
  );
  await plugin.zonedSchedule(
    id: _snoozeNotificationId(payload.reminderId),
    scheduledDate: tz.TZDateTime.from(at, tz.UTC),
    notificationDetails: _notificationDetails(body: payload.body, reminderId: payload.reminderId, actions: payload.actions),
    androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
    title: payload.title,
    body: payload.body,
    payload: payload.encode(),
  );
}

/// "Makyaj yaptım": o günün akşam temizleme bildirimini diskteki hazır metinle kurar (plan bu gün için kurulmadıysa
/// ya da makyaj hatırlatmaları kapalıysa bir şey yapmaz; uygulama açılınca plan kurar).
Future<void> _scheduleMakeupFollowUp(NotificationPayload payload) async {
  if (!Platform.isAndroid || payload.userId.isEmpty || payload.day.isEmpty) return;
  await LocalStore.instance.reload();
  final followUp = MakeupFollowUpStore.read(userId: payload.userId, day: payload.day);
  if (followUp == null) return;
  final items = followUp.notifications(userId: payload.userId, now: DateTime.now());
  if (items.isEmpty) return;
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(
    settings: const InitializationSettings(android: AndroidInitializationSettings('@drawable/ic_stat_rebi')),
    onDidReceiveBackgroundNotificationResponse: rebiNotificationBackground,
  );
  for (var i = 0; i < items.length; i++) {
    final n = items[i];
    await plugin.zonedSchedule(
      id: _makeupFollowUpBaseId + i,
      scheduledDate: tz.TZDateTime.from(n.at, tz.UTC),
      notificationDetails: _notificationDetails(body: n.body, reminderId: n.reminderId, actions: n.actions),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      title: n.title,
      body: n.body,
      payload: n.payload.encode(),
    );
  }
}

/// Bekleyen bildirimlerden, verilen kullanıcının o günkü [reminderIds] hatırlatıcılarına ait olanları iptal eder.
Future<void> _cancelPending({required String userId, required String day, required Set<String> reminderIds}) async {
  try {
    final plugin = FlutterLocalNotificationsPlugin();
    for (final pending in await plugin.pendingNotificationRequests()) {
      final payload = NotificationPayload.decode(pending.payload);
      if (payload == null || payload.userId != userId || payload.day != day) continue;
      if (reminderIds.contains(payload.reminderId)) await plugin.cancel(id: pending.id);
    }
  } catch (e) {
    debugPrint('Kalan bildirimler susturulamadı: $e');
  }
}

NotificationDetails _notificationDetails({
  required String body,
  required String reminderId,
  required List<NotificationActionSpec> actions,
}) {
  final i18n = I18n.instance;
  return NotificationDetails(
    android: AndroidNotificationDetails(
      _channelId,
      i18n.t('mobileNotifications.channelName'),
      channelDescription: i18n.t('mobileNotifications.channelDescription'),
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      // Android 8+ sesi kanaldan alır; 8 öncesi için bildirimde de aynı ses verilir.
      playSound: true,
      sound: const RawResourceAndroidNotificationSound(reminderSoundResource),
      styleInformation: BigTextStyleInformation(body),
      actions: [
        for (final a in actions)
          AndroidNotificationAction(a.id, a.label, showsUserInterface: false, cancelNotification: true),
      ],
    ),
    iOS: DarwinNotificationDetails(
      presentAlert: true,
      presentBanner: true,
      presentSound: true,
      sound: reminderSoundFile,
      categoryIdentifier: actions.isEmpty ? null : _iosCategory(reminderId),
    ),
  );
}

/// Sunucudan gelen yalnızca-veri hatırlatıcısını ([PushReminder]) yerel hatırlatıcılarla aynı kanal, düğme
/// ve yükle hemen gösterir. FCM arka plan izolatından çağrılınca eklenti o izolatta henüz kurulmamıştır
/// ([initialize]); ana izolatta [LocalNotificationsNotifier.create] kurduğu için yeniden kurulmaz
/// (yoksa uygulama içi dokunuş dinleyicisi silinir). Kanal ilk açılışta oluşturulmuştur.
Future<void> showPushReminder(PushReminder reminder, {bool initialize = false}) async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    final plugin = FlutterLocalNotificationsPlugin();
    if (initialize) {
      await plugin.initialize(
        settings: const InitializationSettings(android: AndroidInitializationSettings('@drawable/ic_stat_rebi')),
        onDidReceiveBackgroundNotificationResponse: rebiNotificationBackground,
      );
    }
    await plugin.show(
      id: reminder.id,
      title: reminder.title,
      body: reminder.body,
      notificationDetails: _notificationDetails(
        body: reminder.body,
        reminderId: reminder.reminderId,
        actions: reminder.actions,
      ),
      payload: reminder.payload.encode(),
    );
  } catch (e) {
    debugPrint('Sunucu hatırlatıcısı gösterilemedi (${reminder.reminderId}): $e');
  }
}

/// `flutter_local_notifications` ile telefona kurulan hatırlatıcılar.
///
/// Her bildirim tek seferliktir ve mutlak bir andır (`TZDateTime.from(at, tz.UTC)`); bu yüzden
/// saat dilimi veritabanına ya da yaz saati hesabına gerek yoktur. Plan her değiştiğinde liste
/// baştan kurulur. Tam saatli alarm izni istenmez: bildirim birkaç dakika kayabilir.
///
/// Bildirimlerin altında hızlı eylem düğmeleri vardır. Android'de düğme uygulamayı açmadan çalışır;
/// iOS'ta uygulama açılır (arka plan izolatı için ek yerel kurulum gerekir).
class LocalNotificationsNotifier implements ReminderNotifier {
  LocalNotificationsNotifier._(this._plugin);

  final FlutterLocalNotificationsPlugin _plugin;
  final StreamController<String> _taps = StreamController<String>.broadcast();
  final StreamController<NotificationActionTap> _actions = StreamController<NotificationActionTap>.broadcast();

  /// Eklentiyi hazırlar. Desteklenmeyen platformda (web, masaüstü) ya da hata olursa
  /// [UnsupportedNotifier] döner; uygulama bildirimsiz çalışmaya devam eder.
  static Future<ReminderNotifier> create() async {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return const UnsupportedNotifier();
    try {
      final plugin = FlutterLocalNotificationsPlugin();
      final notifier = LocalNotificationsNotifier._(plugin);
      await plugin.initialize(
        settings: InitializationSettings(
          android: const AndroidInitializationSettings('@drawable/ic_stat_rebi'),
          // İzin kullanıcı "bildirimleri aç" deyince istenir, uygulama açılırken değil.
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
            notificationCategories: _iosCategories(),
          ),
        ),
        onDidReceiveNotificationResponse: notifier._onResponse,
        onDidReceiveBackgroundNotificationResponse: rebiNotificationBackground,
      );
      await notifier._createChannel();
      return notifier;
    } catch (e) {
      debugPrint('Yerel bildirimler başlatılamadı: $e');
      return const UnsupportedNotifier();
    }
  }

  /// iOS eylem düğmeleri kategori olarak baştan tanıtılır; etiketler başlangıçtaki dilde yazılır.
  static List<DarwinNotificationCategory> _iosCategories() {
    final i18n = I18n.instance;
    return [
      for (final id in _actionReminderIds)
        DarwinNotificationCategory(
          _iosCategory(id),
          actions: [
            for (final a in notificationQuickActions(id))
              DarwinNotificationAction.plain(
                notificationActionId(id, a),
                i18n.t('mobileToday.actions.${a.labelKey}'),
                // iOS arka plan izolatı kurulmadığı için düğme uygulamayı açar.
                options: {DarwinNotificationActionOption.foreground},
              ),
          ],
        ),
    ];
  }

  /// Uygulama çalışırken bildirime ya da düğmesine dokunuldu.
  void _onResponse(NotificationResponse response) {
    final payload = NotificationPayload.decode(response.payload);
    if (payload == null) return;
    final actionId = response.actionId;
    if (actionId != null && actionId.isNotEmpty) {
      _actions.add(NotificationActionTap(reminderId: payload.reminderId, actionId: actionId, userId: payload.userId));
    } else {
      _taps.add(payload.route);
    }
  }

  /// Android'de kanal bir kez oluşur; sunucu bildirimi yerel bildirimden önce gelirse de bu kanalı kullanır. Kanalın sesi
  /// oluştuktan sonra değiştirilemez: ses değişince kanal kimliği sürümlenir ([reminderChannelId]) ve eski (sessiz/varsayılan sesli)
  /// kanal silinir (kullanıcının eski kanalda yaptığı sistem ayarı, ör. sesi kapatmak, yeni kanala taşınmaz).
  Future<void> _createChannel() async {
    final i18n = I18n.instance;
    for (final old in legacyReminderChannelIds) {
      try {
        await _android?.deleteNotificationChannel(channelId: old);
      } catch (_) {
        /* kanal yoktu */
      }
    }
    await _android?.createNotificationChannel(AndroidNotificationChannel(
      _channelId,
      i18n.t('mobileNotifications.channelName'),
      description: i18n.t('mobileNotifications.channelDescription'),
      importance: Importance.defaultImportance,
      playSound: true,
      sound: const RawResourceAndroidNotificationSound(reminderSoundResource),
    ));
  }

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  IOSFlutterLocalNotificationsPlugin? get _ios =>
      _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();

  @override
  bool get supported => true;

  @override
  Future<bool> hasPermission() async {
    try {
      if (Platform.isAndroid) return await _android?.areNotificationsEnabled() ?? false;
      final options = await _ios?.checkPermissions();
      return options?.isEnabled ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      if (Platform.isAndroid) return await _android?.requestNotificationsPermission() ?? false;
      return await _ios?.requestPermissions(alert: true, sound: true) ?? false;
    } catch (_) {
      return false;
    }
  }

  NotificationDetails _details(PlannedNotification n) =>
      _notificationDetails(body: n.body, reminderId: n.reminderId, actions: n.actions);

  @override
  Future<void> replaceAll(List<PlannedNotification> items) async {
    await _plugin.cancelAll();
    var failed = 0;
    for (final n in items) {
      // Biri kurulamazsa (ör. geçersiz kanal) geri kalanı yine kurulur; hata sonda bildirilir.
      try {
        await _plugin.zonedSchedule(
          id: n.id,
          scheduledDate: tz.TZDateTime.from(n.at, tz.UTC),
          notificationDetails: _details(n),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          title: n.title,
          body: n.body,
          payload: n.payload.encode(),
        );
      } catch (e) {
        failed++;
        debugPrint('Bildirim kurulamadı (${n.reminderId} ${n.at}): $e');
      }
    }
    if (failed > 0) throw ScheduleIncomplete(failed, items.length);
  }

  @override
  Future<bool> scheduleTest({required String title, required String body, Duration delay = const Duration(minutes: 1)}) async {
    try {
      final test = PlannedNotification(
        id: _testNotificationId,
        at: DateTime.now().add(delay),
        title: title,
        body: body,
        reminderId: 'test',
        route: '/dashboard',
      );
      await _plugin.zonedSchedule(
        id: test.id,
        scheduledDate: tz.TZDateTime.from(test.at, tz.UTC),
        notificationDetails: _details(test),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: title,
        body: body,
        payload: test.payload.encode(),
      );
      return true;
    } catch (e) {
      debugPrint('Test bildirimi kurulamadı: $e');
      return false;
    }
  }

  @override
  Future<void> cancelAll() => _plugin.cancelAll();

  @override
  Future<String?> launchRoute() async {
    try {
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp ?? false) {
        // Düğmeye dokunarak (iOS) açıldıysa ekran açılmaz; yalnızca gövdeye dokunulunca.
        final response = details?.notificationResponse;
        if (response?.actionId != null && response!.actionId!.isNotEmpty) return null;
        return NotificationPayload.decode(response?.payload)?.route;
      }
    } catch (_) {
      /* başlatma bilgisi okunamadı: normal açılış */
    }
    return null;
  }

  @override
  Stream<String> get taps => _taps.stream;

  @override
  Stream<NotificationActionTap> get actions => _actions.stream;
}
