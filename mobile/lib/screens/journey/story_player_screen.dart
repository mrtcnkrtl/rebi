import 'dart:async';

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
import '../../state/theme_controller.dart';
import '../../ui/brand/brand_caps.dart';
import '../../ui/brand/mascot.dart';
import '../../ui/brand/motion.dart';
import '../../ui/brand/palette.dart';
import '../../ui/tw.dart';
import '../../ui/widgets/common.dart';
import '../../core/story/seals.dart';
import '../../ui/brand/seal_badge.dart';
import 'journey_icons.dart';
import 'seal_names.dart';

/// Bir bölümü oynatan tam ekran: üstte kapat + ilerleme, ortada Rebi ve konuşma balonu, altta etkileşim ve "Devam".
/// Akış `StorySession` durum makinesindedir; bu ekran yalnızca çizer. Bitince ödül görünümü açılır ve ilerleme kaydedilir.
/// Tasarım: `docs/MOBIL-HIKAYE-MODULU.md` §3.2.
class StoryPlayerScreen extends StatefulWidget {
  const StoryPlayerScreen({super.key, required this.chapterId, this.controller});

  final String chapterId;
  final JourneyController? controller;

  @override
  State<StoryPlayerScreen> createState() => _StoryPlayerScreenState();
}

class _StoryPlayerScreenState extends State<StoryPlayerScreen> {
  JourneyController get _ctrl => widget.controller ?? JourneyController.instance;

  StorySession? _session;

  /// choice/ask: seçilen ama henüz "Kontrol et"e basılmamış seçenek.
  String? _pick;

  /// order: oyuncunun dizdiği adımlar.
  final List<String> _placed = [];

