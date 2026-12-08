import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:provider/provider.dart';

import '../../core/haptics.dart';
import '../../core/i18n.dart';
import '../../core/story/journey_progress.dart';
import '../../core/story/story_model.dart';
import '../../core/story/story_session.dart';
import '../../state/auth_controller.dart';
import '../../state/journey_controller.dart';
import '../../state/notifications_controller.dart';
import '../../state/theme_controller.dart';
import '../../ui/brand/brand_caps.dart';
import '../../ui/brand/mascot.dart';
import '../../ui/brand/motion.dart';
import '../../ui/brand/palette.dart';
import '../../ui/shell/page_stage.dart';
import '../../ui/tw.dart';
import '../../ui/widgets/app_sheet.dart';
import '../../ui/widgets/common.dart';
import '../../core/story/seals.dart';
import '../../ui/brand/seal_badge.dart';
import 'journey_icons.dart';
import 'seal_names.dart';

/// Cilt yolculuğu haritası: üstte tema sahnesi (yaprak, seri, haftalık hedef ve Rebi), altta ünitelerin zikzak yolu.
/// Sıradaki düğümün yanında Rebi durur; tamamlanan düğüm çerçeveli + tik, kilitli düğüm soluk + kilit.
/// Tasarım: `docs/MOBIL-HIKAYE-MODULU.md` §3.1.
class JourneyScreen extends StatelessWidget {
  const JourneyScreen({super.key, this.controller});

  /// Testler kendi denetleyicisini verebilir.
  final JourneyController? controller;

  @override
  Widget build(BuildContext context) {
    final ctrl = controller ?? JourneyController.instance;
    final i18n = context.i18n;
    final uid = context.select<AuthController, String?>((a) => a.user?.id);
    ctrl.ensure(lang: i18n.lang, uid: uid);
    final theme = context.watch<ThemeController>().theme;
    return ListenableBuilder(
      listenable: ctrl,
      builder: (context, _) {
        final journey = ctrl.journey;
        final progress = ctrl.progress;
        final now = ctrl.now;
        final next = progress.next(journey);
        return StagePage(
          theme: theme,
          eyebrow: i18n.t('mobileJourney.eyebrow'),
          title: i18n.t('mobileJourney.title'),
          subtitle: i18n.t('mobileJourney.subtitle'),
          backTo: '/dashboard/profile',
          footer: _StageFooter(progress: progress, now: now),
          children: [
            if (!ctrl.ready)
              const Padding(padding: EdgeInsets.symmetric(vertical: 48), child: Center(child: RingSpinner()))
            else ...[
              if (next != null)
                _NextCard(
                  chapter: next,
                  theme: theme,
                  onStart: () => _openChapter(context, next),
                )
              else
                RCard(child: Text(i18n.t('mobileJourney.allDone'), style: tx(14, c: Tw.gray700, h: relaxed))),
              if (progress.openQuests.isNotEmpty) ...[
                const SizedBox(height: 16),
                _QuestCard(ctrl: ctrl, theme: theme),
              ],
              if (journey.tracks.isNotEmpty) ...[
                const SizedBox(height: 16),
                _FocusCard(ctrl: ctrl, theme: theme),
              ],
              for (final unit in journey.units) ...[
                const SizedBox(height: 32),
                _UnitHeader(unit: unit, journey: journey, progress: progress, focus: ctrl.focus, theme: theme),
                const SizedBox(height: 12),
                _UnitPath(
                  unit: unit,
                  journey: journey,
                  progress: progress,
                  theme: theme,
                  currentId: next?.id,
                  onTap: (c) => _onNode(context, journey, progress, c),
                ),
              ],
              // Yolun sonunda: kazanılan ve sıradaki mühürler.
              const SizedBox(height: 24),
              _SealsCard(journey: journey, progress: progress),
              _NudgesCard(controller: ctrl),
            ],
          ],
        );
      },
    );
  }

