import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart' show AppleLogoPainter;

import '../../core/i18n.dart';
import '../../ui/brand/brand_button.dart';
import '../../ui/brand/brand_mark.dart';
import '../../ui/brand/motion.dart';
import '../../ui/brand/palette.dart';
import '../../ui/brand/public_top_bar.dart';
import '../../ui/tw.dart';

// Giriş / kayıt ekranının yapı taşları (`AuthScreen` yalnızca kipleri ve akışı yönetir).

/// Üst sahne: derin orman yeşili zemin, krem Fraunces başlık ve sağ üstte çok silik dev "R" monogramı.
/// Monogram sayfa açılırken kendini çizer (tek, sakin hareket); mod değişince yalnızca başlık yumuşakça değişir.
class AuthStage extends StatelessWidget {
  const AuthStage({super.key, required this.modeKey, required this.compact, required this.title, required this.subtitle, required this.onBack});

  final String modeKey;

  /// Kayıt formu uzundur: sahne kısa kalır. Diğer kiplerde ekran yüksekliğinin ~%40'ına uzar, başlık alta oturur.
  final bool compact;
  final String title;
  final String subtitle;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    // Doğal yükseklik: durum çubuğu + üst çubuk (60) + boşluk + başlık bloğu (~75) + alt pay. Fazlası başlığın üstüne eklenir.
    final natural = top + 60 + 22 + 75 + 52;
    final extra = compact ? 0.0 : (MediaQuery.sizeOf(context).height * .40 - natural).clamp(0.0, 150.0);
    return Stack(
      children: [
        const Positioned(right: -90, top: -20, child: DrawnWatermark(size: 300)),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: top),
            Reveal(offset: Offset.zero, child: PublicTopBar(onBack: onBack, onDark: true)),
            AnimatedPadding(
              duration: const Duration(milliseconds: 360),
              curve: Curves.easeOutCubic,
              padding: EdgeInsets.fromLTRB(26, 22 + extra, 26, 52),
              child: AnimatedSize(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topLeft,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SlideTransition(position: Tween<Offset>(begin: const Offset(0, .14), end: Offset.zero).animate(anim), child: child),
                  ),
                  child: Column(
                    key: ValueKey(modeKey),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Brand.serif(38, ls: -1.2, h: 1.05, color: Brand.cream)),
                      const SizedBox(height: 10),
                      Text(subtitle, style: tx(16.5, c: Brand.cream.withValues(alpha: .74), h: 1.45)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Altı çizili metin eylemi (parolamı unuttum, tekrar gönder…); dokunma alanı en az 48 dp.
class AuthTextAction extends StatelessWidget {
  const AuthTextAction({super.key, required this.label, required this.onTap, this.busy = false});

  final String label;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    // Kapalı (ör. yeniden gönderme bekleme süresinde) eylem soluk görünür; yükleniyorsa normal kalır.
    final dim = onTap == null && !busy;
    return Semantics(
      button: true,
      enabled: !dim,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Opacity(
              opacity: dim ? .5 : 1,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (busy) ...[
                    SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Brand.ink)),
                    const SizedBox(width: 8),
                  ],
                  Flexible(child: BrandLinkText(label, size: 14)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Yüzen etiketli, yumuşak çerçeveli alan; odaklanınca çerçeve koyulaşır.
class AuthField extends StatelessWidget {
  const AuthField({
    super.key,
    required this.label,
    this.icon,
    required this.controller,
    this.keyboardType,
    this.textInputAction,
    this.textCapitalization = TextCapitalization.none,
    this.autofillHints,
    this.validator,
    this.obscure = false,
    this.autocorrect = true,
    this.enableSuggestions = true,
    this.suffix,
    this.onSubmitted,
    this.onChanged,
    this.inputFormatters,
    this.textAlign = TextAlign.start,
    this.textStyle,
  });

  final String label;

  /// Yoksa alanın başında simge bulunmaz (ortalanmış kod alanı).
  final IconData? icon;
  final TextEditingController controller;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final TextCapitalization textCapitalization;
  final Iterable<String>? autofillHints;
  final FormFieldValidator<String>? validator;
  final bool obscure;
  final bool autocorrect;
  final bool enableSuggestions;
  final Widget? suffix;
  final ValueChanged<String>? onSubmitted;
  final ValueChanged<String>? onChanged;
  final List<TextInputFormatter>? inputFormatters;
  final TextAlign textAlign;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder border(Color c, [double w = 1.2]) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: c, width: w),
        );
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      textCapitalization: textCapitalization,
      autofillHints: autofillHints,
      validator: validator,
      obscureText: obscure,
      autocorrect: autocorrect,
      enableSuggestions: enableSuggestions,
      onFieldSubmitted: onSubmitted,
      onChanged: onChanged,
      inputFormatters: inputFormatters,
      textAlign: textAlign,
      cursorColor: Brand.teal,
      style: textStyle ?? tx(16.5, w: 5, c: Brand.ink),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: tx(15.5, c: Brand.inkSoft),
        floatingLabelStyle: tx(14, w: 6, c: Brand.ink),
        floatingLabelAlignment: icon == null ? FloatingLabelAlignment.center : null,
        filled: true,
        fillColor: Brand.surface,
        contentPadding: EdgeInsets.symmetric(horizontal: icon == null ? 16 : 4, vertical: icon == null ? 17 : 19),
        prefixIcon: icon == null
            ? null
            : Padding(padding: const EdgeInsetsDirectional.only(start: 16, end: 10), child: Icon(icon, size: 19, color: Brand.inkSoft)),
        prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
        suffixIcon: suffix,
        errorStyle: tx(12, w: 5, c: Tw.red600),
        enabledBorder: border(Brand.ink.withValues(alpha: .12)),
        focusedBorder: border(Brand.ink, 1.6),
        errorBorder: border(Tw.red500),
        focusedErrorBorder: border(Tw.red500, 1.7),
        border: border(Brand.ink.withValues(alpha: .12)),
      ),
    );
  }
}

/// Parola gücü: dört parçalı ince çubuk ve kısa bir etiket; boşken kural ipucu gösterilir.
class PasswordStrengthMeter extends StatelessWidget {
  const PasswordStrengthMeter({super.key, required this.level});