  /// Balondaki yazı bitti mi (daktilo); bitmeden Rebi konuşur.
  bool _typing = true;
  JourneyGain? _gain;
  ChapterResult? _result;
  List<SealDef> _seals = const [];
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final uid = context.read<AuthController>().user?.id;
    _ctrl.ensure(lang: I18n.instance.lang, uid: uid).then((_) {
      if (!mounted || _session != null) return;
      final c = _ctrl.journey.chapter(widget.chapterId);
      setState(() => _session = c == null ? null : StorySession(c, known: _ctrl.progress.answers));
      if (c == null) {
        _leave();
      } else {
        _ctrl.track('chapter_started', {'chapter': c.id, 'replay': _ctrl.progress.isDone(c.id)});
      }
    });
  }

  void _leave() => context.canPop() ? context.pop() : context.go('/dashboard/journey');

  Future<void> _confirmQuit() async {
    final s = _session;
    if (s == null || _gain != null || s.index == 0 && !s.canAdvance) {
      _leave();
      return;
    }
    final i18n = I18n.instance;
    final quit = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Tw.surfaceRaised,
        title: Text(i18n.t('mobileJourney.quitTitle'), style: heading(20)),
        content: Text(i18n.t('mobileJourney.quitBody'), style: tx(14, c: Tw.gray600, h: snug)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(i18n.t('mobileJourney.quitStay'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(i18n.t('mobileJourney.quitConfirm'), style: tx(14, w: 7, c: Tw.red600))),
        ],
      ),
    );
    if (quit == true && mounted) {
      _ctrl.track('chapter_quit', {'chapter': widget.chapterId, 'step': s.index, 'total': s.chapter.beats.length});
      _leave();
    }
  }

  // --- akış ---

  void _check() {
    final s = _session!;
    final b = s.beat;
    BeatOutcome? out;
    if ((b.type == BeatType.choice || b.type == BeatType.ask) && _pick != null) out = s.choose(_pick!);
    if (b.type == BeatType.order && _placed.length == b.steps.length) out = s.submitOrder(List.of(_placed));
    if (out == null) return;
    if (out.correct == true) {
      Haptics.success();
    } else if (out.correct == false) {
      Haptics.failure();
    } else {
      Haptics.selection();
    }
    setState(() => _typing = out!.correct == null && out.reply != null);
  }

  void _quest(bool accept) {
    _session!.answerQuest(accept: accept);
    if (accept) Haptics.success();
    _next();
  }

  Future<void> _next() async {
    final s = _session!;
    if (!s.advance()) return;
    if (s.finished) {
      await _finish();
      return;
    }
    Haptics.selection();
    setState(() {
      _pick = null;
      _placed.clear();
      _typing = true;
    });
  }

  Future<void> _finish() async {
    if (_saving) return;
    _saving = true;
    final result = _session!.result;
    final gain = await _ctrl.complete(result);
    if (!mounted) return;
    Haptics.milestone();
    final seals = [for (final id in _ctrl.takeNewSeals()) ?sealById(_ctrl.journey, id)];
    setState(() {
      _result = result;
      _gain = gain;
      _seals = seals;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>().theme;
    final i18n = context.i18n;
    final s = _session;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmQuit();
      },
      child: Scaffold(
        backgroundColor: Brand.paper,
        body: SafeArea(
          child: s == null
              ? const Center(child: RingSpinner())
              : _gain != null
                  ? _RewardView(
                      chapter: s.chapter,
                      result: _result!,
                      gain: _gain!,
                      seals: _seals,
                      theme: theme,
                      next: _nextChapter(),
                      onNext: (c) => context.pushReplacement('/dashboard/journey/play/${c.id}'),
                      onDone: _leave,
                    )
                  : Column(
                      children: [
                        _TopBar(progress: s.progress, onClose: _confirmQuit, theme: theme, session: s),
                        Expanded(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                            child: AnimatedSwitcher(
                              duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 280),
                              transitionBuilder: (child, a) => FadeTransition(
                                opacity: a,
                                child: SlideTransition(position: Tween(begin: const Offset(.04, 0), end: Offset.zero).animate(a), child: child),
                              ),
                              child: KeyedSubtree(key: ValueKey(s.index), child: _beatBody(s, theme, i18n)),
                            ),
                          ),
                        ),
                        _bottom(s, theme, i18n),
                      ],
                    ),
        ),
      ),
    );
  }

  StoryChapter? _nextChapter() {
    final p = _ctrl.progress;
    final n = p.next(_ctrl.journey);
    return n != null && p.isUnlocked(_ctrl.journey, n.id) ? n : null;
  }

  /// Rebi'nin şu an söylediği: cevaptan sonra (puansız beat'te) cevabı, önce beat metni.
  String _speech(StorySession s) {
    final out = s.outcome;
    if (out != null && out.correct == null && out.reply != null) return out.reply!;
    // Görevde ayrıntı kartta durur; Rebi yalnızca davet eder (aynı metin iki kez okunmasın).
    if (s.beat.type == BeatType.quest) return I18n.instance.t('mobileJourney.questIntro');
    return s.beat.text;
  }

  Widget _beatBody(StorySession s, RebiTheme theme, I18n i18n) {
    final b = s.beat;
    final speech = _speech(s);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        if (b.type == BeatType.tip)
          _TipCard(beat: b, theme: theme)
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              RebiMascot(
                size: 104,
                mood: s.mood,
                talking: _typing,
                lookAt: const Offset(.6, -.1),
                semanticLabel: i18n.t('mobileJourney.mascotName'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _SpeechBubble(
                  key: ValueKey(speech),
                  text: speech,
                  onDone: () {
                    if (mounted && _typing) setState(() => _typing = false);
                  },
                ),
              ),
            ],
          ),
        const SizedBox(height: 24),
        switch (b.type) {
          BeatType.choice || BeatType.ask => _Options(
              beat: b,
              picked: s.outcome == null ? _pick : s.selected,
              revealed: s.outcome != null,
              theme: theme,
              onPick: s.outcome != null ? null : (id) => setState(() => _pick = id),
            ),
          BeatType.order => _OrderBoard(
              steps: s.shuffledSteps,
              placed: _placed,
              locked: s.outcome != null,
              theme: theme,
              onPlace: (step) => setState(() => _placed.add(step)),
              onRemove: (step) => setState(() => _placed.remove(step)),
              onReset: () => setState(_placed.clear),
            ),
          BeatType.quest => _QuestCard(beat: b, theme: theme),
          _ => const SizedBox.shrink(),
        },
      ],
    );
  }

  Widget _bottom(StorySession s, RebiTheme theme, I18n i18n) {
    final b = s.beat;
    final out = s.outcome;
    if (b.type == BeatType.quest) {
      return _BottomBar(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PrimaryButton(color: theme.primary, label: i18n.t('mobileJourney.questAccept'), icon: LucideIcons.target, onPressed: () => _quest(true)),
          const SizedBox(height: 4),
          TextButton(onPressed: () => _quest(false), child: Text(i18n.t('mobileJourney.questLater'), style: tx(14, w: 6, c: Tw.gray600))),
        ]),
      );
    }
    // Puanlı cevap: alt şerit renklenir (doğru = adaçayı, yanlış = kil), açıklama orada.
    if (out != null && out.correct != null) {
      final ok = out.correct!;
      final tint = ok ? Tw.emerald50 : Tw.orange50;
      final ink = ok ? Tw.emerald800 : Tw.orange800;
      final fill = Tw.fillWithWhiteText(ok ? Tw.green600 : Tw.orange600);
      return _BottomBar(
        color: tint,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Semantics(
            liveRegion: true,
            child: Row(children: [
              Icon(ok ? LucideIcons.circleCheck : LucideIcons.lightbulb, color: ink, size: 22),
              const SizedBox(width: 8),
              Text(i18n.t(ok ? 'mobileJourney.correct' : 'mobileJourney.almost'), style: heading(20, c: ink)),
            ]),
          ),
          if (out.reply != null) ...[
            const SizedBox(height: 6),
            Text(out.reply!, style: tx(14, c: ink, h: snug)),
          ],
          if (!ok && b.type == BeatType.order) ...[
            const SizedBox(height: 8),
            Text([for (var i = 0; i < b.steps.length; i++) '${i + 1}. ${b.steps[i]}'].join('   '), style: tx(13, w: 6, c: ink, h: snug)),
          ],
          const SizedBox(height: 14),
          PrimaryButton(color: fill, label: i18n.t('mobileJourney.continue'), onPressed: _next),
        ]),
      );
    }
    final needsAnswer = b.interactive && out == null;
    final ready = switch (b.type) {
      BeatType.choice || BeatType.ask => _pick != null,
      BeatType.order => _placed.length == b.steps.length,
      _ => true,
    };
    return _BottomBar(
      child: PrimaryButton(
        color: theme.primary,
        label: i18n.t(needsAnswer && b.type != BeatType.ask ? 'mobileJourney.check' : 'mobileJourney.continue'),
        onPressed: !ready ? null : (needsAnswer ? _check : _next),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.progress, required this.onClose, required this.theme, required this.session});

  final double progress;
  final VoidCallback onClose;
  final RebiTheme theme;
  final StorySession session;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final total = session.chapter.beats.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 20, 4),
      child: Row(children: [
        IconButton(
          tooltip: i18n.t('mobileJourney.close'),
          onPressed: onClose,
          icon: Icon(LucideIcons.x, color: Tw.gray500),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Semantics(
            label: i18n.t('mobileJourney.progressLabel', {'done': (progress * total).round(), 'total': total}),
            excludeSemantics: true,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: SizedBox(
                height: 12,
                child: Stack(children: [
                  Positioned.fill(child: ColoredBox(color: Tw.gray100)),
                  AnimatedFractionallySizedBox(
                    duration: reduceMotion(context) ? Duration.zero : const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                    widthFactor: progress.clamp(.04, 1.0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(color: theme.primary, borderRadius: BorderRadius.circular(999)),
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: Container(
                          // Çubuğun üstündeki ince ışık şeridi (düz renk, gradyan değil).
                          margin: const EdgeInsets.fromLTRB(8, 3, 8, 0),
                          height: 2.5,
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: .28), borderRadius: BorderRadius.circular(2)),
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// Rebi'nin konuşma balonu: yazı harf harf belirir (dokununca tamamlanır). "Animasyonları azalt" açıkken bir anda görünür.
class _SpeechBubble extends StatefulWidget {
  const _SpeechBubble({super.key, required this.text, required this.onDone});

  final String text;
  final VoidCallback onDone;

  @override
  State<_SpeechBubble> createState() => _SpeechBubbleState();
}

class _SpeechBubbleState extends State<_SpeechBubble> {
  Timer? _timer;
  int _shown = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_timer != null || _shown > 0) return;
    if (reduceMotion(context)) {
      _complete();
      return;
    }
    _timer = Timer.periodic(const Duration(milliseconds: 22), (t) {
      if (!mounted) return t.cancel();
      setState(() => _shown = (_shown + 1).clamp(0, widget.text.length));
      if (_shown >= widget.text.length) _complete();
    });
  }

  void _complete() {
    _timer?.cancel();
    _timer = null;
    _shown = widget.text.length;
    if (mounted) setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onDone());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final full = widget.text;
    return GestureDetector(
      onTap: _shown < full.length ? _complete : null,
      child: Semantics(
        liveRegion: true,
        label: full,
        excludeSemantics: true,
        child: CustomPaint(
          painter: _BubbleTail(color: Tw.surface, border: Tw.gray200),
          child: Container(
            margin: const EdgeInsets.only(left: 8, bottom: 28),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            decoration: BoxDecoration(
              color: Tw.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Tw.gray200, width: 1.5),
            ),
            // Tam metin görünmez yer tutucu olarak altta durur: balon yazarken büyümez, satırlar zıplamaz.
            child: Stack(children: [
              Opacity(opacity: 0, child: Text(full, style: _style)),
              Text(full.substring(0, _shown), style: _style),
            ]),
          ),
        ),
      ),
    );
  }

  static TextStyle get _style => tx(16, w: 5, c: Tw.gray900, h: 1.45);
}

/// Balonun sol alttaki kuyruğu (Rebi'ye doğru).
class _BubbleTail extends CustomPainter {
  _BubbleTail({required this.color, required this.border});

  final Color color;
  final Color border;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height - 28 - 22;
    final path = Path()
      ..moveTo(9.5, y)
      ..lineTo(0, y + 18)
      ..lineTo(9.5, y + 12);
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      Path()
        ..moveTo(9, y)
        ..lineTo(0, y + 18)
        ..lineTo(9, y + 12),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round
        ..color = border,
    );
  }

  @override
  bool shouldRepaint(covariant _BubbleTail old) => old.color != color || old.border != border;
}

class _TipCard extends StatelessWidget {
  const _TipCard({required this.beat, required this.theme});

  final StoryBeat beat;
  final RebiTheme theme;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: RebiMascot(size: 92, mood: beat.mood, semanticLabel: i18n.t('mobileJourney.mascotName'))),
        const SizedBox(height: 12),
        MergeSemantics(
          child: Semantics(
            liveRegion: true,
            child: RCard(
              color: theme.primaryLight,
              borderColor: theme.cardBorder,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(journeyIcon(beat.icon), size: 18, color: theme.primaryDark),
                  const SizedBox(width: 8),
                  Expanded(child: Text(brandCaps(i18n.t('mobileJourney.tipEyebrow'), i18n.lang), style: tx(11, w: 7, c: theme.primaryDark, ls: 1.2))),
                ]),
                if (beat.title != null) ...[
                  const SizedBox(height: 10),
                  Text(beat.title!, style: heading(22, c: theme.primaryDark)),
                ],
                const SizedBox(height: 8),
                Text(beat.text, style: tx(15, c: theme.primaryDark, h: relaxed)),
              ]),
            ),
          ),
        ),
      ],
    );
  }
}