  void _onNode(BuildContext context, Journey j, JourneyProgress p, StoryChapter c) {
    final i18n = I18n.instance;
    if (!p.isUnlocked(j, c.id)) {
      Haptics.failure();
      // Ünitenin ilk bölümü kilitliyse neden ön koşul ünitesidir; değilse bir önceki bölüm.
      final unit = j.unitOf(c.id);
      final req = unit != null && unit.chapters.first.id == c.id && unit.requires != null ? j.unit(unit.requires!) : null;
      final text = req == null ? i18n.t('mobileJourney.locked') : i18n.t('mobileJourney.lockedUnit', {'unit': req.title});
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
      return;
    }
    final theme = context.read<ThemeController>().theme;
    final done = p.isDone(c.id);
    AppSheet.show<void>(
      context,
      title: c.title,
      subtitle: c.summary,
      body: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              _Chip(icon: LucideIcons.clock, label: i18n.t('mobileJourney.minutes', {'count': c.minutes})),
              if (!done) _Chip(icon: LucideIcons.leaf, label: i18n.t('mobileJourney.rewardLeaves', {'count': JourneyRules.chapterLeaves})),
              if (done) _Chip(icon: LucideIcons.check, label: i18n.t('mobileJourney.done')),
            ]),
            const SizedBox(height: 20),
            PrimaryButton(
              color: theme.primary,
              label: i18n.t(done ? 'mobileJourney.replay' : 'mobileJourney.start'),
              icon: done ? LucideIcons.rotateCcw : LucideIcons.play,
              onPressed: () {
                Navigator.of(ctx).pop();
                _openChapter(context, c);
              },
            ),
          ],
        ),
      ),
    );
  }

  static void _openChapter(BuildContext context, StoryChapter c) {
    Haptics.selection();
    context.push('/dashboard/journey/play/${c.id}');
  }
}

/// Sahnenin altı: üç küçük sayaç (yaprak, seri, bu hafta) ve sağda Rebi.
class _StageFooter extends StatelessWidget {
  const _StageFooter({required this.progress, required this.now});

  final JourneyProgress progress;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final streak = progress.streakOn(now);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _StagePill(icon: LucideIcons.leaf, value: '${progress.leaves}', label: i18n.t('mobileJourney.leavesLabel')),
                _StagePill(
                  icon: LucideIcons.flame,
                  value: i18n.t('mobileJourney.streakDays', {'count': streak}),
                  label: i18n.t('mobileJourney.streakLabel'),
                  lit: progress.activeOn(now),
                ),
                _StagePill(
                  icon: LucideIcons.target,
                  value: i18n.t('mobileJourney.weekValue', {
                    'done': math.min(progress.thisWeek(now), JourneyRules.weeklyGoal),
                    'goal': JourneyRules.weeklyGoal,
                  }),
                  label: i18n.t('mobileJourney.weekLabel'),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          RebiMascot(
            size: 78,
            mood: progress.activeOn(now) ? MascotMood.happy : MascotMood.wave,
            lookAt: const Offset(-.5, .2),
            semanticLabel: i18n.t('mobileJourney.mascotLabel'),
          ),
        ],
      ),
    );
  }
}

/// Sahnedeki krem çerçeveli sayaç hapı.
class _StagePill extends StatelessWidget {
  const _StagePill({required this.icon, required this.value, required this.label, this.lit = false});

  final IconData icon;
  final String value;
  final String label;

  /// Bugün etkinlik yapıldıysa seri simgesi bal tonunda yanar.
  final bool lit;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$label: $value',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: Brand.cream.withValues(alpha: .35)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 15, color: lit ? Tw.amber300 : Brand.cream.withValues(alpha: .85)),
          const SizedBox(width: 6),
          Text(value, style: tx(13, w: 7, c: Brand.cream)),
        ]),
      ),
    );
  }
}

/// Sıradaki bölüm: haritanın en üstünde tek ana eylem.
class _NextCard extends StatelessWidget {
  const _NextCard({required this.chapter, required this.theme, required this.onStart});

  final StoryChapter chapter;
  final RebiTheme theme;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    return RCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(brandCaps(i18n.t('mobileJourney.next'), i18n.lang), style: tx(11, w: 7, c: theme.fg, ls: 1.2)),
          const SizedBox(height: 6),
          Text(chapter.title, style: heading(22)),
          const SizedBox(height: 4),
          Text(chapter.summary, style: tx(14, c: Tw.gray600, h: snug)),
          const SizedBox(height: 16),
          PrimaryButton(
            color: theme.primary,
            label: i18n.t('mobileJourney.start'),
            trailingIcon: LucideIcons.arrowRight,
            onPressed: onStart,
          ),
        ],
      ),
    );
  }
}