  final int level;

  @override
  Widget build(BuildContext context) {
    final i18n = context.i18n;
    if (level == 0) {
      return Text(i18n.t('mobileAuth.strengthHint'), style: tx(12, c: Brand.inkSoft, h: snug));
    }
    final colors = [Tw.red500, Tw.amber500, Tw.teal500, Tw.emerald500];
    final labels = ['mobileAuth.strengthWeak', 'mobileAuth.strengthFair', 'mobileAuth.strengthFair', 'mobileAuth.strengthStrong'];
    final color = colors[level - 1];
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              for (var i = 0; i < 4; i++)
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    height: 4,
                    margin: EdgeInsets.only(right: i < 3 ? 5 : 0),
                    decoration: BoxDecoration(color: i < level ? color : Brand.inkFaint, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Text(i18n.t(labels[level - 1]), style: tx(12, w: 7, c: color)),
      ],
    );
  }
}

/// "Google ile devam et": Google'ın marka kuralına uygun açık zeminli düğme (çok renkli "G" + metin). Tema koyuysa
/// da zemin beyaz kalır; Google logosu koyu zeminde tanınmaz.
class GoogleButton extends StatelessWidget {
  const GoogleButton({super.key, required this.label, required this.onPressed, this.loading = false});

  final String label;
  final VoidCallback? onPressed;
  final bool loading;

