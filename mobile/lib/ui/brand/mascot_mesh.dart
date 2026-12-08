import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// Rebi'nin 3B motoru: küçük, bağımlılıksız bir üçgen ağı işleyicisi.
///
/// Gövde bir **dönel yüzeydir**: 2B damla profili dikey eksen etrafında döndürülür (41 halka × 40 dilim). Kollar elipsoid,
/// yapraklar kıvrık şeritlerdir. Her karede köşeler döndürülür (bakış: sapma/yunuslama, kamera hafif yukarıdan), perspektifle
/// izdüşürülür, köşe başına ışıklandırılır (ana ışık sol üstten, damlanın içinden geçip sağ altta toplanan ışık, Fresnel kenar
/// ışığı, Blinn-Phong parlaması, alt yüzde ortam gölgesi) ve `Canvas.drawVertices` ile tek çağrıda çizilir. Gövde dışbükey
/// olduğu için arka yüz ayıklama derinlik sıralamasına gerek bırakmaz.
///
/// Birimler eski 2B çizimle aynıdır: 100 genişliğinde kutu; gövde tabanı ekranda y=108, ucu y=20. Model uzayında y yukarı,
/// z izleyiciye doğrudur; gövde ekseni x=0.

/// Kamera: göz ekseni y=[eyeY] yüksekliğinde, [eyeZ] uzaklıkta.
const double eyeY = 44;
const double eyeZ = 240;

/// Yüzün merkezi (model yüksekliği; ekranda y=74).
const double faceH = 34;

/// Köşe dizisi + üçgenler. [pos] ve [nrm] x,y,z üçlüleri.
class MeshData {
  MeshData(this.pos, this.nrm, this.tris);

  final Float64List pos;
  final Float64List nrm;
  final Uint16List tris;

  int get count => pos.length ~/ 3;
}

/// Gövde ağı ve yüz eşlemesi için profil (uçtan tabana: yarıçap, yükseklik, profil normali).
class DropBody {
  DropBody._(this.mesh, this.r, this.h, this.nr, this.nh, this.rings, this.segments);

  final MeshData mesh;
  final List<double> r, h, nr, nh;
  final int rings, segments;

  static final DropBody shared = _build();

  static DropBody _build() {
    Offset cubic(Offset a, Offset b, Offset c, Offset d, double t) {
      final u = 1 - t;
      return a * (u * u * u) + b * (3 * u * u * t) + c * (3 * u * t * t) + d * (t * t * t);
    }

    // Profil, 2B çizimdeki damlanın sağ yarısı (ekran koordinatı → r = x-50, h = 108-y).
    final pts = <Offset>[];
    const top = 24, bottom = 16;
    for (var i = 0; i <= top; i++) {
      // Uca yakın daha sık örnek: sivri uç pürüzsüz kalsın.
      final t = math.pow(i / top, 1.35).toDouble();
      final p = cubic(const Offset(50, 20), const Offset(58, 30), const Offset(88, 52), const Offset(88, 76), t);
      pts.add(Offset(p.dx - 50, 108 - p.dy));
    }
    for (var i = 1; i <= bottom; i++) {
      final p = cubic(const Offset(88, 76), const Offset(88, 96), const Offset(71, 108), const Offset(50, 108), i / bottom);
      pts.add(Offset(p.dx - 50, 108 - p.dy));
    }
    final r = <double>[], h = <double>[], nr = <double>[], nh = <double>[];
    for (var i = 0; i < pts.length; i++) {
      final a = pts[math.max(i - 1, 0)], b = pts[math.min(i + 1, pts.length - 1)];
      final dr = b.dx - a.dx, dh = b.dy - a.dy;
      final len = math.sqrt(dr * dr + dh * dh);
      r.add(pts[i].dx);
      h.add(pts[i].dy);
      nr.add(-dh / len);
      nh.add(dr / len);
    }
    const segs = 40;
    final rings = pts.length;
    final pos = Float64List(rings * segs * 3), nrm = Float64List(rings * segs * 3);
    for (var i = 0; i < rings; i++) {
      for (var j = 0; j < segs; j++) {
        final phi = 2 * math.pi * j / segs;
        final c = math.cos(phi), s = math.sin(phi);
        final o = (i * segs + j) * 3;
        pos[o] = r[i] * c;
        pos[o + 1] = h[i];
        pos[o + 2] = r[i] * s;
        nrm[o] = nr[i] * c;
        nrm[o + 1] = nh[i];
        nrm[o + 2] = nr[i] * s;
      }
    }
    final tris = <int>[];
    for (var i = 0; i < rings - 1; i++) {
      for (var j = 0; j < segs; j++) {
        final a = i * segs + j, b = i * segs + (j + 1) % segs, c = a + segs, d = b + segs;
        tris.addAll([a, c, b, b, c, d]);
      }
    }
    return DropBody._(MeshData(pos, nrm, Uint16List.fromList(tris)), r, h, nr, nh, rings, segs);
  }

