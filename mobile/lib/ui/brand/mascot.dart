import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/story/mascot_mood.dart';
import '../tw.dart';
import 'mascot_mesh.dart';
import 'motion.dart';

export '../../core/story/mascot_mood.dart';

/// Rebi: hikâye modülünün ve koç kartının karakteri. Bir çiy damlası; üstünde iki yapraklı filiz.
///
/// Gerçek 3B (Faz 8): gövde, kollar ve yapraklar üçgen ağı olarak her karede döndürülür, perspektifle izdüşürülür ve köşe
/// başına ışıklandırılır (`mascot_mesh.dart`; varlık yok, ağ yok, paket yok). [lookAt] ile karakter gerçekten döner; yüz
/// gövde yüzeyine çizildiği için kenara doğru kıvrılır. Sürekli hareket (nefes, göz kırpma, filiz salınımı, konuşma, zıplama)
/// tek bir zamanlayıcıdan gelir; "animasyonları azalt" açıkken ya da [animate] false iken karakter durağandır. Tasarımcı eliyle
/// bir Rive/glTF varlığı gelirse aynı arayüzün arkasına takılır (bkz. `docs/MOBIL-HIKAYE-MODULU.md`).
class RebiMascot extends StatefulWidget {
  const RebiMascot({
    super.key,
    this.mood = MascotMood.idle,
    this.size = 120,
    this.lookAt = Offset.zero,
    this.talking = false,
    this.animate = true,
    this.activeFor,
    this.semanticLabel,
  });

  final MascotMood mood;

  /// Karakterin genişliği; yükseklik `size * 1.18` (filiz ve gölge dahil).
  final double size;

  /// Bakış yönü, -1…1 (x: sol/sağ, y: yukarı/aşağı).
  final Offset lookAt;

  /// true iken ağız konuşur gibi açılıp kapanır.
  final bool talking;
  final bool animate;

  /// Verilirse sürekli hareket bu kadar sürer, sonra karakter durur (ruh hâli değişince yeniden başlar). Sürekli açık
  /// kalan ekranlarda (Bugün) pil ve kare harcamamak için.
  final Duration? activeFor;
  final String? semanticLabel;

  static double heightFor(double size) => size * 1.18;

  @override
  State<RebiMascot> createState() => _RebiMascotState();
}

