import '../reminder_settings.dart';
import 'journey_progress.dart';
import 'story_model.dart';

/// Rebi'nin bildirim türleri (metin: `mobileJourney.nudge.<kind>.{title,body}`).
abstract final class NudgeKind {
  /// Seri ≥ 2 ve bugün henüz bölüm/görev yok: akşam, kısa bir bölümle sürdürmeye davet.
  static const keepStreak = 'keepStreak';

  /// Seri sürüyor ama bölüm kalmadı; açık elle görev var.
  static const keepStreakQuest = 'keepStreakQuest';

  /// Dün bölüm yapıldı, seri henüz 1: sıradaki bölüm hazır.
  static const nextChapter = 'nextChapter';

  /// Bir süredir ara verildi (3. ve 7. gün, bir kez): suçlamasız "kaldığın yerde".
  static const comeback = 'comeback';
}

/// Rebi'nin kuracağı tek bildirim. Metin arayüzde [kind] ve [vars] ile çözülür (dil değişince yeniden kurulur).
class JourneyNudge {
  const JourneyNudge({required this.kind, required this.at, this.vars = const {}});

  final String kind;
  final DateTime at;
  final Map<String, Object?> vars;

  String get titleKey => 'mobileJourney.nudge.$kind.title';
  String get bodyKey => 'mobileJourney.nudge.$kind.body';

  @override
  String toString() => 'JourneyNudge($kind @ $at $vars)';
}

/// Bildirimin hatırlatıcı kimliği ve açılacak ekran.
const journeyNudgeReminderId = 'rebi_journey';
const journeyNudgeRoute = '/dashboard/journey';

/// Sessizlik bütçesi: Rebi kendi sesini nerede kısar.
abstract final class NudgeBudget {
  /// Günde en fazla bir Rebi bildirimi.
  static const perDay = 1;

  /// O gün zaten bu kadar (ya da fazla) hatırlatma kuruluysa Rebi susar: bildirim yorgunluğu bölümden daha pahalıdır.
  /// Sık ve tek dokunuşluk su hatırlatmaları sayılmaz (bkz. `busy`); yoksa su açık olan herkeste Rebi hep susardı.
  static const busyDay = 6;

  /// Başka bir hatırlatmaya bu kadar dakikadan yakın düşmez (aynı anda iki titreşim olmasın).
  static const gapMinutes = 20;

  /// Tercih edilen saatten en çok bu kadar sapar (15 dk adımlarla, önce yakın olanlar, eşitse önce erken).
  static const maxShiftMinutes = 120;

  /// Uyku saatinden en az bu kadar önce.
  static const beforeSleepMinutes = 60;

  /// Öğleden önce gelmez (bölüm daveti akşamın işidir; sabah rutin hatırlatmalarıyla yarışmasın).
  static const earliestMinute = 12 * 60;

  /// Bugünün bildirimi şimdiden en az bu kadar sonra olmalı (uygulama açıkken hemen çalmasın).
  static const leadMinutes = 10;
}

String _key(DateTime d) => dayKey(d);
DateTime _parse(String key) {
  final p = key.split('-').map(int.parse).toList();
  return DateTime(p[0], p[1], p[2]);
}

int _gap(String from, DateTime to) => DateTime(to.year, to.month, to.day).difference(_parse(from)).inHours ~/ 24;