class _Options extends StatelessWidget {
  const _Options({required this.beat, required this.picked, required this.revealed, required this.theme, required this.onPick});

  final StoryBeat beat;
  final String? picked;
  final bool revealed;
  final RebiTheme theme;
  final ValueChanged<String>? onPick;

  @override
  Widget build(BuildContext context) {
    final graded = beat.graded;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final o in beat.options)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _OptionTile(
              text: o.text,
              state: !revealed
                  ? (o.id == picked ? _OptState.picked : _OptState.idle)
                  : graded && o.correct
                      ? _OptState.right
                      : o.id == picked
                          ? (graded ? _OptState.wrong : _OptState.picked)
                          : _OptState.dim,
              theme: theme,
              onTap: onPick == null ? null : () => onPick!(o.id),
            ),
          ),
      ],
    );
  }
}

enum _OptState { idle, picked, right, wrong, dim }

class _OptionTile extends StatelessWidget {
  const _OptionTile({required this.text, required this.state, required this.theme, required this.onTap});

  final String text;
  final _OptState state;
  final RebiTheme theme;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (bg, border, ink, icon) = switch (state) {
      _OptState.idle => (Tw.surface, Tw.gray200, Tw.gray800, null),
      _OptState.picked => (theme.primaryLight, theme.fg, theme.primaryDark, null),
      _OptState.right => (Tw.emerald50, Tw.emerald500, Tw.emerald800, LucideIcons.circleCheck),
      _OptState.wrong => (Tw.orange50, Tw.orange500, Tw.orange800, LucideIcons.circleX),
      _OptState.dim => (Tw.surface, Tw.gray100, Tw.gray400, null),
    };
    final i18n = context.i18n;
    return Semantics(
      selected: state == _OptState.picked,
      value: switch (state) {
        _OptState.right => i18n.t('mobileJourney.a11y.right'),
        _OptState.wrong => i18n.t('mobileJourney.a11y.wrong'),
        _ => null,
      },
      child: Pressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: border, width: state == _OptState.idle || state == _OptState.dim ? 1.5 : 2),
            // Duolingo'nun "basılabilir" alt kenarı: düz, gölgesiz bir çizgi.
            boxShadow: state == _OptState.dim ? null : [BoxShadow(color: border, offset: const Offset(0, 3))],
          ),
          child: Row(children: [
            Expanded(child: Text(text, style: tx(15, w: 6, c: ink, h: snug))),
            if (icon != null) Icon(icon, color: ink, size: 20),
          ]),
        ),
      ),
    );
  }
}