  static const _ink = Color(0xFF1F1F1F);

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      onTap: enabled ? onPressed : null,
      child: AnimatedOpacity(
        opacity: enabled || loading ? 1 : .42,
        duration: const Duration(milliseconds: 200),
        child: Pressable(
          onTap: enabled ? onPressed : null,
          scale: .98,
          child: Container(
            constraints: const BoxConstraints(minHeight: 54),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(27),
              border: Border.all(color: const Color(0xFF747775).withValues(alpha: .55), width: 1.2),
            ),
            child: loading
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: _ink))
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(width: 20, height: 20, child: CustomPaint(painter: GoogleLogoPainter())),
                      const SizedBox(width: 12),
                      Flexible(child: Text(label, textAlign: TextAlign.center, style: tx(16, w: 6, c: _ink, ls: .1))),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Google'ın dört renkli "G" logosu (48×48 tasarım ölçüsünden ölçeklenir).
class GoogleLogoPainter extends CustomPainter {
  const GoogleLogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 48, size.height / 48);
    canvas.drawPath(
      Path()
        ..moveTo(24, 9.5)
        ..cubicTo(27.54, 9.5, 30.71, 10.72, 33.21, 13.1)
        ..lineTo(40.06, 6.25)
        ..cubicTo(35.9, 2.38, 30.47, 0, 24, 0)
        ..cubicTo(14.62, 0, 6.51, 5.38, 2.56, 13.22)
        ..lineTo(10.54, 19.41)
        ..cubicTo(12.43, 13.72, 17.74, 9.5, 24, 9.5)
        ..close(),
      Paint()..color = const Color(0xFFEA4335),
    );
    canvas.drawPath(
      Path()
        ..moveTo(46.98, 24.55)
        ..cubicTo(46.98, 22.98, 46.83, 21.46, 46.6, 20)
        ..lineTo(24, 20)
        ..lineTo(24, 29.02)
        ..lineTo(36.94, 29.02)
        ..cubicTo(36.36, 31.98, 34.68, 34.5, 32.16, 36.2)
        ..lineTo(39.89, 42.2)
        ..cubicTo(44.4, 38.02, 46.98, 31.84, 46.98, 24.55)
        ..close(),
      Paint()..color = const Color(0xFF4285F4),
    );
    canvas.drawPath(
      Path()
        ..moveTo(10.53, 28.59)
        ..cubicTo(10.05, 27.14, 9.77, 25.6, 9.77, 24)
        ..cubicTo(9.77, 22.4, 10.04, 20.86, 10.53, 19.41)
        ..lineTo(2.55, 13.22)
        ..cubicTo(0.92, 16.46, 0, 20.12, 0, 24)
        ..cubicTo(0, 27.88, 0.92, 31.54, 2.56, 34.78)
        ..lineTo(10.53, 28.59)
        ..close(),
      Paint()..color = const Color(0xFFFBBC05),
    );
    canvas.drawPath(
      Path()
        ..moveTo(24, 48)
        ..cubicTo(30.48, 48, 35.93, 45.87, 39.89, 42.19)
        ..lineTo(32.16, 36.19)
        ..cubicTo(30.01, 37.64, 27.24, 38.49, 24, 38.49)
        ..cubicTo(17.74, 38.49, 12.43, 34.27, 10.53, 28.58)
        ..lineTo(2.55, 34.77)
        ..cubicTo(6.51, 42.62, 14.62, 48, 24, 48)
        ..close(),
      Paint()..color = const Color(0xFF34A853),
    );
  }

  @override
  bool shouldRepaint(GoogleLogoPainter oldDelegate) => false;
}

/// "Apple ile devam et": Apple'ın marka kuralına uygun siyah zeminli düğme (beyaz Apple logosu + metin).
/// Tema açık olsa da zemin siyah kalır; Apple logosu için izin verilen biçimler siyah zemin/beyaz logo,
/// beyaz zemin/siyah logo ve çerçeveli beyazdır. Logo yolu `sign_in_with_apple` paketinin resmî
/// [AppleLogoPainter]'ındandır (elle çizilmiş bir kopya değil).
class AppleButton extends StatelessWidget {
  const AppleButton({super.key, required this.label, required this.onPressed, this.loading = false});

  final String label;
  final VoidCallback? onPressed;
  final bool loading;

  static const _bg = Color(0xFF000000);

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      onTap: enabled ? onPressed : null,
      child: AnimatedOpacity(
        opacity: enabled || loading ? 1 : .42,
        duration: const Duration(milliseconds: 200),
        child: Pressable(
          onTap: enabled ? onPressed : null,
          scale: .98,
          child: Container(
            constraints: const BoxConstraints(minHeight: 54),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: _bg, borderRadius: BorderRadius.circular(27)),
            child: loading
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Apple logosu metnin büyüklüğüne göre biraz yukarıda durur (gövdesi yaprağıyla birlikte).
                      const Padding(
                        padding: EdgeInsets.only(bottom: 2),
                        child: SizedBox(
                          width: 17,
                          height: 20,
                          child: CustomPaint(painter: AppleLogoPainter(color: Colors.white)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(child: Text(label, textAlign: TextAlign.center, style: tx(16, w: 6, c: Colors.white, ls: .1))),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// İki giriş yolu arasındaki ayraç: ince çizgi — "veya e-postayla" — ince çizgi.
class OrDivider extends StatelessWidget {
  const OrDivider({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final line = Expanded(child: Container(height: 1, color: Brand.inkFaint));
    return Row(
      children: [
        line,
        Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text(label, style: tx(13, w: 5, c: Brand.inkSoft))),
        line,
      ],
    );
  }
}