/// Kabul edilmiş, bitmemiş görevler; "Yaptım" yaprak kazandırır ve seriyi sürdürür.
class _QuestCard extends StatelessWidget {
  const _QuestCard({required this.ctrl, required this.theme});

  final JourneyController ctrl;
  final RebiTheme theme;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final quests = ctrl.progress.openQuests;
    return RCard(
      padding: const EdgeInsets.fromLTRB(20, 18, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(i18n.t('mobileJourney.quests'), style: heading(18)),
          const SizedBox(height: 8),
          for (final q in quests)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Icon(LucideIcons.target, size: 18, color: theme.fg),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(ctrl.journey.quest(q.id)?.text ?? q.id, style: tx(13.5, c: Tw.gray800, h: snug)),
                      if (ctrl.journey.quest(q.id)?.trigger != null) ...[
                        const SizedBox(height: 3),
                        Text(i18n.t('mobileJourney.questAutoHint'), style: tx(12, c: Tw.gray500)),
                      ],
                    ]),
                  ),
                  // Kayıtla kapanan görevde de "Yaptım" durur: kullanıcı rutini işaretlemeden yaptıysa elle de kapatabilir.
                  TextButton(
                    onPressed: () async {
                      final gain = await ctrl.completeQuest(q.id);
                      if (gain == null || !context.mounted) return;
                      Haptics.success();
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(SnackBar(content: Text(i18n.t('mobileJourney.questDoneToast', {'count': gain.leaves}))));
                    },
                    child: Text(i18n.t('mobileJourney.questDone'), style: tx(13, w: 7, c: theme.fg)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _UnitHeader extends StatelessWidget {
  const _UnitHeader({required this.unit, required this.journey, required this.progress, required this.focus, required this.theme});

  final StoryUnit unit;
  final Journey journey;
  final JourneyProgress progress;
  final Set<String> focus;
  final RebiTheme theme;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final done = unit.chapters.where((c) => progress.isDone(c.id)).length;
    final forYou = unit.kind == UnitKind.track && unit.focus.any(focus.contains);
    final open = progress.unitUnlocked(journey, unit);
    final req = unit.requires == null ? null : journey.unit(unit.requires!);
    return Semantics(
      header: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (forYou || unit.kind == UnitKind.actives) ...[
                Text(
                  brandCaps(i18n.t(forYou ? 'mobileJourney.focus.badge' : 'mobileJourney.focus.activesBadge'), i18n.lang),
                  style: tx(11, w: 7, c: forYou ? theme.primary : Tw.gray500, ls: 1.2),
                ),
                const SizedBox(height: 4),
              ],
              Text(unit.title, style: heading(22)),
              const SizedBox(height: 2),
              Text(unit.subtitle, style: tx(13, c: Tw.gray500, h: snug)),
              if (!open && req != null) ...[
                const SizedBox(height: 6),
                Row(children: [
                  Icon(LucideIcons.lock, size: 13, color: Tw.gray500),
                  const SizedBox(width: 6),
                  Flexible(child: Text(i18n.t('mobileJourney.lockedUnit', {'unit': req.title}), style: tx(12, c: Tw.gray500, h: snug))),
                ]),
              ],
            ]),
          ),
          Text('$done/${unit.chapters.length}', style: tx(13, w: 7, c: Tw.gray500).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        ],
      ),
    );
  }
}

/// Ünitenin zikzak yolu. Düğümler sinüs benzeri bir eğri üstünde, aralarında kesik çizgi.
class _UnitPath extends StatelessWidget {
  const _UnitPath({
    required this.unit,
    required this.journey,
    required this.progress,
    required this.theme,
    required this.currentId,
    required this.onTap,
  });

  final StoryUnit unit;
  final Journey journey;
  final JourneyProgress progress;
  final RebiTheme theme;
  final String? currentId;
  final void Function(StoryChapter) onTap;