class _RebiMascotState extends State<RebiMascot> with TickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(vsync: this, duration: const Duration(seconds: 60));

  /// Ruh hâli değişince eski ve yeni yüz arasında kısa geçiş.
  late final AnimationController _blend = AnimationController(vsync: this, duration: const Duration(milliseconds: 260), value: 1);
  MascotMood _from = MascotMood.idle;

  /// Zıplama (cheer/celebrate'e geçişte bir kez).
  late final AnimationController _hop = AnimationController(vsync: this, duration: const Duration(milliseconds: 720));

  bool _still = false;

  @override
  void initState() {
    super.initState();
    _from = widget.mood;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = !widget.animate || reduceMotion(context);
    if (_still) {
      _clock.stop();
    } else if (!_clock.isAnimating) {
      _run();
    }
  }

  void _run() {
    final limit = widget.activeFor;
    if (limit == null) {
      _clock.repeat();
    } else {
      // Saat kaldığı yerden sınır kadar ilerler ve durur (zamanlayıcı yok).
      final span = limit.inMilliseconds / _clock.duration!.inMilliseconds;
      final from = _clock.value >= 1 - span ? 0.0 : _clock.value;
      _clock.value = from;
      _clock.animateTo(from + span, duration: limit);
    }
  }

  @override
  void didUpdateWidget(covariant RebiMascot old) {
    super.didUpdateWidget(old);
    if (old.animate != widget.animate) didChangeDependencies();
    if (old.mood != widget.mood) {
      _from = old.mood;
      if (_still) {
        _blend.value = 1;
      } else {
        _blend.forward(from: 0);
        if (widget.activeFor != null && !_clock.isAnimating) _run();
        if (widget.mood == MascotMood.cheer || widget.mood == MascotMood.celebrate) _hop.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    _blend.dispose();
    _hop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.size;
    final h = RebiMascot.heightFor(w);
    final painter = AnimatedBuilder(
      animation: Listenable.merge([_clock, _blend, _hop]),
      builder: (context, _) => CustomPaint(
        size: Size(w, h),
        painter: MascotPainter(
          mood: widget.mood,
          from: _from,
          blend: Curves.easeOut.transform(_blend.value),
          time: _still ? 0 : _clock.value * 60,
          hop: _hop.isAnimating ? _hop.value : 0,
          lookAt: widget.lookAt,
          talking: widget.talking && !_still,
          dark: Tw.dark,
        ),
      ),
    );
    return Semantics(
      image: widget.semanticLabel != null,
      label: widget.semanticLabel,
      excludeSemantics: true,
      child: RepaintBoundary(child: SizedBox(width: w, height: h, child: painter)),
    );
  }
}

// Karakter paleti (yalnızca bu çizimde; ekran kodu `Tw`/`Brand` kullanır).
const _bodyLight = Color(0xFFE3F5EF);
const _bodyMid = Color(0xFF9FD9CB);
const _bodyDeep = Color(0xFF3FA294);
const _bodyShadow = Color(0xFF1B6F65);
const _rim = Color(0xFFFBF7F0);
const _ink = Color(0xFF0B3D38);
const _leaf = Color(0xFF2F7A4C);
const _leafLight = Color(0xFF7DBE7A);
const _leafDark = Color(0xFF235E3B);
const _blush = Color(0xFFF2A99B);
const _mouthIn = Color(0xFF7A2E2A);
const _tongue = Color(0xFFE88B7E);

const _bodyMat = MeshMaterial(_bodyDeep, _bodyMid, _bodyLight, shadow: _bodyShadow, caustic: .4, spec: .85, rim: .8, rimColor: _rim);
const _bodyMatDark = MeshMaterial(_bodyShadow, _bodyDeep, _bodyMid, shadow: Color(0xFF0E4A43), caustic: .45, spec: .6, rim: .45, rimColor: _rim);
const _armMat = MeshMaterial(_bodyDeep, _bodyMid, Color(0xFFC4EAE0), shadow: _bodyShadow, spec: .5, rim: .5, rimColor: _rim);
const _armMatDark = MeshMaterial(_bodyShadow, _bodyDeep, _bodyMid, shadow: Color(0xFF0E4A43), spec: .35, rim: .3, rimColor: _rim);
const _leafMat = MeshMaterial(_leafDark, _leaf, _leafLight, spec: .25);

final MeshData _arm = ellipsoid(5, 8.5, 5);

/// Çizimi yapan ressam. Testlerde ve galeride doğrudan kullanılabilsin diye açıktır.
///
/// Gerçek 3B: gövde, kollar ve yapraklar üçgen ağıdır (`mascot_mesh.dart`); yüz gövde yüzeyine "çizilir" (yüz koordinatları
/// yüzeydeki açı/yüksekliğe eşlenip izdüşürülür), bu yüzden Rebi dönünce yüz kürenin üstünde kıvrılır ve kenarda daralır.
/// Nefes, zıplamadaki ezilip uzama ve gövde eğimi tuvalde; bakış (sapma/yunuslama) 3B dönüşümde.
class MascotPainter extends CustomPainter {
  MascotPainter({
    required this.mood,
    MascotMood? from,
    this.blend = 1,
    this.time = 0,
    this.hop = 0,
    this.lookAt = Offset.zero,
    this.talking = false,
    this.dark = false,
  }) : from = from ?? mood;

  final MascotMood mood;
  final MascotMood from;
  final double blend;

  /// Saniye cinsinden geçen süre (döngüsel hareketler için).
  final double time;

  /// Zıplamanın ilerlemesi (0…1; 0 = zıplama yok).
  final double hop;
  final Offset lookAt;
  final bool talking;
  final bool dark;

  // Gövde 100×118 birimlik bir kutuda çizilir.
  static const _w = 100.0;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / _w;
    canvas.save();
    canvas.scale(k);

    final look = Offset(lookAt.dx.clamp(-1.0, 1.0), lookAt.dy.clamp(-1.0, 1.0));
    final excited = mood == MascotMood.cheer || mood == MascotMood.celebrate;

    // Nefes: dikeyde %2 uzayıp kısalır. Heyecanlıyken daha hızlı; uykuluyken daha yavaş ve derin.
    final breathRate = mood == MascotMood.sleepy ? 1.1 : (excited ? 3.4 : 1.9);
    final breath = math.sin(time * breathRate) * (mood == MascotMood.sleepy ? .03 : .018);

    // Zıplama: önce çömel (ezil), sonra yüksel (uza), in ve otur.
    var lift = 0.0, squash = 0.0;
    if (hop > 0) {
      if (hop < .18) {
        squash = math.sin(hop / .18 * math.pi / 2) * .12;
      } else if (hop < .78) {
        final p = (hop - .18) / .6;
        lift = math.sin(p * math.pi) * 22;
        squash = -math.sin(p * math.pi) * .08 * (1 - p);
      } else {
        final p = (hop - .78) / .22;
        squash = math.sin(p * math.pi) * .09;
      }
    }
    // Kutlamada sürekli küçük sekme.
    if (mood == MascotMood.celebrate && hop == 0 && time > 0) {
      final b = (math.sin(time * 5.2)).abs();
      lift += b * 6;
      squash += (1 - b) * .03;
    }

    final sy = 1 + breath - squash;
    final sx = 1 - breath * .6 + squash * .7;

    // Temas gölgesi: yükseldikçe küçülür ve solar.
    final shadowK = 1 - (lift / 30).clamp(0.0, .6);
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(50, 111), width: 62 * shadowK * sx, height: 8.5 * shadowK),
      Paint()
        ..color = (dark ? Colors.black : _ink).withValues(alpha: (dark ? .45 : .17) * shadowK)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );

    // Bakış: gövde gerçekten döner. Boşta çok hafif salınır; düşünürken yana, endişede aşağı bakar.
    final alive = time > 0;
    final yaw = look.dx * .42 +
        (alive ? math.sin(time * .6) * .07 : 0) +
        (mood == MascotMood.celebrate && alive ? math.sin(time * 4) * .12 : 0) +
        _lerpMood((m) => m == MascotMood.think ? -.22 : 0);
    final pitch = look.dy * .22 + _lerpMood((m) => switch (m) { MascotMood.concerned => .1, MascotMood.sleepy => .12, _ => 0 });
    final view = MeshView(yaw: yaw, pitch: pitch);

    // Gövde eğimi ekran düzleminde (taban pivot); ezilme yerden olur.
    final tilt = look.dx * .03 + (mood == MascotMood.think ? -.07 : 0) + (mood == MascotMood.concerned ? .04 : 0);
    canvas.save();
    canvas.translate(50, 108 - lift);
    canvas.rotate(tilt);
    canvas.scale(sx, sy);
    canvas.translate(-50, -108);

    final body = DropBody.shared;
    final frame = transformMesh(body.mesh, view);
    final arms = _arms(view);
    for (final a in arms.where((a) => !a.front)) {
      drawMesh(canvas, _arm, a.frame, dark ? _armMatDark : _armMat);
    }
    drawMesh(canvas, body.mesh, frame, dark ? _bodyMatDark : _bodyMat);
    _outline(canvas, body, frame);
    _glint(canvas, frame);
    _sprout(canvas, view);
    _face(canvas, _FaceMap(body, view), look);
    for (final a in arms.where((a) => a.front)) {
      drawMesh(canvas, _arm, a.frame, dark ? _armMatDark : _armMat);
    }

    canvas.restore();
    canvas.restore();
  }

  /// Silüet çizgisi: her halkada yüzeyin göze dönüklüğünün işaret değiştirdiği iki nokta (sol/sağ) birleşir.
  void _outline(Canvas c, DropBody b, MeshFrame f) {
    final left = <Offset>[], right = <Offset>[];
    final s = b.segments;
    for (var i = 1; i < b.rings - 1; i++) {
      final hits = <Offset>[];
      for (var j = 0; j < s; j++) {
        final a = i * s + j, n = i * s + (j + 1) % s;
        final fa = f.facing[a], fb = f.facing[n];
        if ((fa > 0) == (fb > 0)) continue;
        final t = fa / (fa - fb);
        hits.add(Offset(
          f.screen[a * 2] + (f.screen[n * 2] - f.screen[a * 2]) * t,
          f.screen[a * 2 + 1] + (f.screen[n * 2 + 1] - f.screen[a * 2 + 1]) * t,
        ));
      }
      if (hits.length != 2) continue;
      hits.sort((p, q) => p.dx.compareTo(q.dx));
      left.add(hits[0]);
      right.add(hits[1]);
    }
    if (left.length < 3) return;
    final tip = Offset(f.screen[0], f.screen[1]);
    final path = Path()..moveTo(tip.dx, tip.dy);
    for (final p in left) {
      path.lineTo(p.dx, p.dy);
    }
    for (final p in right.reversed) {
      path.lineTo(p.dx, p.dy);
    }
    path.close();
    c.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .9
        ..strokeJoin = StrokeJoin.round
        ..color = _bodyShadow.withValues(alpha: dark ? .55 : .3),
    );
  }

  /// Islak parlama: yüzeyde ışığı göze yansıtan bölgenin ağırlıklı merkezi (köşeden köşeye zıplamaz) + küçük keskin nokta.
  void _glint(Canvas c, MeshFrame f) {
    var wx = 0.0, wy = 0.0, wsum = 0.0;
    final n = f.vz.length;
    for (var i = 0; i < n; i++) {
      if (f.facing[i] <= 0) continue;
      final d = f.normals[i * 3] * -.282 + f.normals[i * 3 + 1] * .35 + f.normals[i * 3 + 2] * .893;
      if (d <= .9) continue;
      final w = math.pow(d, 60).toDouble();
      wx += f.screen[i * 2] * w;
      wy += f.screen[i * 2 + 1] * w;
      wsum += w;
    }
    if (wsum == 0) return;
    final p = Offset(wx / wsum, wy / wsum);
    c.save();
    c.translate(p.dx, p.dy);
    c.rotate(-.55);
    c.drawOval(
      Rect.fromCenter(center: Offset.zero, width: 12, height: 19),
      Paint()
        ..color = Colors.white.withValues(alpha: dark ? .25 : .42)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    c.restore();
    c.drawCircle(p + const Offset(-3, -3.5), 2.5, Paint()..color = Colors.white.withValues(alpha: .9));
  }

  void _sprout(Canvas c, MeshView view) {
    final sway = math.sin(time * 1.6) * .12 + (mood == MascotMood.celebrate ? math.sin(time * 9) * .12 : 0);
    final droop = mood == MascotMood.sleepy ? .35 : (mood == MascotMood.concerned ? .18 : 0);
    // Gövdenin ucundan çıkar; salınım ekran düzleminde (model z ekseni etrafında).
    final rot = -sway * .4;
    final cr = math.cos(rot), sr = math.sin(rot);
    (double, double, double) stemPt(double x, double y) => (x * cr - y * sr, 87 + x * sr + y * cr, 0);
    Offset proj((double, double, double) p) {
      final (x, y, z) = view.point(p.$1, p.$2, p.$3);
      return MeshView.project(x, y, z);
    }

    final stem = Path();
    for (var i = 0; i <= 8; i++) {
      final t = i / 8;
      // (0,0) → (1,11), kontrol (-1,6)
      final x = 2 * (1 - t) * t * -1 + t * t * 1;
      final y = 2 * (1 - t) * t * 6 + t * t * 11;
      final p = proj(stemPt(x, y));
      i == 0 ? stem.moveTo(p.dx, p.dy) : stem.lineTo(p.dx, p.dy);
    }
    c.drawPath(
      stem,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..color = _leaf,
    );

    final base = stemPt(1, 10);
    for (final side in [-1.0, 1.0]) {
      // Ekranda yaprak ekseninin açısı (y aşağı); modelde y yukarı.
      final th = sway * .4 + side * (.75 + droop) + sway * side * .5 - (side > 0 ? .1 : 0) - math.pi / 2;
      final dx = math.cos(th), dy = -math.sin(th);
      final ex = -dy, ey = dx;
      final len = side < 0 ? 15.0 : 13.0;
      const steps = 8;
      final pos = Float64List((steps + 1) * 3 * 3), nrm = Float64List((steps + 1) * 3 * 3);
      for (var i = 0; i <= steps; i++) {
        final u = i / steps, s = u * len;
        final w = 13 * u * (1 - u);
        for (var k = 0; k < 3; k++) {
          final t = (k - 1) * w;
          // Kıvrım: uç öne, kenarlar geriye (çanak); yüzey normali kısmi türevlerden.
          final z = 2.2 * math.sin(math.pi * u) * side * .6 - .1 * t * t;
          final o = (i * 3 + k) * 3;
          pos[o] = base.$1 + dx * s + ex * t;
          pos[o + 1] = base.$2 + dy * s + ey * t;
          pos[o + 2] = z;
          final dzds = 2.2 * math.pi / len * math.cos(math.pi * u) * side * .6, dzdt = -.2 * t;
          var nx = -dzds * dx - dzdt * ex, ny = -dzds * dy - dzdt * ey, nz = 1.0;
          final l = math.sqrt(nx * nx + ny * ny + nz * nz);
          nrm[o] = nx / l;
          nrm[o + 1] = ny / l;
          nrm[o + 2] = nz / l;
        }
      }
      final tris = <int>[];
      for (var i = 0; i < steps; i++) {
        for (var k = 0; k < 2; k++) {
          final a = i * 3 + k, b = a + 1, cc = a + 3, d = b + 3;
          tris.addAll([a, cc, b, b, cc, d]);
        }
      }
      final mesh = MeshData(pos, nrm, Uint16List.fromList(tris));
      drawMesh(c, mesh, transformMesh(mesh, view), _leafMat, twoSided: true);
      // Damar
      final vein = Path();
      for (var i = 1; i <= 6; i++) {
        final o = (i * 3 + 1) * 3;
        final p = proj((pos[o], pos[o + 1], pos[o + 2]));
        i == 1 ? vein.moveTo(p.dx, p.dy) : vein.lineTo(p.dx, p.dy);
      }
      c.drawPath(
        vein,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .7
          ..color = Colors.white.withValues(alpha: .35),
      );
    }
  }

  /// Yüz: gözler, kaşlar, allık, ağız — yüzey koordinatlarında (u sağa, v aşağı; merkez ekranda (50,74)).
  void _face(Canvas c, _FaceMap f, Offset look) {
    // Göz kırpma: ~3,8 sn'de bir, 140 ms. Uykuluyken gözler yarı kapalı.
    final phase = time % 3.8;
    var open = phase < .14 ? (1 - math.sin(phase / .14 * math.pi)) : 1.0;
    open *= _lerpMood((m) => switch (m) {
          MascotMood.sleepy => .28,
          MascotMood.happy || MascotMood.cheer || MascotMood.celebrate => 0, // gülen göz (yay) — aşağıda
          _ => 1,
        });
    final smileEyes = _lerpMood((m) => (m == MascotMood.happy || m == MascotMood.cheer || m == MascotMood.celebrate) ? 1 : 0);

    // Allık
    final blushA = _lerpMood((m) => switch (m) {
          MascotMood.celebrate || MascotMood.cheer => .75,
          MascotMood.happy || MascotMood.wave || MascotMood.talk => .55,
          MascotMood.concerned => .25,
          _ => .4,
        });
    for (final x in [-19.0, 19.0]) {
      c.drawPath(
        f.poly(_ellipse(Offset(x, 7), 11, 6)),
        Paint()
          ..color = _blush.withValues(alpha: blushA * f.fade(x, 7))
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.6),
      );
    }

    // Gözler: bebekler bakış yönüne ayrıca kayar.
    final pupil = Offset(look.dx * 1.2, look.dy * 1.0);
    for (final x in [-12.0, 12.0]) {
      final center = Offset(x, -4) + pupil * .4;
      final a = f.fade(center.dx, center.dy);
      if (smileEyes < 1) {
        final h = 10.5 * open.clamp(.08, 1.0) * (1 - smileEyes);
        if (h > .6) {
          c.drawPath(f.poly(_ellipse(center, 7.6, h)), Paint()..color = _ink.withValues(alpha: a));
          if (h > 4) {
            c.drawPath(f.poly(_ellipse(center + const Offset(1.6, -2.2), 3.2, 3.2, 10)), Paint()..color = Colors.white.withValues(alpha: a));
            c.drawPath(f.poly(_ellipse(center + const Offset(-1.4, 2), 1.6, 1.6, 8)), Paint()..color = Colors.white.withValues(alpha: .7 * a));
          }
        }
      }
      if (smileEyes > 0) {
        // Gülen göz: ters U yay.
        c.drawPath(
          f.poly(_quad(Offset(center.dx - 4.4, center.dy + 1.5), Offset(center.dx, center.dy - 5.5), Offset(center.dx + 4.4, center.dy + 1.5)), close: false),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.4
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = _ink.withValues(alpha: smileEyes * a),
        );
      }
    }

    // Kaşlar: düşünürken biri kalkık, endişede içe doğru kalkık.
    final browA = _lerpMood((m) => (m == MascotMood.think || m == MascotMood.concerned) ? 1 : 0);
    if (browA > 0) {
      final brow = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..color = _ink.withValues(alpha: browA);
      final concerned = mood == MascotMood.concerned;
      c.drawPath(f.poly(_line(Offset(-16, concerned ? -12 : -14), Offset(-8, concerned ? -14.5 : -13)), close: false), brow);
      c.drawPath(f.poly(_line(Offset(8, concerned ? -14.5 : -16), Offset(16, concerned ? -12 : -14.5)), close: false), brow);
    }

    _mouth(c, f);
  }

  void _mouth(Canvas c, _FaceMap f) {
    // Konuşma: iki frekansın karışımı doğal bir açılıp kapanma verir.
    final talkOpen = talking ? ((math.sin(time * 17) * .5 + .5) * .7 + (math.sin(time * 7.3) * .5 + .5) * .3) : 0.0;
    final m = mood;
    final ink = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = _ink;

    if (talking || m == MascotMood.celebrate || m == MascotMood.cheer || m == MascotMood.wave) {
      final base = switch (m) {
        MascotMood.celebrate => 6.5,
        MascotMood.cheer => 5.5,
        MascotMood.wave => 3.0,
        _ => 1.2,
      };
      final h = base + talkOpen * 5;
      final width = 11.0 + (m == MascotMood.celebrate ? 2 : 0);
      final pts = [
        ..._quad(Offset(-width / 2, 6), const Offset(0, 6 - 1.2), Offset(width / 2, 6)),
        ..._quad(Offset(width / 2, 6), Offset(width / 2 - 1, 6 + h), Offset(0, 6 + h)).skip(1),
        ..._quad(Offset(0, 6 + h), Offset(-width / 2 + 1, 6 + h), Offset(-width / 2, 6)).skip(1),
      ];
      final open = f.poly(pts);
      c.drawPath(open, Paint()..color = _mouthIn);
      if (h > 4) {
        c.save();
        c.clipPath(open);
        c.drawPath(f.poly(_ellipse(Offset(0, 6 + h), width * .7, h * .8)), Paint()..color = _tongue);
        c.restore();
      }
      c.drawPath(open, ink..strokeWidth = 1.6);
      return;
    }
    switch (m) {
      case MascotMood.think:
        c.drawPath(f.poly(_quad(const Offset(-3, 9), const Offset(2, 7.5), const Offset(5, 8.5)), close: false), ink);
      case MascotMood.concerned:
        c.drawPath(f.poly(_quad(const Offset(-5, 10), const Offset(0, 6.5), const Offset(5, 10)), close: false), ink);
      case MascotMood.sleepy:
        c.drawPath(f.poly(_ellipse(const Offset(0, 9), 4, 3.4)), Paint()..color = _mouthIn);
      case MascotMood.happy:
        c.drawPath(f.poly(_quad(const Offset(-7, 6), const Offset(0, 13), const Offset(7, 6)), close: false), ink);
      default:
        c.drawPath(f.poly(_quad(const Offset(-5, 7), const Offset(0, 11), const Offset(5, 7)), close: false), ink);
    }
  }

  /// Kollar: gövdenin iki yanında küçük elipsoidler, omuzdan döner. El sallama / kutlamada kalkar.
  List<({MeshFrame frame, bool front})> _arms(MeshView view) {
    final wave = mood == MascotMood.wave;
    final up = mood == MascotMood.cheer || mood == MascotMood.celebrate;
    final think = mood == MascotMood.think;
    final out = <({MeshFrame frame, bool front})>[];
    for (final side in [-1.0, 1.0]) {
      // Sağ kol (side 1) el sallarken ve düşünürken öne geçer.
      final lifted = (wave && side > 0) || (think && side > 0);
      // Açı ekranda: 0'da kol aşağı sarkar, artı açı saat yönünde (sol kol dışa = artı, sağ kol dışa = eksi).
      double angle;
      if (up) {
        angle = -side * (2.3 + math.sin(time * 6 + side) * .18);
      } else if (wave && side > 0) {
        angle = -2.4 + math.sin(time * 9) * .45;
      } else if (think && side > 0) {
        angle = 2.5; // el çeneye
      } else {
        angle = -side * (.35 + math.sin(time * 1.9 + side) * .05);
      }
      // Model uzayında y yukarı: ekrandaki saat yönü dönüş = z etrafında eksi açı.
      final ca = math.cos(-angle), sa = math.sin(-angle);
      final px = side * 33.0, py = 26.0, pz = lifted ? 12.0 : 3.0;
      final frame = transformMesh(
        _arm,
        view,
        local: (x, y, z) {
          final ly = y - 9;
          return (px + x * ca - ly * sa, py + x * sa + ly * ca, pz + z);
        },
        localDir: (x, y, z) => (x * ca - y * sa, x * sa + y * ca, z),
      );
      // Öne kalkan kol ya da göze doğru dönen tarafın kolu gövdenin önünde çizilir.
      final center = view.point(px, py - 9, pz).$3;
      out.add((frame: frame, front: lifted || center > 26));
    }
    return out;
  }

  /// İki ruh hâli arasındaki sayısal geçiş.
  double _lerpMood(double Function(MascotMood m) f) => f(from) + (f(mood) - f(from)) * blend;

  @override
  bool shouldRepaint(covariant MascotPainter old) =>
      old.mood != mood ||
      old.from != from ||
      old.blend != blend ||
      old.time != time ||
      old.hop != hop ||
      old.lookAt != lookAt ||
      old.talking != talking ||
      old.dark != dark;
}

