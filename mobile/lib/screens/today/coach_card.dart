import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../../core/haptics.dart';
import '../../core/i18n.dart';
import '../../core/story/coach.dart';
import '../../core/story/story_model.dart';
import '../../core/today_plan.dart';
import '../../state/auth_controller.dart';
import '../../state/journey_controller.dart';
import '../../state/theme_controller.dart';
import '../../ui/brand/brand_caps.dart';
import '../../ui/components/rebi_cheer.dart';
import '../journey/journey_icons.dart';
import '../journey/seal_names.dart';
import '../../ui/brand/mascot.dart';
import '../../ui/brand/motion.dart';
import '../../ui/tw.dart';
import '../../ui/widgets/common.dart';
import 'today_clock.dart';

/// Bugün ekranında Rebi'nin koç kartı: günün bağlamına göre tek cümle (bkz. [decideCoach]) ve gerekiyorsa tek eylem.
///
/// Kartın tamamı yolculuk haritasını açar; bölüm öneriliyorsa düğme doğrudan o bölümü başlatır. Rutin, su ve güneş için
/// düğme yoktur: o işler Bugün'ün kendi kartlarındadır (aynı iş iki yerde tekrar etmez). Rebi kart ilk göründüğünde kısa bir
/// süre "konuşur"; "animasyonları azalt" açıkken durağandır.
class CoachCard extends StatefulWidget {
  const CoachCard({
    super.key,
    required this.plan,
    required this.theme,
    this.hasMorning = false,
    this.hasEvening = false,
    this.controller,
  });

  final TodayPlan? plan;
  final RebiTheme theme;
  final bool hasMorning;
  final bool hasEvening;
  final JourneyController? controller;

  @override
  State<CoachCard> createState() => _CoachCardState();
}

class _CoachCardState extends State<CoachCard> with SingleTickerProviderStateMixin {
  /// Analitik: uygulama açık kaldıkça her replik türü bir kez "gösterildi" sayılır (her çizimde değil).
  static final Set<String> _shownKinds = {};

