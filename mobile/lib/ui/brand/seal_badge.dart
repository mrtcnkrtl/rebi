import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../tw.dart';
import 'motion.dart';
import 'palette.dart';

/// Yolculuk mührü: koyu orman diski, ince halka, iki yana açılan defne yaprakları ve ortada çizgi ikon (karşılamadaki
/// "hazır" mührüyle aynı dil). Kazanılmamış mühür yalnızca kesik çizgili soluk bir dairedir. [animate] true ise mühür
/// "basılır": disk büyür, halka çizilir, yapraklar açılır (bir kez; "animasyonları azalt" açıkken doğrudan son hâl).
class SealBadge extends StatefulWidget {
  const SealBadge({super.key, required this.icon, this.earned = true, this.size = 64, this.animate = false});

  final IconData icon;
  final bool earned;
  final double size;
  final bool animate;

  @override
  State<SealBadge> createState() => _SealBadgeState();
}

class _SealBadgeState extends State<SealBadge> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100), value: widget.animate ? 0 : 1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.value < 1 && !_c.isAnimating) {
      if (reduceMotion(context)) {
        _c.value = 1;
      } else {
        _c.forward();
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: s,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value;
            final iconIn = Curves.easeOutBack.transform(((t - .45) / .4).clamp(0.0, 1.0));
            return Stack(alignment: Alignment.center, children: [
              CustomPaint(size: Size.square(s), painter: _SealPainter(t, earned: widget.earned, dark: Tw.dark)),
              Transform.scale(
                scale: widget.earned ? iconIn : 1,
                child: Icon(widget.icon, size: s * .32, color: widget.earned ? Brand.cream : Tw.gray300),
              ),
            ]);
          },
        ),
      ),
    );
  }
}

class _SealPainter extends CustomPainter {
  const _SealPainter(this.t, {required this.earned, required this.dark});

  final double t;
  final bool earned;
  final bool dark;

  double _iv(double a, double b, [Curve curve = Curves.easeOutCubic]) => curve.transform(((t - a) / (b - a)).clamp(0.0, 1.0));

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    if (!earned) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = Tw.gray300;
      const n = 22;
      for (var i = 0; i < n; i++) {
        final a = i / n * math.pi * 2;
        canvas.drawArc(Rect.fromCircle(center: c, radius: r * .7), a, math.pi * 2 / n * .55, false, p);
      }
      return;
    }
    final disc = _iv(0, .35, Curves.easeOutBack);
    final ring = _iv(.15, .7);
    final leaves = _iv(.6, 1, Curves.easeOutBack);
    if (leaves > 0) {
      final leafPaint = Paint()..color = Brand.tealDeep;
      for (final side in [-1.0, 1.0]) {
        canvas.save();
        canvas.translate(c.dx + side * r * .62, c.dy + r * .5);
        final lift = .45 + .3 * leaves;
        canvas.rotate(side > 0 ? -lift : math.pi + lift);
        final len = r * .48 * leaves;
        canvas.drawPath(
          Path()
            ..moveTo(0, 0)
            ..quadraticBezierTo(len * .45, -len * .32, len, 0)
            ..quadraticBezierTo(len * .45, len * .32, 0, 0),
          leafPaint,
        );
        canvas.restore();
      }
    }
    canvas.drawCircle(c, r * .7 * disc, Paint()..color = dark ? Brand.tealDeep : Brand.forest);
    // diskin üstünde çok ince iç çizgi: basılmış mühür hissi
    if (disc > .9) {
      canvas.drawCircle(
        c,
        r * .58,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Brand.cream.withValues(alpha: .25),
      );
    }
    if (ring > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r * .88),
        -math.pi / 2,
        math.pi * 2 * ring,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round
          ..color = Brand.tealDeep.withValues(alpha: .8),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SealPainter old) => old.t != t || old.earned != earned || old.dark != dark;
}