/// Sıralama: üstte dizilen adımlar (numaralı), altta kalan adımlar. Dokununca yer değiştirir.
class _OrderBoard extends StatelessWidget {
  const _OrderBoard({
    required this.steps,
    required this.placed,
    required this.locked,
    required this.theme,
    required this.onPlace,
    required this.onRemove,
    required this.onReset,
  });

  final List<String> steps;
  final List<String> placed;
  final bool locked;
  final RebiTheme theme;
  final ValueChanged<String> onPlace;
  final ValueChanged<String> onRemove;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final pool = steps.where((s) => !placed.contains(s)).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Tw.gray50,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Tw.gray200, width: 1.5),
          ),
          child: placed.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(10),
                  child: Text(i18n.t('mobileJourney.orderHint'), style: tx(13.5, c: Tw.gray500)),
                )
              : Semantics(
                  liveRegion: true,
                  label: i18n.t('mobileJourney.a11y.placed', {'steps': placed.join(', ')}),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    for (var i = 0; i < placed.length; i++)
                      _StepChip(
                        label: '${i + 1}. ${placed[i]}',
                        filled: true,
                        theme: theme,
                        onTap: locked ? null : () => onRemove(placed[i]),
                      ),
                  ]),
                ),
        ),
        const SizedBox(height: 16),
        Wrap(spacing: 8, runSpacing: 10, children: [
          for (final s in pool) _StepChip(label: s, filled: false, theme: theme, onTap: locked ? null : () => onPlace(s)),
        ]),
        if (placed.isNotEmpty && !locked)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: onReset,
              icon: Icon(LucideIcons.rotateCcw, size: 16, color: Tw.gray500),
              label: Text(i18n.t('mobileJourney.orderReset'), style: tx(13, w: 6, c: Tw.gray600)),
            ),
          ),
      ],
    );
  }
}