  /// İlk görünüşte ~1,6 sn konuşma (zamanlayıcı yerine animasyon: testte bekleyen zamanlayıcı kalmaz).
  late final AnimationController _talk = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  JourneyController get _ctrl => widget.controller ?? JourneyController.instance;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!reduceMotion(context) && _talk.status == AnimationStatus.dismissed) _talk.forward();
  }

  @override
  void initState() {
    super.initState();
    _scheduleSync();
  }

  @override
  void didUpdateWidget(covariant CoachCard old) {
    super.didUpdateWidget(old);
    if (old.plan != widget.plan) _scheduleSync();
  }

  @override
  void dispose() {
    _talk.dispose();
    super.dispose();
  }

  /// Bugün planındaki kayıtlar (rutin işaretlendi) bekleyen görevleri kapatır. Çizimden sonra çalışır (build yan etkisiz).
  void _scheduleSync() {
    final progress = widget.plan?.progress;
    if (progress == null || !(progress.morningDone || progress.eveningDone)) return;
    final day = _planDay(widget.plan!.logDate);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      QuestCelebration? won;
      if (progress.morningDone) won = await _ctrl.observe(QuestTrigger.morningDone, day: day) ?? won;
      if (progress.eveningDone) won = await _ctrl.observe(QuestTrigger.eveningDone, day: day) ?? won;
      if (won != null && mounted) {
        Haptics.success();
        _talk.forward(from: 0);
        _cheerSeals();
      }
    });
  }

  /// Görev yeni bir mühür kazandırdıysa (ör. 5 görev, 7 günlük seri) Rebi alttan yükselip mührü basar.
  void _cheerSeals() {
    final ids = _ctrl.takeNewSeals();
    if (ids.isEmpty) return;
    final seal = sealById(_ctrl.journey, ids.last);
    if (seal == null) return;
    final i18n = I18n.instance;
    RebiCheer.show(context, text: i18n.t('mobileJourney.seals.newSeal', {'name': sealTitle(seal, i18n)}), sealIcon: journeyIcon(seal.icon));
  }

  /// `log_date` (YYYY-AA-GG) → gün; okunamazsa Bugün saati.
  static DateTime _planDay(String logDate) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(logDate);
    if (m == null) return todayPanelClock();
    return DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), 12);
  }

  CoachLine _line() {
    final plan = widget.plan;
    final progress = plan?.progress;
    final spf = plan?.decisions?.spf;
    return decideCoach(CoachInput(
      now: todayPanelClock(),
      journey: _ctrl.journey,
      progress: _ctrl.progress,
      hasMorning: widget.hasMorning,
      hasEvening: widget.hasEvening,
      morningDone: progress?.morningDone ?? false,
      eveningDone: progress?.eveningDone ?? false,
      waterMl: progress?.waterMl ?? 0,
      waterTarget: plan?.waterTarget ?? waterTargetMl,
      uv: plan != null && plan.hasRealWeather ? spf?.uv : null,
      spfRefresh: spf?.refresh ?? false,
      celebratedQuests: _ctrl.celebration?.questIds ?? const [],
      celebratedLeaves: _ctrl.celebration?.leaves ?? 0,
    ));
  }

  Future<void> _completeQuest(String id) async {
    final gain = await _ctrl.completeQuest(id);
    if (gain == null || !mounted) return;
    Haptics.success();
    _talk.forward(from: 0);
    if (_ctrl.hasNewSeals) {
      _cheerSeals();
      return;
    }
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(I18n.instance.t('mobileJourney.questDoneToast', {'count': gain.leaves}))));
  }

  void _open(CoachLine line) {
    Haptics.selection();
    _ctrl.track('coach_tapped', {'kind': line.kind, 'chapter': line.chapterId});
    // Kutlama görüldü: kart bir sonraki repliğe geçer.
    _ctrl.dismissCelebration();
    if (line.action == CoachAction.chapter && line.chapterId != null) {
      context.push('/dashboard/journey/play/${line.chapterId}');
    } else {
      context.go('/dashboard/journey');
    }
  }

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final uid = context.select<AuthController, String?>((a) => a.user?.id);
    _ctrl.ensure(lang: i18n.lang, uid: uid);
    return ListenableBuilder(
      listenable: _ctrl,
      builder: (context, _) {
        // İçerik yüklenmeden kart çizilmez (boş bir "Rebi diyor ki" kutusu titremesin).
        if (!_ctrl.ready || _ctrl.journey.units.isEmpty) return const SizedBox.shrink();
        final line = _line();
        if (_shownKinds.add(line.kind)) _ctrl.track('coach_shown', {'kind': line.kind});
        final theme = widget.theme;
        final text = i18n.t(line.textKey, line.vars);
        final streak = _ctrl.progress.streakOn(todayPanelClock());
        final actionKey = line.actionKey;
        final showButton = (line.action == CoachAction.chapter || line.action == CoachAction.completeQuest) && actionKey != null;
        return Semantics(
          container: true,
          label: '${i18n.t('mobileJourney.coach.label')}: $text',
          child: RCard(
            padding: const EdgeInsets.fromLTRB(12, 14, 16, 14),
            onTap: () => _open(line),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedBuilder(
                  animation: _talk,
                  builder: (context, _) => RebiMascot(
                    size: 64,
                    mood: line.mood,
                    talking: _talk.isAnimating,
                    activeFor: const Duration(seconds: 6),
                    lookAt: const Offset(.55, -.05),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                          child: ExcludeSemantics(
                            child: Text(
                              brandCaps(i18n.t('mobileJourney.coach.label'), i18n.lang),
                              style: tx(11, w: 7, c: theme.fg, ls: 1.2),
                            ),
                          ),
                        ),
                        if (streak > 0) _StreakPill(count: streak, lit: _ctrl.progress.activeOn(todayPanelClock())),
                      ]),
                      const SizedBox(height: 6),
                      ExcludeSemantics(
                        child: Text(text, maxLines: 5, overflow: TextOverflow.ellipsis, style: tx(14.5, w: 5, c: Tw.gray800, h: snug)),
                      ),
                      if (showButton) ...[
                        const SizedBox(height: 12),
                        _CoachButton(
                          label: i18n.t(actionKey),
                          icon: line.action == CoachAction.completeQuest ? LucideIcons.check : LucideIcons.play,
                          color: theme.primary,
                          onTap: line.action == CoachAction.completeQuest ? () => _completeQuest(line.questId!) : () => _open(line),
                        ),
                      ] else if (actionKey != null) ...[
                        const SizedBox(height: 8),
                        ExcludeSemantics(
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Flexible(child: Text(i18n.t(actionKey), style: tx(13, w: 7, c: theme.fg))),
                            const SizedBox(width: 4),
                            Icon(LucideIcons.arrowRight, size: 15, color: theme.fg),
                          ]),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StreakPill extends StatelessWidget {
  const _StreakPill({required this.count, required this.lit});

  final int count;

  /// Bugün etkinlik yapıldıysa alev bal tonunda yanar; yapılmadıysa sakin gri (suçluluk rengi yok).
  final bool lit;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    return Semantics(
      label: '${i18n.t('mobileJourney.streakLabel')}: ${i18n.t('mobileJourney.streakDays', {'count': count})}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: lit ? Tw.amber50 : Tw.gray50, borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(LucideIcons.flame, size: 13, color: lit ? Tw.amber600 : Tw.gray500),
          const SizedBox(width: 3),
          Text('$count', style: tx(12, w: 7, c: lit ? Tw.amber800 : Tw.gray600)),
        ]),
      ),
    );
  }
}

class _CoachButton extends StatelessWidget {
  const _CoachButton({required this.label, required this.icon, required this.color, required this.onTap});

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      impact: true,
      child: Container(
        // Dokunma hedefi en az 48 dp (Android) — görünür hap da bu yükseklikte.
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 15, color: Colors.white),
          const SizedBox(width: 6),
          Flexible(child: Text(label, style: tx(13.5, w: 7, c: Colors.white))),
        ]),
      ),
    );
  }
}