  /// [height] yüksekliğindeki yarıçap ve profil normali (doğrusal ara değer).
  (double r, double nr, double nh) at(double height) {
    for (var i = 1; i < h.length; i++) {
      if (h[i] <= height) {
        final t = (height - h[i]) / (h[i - 1] - h[i]);
        double mix(List<double> l) => l[i] + (l[i - 1] - l[i]) * t;
        return (mix(r), mix(nr), mix(nh));
      }
    }
    return (r.last, nr.last, nh.last);
  }
}

/// Elipsoid (kol): merkez orijinde, yarı eksenler [a], [b], [c].
MeshData ellipsoid(double a, double b, double c, {int lat = 9, int lon = 14}) {
  final n = (lat + 1) * lon;
  final pos = Float64List(n * 3), nrm = Float64List(n * 3);
  for (var i = 0; i <= lat; i++) {
    final th = math.pi * i / lat;
    for (var j = 0; j < lon; j++) {
      final ph = 2 * math.pi * j / lon;
      final x = math.sin(th) * math.cos(ph), y = math.cos(th), z = math.sin(th) * math.sin(ph);
      final o = (i * lon + j) * 3;
      pos[o] = a * x;
      pos[o + 1] = b * y;
      pos[o + 2] = c * z;
      final nx = x / a, ny = y / b, nz = z / c;
      final l = math.sqrt(nx * nx + ny * ny + nz * nz);
      nrm[o] = nx / l;
      nrm[o + 1] = ny / l;
      nrm[o + 2] = nz / l;
    }
  }
  final tris = <int>[];
  for (var i = 0; i < lat; i++) {
    for (var j = 0; j < lon; j++) {
      final a0 = i * lon + j, b0 = i * lon + (j + 1) % lon, c0 = a0 + lon, d0 = b0 + lon;
      tris.addAll([a0, c0, b0, b0, c0, d0]);
    }
  }
  return MeshData(pos, nrm, Uint16List.fromList(tris));
}

/// Görünüm dönüşümü: sapma (bakış sağ/sol) → gövde yunuslaması (bakış yukarı/aşağı, tabana yakın eksen) → kamera eğimi.
class MeshView {
  MeshView({required double yaw, required double pitch, double camera = .13})
      : _cy = math.cos(yaw),
        _sy = math.sin(yaw),
        _cp = math.cos(pitch),
        _sp = math.sin(pitch),
        _cc = math.cos(camera),
        _sc = math.sin(camera);

  final double _cy, _sy, _cp, _sp, _cc, _sc;
  static const _pitchPivot = 30.0;

  /// Model noktası → görünüm uzayı.
  (double, double, double) point(double x, double y, double z) {
    final x1 = x * _cy + z * _sy, z1 = -x * _sy + z * _cy;
    final y1 = y - _pitchPivot;
    final y2 = y1 * _cp - z1 * _sp + _pitchPivot, z2 = y1 * _sp + z1 * _cp;
    final y3 = y2 - eyeY;
    return (x1, y3 * _cc - z2 * _sc + eyeY, y3 * _sc + z2 * _cc);
  }

  /// Model yönü (normal) → görünüm uzayı.
  (double, double, double) dir(double x, double y, double z) {
    final x1 = x * _cy + z * _sy, z1 = -x * _sy + z * _cy;
    final y2 = y * _cp - z1 * _sp, z2 = y * _sp + z1 * _cp;
    return (x1, y2 * _cc - z2 * _sc, y2 * _sc + z2 * _cc);
  }

  /// Görünüm noktası → ekran (100 genişliğinde kutu).
  static Offset project(double x, double y, double z) {
    final f = eyeZ / (eyeZ - z);
    return Offset(50 + x * f, 108 - (eyeY + (y - eyeY) * f));
  }

  /// Yüzey göze dönük mü (> 0) — perspektifle doğru arka yüz testi.
  static double facing(double x, double y, double z, double nx, double ny, double nz) =>
      nx * -x + ny * (eyeY - y) + nz * (eyeZ - z);
}

/// Malzeme: ışık rampası (gölge → orta → aydınlık) ve efekt güçleri.
class MeshMaterial {
  const MeshMaterial(this.lo, this.mid, this.hi, {this.shadow, this.caustic = 0, this.spec = 0, this.rim = 0, this.rimColor});

  final Color lo, mid, hi;
  final Color? shadow;
  final double caustic, spec, rim;
  final Color? rimColor;
}

// Işıklar (görünüm uzayı, birim vektör). Ana ışık sol üst önden; yarım vektör izleyiciyle arasında.
const _lx = -.497, _ly = .616, _lz = .611;
const _hx = -.282, _hy = .350, _hz = .893;
// Damlanın içinden geçen ışık sağ altta toplanır.
const _cx = .446, _cy = -.531, _cz = .720;