  static const rowHeight = 132.0;
  static const _wave = [0.0, .55, .8, .4, -.15, -.6, -.75, -.35];

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    // Ünite kilitliyse ilk bölümün nedeni ön koşul ünitesidir.
    final req = unit.requires == null || progress.unitUnlocked(journey, unit) ? null : journey.unit(unit.requires!);
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final amp = math.min(w * .26, 120.0);
      final centers = [
        for (var i = 0; i < unit.chapters.length; i++) Offset(w / 2 + _wave[i % _wave.length] * amp, i * rowHeight + 40),
      ];
      return SizedBox(
        height: unit.chapters.length * rowHeight,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _PathPainter(
                  centers: centers,
                  doneUntil: unit.chapters.lastIndexWhere((c) => progress.isDone(c.id)),
                  doneColor: theme.fg,
                  color: Tw.gray300,
                ),
              ),
            ),
            for (var i = 0; i < unit.chapters.length; i++) ...[
              Positioned(
                left: centers[i].dx - 80,
                top: centers[i].dy - 40,
                width: 160,
                child: _Node(
                  chapter: unit.chapters[i],
                  state: progress.isDone(unit.chapters[i].id)
                      ? _NodeState.done
                      : unit.chapters[i].id == currentId
                          ? _NodeState.current
                          : progress.isUnlocked(journey, unit.chapters[i].id)
                              ? _NodeState.open
                              : _NodeState.locked,
                  theme: theme,
                  lockedText: i == 0 && req != null ? i18n.t('mobileJourney.lockedUnit', {'unit': req.title}) : null,
                  onTap: () => onTap(unit.chapters[i]),
                ),
              ),
              if (unit.chapters[i].id == currentId)
                Positioned(
                  // Rebi düğümün eğrinin iç tarafında, düğüme dönük durur.
                  left: centers[i].dx > w / 2 ? centers[i].dx - 140 : centers[i].dx + 52,
                  top: centers[i].dy - 52,
                  child: RebiMascot(
                    size: 76,
                    mood: MascotMood.wave,
                    lookAt: Offset(centers[i].dx > w / 2 ? .8 : -.8, .1),
                  ),
                ),
            ],
          ],
        ),
      );
    });
  }
}

enum _NodeState { done, current, open, locked }

class _Node extends StatelessWidget {
  const _Node({required this.chapter, required this.state, required this.theme, required this.onTap, this.lockedText});

  final StoryChapter chapter;
  final _NodeState state;
  final RebiTheme theme;
  final VoidCallback onTap;

  /// Kilidin nedeni bir önceki bölüm değil de ön koşul ünitesiyse (ünitenin ilk bölümü).
  final String? lockedText;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final locked = state == _NodeState.locked;
    final current = state == _NodeState.current;
    final size = current ? 76.0 : 66.0;
    final status = switch (state) {
      _NodeState.done => i18n.t('mobileJourney.done'),
      _NodeState.current => i18n.t('mobileJourney.next'),
      _NodeState.open => '',
      _NodeState.locked => lockedText ?? i18n.t('mobileJourney.locked'),
    };
    final disc = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: switch (state) {
          _NodeState.done => Tw.surface,
          _NodeState.current || _NodeState.open => theme.primary,
          _NodeState.locked => Tw.gray100,
        },
        border: Border.all(
          color: switch (state) {
            _NodeState.done => theme.fg,
            _NodeState.locked => Tw.gray200,
            _ => theme.primary,
          },
          width: 2.5,
        ),
        boxShadow: locked || Tw.dark
            ? null
            : [BoxShadow(color: theme.primary.withValues(alpha: .18), blurRadius: 0, offset: const Offset(0, 5))],
      ),
      child: Icon(
        locked ? LucideIcons.lock : journeyIcon(chapter.icon),
        size: current ? 30 : 26,
        color: switch (state) {
          _NodeState.done => theme.fg,
          _NodeState.locked => Tw.gray400,
          _ => Colors.white,
        },
      ),
    );
    return Semantics(
      button: true,
      label: [chapter.title, if (status.isNotEmpty) status].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: Pressable(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 92,
              height: 80,
              child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
                if (current) _PulseRing(color: theme.primary, size: size),
                disc,
                if (state == _NodeState.done)
                  Positioned(
                    right: 12,
                    bottom: 4,
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: Tw.emerald500, border: Border.all(color: Tw.surface, width: 2)),
                      child: const Icon(LucideIcons.check, size: 13, color: Colors.white),
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: 4),
            // Yolun kesik çizgisi adın altından geçer: ad küçük bir hapın içinde okunur kalır.
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Tw.surface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: current ? theme.fg.withValues(alpha: .5) : Tw.gray100),
              ),
              child: Text(
                chapter.title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: tx(12.5, w: current ? 7 : 6, c: locked ? Tw.gray500 : Tw.gray800, h: tight),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sıradaki düğümün çevresinde sakin nefes alan halka.
class _PulseRing extends StatefulWidget {
  const _PulseRing({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  State<_PulseRing> createState() => _PulseRingState();
}

class _PulseRingState extends State<_PulseRing> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      _c.value = .5;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = Curves.easeOut.transform(_c.value);
        return Container(
          width: widget.size + 4 + t * 14,
          height: widget.size + 4 + t * 14,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: widget.color.withValues(alpha: .45 * (1 - t)), width: 3),
          ),
        );
      },
    );
  }
}