/// Bugünden başlayarak [days] gün için Rebi bildirimlerini planlar. Saf fonksiyon: aradaki günlerde yeni bir şey
/// yapılmayacağını varsayar; ilerleme değişince (bölüm, görev) liste baştan kurulur ve gereksizleşen bildirim düşer.
///
/// Kurallar (ilk eşleşen; bkz. `docs/MOBIL-HIKAYE-MODULU.md` Faz 5):
/// - O gün zaten bölüm/görev yapıldıysa ya da hiç başlanmadıysa bildirim yok (tanışma Bugün'deki koç kartının işi).
/// - Seri ≥ 2 sürdürülebiliyorsa → **seri** (20:00); bölüm kalmadıysa açık elle görevle.
/// - Dün yapıldıysa → **sıradaki bölüm** (19:30).
/// - Son etkinlikten 3 ya da 7 gün sonra → **kaldığın yer** (19:30), başka gün yok: ısrar etmez.
///
/// Saat; sessiz saatlere, uyku saatine ([sleepMinute]) ve [occupied] (diğer tüm hatırlatmalar) zamanlarına göre
/// tercih edilen saatten başlayıp 15'er dk önce/sonra (en çok ±2 sa) denenir; hiçbiri uymazsa o gün Rebi susar. [busy] o günün
/// yoğunluğunu ölçen hatırlatmalardır (verilmezse [occupied]); [NudgeBudget.busyDay]e ulaşan günde Rebi susar.
List<JourneyNudge> planJourneyNudges({
  required Journey journey,
  required JourneyProgress progress,
  required DateTime now,
  int days = 3,
  ClockRange? quiet,
  int? sleepMinute,
  List<DateTime> occupied = const [],
  List<DateTime>? busy,
}) {
  final last = progress.lastActive;
  if (last == null || journey.chapters.isEmpty) return const [];
  final next = progress.next(journey);
  final out = <JourneyNudge>[];
  for (var i = 0; i < days; i++) {
    final day = DateTime(now.year, now.month, now.day + i);
    if (_key(day) == last) continue;
    final gap = _gap(last, day);
    if (gap <= 0) continue;
    final streak = progress.streakOn(day);
    final quest = next == null ? _manualQuest(journey, progress, day) : null;

    final String kind;
    final Map<String, Object?> vars;
    if (streak >= 2 && next != null) {
      kind = NudgeKind.keepStreak;
      vars = {'count': streak, 'title': next.title, 'minutes': next.minutes};
    } else if (streak >= 2 && quest != null) {
      kind = NudgeKind.keepStreakQuest;
      vars = {'count': streak, 'quest': quest};
    } else if (next != null && gap == 1) {
      kind = NudgeKind.nextChapter;
      vars = {'title': next.title, 'minutes': next.minutes};
    } else if (next != null && (gap == 3 || gap == 7)) {
      kind = NudgeKind.comeback;
      vars = {'title': next.title, 'minutes': next.minutes};
    } else {
      continue;
    }

    final sameDay = [for (final o in occupied) if (_key(o) == _key(day)) o];
    if ((busy ?? occupied).where((o) => _key(o) == _key(day)).length >= NudgeBudget.busyDay) continue;
    final preferred = kind == NudgeKind.keepStreak || kind == NudgeKind.keepStreakQuest ? 20 * 60 : 19 * 60 + 30;
    final at = _slot(day, preferred, now: now, quiet: quiet, sleepMinute: sleepMinute, taken: sameDay);
    if (at == null) continue;
    out.add(JourneyNudge(kind: kind, at: at, vars: vars));
  }
  return out;
}

/// O gün hâlâ güncel olan, kayıtla ölçülemeyen (elle "Yaptım") görevin metni.
String? _manualQuest(Journey j, JourneyProgress p, DateTime day) {
  for (final q in p.freshQuests(day).reversed) {
    final beat = j.quest(q.id);
    if (beat != null && beat.trigger == null) return beat.text;
  }
  return null;
}

DateTime? _slot(
  DateTime day,
  int preferred, {
  required DateTime now,
  required ClockRange? quiet,
  required int? sleepMinute,
  required List<DateTime> taken,
}) {
  // Uyku saati gece yarısını geçiyorsa (00:30) sınır gün sonu sayılır.
  final sleep = sleepMinute == null || sleepMinute < NudgeBudget.earliestMinute ? 24 * 60 : sleepMinute;
  final latest = sleep - NudgeBudget.beforeSleepMinutes;
  final candidates = [
    preferred,
    for (var step = 15; step <= NudgeBudget.maxShiftMinutes; step += 15) ...[preferred - step, preferred + step],
  ];
  for (final m in candidates) {
    if (m < NudgeBudget.earliestMinute || m > latest) continue;
    if (inQuietHours(m, quiet)) continue;
    final at = DateTime(day.year, day.month, day.day, m ~/ 60, m % 60);
    if (!at.isAfter(now.add(const Duration(minutes: NudgeBudget.leadMinutes)))) continue;
    if (taken.any((t) => t.difference(at).inMinutes.abs() < NudgeBudget.gapMinutes)) continue;
    return at;
  }
  return null;
}
