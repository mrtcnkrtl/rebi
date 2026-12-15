import 'local_store.dart';
import 'notification_actions.dart';
import 'reminder_schedule.dart';
import 'reminder_settings.dart';
import 'today_plan.dart';

const _storeKey = 'rebi_makeup_follow_ups';

/// Bir gün için hazır bekleyen "makyajını temizledin mi?" bildirimi.
///
/// Uygulama **kapalıyken** bildirimdeki "Makyaj yaptım" düğmesine basılınca arka plan izolatında ne plan ne çeviri
/// vardır; akşamki temizleme hatırlatması yine de kurulmalı. Bu yüzden plan her kurulduğunda o günün ve sonraki
/// günlerin temizleme bildirimi (saatleri, metni, düğmeleri) önceden diske yazılır; düğme basılınca oradan kurulur.
/// Uygulama açılınca liste zaten baştan kurulur (bekleyen "makyaj yaptım" kaydı plana işlendiği için temizleme
/// hatırlatması orada da yer alır).
class MakeupFollowUp {
  const MakeupFollowUp({
    required this.day,
    required this.times,
    required this.title,
    required this.body,
    this.actions = const [],
  });

  /// Yerel gün (`2026-10-10`).
  final String day;

  /// Gönderim anları (yerel duvar saati), sessiz saatler düşülmüş.
  final List<DateTime> times;
  final String title;
  final String body;
  final List<NotificationActionSpec> actions;

  Map<String, Object?> toJson() => {
        'day': day,
        'times': [for (final t in times) t.millisecondsSinceEpoch],
        'title': title,
        'body': body,
        'actions': [for (final a in actions) {'id': a.id, 'label': a.label}],
      };

  static MakeupFollowUp? fromJson(Object? j) {
    if (j is! Map) return null;
    final day = '${j['day'] ?? ''}';
    final title = '${j['title'] ?? ''}';
    final times = j['times'];
    if (day.isEmpty || title.isEmpty || times is! List) return null;
    return MakeupFollowUp(
      day: day,
      times: [for (final t in times) if (t is num) DateTime.fromMillisecondsSinceEpoch(t.toInt())],
      title: title,
      body: '${j['body'] ?? ''}',
      actions: [
        for (final a in (j['actions'] is List ? j['actions'] as List : const []))
          if (a is Map && '${a['id'] ?? ''}'.isNotEmpty && '${a['label'] ?? ''}'.isNotEmpty)
            NotificationActionSpec('${a['id']}', '${a['label']}'),
      ],
    );
  }

  /// Bu günün temizleme bildirimleri, [now]dan sonrakiler ([userId] için, [route]la).
  List<PlannedNotification> notifications({required String userId, required DateTime now}) => [
        for (final at in times)
          if (at.isAfter(now))
            PlannedNotification(
              id: 0,
              at: at,
              title: title,
              body: body,
              reminderId: 'makeup_removal',
              route: routeForReminder('makeup_removal'),
              userId: userId,
              actions: actions,
            ),
      ];
}

/// Bugün ve sonraki [futureDays] gün için hazır temizleme bildirimleri. Makyaj kategorisi kapalıysa boş.
List<MakeupFollowUp> planMakeupFollowUps({
  required DateTime now,
  required ReminderSettings settings,
  required String title,
  required String body,
  List<NotificationActionSpec> actions = const [],
  int futureDays = scheduleFutureDays,
}) {
  if (!settings.isEnabled('makeup')) return const [];
  final window = reminderWindow('makeup_removal', settings);
  if (window == null) return const [];
  final reminder = Reminder(id: 'makeup_removal', title: '', body: '', start: window.start, end: window.end);
  final minutes = reminderSlots(reminder, quiet: settings.quiet);
  if (minutes.isEmpty) return const [];
  final out = <MakeupFollowUp>[];
  for (var i = 0; i <= futureDays; i++) {
    final d = DateTime(now.year, now.month, now.day + i);
    out.add(MakeupFollowUp(
      day: localDayKey(d),
      times: [for (final m in minutes) DateTime(d.year, d.month, d.day, m ~/ 60, m % 60)],
      title: title,
      body: body,
      actions: actions,
    ));
  }
  return out;
}

/// "Makyaj yaptım" cevabı mı? (Bildirim düğmesi `makeup_log` → `makeup {used: true}`.)
bool isMakeupUsedAction(String reminderId, ReminderAction? action) =>
    reminderId == 'makeup_log' && action?.type == 'makeup' && action?.payload['used'] == true;

/// Hazır temizleme bildirimleri: kullanıcı başına tek kayıt (hesap değişince eskisi geçersiz).
class MakeupFollowUpStore {
  MakeupFollowUpStore._();

  static Future<void> save(String userId, List<MakeupFollowUp> items) => LocalStore.instance.setJson(_storeKey, {
        'user_id': userId,
        'items': [for (final f in items) f.toJson()],
      });

  /// [userId]nin [day] günü için hazır bildirim; yoksa (başka hesap, kurulmamış gün, kategori kapalı) null.
  static MakeupFollowUp? read({required String userId, required String day}) {
    final j = LocalStore.instance.getJson(_storeKey);
    if (j is! Map || j['user_id'] != userId || userId.isEmpty) return null;
    final items = j['items'];
    if (items is! List) return null;
    for (final raw in items) {
      final f = MakeupFollowUp.fromJson(raw);
      if (f != null && f.day == day) return f;
    }
    return null;
  }
}