class _PathPainter extends CustomPainter {
  _PathPainter({required this.centers, required this.doneUntil, required this.doneColor, required this.color});

  final List<Offset> centers;
  final int doneUntil;
  final Color doneColor;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i + 1 < centers.length; i++) {
      final a = centers[i], b = centers[i + 1];
      final path = Path()
        ..moveTo(a.dx, a.dy)
        ..cubicTo(a.dx, a.dy + 60, b.dx, b.dy - 60, b.dx, b.dy);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round
        ..color = i < doneUntil ? doneColor.withValues(alpha: .55) : color;
      for (final m in path.computeMetrics()) {
        for (var d = 0.0; d < m.length; d += 14) {
          canvas.drawPath(m.extractPath(d, math.min(d + 6, m.length)), paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PathPainter old) =>
      old.centers != centers || old.doneUntil != doneUntil || old.doneColor != doneColor || old.color != color;
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(color: Tw.gray50, borderRadius: BorderRadius.circular(999)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 15, color: Tw.gray600),
        const SizedBox(width: 6),
        Text(label, style: tx(13, w: 6, c: Tw.gray700)),
      ]),
    );
  }
}

/// Mühür vitrini: kazanılanlar basılı, kazanılmayanlar kesik çizgili boş daire (adı yine okunur: hedef görünür kalsın).
class _SealsCard extends StatelessWidget {
  const _SealsCard({required this.journey, required this.progress});

  final Journey journey;
  final JourneyProgress progress;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final all = sealCatalog(journey);
    final earned = all.where((s) => progress.seals.contains(s.id)).length;
    return RCard(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(i18n.t('mobileJourney.seals.title'), style: heading(18))),
          Text('$earned/${all.length}', style: tx(13, w: 7, c: Tw.gray500).copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
        const SizedBox(height: 2),
        Text(i18n.t('mobileJourney.seals.hint'), style: tx(12.5, c: Tw.gray500, h: snug)),
        const SizedBox(height: 14),
        // Izgara: hepsi bir bakışta görünür (yatay kaydırmada sonuncular kenarda kesiliyordu). Telefonda 4 sütun (7 mühür 4+3), çok dar/büyük metinde 3.
        LayoutBuilder(builder: (context, box) {
          final cols = (box.maxWidth / 78).floor().clamp(3, 6);
          final w = box.maxWidth / cols;
          return Wrap(runSpacing: 14, children: [
            for (final s in all)
              Semantics(
                label: '${sealTitle(s, i18n)}${progress.seals.contains(s.id) ? '' : ', ${i18n.t('mobileJourney.seals.locked')}'}',
                excludeSemantics: true,
                child: SizedBox(
                  width: w,
                  child: Column(children: [
                    SealBadge(icon: journeyIcon(s.icon), earned: progress.seals.contains(s.id), size: 58),
                    const SizedBox(height: 6),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Text(
                        sealTitle(s, i18n),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: tx(11.5, w: 6, c: progress.seals.contains(s.id) ? Tw.gray800 : Tw.gray500, h: tight),
                      ),
                    ),
                  ]),
                ),
              ),
          ]);
        }),
      ]),
    );
  }
}