class _StepChip extends StatelessWidget {
  const _StepChip({required this.label, required this.filled, required this.theme, required this.onTap});

  final String label;
  final bool filled;
  final RebiTheme theme;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: filled ? theme.primaryLight : Tw.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: filled ? theme.fg : Tw.gray200, width: 1.5),
          boxShadow: [BoxShadow(color: filled ? theme.fg : Tw.gray200, offset: const Offset(0, 3))],
        ),
        child: Text(label, style: tx(14.5, w: 6, c: filled ? theme.primaryDark : Tw.gray800)),
      ),
    );
  }
}

class _QuestCard extends StatelessWidget {
  const _QuestCard({required this.beat, required this.theme});

  final StoryBeat beat;
  final RebiTheme theme;

  @override
  Widget build(BuildContext context) {
    return RCard(
      borderColor: theme.fg,
      borderWidth: 1.5,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: theme.primaryLight, shape: BoxShape.circle),
          child: Icon(LucideIcons.target, color: theme.primaryDark, size: 22),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (beat.title != null) Text(beat.title!, style: heading(18)),
            const SizedBox(height: 4),
            Text(beat.text, style: tx(14, c: Tw.gray700, h: snug)),
          ]),
        ),
      ]),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.child, this.color});

  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      width: double.infinity,
      decoration: BoxDecoration(
        color: color ?? Brand.paper,
        border: Border(top: BorderSide(color: color == null ? Tw.gray100 : Colors.transparent)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: SizedBox(width: double.infinity, child: child))),
    );
  }
}

