import 'package:flutter/material.dart';

/// Tokens da identidade Casa do Futuro, os MESMOS valores do portal
/// (ponto_eletronico_portal/src/styles/index.css) e do tablet
/// (lib/app/ui/theme.dart). Nenhuma cor literal fora deste arquivo.
@immutable
class CdfColors extends ThemeExtension<CdfColors> {
  const CdfColors({
    required this.bg,
    required this.paper,
    required this.ink,
    required this.sub,
    required this.line,
    required this.successBg,
    required this.success,
    required this.orangeSoft,
    required this.orangeStrong,
    required this.warn,
    required this.warnSoft,
    required this.danger,
    required this.dangerSoft,
  });

  final Color bg, paper, ink, sub, line, successBg, success, orangeSoft, warn, warnSoft, danger, dangerSoft;

  /// Texto e links na cor da marca, com contraste AA sobre a superfície.
  final Color orangeStrong;

  /// Laranja da marca: ação central e ação principal (igual nos dois temas).
  Color get orange => const Color(0xFFF36B39);

  /// Texto sobre o laranja.
  Color get onOrange => const Color(0xFF1A1A1A);

  static const light = CdfColors(
    bg: Color(0xFFF4F5F7),
    paper: Color(0xFFFFFFFF),
    ink: Color(0xFF1F2125),
    sub: Color(0xFF5B6070),
    line: Color(0xFFE3E5EA),
    successBg: Color(0xFFE6F4EC),
    success: Color(0xFF1E6B47),
    orangeSoft: Color(0xFFFDEEE7),
    orangeStrong: Color(0xFFB3401A),
    warn: Color(0xFF8A5A00),
    warnSoft: Color(0xFFFDF3D8),
    danger: Color(0xFFB42318),
    dangerSoft: Color(0xFFFDECEA),
  );

  static const dark = CdfColors(
    bg: Color(0xFF141518),
    paper: Color(0xFF1D1F23),
    ink: Color(0xFFECEEF2),
    sub: Color(0xFFA4A9B5),
    line: Color(0xFF33363D),
    successBg: Color(0xFF16301F),
    success: Color(0xFF6FD39F),
    orangeSoft: Color(0xFF3A2219),
    orangeStrong: Color(0xFFFF9A73),
    warn: Color(0xFFF2C45A),
    warnSoft: Color(0xFF33290F),
    danger: Color(0xFFFF8A80),
    dangerSoft: Color(0xFF3A1714),
  );

  @override
  CdfColors copyWith() => this;

  @override
  CdfColors lerp(ThemeExtension<CdfColors>? other, double t) =>
      other is CdfColors && t >= .5 ? other : this;
}

const cdfFont = 'Manrope';

/// Estilo de texto com peso real da fonte variável (eixo `wght`, 200 a 800).
TextStyle cdfText(
  double size, {
  double weight = 400,
  Color? color,
  double? height,
  double? spacing,
  TextDecoration? decoration,
}) =>
    TextStyle(
      fontFamily: cdfFont,
      fontSize: size,
      fontWeight: weight >= 800
          ? FontWeight.w800
          : weight >= 700
              ? FontWeight.w700
              : weight >= 600
                  ? FontWeight.w600
                  : weight >= 500
                      ? FontWeight.w500
                      : FontWeight.w400,
      fontVariations: [FontVariation('wght', weight)],
      color: color,
      height: height,
      letterSpacing: spacing,
      decoration: decoration,
      decorationColor: color,
    );
/// Medidas do protótipo (logical pixels).
abstract final class CdfSize {
  static const radiusSurface = 20.0;
  static const radiusButton = 14.0;
  static const radiusField = 12.0;
  static const surfacePadding = 20.0;
  static const minTouch = 48.0;
  static const icon = 20.0;
  // Margens e escala que variam com o dispositivo: ver CdfLayout.
}

ThemeData cdfTheme(Brightness b) {
  final c = b == Brightness.dark ? CdfColors.dark : CdfColors.light;
  final base = ThemeData(
    brightness: b,
    useMaterial3: true,
    fontFamily: cdfFont,
    scaffoldBackgroundColor: c.bg,
    colorScheme: ColorScheme.fromSeed(
      seedColor: c.orange,
      brightness: b,
      surface: c.paper,
    ).copyWith(
      primary: c.orange,
      onPrimary: c.onOrange,
      onSurface: c.ink,
      outline: c.line,
      error: c.danger,
    ),
    extensions: [c],
  );
  OutlineInputBorder border(Color color, [double w = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(CdfSize.radiusField),
        borderSide: BorderSide(color: color, width: w),
      );
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: cdfFont, bodyColor: c.ink, displayColor: c.ink),
    dividerColor: c.line,
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.paper,
      contentPadding: const EdgeInsets.all(14),
      hintStyle: cdfText(16, color: c.sub),
      border: border(c.line),
      enabledBorder: border(c.line),
      focusedBorder: border(c.orange, 2),
      errorBorder: border(base.colorScheme.error),
      focusedErrorBorder: border(base.colorScheme.error, 2),
      errorStyle: cdfText(12, color: base.colorScheme.error),
    ),
    datePickerTheme: DatePickerThemeData(backgroundColor: c.paper),
    timePickerTheme: TimePickerThemeData(backgroundColor: c.paper),
    dialogTheme: DialogThemeData(backgroundColor: c.paper),
  );
}

extension CdfContext on BuildContext {
  CdfColors get cdf => Theme.of(this).extension<CdfColors>()!;
  bool get reduceMotion => MediaQuery.maybeDisableAnimationsOf(this) ?? false;
}