/// Rebi'nin bildirimleri: aç/kapa. Genel bildirimler kapalıysa anahtar yerine onları açmaya giden bir satır görünür (izin tek
/// yerden istenir). Bildirim desteği olmayan yerde (web, testler) kart çizilmez.
class _NudgesCard extends StatelessWidget {
  const _NudgesCard({required this.controller});

  final JourneyController controller;

  @override
  Widget build(BuildContext context) {
    NotificationsController? notifications;
    try {
      notifications = context.watch<NotificationsController>();
    } on ProviderNotFoundException {
      notifications = null;
    }
    if (notifications == null || !notifications.supported) return const SizedBox.shrink();
    final i18n = context.i18n;
    final theme = context.watch<ThemeController>().theme;
    final on = notifications.enabled;
    final title = i18n.t('mobileJourney.nudges.title');
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: RCard(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Row(children: [
          const RebiMascot(size: 34, mood: MascotMood.wave, animate: false),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: tx(14, w: 7, c: Tw.gray800)),
              const SizedBox(height: 2),
              Text(i18n.t(on ? 'mobileJourney.nudges.hint' : 'mobileJourney.nudges.off'), style: tx(12, c: Tw.gray500, h: snug)),
            ]),
          ),
          const SizedBox(width: 8),
          if (on)
            Semantics(
              label: title,
              child: Switch(
                value: controller.nudgesEnabled,
                onChanged: (v) {
                  Haptics.selection();
                  controller.setNudgesEnabled(v);
                },
                activeThumbColor: Colors.white,
                activeTrackColor: theme.primary,
              ),
            )
          else
            IconButton(
              tooltip: i18n.t('mobileReminders.title'),
              onPressed: () => context.go('/dashboard/reminders'),
              icon: Icon(LucideIcons.chevronRight, color: Tw.gray500),
            ),
        ]),
      ),
    );
  }
}

/// Sana özel yol: cilt derdine odaklanan yollardan birini seçer (haritada çekirdek yolun hemen ardına gelir). Seçim yoksa analizdeki
/// ana dertten öneri gösterilir; "Şimdilik yok" öneriyi kapatır. Seçim kişisel cevap olarak saklanır ve senkronlanır.
class _FocusCard extends StatelessWidget {
  const _FocusCard({required this.ctrl, required this.theme});

  final JourneyController ctrl;
  final RebiTheme theme;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final tracks = ctrl.journey.tracks;
    final focus = ctrl.focus;
    final current = tracks.where((t) => t.focus.any(focus.contains)).firstOrNull;
    final String body;
    if (current != null && ctrl.focusChosen) {
      body = i18n.t('mobileJourney.focus.chosen', {'title': current.title});
    } else if (current != null) {
      body = i18n.t('mobileJourney.focus.suggested', {'title': current.title});
    } else {
      body = i18n.t('mobileJourney.focus.none');
    }
    final chosenNone = ctrl.focusChosen && focus.isEmpty;
    return RCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(LucideIcons.compass, size: 18, color: theme.primary),
          const SizedBox(width: 8),
          Expanded(child: Text(i18n.t('mobileJourney.focus.title'), style: heading(17))),
        ]),
        const SizedBox(height: 6),
        Text(body, style: tx(13, c: Tw.gray600, h: snug)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final t in tracks)
            _FocusChip(
              label: t.title,
              icon: journeyIcon(t.icon),
              selected: current?.id == t.id,
              theme: theme,
              onTap: () {
                Haptics.selection();
                ctrl.setFocus(t.focus.first);
              },
            ),
          _FocusChip(
            label: i18n.t('mobileJourney.focus.noneOption'),
            selected: chosenNone,
            theme: theme,
            onTap: () {
              Haptics.selection();
              ctrl.setFocus(null);
            },
          ),
        ]),
      ]),
    );
  }
}

class _FocusChip extends StatelessWidget {
  const _FocusChip({required this.label, required this.selected, required this.theme, required this.onTap, this.icon});

  final String label;
  final IconData? icon;
  final bool selected;
  final RebiTheme theme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : Tw.gray700;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Pressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? theme.primary : Tw.surfaceRaised,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? theme.primary : Tw.gray200),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 6),
            ],
            Flexible(child: Text(label, style: tx(13, w: 6, c: fg))),
          ]),
        ),
      ),
    );
  }
}