/// Bölüm sonu: Rebi kutlar, yaprak sayacı dolar, seri ve görev özetlenir. Kutlama bağırmaz: zıplama + tek vuruş.
class _RewardView extends StatelessWidget {
  const _RewardView({
    required this.chapter,
    required this.result,
    required this.gain,
    required this.seals,
    required this.theme,
    required this.next,
    required this.onNext,
    required this.onDone,
  });

  final StoryChapter chapter;
  final ChapterResult result;
  final JourneyGain gain;

  /// Bu bölümle kazanılan yeni mühürler (ünite bitti, seri eşiği…).
  final List<SealDef> seals;
  final RebiTheme theme;
  final StoryChapter? next;
  final ValueChanged<StoryChapter> onNext;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    final still = reduceMotion(context);
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
            child: Column(
              children: [
                Reveal(scaleFrom: .8, child: RebiMascot(size: 150, mood: MascotMood.celebrate, semanticLabel: i18n.t('mobileJourney.mascotName'))),
                const SizedBox(height: 16),
                Reveal(
                  delay: const Duration(milliseconds: 150),
                  child: Semantics(
                    header: true,
                    liveRegion: true,
                    child: Text(i18n.t('mobileJourney.rewardTitle'), textAlign: TextAlign.center, style: heading(30)),
                  ),
                ),
                const SizedBox(height: 4),
                Text(chapter.title, textAlign: TextAlign.center, style: tx(15, c: Tw.gray500)),
                const SizedBox(height: 28),
                Reveal(
                  delay: const Duration(milliseconds: 300),
                  child: Row(children: [
                    Expanded(
                      child: _StatTile(
                        icon: LucideIcons.leaf,
                        color: Tw.emerald500,
                        tint: Tw.emerald50,
                        ink: Tw.emerald800,
                        value: gain.leaves,
                        animate: !still,
                        format: (v) => i18n.t('mobileJourney.rewardLeaves', {'count': v}),
                        label: i18n.t('mobileJourney.leavesLabel'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _StatTile(
                        icon: LucideIcons.flame,
                        color: Tw.amber500,
                        tint: Tw.amber50,
                        ink: Tw.amber800,
                        value: gain.streak,
                        animate: false,
                        format: (v) => i18n.t('mobileJourney.streakDays', {'count': v}),
                        label: i18n.t('mobileJourney.streakLabel'),
                      ),
                    ),
                  ]),
                ),
                if (seals.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Reveal(
                    delay: const Duration(milliseconds: 450),
                    child: Semantics(
                      container: true,
                      label: [for (final s in seals) i18n.t('mobileJourney.seals.newSeal', {'name': sealTitle(s, i18n)})].join('. '),
                      excludeSemantics: true,
                      child: Column(children: [
                        Text(brandCaps(i18n.t('mobileJourney.seals.newSeals'), i18n.lang), style: tx(11, w: 7, c: theme.fg, ls: 1.2)),
                        const SizedBox(height: 10),
                        Wrap(spacing: 20, runSpacing: 12, alignment: WrapAlignment.center, children: [
                          for (final s in seals)
                            SizedBox(
                              width: 110,
                              child: Column(children: [
                                SealBadge(icon: journeyIcon(s.icon), size: 72, animate: true),
                                const SizedBox(height: 6),
                                Text(sealTitle(s, i18n), textAlign: TextAlign.center, style: tx(13, w: 7, c: Tw.gray800, h: tight)),
                              ]),
                            ),
                        ]),
                      ]),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                if (gain.firstTime && result.perfect)
                  _Line(icon: LucideIcons.sparkles, text: i18n.t('mobileJourney.rewardPerfect', {'count': JourneyRules.perfectBonus})),
                if (!gain.firstTime) _Line(icon: LucideIcons.rotateCcw, text: i18n.t('mobileJourney.rewardReplay')),
                if (result.acceptedQuests.isNotEmpty) _Line(icon: LucideIcons.target, text: i18n.t('mobileJourney.rewardQuest')),
              ],
            ),
          ),
        ),
        _BottomBar(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (next != null) ...[
              PrimaryButton(
                color: theme.primary,
                label: i18n.t('mobileJourney.nextChapter'),
                trailingIcon: LucideIcons.arrowRight,
                onPressed: () => onNext(next!),
              ),
              const SizedBox(height: 4),
              TextButton(onPressed: onDone, child: Text(i18n.t('mobileJourney.backToPath'), style: tx(14, w: 6, c: Tw.gray600))),
            ] else
              PrimaryButton(color: theme.primary, label: i18n.t('mobileJourney.backToPath'), onPressed: onDone),
          ]),
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.color,
    required this.tint,
    required this.ink,
    required this.value,
    required this.animate,
    required this.format,
    required this.label,
  });

  final IconData icon;
  final Color color;
  final Color tint;
  final Color ink;
  final int value;
  final bool animate;
  final String Function(int) format;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$label: ${format(value)}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
        decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(20), border: Border.all(color: color.withValues(alpha: .4), width: 1.5)),
        child: Column(children: [
          Icon(icon, color: color, size: 24),
          const SizedBox(height: 8),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: animate ? 0 : value.toDouble(), end: value.toDouble()),
            duration: Duration(milliseconds: animate ? 900 : 0),
            curve: Curves.easeOutCubic,
            builder: (context, v, _) => Text(
              format(v.round()),
              textAlign: TextAlign.center,
              style: tx(18, w: 8, c: ink).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
          const SizedBox(height: 2),
          Text(label, style: tx(12, w: 6, c: ink.withValues(alpha: .8))),
        ]),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, size: 16, color: Tw.gray500),
        const SizedBox(width: 8),
        Flexible(child: Text(text, textAlign: TextAlign.center, style: tx(13.5, c: Tw.gray600, h: snug))),
      ]),
    );
  }
}
