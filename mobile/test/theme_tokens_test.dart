import 'dart:io';

import 'package:casa_futuro_colaborador/shared/theme/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// O app usa a mesma identidade do portal (src/styles/index.css) e do tablet:
/// fonte Manrope e os mesmos tokens de cor.
void main() {
  test('fonte Manrope empacotada e usada no tema', () {
    expect(cdfFont, 'Manrope');
    expect(cdfText(14).fontFamily, 'Manrope');
    expect(cdfTheme(Brightness.light).textTheme.bodyMedium!.fontFamily, 'Manrope');
    final pub = File('pubspec.yaml').readAsStringSync();
    expect(pub.contains('family: Manrope'), isTrue);
    expect(File('assets/fonts/Manrope-wght.ttf').existsSync(), isTrue);
    expect(File('assets/fonts/Manrope-OFL.txt').existsSync(), isTrue);
  });

  test('cores do tema claro iguais às do portal', () {
    const c = CdfColors.light;
    expect(c.bg, const Color(0xFFF4F5F7));
    expect(c.paper, const Color(0xFFFFFFFF));
    expect(c.ink, const Color(0xFF1F2125));
    expect(c.sub, const Color(0xFF5B6070));
    expect(c.line, const Color(0xFFE3E5EA));
    expect(c.orange, const Color(0xFFF36B39));
    expect(c.orangeStrong, const Color(0xFFB3401A));
    expect(c.orangeSoft, const Color(0xFFFDEEE7));
    expect(c.onOrange, const Color(0xFF1A1A1A));
    expect(c.success, const Color(0xFF1E6B47));
    expect(c.successBg, const Color(0xFFE6F4EC));
    expect(c.warn, const Color(0xFF8A5A00));
    expect(c.warnSoft, const Color(0xFFFDF3D8));
    expect(c.danger, const Color(0xFFB42318));
    expect(c.dangerSoft, const Color(0xFFFDECEA));
  });

  test('cores do tema escuro iguais às do portal', () {
    const c = CdfColors.dark;
    expect(c.bg, const Color(0xFF141518));
    expect(c.paper, const Color(0xFF1D1F23));
    expect(c.ink, const Color(0xFFECEEF2));
    expect(c.sub, const Color(0xFFA4A9B5));
    expect(c.line, const Color(0xFF33363D));
    expect(c.orangeStrong, const Color(0xFFFF9A73));
    expect(c.orangeSoft, const Color(0xFF3A2219));
    expect(c.success, const Color(0xFF6FD39F));
    expect(c.successBg, const Color(0xFF16301F));
    expect(c.warn, const Color(0xFFF2C45A));
    expect(c.warnSoft, const Color(0xFF33290F));
    expect(c.danger, const Color(0xFFFF8A80));
    expect(c.dangerSoft, const Color(0xFF3A1714));
  });
}
