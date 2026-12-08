import 'package:flutter/material.dart';

import '../brand/mascot.dart';
import '../brand/palette.dart';
import '../brand/seal_badge.dart';
import '../tw.dart';

/// Rebi'nin anlık tepkisi: ekranın altından yükselen, ~3 sn kalan ve kendiliğinden inen küçük sahne (rutin bloğu bitti,
/// yeni mühür…). Derin orman zeminli hap, üstünden taşan kutlayan Rebi ve tek cümle; mühür varsa sağda basılır.
///
/// Dokunmayı engellemez (altındaki "Yaptım" dock'u ve gezinme çalışmaya devam eder), ekran okuyucuya bir kez okunur.
/// Zamanlayıcı yerine tek bir animasyonla yönetilir; "animasyonları azalt" açıkken kayma yoktur ama okunacak kadar kalır.
class RebiCheer {
  RebiCheer._();

  static OverlayEntry? _current;

  /// Testler: ekranda bir tepki var mı.
  static bool get visible => _current != null;

  /// [bottom] alttaki sabit çubukların (gezinme + dock) yüksekliği; tepki onların üstünde durur.
  static void show(
    BuildContext context, {
    required String text,
    MascotMood mood = MascotMood.celebrate,
    IconData? sealIcon,
    double bottom = 160,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    hide();
    late final _CheerEntry entry;
    entry = _CheerEntry(
      builder: (_) => _Cheer(
        text: text,
        mood: mood,
        sealIcon: sealIcon,
        bottom: bottom,
        onDone: () {
          if (_current == entry) _current = null;
          entry.removeOnce();
        },
      ),
    );
    _current = entry;
    overlay.insert(entry);
  }

  static void hide() {
    final e = _current;
    _current = null;
    if (e is _CheerEntry) e.removeOnce();
  }
}

/// Yenisi eskisinin yerine geçerken eski sahnenin animasyonu iptal edilir ve kapanış geri çağrısı yine çalışır;
/// kaplama girdisi yalnızca bir kez kaldırılır.
class _CheerEntry extends OverlayEntry {
  _CheerEntry({required super.builder});

  bool _removed = false;

  void removeOnce() {
    if (_removed) return;
    _removed = true;
    remove();
  }
}

class _Cheer extends StatefulWidget {
  const _Cheer({required this.text, required this.mood, required this.sealIcon, required this.bottom, required this.onDone});

  final String text;
  final MascotMood mood;
  final IconData? sealIcon;
  final double bottom;
  final VoidCallback onDone;

  @override
  State<_Cheer> createState() => _CheerState();
}

class _CheerState extends State<_Cheer> with SingleTickerProviderStateMixin {
  // `preserve`: erişilebilirlikte animasyonlar kısaltılsa da mesaj okunacak kadar kalır.
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3400),
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  void initState() {
    super.initState();
    _c.forward().whenCompleteOrCancel(widget.onDone);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    return Positioned(
      left: 16,
      right: 16,
      bottom: inset + widget.bottom,
      child: IgnorePointer(
        child: Semantics(
          liveRegion: true,
          label: widget.text,
          excludeSemantics: true,
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, child) {
              final t = _c.value;
              final rise = Curves.easeOutBack.transform((t / .12).clamp(0.0, 1.0));
              final fall = Curves.easeIn.transform(((t - .88) / .12).clamp(0.0, 1.0));
              final opacity = (still ? 1.0 : rise.clamp(0.0, 1.0)) * (1 - fall);
              final dy = still ? 0.0 : (1 - rise) * 48 + fall * 24;
              return Opacity(opacity: opacity.clamp(0.0, 1.0), child: Transform.translate(offset: Offset(0, dy), child: child));
            },
            // Material: kaplamada metin teması (Inter) ve alt çizgisiz stil için.
            child: Material(
              type: MaterialType.transparency,
              child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      margin: const EdgeInsets.only(top: 22),
                      padding: EdgeInsets.fromLTRB(92, 16, widget.sealIcon == null ? 20 : 12, 16),
                      decoration: BoxDecoration(
                        color: Tw.dark ? Brand.forestDeep : Brand.forest,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: Brand.cream.withValues(alpha: .14)),
                      ),
                      child: Row(children: [
                        Expanded(
                          child: Text(
                            widget.text,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: tx(15, w: 6, c: Brand.cream, h: snug),
                          ),
                        ),
                        if (widget.sealIcon != null) ...[
                          const SizedBox(width: 10),
                          SealBadge(icon: widget.sealIcon!, size: 48, animate: true),
                        ],
                      ]),
                    ),
                    Positioned(
                      left: 8,
                      top: -14,
                      child: RebiMascot(size: 76, mood: widget.mood, activeFor: const Duration(milliseconds: 3200)),
                    ),
                  ],
                ),
              ),
            ),
            ),
          ),
        ),
      ),
    );
  }
}