/// Yüz koordinatlarını (u sağa, v aşağı; birim = eski 2B çizim) gövde yüzeyine eşler ve izdüşürür.
class _FaceMap {
  _FaceMap(this.body, this.view);

  final DropBody body;
  final MeshView view;

  (Offset, double) _at(double u, double v) {
    final h = faceH - v;
    final (r, nr, nh) = body.at(h);
    // Yüzeyden çok az dışarıda (ince bir çıkartma gibi).
    final rr = r + .25;
    final phi = math.pi / 2 - u / rr;
    final c = math.cos(phi), s = math.sin(phi);
    final (x, y, z) = view.point(rr * c, h, rr * s);
    final (_, _, nz) = view.dir(nr * c, nh, nr * s);
    return (MeshView.project(x, y, z), nz);
  }

  Path poly(List<Offset> uv, {bool close = true}) {
    final path = Path();
    for (var i = 0; i < uv.length; i++) {
      final (p, _) = _at(uv[i].dx, uv[i].dy);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    if (close) path.close();
    return path;
  }

  /// Yüzey kenara döndükçe özellik solar (göze dönük olmayan yüzde çizim yok).
  double fade(double u, double v) => (_at(u, v).$2 / .25).clamp(0.0, 1.0);
}

List<Offset> _ellipse(Offset c, double w, double h, [int n = 20]) => [
      for (var i = 0; i < n; i++) c + Offset(math.cos(2 * math.pi * i / n) * w / 2, math.sin(2 * math.pi * i / n) * h / 2),
    ];

List<Offset> _quad(Offset a, Offset ctrl, Offset b, [int n = 10]) => [
      for (var i = 0; i <= n; i++)
        a * ((1 - i / n) * (1 - i / n)) + ctrl * (2 * (1 - i / n) * (i / n)) + b * ((i / n) * (i / n)),
    ];

List<Offset> _line(Offset a, Offset b, [int n = 4]) => [for (var i = 0; i <= n; i++) Offset.lerp(a, b, i / n)!];
