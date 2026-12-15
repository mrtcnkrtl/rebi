import 'package:flutter_test/flutter_test.dart';
import 'package:rebi/core/local_store.dart';
import 'package:rebi/core/makeup_follow_up.dart';
import 'package:rebi/core/notification_actions.dart';
import 'package:rebi/core/reminder_settings.dart';
import 'package:rebi/core/today_plan.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Uygulama kapalıyken bildirimden "Makyaj yaptım" denince akşam temizleme hatırlatmasının kurulabilmesi için
/// diske önceden yazılan hazır bildirimler.
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await LocalStore.init();
  });

  final now = DateTime(2026, 10, 10, 15, 30);
  const actions = [NotificationActionSpec('makeup_removal:removed', 'Temizledim')];

  List<MakeupFollowUp> plan(ReminderSettings s) => planMakeupFollowUps(
        now: now,
        settings: s,
        title: 'Makyajını temizledin mi?',
        body: 'Yatmadan önce.',
        actions: actions,
      );

  test('bugün ve sonraki 2 gün için uyku saatinden 2 saat önceye kurulur', () {
    final items = plan(const ReminderSettings(sleepTime: '23:00'));
    expect([for (final f in items) f.day], ['2026-10-10', '2026-10-11', '2026-10-12']);
    expect(items.first.times, [DateTime(2026, 10, 10, 21)]);
    expect(items.last.times, [DateTime(2026, 10, 12, 21)]);
    expect(items.first.actions.single.id, 'makeup_removal:removed');
  });

  test('makyaj hatırlatmaları kapalıysa hiçbir şey hazırlanmaz', () {
    expect(plan(const ReminderSettings(enabled: {'makeup': false})), isEmpty);
  });

  test('yalnızca o kullanıcının o günü okunur; geçmiş saatler kurulmaz', () async {
    await MakeupFollowUpStore.save('u1', plan(const ReminderSettings()));

    expect(MakeupFollowUpStore.read(userId: 'u2', day: '2026-10-10'), isNull, reason: 'başka hesap');
    expect(MakeupFollowUpStore.read(userId: 'u1', day: '2026-10-20'), isNull, reason: 'kurulmamış gün');

    final today = MakeupFollowUpStore.read(userId: 'u1', day: '2026-10-10')!;
    final evening = today.notifications(userId: 'u1', now: now);
    expect(evening, hasLength(1));
    expect(evening.single.reminderId, 'makeup_removal');
    expect(evening.single.payload.day, '2026-10-10');
    expect(evening.single.payload.userId, 'u1');
    expect(evening.single.title, 'Makyajını temizledin mi?');
    expect(evening.single.actions, hasLength(1));

    expect(today.notifications(userId: 'u1', now: DateTime(2026, 10, 10, 22)), isEmpty, reason: 'saat geçti');
  });

  test('yalnızca "Makyaj yaptım" cevabı temizleme hatırlatmasını tetikler', () {
    ReminderAction? action(String id, String label) => resolveNotificationAction(id, '$id:$label');
    expect(isMakeupUsedAction('makeup_log', action('makeup_log', 'yes')), isTrue);
    expect(isMakeupUsedAction('makeup_log', action('makeup_log', 'no')), isFalse);
    expect(isMakeupUsedAction('makeup_removal', action('makeup_removal', 'removed')), isFalse);
    expect(isMakeupUsedAction('makeup_log', null), isFalse);
  });
}
