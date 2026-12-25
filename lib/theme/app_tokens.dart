import 'package:flutter/material.dart';

/// Design tokens from docs/design.md, exposed as a [ThemeExtension].
///
/// This is the only place in the new theme files where colour hex literals
/// may appear. Widgets must read colours from `AppTokens.of(context)`.
@immutable
class AppTokens extends ThemeExtension<AppTokens> {
  // Compile-time colour values, usable inside const widgets.
  static const Color cBg = Color(0xFF0B0B0C);
  static const Color cSurface = Color(0xFF141416);
  static const Color cSurfaceAlt = Color(0xFF1D1D20);
  static const Color cBorder = Color(0xFF2A2A2E);
  static const Color cText = Color(0xFFF2F2F3);
  static const Color cTextMuted = Color(0xFF9A9AA1);
  static const Color cAccent = Color(0xFFECECEE);
  static const Color cOnAccent = Color(0xFF0B0B0C);
  static const Color cDanger = Color(0xFFFF7B7B);
  static const Color cWarn = Color(0xFFF2B26B);
  static const Color cWarnSoft = Color(0xFF2E2112);
  static const Color cOk = Color(0xFF7BD8A4);
  static const Color cShadow = Color(0x1A000000);
  static const Color cTransparent = Color(0x00000000);

  const AppTokens({
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.borderStrong,
    required this.text,
    required this.textMuted,
    required this.accent,
    required this.accentSoft,
    required this.onAccent,
    required this.ok,
    required this.okSoft,
    required this.warn,
    required this.warnSoft,
    required this.danger,
    required this.dangerSoft,
  });

  /// The dark graphite palette from design.md section 2.
  static const AppTokens graphite = AppTokens(
    bg: cBg,
    surface: cSurface,
    surfaceAlt: cSurfaceAlt,
    border: cBorder,
    borderStrong: Color(0xFF6A6A72),
    text: cText,
    textMuted: cTextMuted,
    accent: cAccent,
    accentSoft: Color(0xFF26262A),
    onAccent: cOnAccent,
    ok: cOk,
    okSoft: Color(0xFF12261C),
    warn: cWarn,
    warnSoft: cWarnSoft,
    danger: cDanger,
    dangerSoft: Color(0xFF301717),
  );

  final Color bg;
  final Color surface;
  final Color surfaceAlt;
  final Color border;

  /// Interactive boundary: input outlines, outline buttons, selected cards.
  /// `border` stays for decorative dividers only.
  final Color borderStrong;
  final Color text;
  final Color textMuted;
  final Color accent;
  final Color accentSoft;
  final Color onAccent;
  final Color ok;
  final Color okSoft;
  final Color warn;
  final Color warnSoft;
  final Color danger;
  final Color dangerSoft;

  /// Spacing scale from design.md section 4.
  static const double spacing4 = 4;
  static const double spacing8 = 8;
  static const double spacing12 = 12;
  static const double spacing16 = 16;
  static const double spacing20 = 20;
  static const double spacing24 = 24;

  /// Corner radii from design.md section 4.
  static const double radiusChip = 10;
  static const double radiusCard = 16;
  static const double radiusBubble = 18;
  static const double radiusInput = 26;
  static const double radiusSheet = 26;
  static const double radiusButton = 14;

  /// Bundled font family from design.md section 3.
  static const String fontFamily = 'Inter';

  static const double _lineHeight = 1.4;

  // Weights follow design.md's 400/500/600 assets: reading text is regular,
  // emphasis uses medium, titles use semibold.
  static const TextStyle caption = TextStyle(
    fontFamily: fontFamily,
    fontSize: 12,
    height: _lineHeight,
    fontWeight: FontWeight.w400,
  );
  static const TextStyle bodySmall = TextStyle(
    fontFamily: fontFamily,
    fontSize: 13,
    height: _lineHeight,
    fontWeight: FontWeight.w400,
  );
  static const TextStyle body = TextStyle(
    fontFamily: fontFamily,
    fontSize: 15,
    height: _lineHeight,
    fontWeight: FontWeight.w400,
  );
  static const TextStyle bodyLarge = TextStyle(
    fontFamily: fontFamily,
    fontSize: 16,
    height: _lineHeight,
    fontWeight: FontWeight.w500,
  );
  static const TextStyle title = TextStyle(
    fontFamily: fontFamily,
    fontSize: 20,
    height: _lineHeight,
    fontWeight: FontWeight.w600,
  );
  static const TextStyle headline = TextStyle(
    fontFamily: fontFamily,
    fontSize: 26,
    height: _lineHeight,
    fontWeight: FontWeight.w600,
  );

  /// Message text uses the taller 1.5 line height from design.md section 3.
  static const TextStyle messageText = TextStyle(
    fontFamily: fontFamily,
    fontSize: 15,
    height: 1.5,
    fontWeight: FontWeight.w400,
  );

  @override
  AppTokens copyWith({
    Color? bg,
    Color? surface,
    Color? surfaceAlt,
    Color? border,
    Color? borderStrong,
    Color? text,
    Color? textMuted,
    Color? accent,
    Color? accentSoft,
    Color? onAccent,
    Color? ok,
    Color? okSoft,
    Color? warn,
    Color? warnSoft,
    Color? danger,
    Color? dangerSoft,
  }) {
    return AppTokens(
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      surfaceAlt: surfaceAlt ?? this.surfaceAlt,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      text: text ?? this.text,
      textMuted: textMuted ?? this.textMuted,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      onAccent: onAccent ?? this.onAccent,
      ok: ok ?? this.ok,
      okSoft: okSoft ?? this.okSoft,
      warn: warn ?? this.warn,
      warnSoft: warnSoft ?? this.warnSoft,
      danger: danger ?? this.danger,
      dangerSoft: dangerSoft ?? this.dangerSoft,
    );
  }

  @override
  AppTokens lerp(covariant AppTokens? other, double t) {
    if (other == null) {
      return this;
    }
    return AppTokens(
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceAlt: Color.lerp(surfaceAlt, other.surfaceAlt, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      text: Color.lerp(text, other.text, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      ok: Color.lerp(ok, other.ok, t)!,
      okSoft: Color.lerp(okSoft, other.okSoft, t)!,
      warn: Color.lerp(warn, other.warn, t)!,
      warnSoft: Color.lerp(warnSoft, other.warnSoft, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
    );
  }
}

/// Pip's colours. Fixed on purpose (design.md section 6: not themed).
abstract final class PipColors {
  static const Color body = Color(0xFFE6E7EA);
  static const Color bodyShade = Color(0xFFC4C6CC);
  static const Color face = Color(0xFF1C1C1E);
  static const Color eye = Color(0xFFF5F6F8);
  static const Color bulbOn = Color(0xFF2ECC71);
  static const Color bulbIdle = Color(0xFF8A8F98);
}
