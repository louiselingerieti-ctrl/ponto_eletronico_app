import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Identidade definitiva do app (mesmo padrão do tablet br.com.ponto.ponto_terminal).
void main() {
  test('applicationId e namespace definitivos', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle.contains('applicationId = "br.com.ponto.ponto_colaborador"'), isTrue);
    expect(gradle.contains('namespace = "br.com.ponto.ponto_colaborador"'), isTrue);
    expect(gradle.contains('dev.demo'), isFalse);
  });

  test('MainActivity no pacote do applicationId', () {
    final f = File('android/app/src/main/kotlin/br/com/ponto/ponto_colaborador/MainActivity.kt');
    expect(f.existsSync(), isTrue);
    expect(f.readAsStringSync().startsWith('package br.com.ponto.ponto_colaborador'), isTrue);
    expect(Directory('android/app/src/main/kotlin/dev').existsSync(), isFalse);
  });

  test('nome no aparelho e versão sem "demonstração"', () {
    final m = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(m.contains('android:label="Ponto Casa do Futuro"'), isTrue);
    final pub = File('pubspec.yaml').readAsStringSync();
    expect(RegExp(r'^version: 0\.19\.0\+\d+$', multiLine: true).hasMatch(pub), isTrue);
    final description = RegExp(r'^description:[\s\S]*?^publish_to', multiLine: true).firstMatch(pub)!.group(0)!;
    expect(description.toLowerCase().contains('demonstra'), isFalse);
  });

  // Deitar o celular não pode virar a tela: o app é sempre em pé.
  test('a tela fica sempre em pé', () {
    final m = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    final activity = RegExp(r'<activity\s[^>]*android:name="\.MainActivity"[^>]*>').firstMatch(m)!.group(0)!;
    expect(activity.contains('android:screenOrientation="portrait"'), isTrue);
  });
}