/// Köşe rengi (ARGB).
int shade(double nx, double ny, double nz, MeshMaterial m, {double alpha = 1}) {
  final d = nx * _lx + ny * _ly + nz * _lz;
  final w = ((d + .28) / 1.28).clamp(0.0, 1.0);
  final Color a, b;
  final double t;
  if (w < .6) {
    a = m.lo;
    b = m.mid;
    t = w / .6;
  } else {
    a = m.mid;
    b = m.hi;
    t = (w - .6) / .4;
  }
  var r = a.r + (b.r - a.r) * t, g = a.g + (b.g - a.g) * t, bl = a.b + (b.b - a.b) * t;
  void mix(Color c, double k) {
    if (k <= 0) return;
    r += (c.r - r) * k;
    g += (c.g - g) * k;
    bl += (c.b - bl) * k;
  }

  final sh = m.shadow;
  if (sh != null) mix(sh, ((-ny - .15) / .85).clamp(0.0, 1.0) * .45);
  if (m.caustic > 0) {
    final cd = math.max(0.0, nx * _cx + ny * _cy + nz * _cz);
    mix(m.hi, math.pow(cd, 6) * m.caustic);
  }
  final rc = m.rimColor;
  if (rc != null && m.rim > 0) {
    final f = math.pow(1 - nz.clamp(0.0, 1.0), 3).toDouble();
    mix(rc, f * (nx * .55 - ny * .35 + .3).clamp(0.0, 1.0) * m.rim);
  }
  if (m.spec > 0) {
    final s = math.max(0.0, nx * _hx + ny * _hy + nz * _hz);
    mix(const Color(0xFFFFFFFF), math.pow(s, 40) * m.spec);
  }
  int ch(double v) => (v * 255).round().clamp(0, 255);
  return ((alpha * 255).round() << 24) | (ch(r) << 16) | (ch(g) << 8) | ch(bl);
}

/// Bir ağın görünüm uzayındaki hâli: ekran noktaları, normaller, göze dönüklük.
class MeshFrame {
  MeshFrame(this.screen, this.vz, this.normals, this.facing);

  final Float32List screen;

  /// Görünüm uzayında z (derinlik).
  final Float64List vz;
  final Float64List normals;
  final Float64List facing;
}

/// [mesh]'i [view]'dan geçirir. [local] verilirse önce model köşeleri ona uğrar (kolun omuzdaki dönüşü gibi).
MeshFrame transformMesh(MeshData mesh, MeshView view, {(double, double, double) Function(double, double, double)? local, (double, double, double) Function(double, double, double)? localDir}) {
  final n = mesh.count;
  final screen = Float32List(n * 2);
  final vz = Float64List(n), normals = Float64List(n * 3), facing = Float64List(n);
  for (var i = 0; i < n; i++) {
    var (x, y, z) = (mesh.pos[i * 3], mesh.pos[i * 3 + 1], mesh.pos[i * 3 + 2]);
    var (nx, ny, nz) = (mesh.nrm[i * 3], mesh.nrm[i * 3 + 1], mesh.nrm[i * 3 + 2]);
    if (local != null) (x, y, z) = local(x, y, z);
    if (localDir != null) (nx, ny, nz) = localDir(nx, ny, nz);
    final (px, py, pz) = view.point(x, y, z);
    final (qx, qy, qz) = view.dir(nx, ny, nz);
    final s = MeshView.project(px, py, pz);
    screen[i * 2] = s.dx;
    screen[i * 2 + 1] = s.dy;
    vz[i] = pz;
    normals[i * 3] = qx;
    normals[i * 3 + 1] = qy;
    normals[i * 3 + 2] = qz;
    facing[i] = MeshView.facing(px, py, pz, qx, qy, qz);
  }
  return MeshFrame(screen, vz, normals, facing);
}

/// Göze dönük üçgenleri ışıklandırıp çizer. [twoSided] (yaprak) ayıklamaz, arka yüzü ters normalle aydınlatır.
void drawMesh(Canvas canvas, MeshData mesh, MeshFrame f, MeshMaterial m, {bool twoSided = false, double alpha = 1}) {
  final n = mesh.count;
  final colors = Int32List(n);
  for (var i = 0; i < n; i++) {
    var nx = f.normals[i * 3], ny = f.normals[i * 3 + 1], nz = f.normals[i * 3 + 2];
    if (twoSided && f.facing[i] < 0) {
      nx = -nx;
      ny = -ny;
      nz = -nz;
    }
    colors[i] = shade(nx, ny, nz, m, alpha: alpha);
  }
  final List<int> visible;
  if (twoSided) {
    visible = mesh.tris;
  } else {
    visible = <int>[];
    final t = mesh.tris;
    for (var i = 0; i < t.length; i += 3) {
      if (f.facing[t[i]] + f.facing[t[i + 1]] + f.facing[t[i + 2]] > 0) visible.addAll([t[i], t[i + 1], t[i + 2]]);
    }
  }
  if (visible.isEmpty) return;
  final v = Vertices.raw(VertexMode.triangles, f.screen, colors: colors, indices: Uint16List.fromList(visible));
  canvas.drawVertices(v, BlendMode.dst, Paint());
  v.dispose();
}
