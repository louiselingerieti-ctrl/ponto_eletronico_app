import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Fronteiras:
/// - rede e armazenamento seguro SÓ em lib/integration (adaptadores reais);
/// - nada de IO nativo, localização, WebView ou armazenamento cifrado nativo
///   (presenca_core_native) por enquanto;
/// - só lib/demo conhece os adaptadores simulados (presenca_lab);
/// - telas não usam a fila do núcleo diretamente;
/// - manifesto Android: só INTERNET, nunca localização.
void main() {
  final files = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();
  String rel(File f) => f.path.replaceAll(r'\', '/');

  test('sem IO nativo, WebView ou armazenamento nativo', () {
    final bad = RegExp(r"import '(dart:io|dart:ffi|dart:html|package:dio|"
        r"package:location/|package:webview|package:presenca_core/presenca_core_native)");
    for (final f in files) {
      var src = f.readAsStringSync();
      // Única exceção: o APK da atualização é gravado na pasta privada do app.
      if (rel(f).endsWith('lib/integration/update/file_update_store.dart')) src = src.replaceFirst("import 'dart:io';", '');
      expect(bad.hasMatch(src), isFalse, reason: rel(f));
    }
  });

  test('HTTP e armazenamento seguro só em lib/integration', () {
    final net = RegExp(r"import 'package:(http|flutter_secure_storage)/");
    for (final f in files) {
      if (rel(f).contains('lib/integration/')) continue;
      expect(net.hasMatch(f.readAsStringSync()), isFalse, reason: rel(f));
    }
  });

  test('plugin do Google só em lib/integration/google; telas falam com a porta', () {
    for (final f in files) {
      if (rel(f).contains('lib/integration/google/')) continue;
      expect(f.readAsStringSync().contains('package:google_sign_in'), isFalse, reason: rel(f));
    }
  });

  test('client ID do Google e segredos não ficam fixos no código', () {
    for (final f in files) {
      final src = f.readAsStringSync();
      expect(RegExp(r'\d{6,}-[a-z0-9]+\.apps\.googleusercontent\.com').hasMatch(src), isFalse, reason: rel(f));
      expect(src.contains('GOCSPX-'), isFalse, reason: rel(f));
    }
  });

  test('endereço do servidor não fica fixo no código', () {
    // Única exceção: o portal de produção como destino padrão do link de
    // "Esqueci minha senha" (AppServices.defaultPortalUrl), quando o build
    // não traz PORTAL_URL. A API continua só no build (API_BASE_URL).
    const portalDefault = "Uri.parse('https://ponto.margemshop.com.br')";
    for (final f in files) {
      var src = f.readAsStringSync();
      if (rel(f).endsWith('lib/app/app_services.dart')) src = src.replaceFirst(portalDefault, '');
      expect(src.contains('margemshop'), isFalse, reason: rel(f));
    }
  });

  test('adaptadores simulados só em lib/demo', () {
    for (final f in files) {
      if (rel(f).contains('lib/demo/')) continue;
      expect(f.readAsStringSync().contains('package:presenca_core/presenca_lab'), isFalse,
          reason: rel(f));
    }
  });

  test('widgets das telas não usam a fila do núcleo diretamente', () {
    for (final f in files.where((f) => rel(f).contains('lib/features/'))) {
      expect(f.readAsStringSync().contains('package:presenca_core'), isFalse, reason: rel(f));
    }
  });

  test('plugins do aparelho (GPS, câmera, rosto, avisos) só em lib/integration/device', () {
    final device = RegExp(r"import 'package:(geolocator|image_picker|file_selector|google_mlkit_face_detection|flutter_local_notifications|timezone|workmanager)/");
    for (final f in files) {
      if (rel(f).contains('lib/integration/device/')) continue;
      expect(device.hasMatch(f.readAsStringSync()), isFalse, reason: rel(f));
    }
  });

  test('manifesto Android: localização só em primeiro plano, câmera pedida na hora, alarme exato só com o aceite da pessoa', () {
    final m = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    final perms = RegExp(r'android:name="(android\.permission\.[A-Z_]+)"')
        .allMatches(m)
        .map((x) => x.group(1))
        .toSet();
    expect(perms, {
      'android.permission.INTERNET',
      'android.permission.ACCESS_FINE_LOCATION',
      'android.permission.ACCESS_COARSE_LOCATION',
      // Chegada ao local (0.8.1): SÓ depois do aceite da pessoa no Perfil, o
      // sistema avisa entrada/saída da área (geofence). Sem serviço em primeiro
      // plano e sem acompanhar trajeto (ver o teste da chegada ao local abaixo).
      'android.permission.ACCESS_BACKGROUND_LOCATION',
      'android.permission.POST_NOTIFICATIONS',
      'android.permission.VIBRATE',
      'android.permission.RECEIVE_BOOT_COMPLETED',
      // Avisos na hora certa: o Android 12+ pede o aceite da pessoa ("Alarmes e lembretes").
      'android.permission.SCHEDULE_EXACT_ALARM',
      // Alarme do ponto por cima da tela bloqueada (Android 14+: a pessoa libera).
      'android.permission.USE_FULL_SCREEN_INTENT',
      // Tela do alarme com o celular em uso (0.15.0): a pessoa libera; só o alarme usa.
      'android.permission.SYSTEM_ALERT_WINDOW',
      'android.permission.CAMERA',
      // Entrar com a digital (0.9.4): a janela é do Android; o app não recebe a digital.
      'android.permission.USE_BIOMETRIC',
      // Atualização do app: o Android pergunta "Instalar?" (a pessoa confirma).
      'android.permission.REQUEST_INSTALL_PACKAGES',
    });
    // A câmera não é exigida para instalar.
    expect(m.contains('android:name="android.hardware.camera" android:required="false"'), isTrue);
    // O app não acompanha a pessoa: nada de serviço de localização contínuo.
    expect(m.contains('FOREGROUND_SERVICE'), isFalse);
    expect(m.contains('<service'), isFalse);
    // USE_EXACT_ALARM é concedido sem pedir: fica de fora (a pessoa aceita ou não).
    expect(m.contains('USE_EXACT_ALARM'), isFalse);
  });

  test('chegada ao local: só entrada/saída da área, sem coordenadas no que é guardado ou enviado', () {
    final kotlin = File('android/app/src/main/kotlin/br/com/ponto/ponto_colaborador/PresenceGeofence.kt').readAsStringSync();
    // A fila do aparelho guarda área, entrou/saiu e hora; nunca latitude/longitude do evento.
    final append = kotlin.substring(kotlin.indexOf('fun append('), kotlin.indexOf('fun pending('));
    expect(append.contains('latitude'), isFalse);
    expect(append.contains('longitude'), isFalse);
    // Sem gatilho inicial: já estar dentro ao ligar não vira "entrou".
    expect(kotlin.contains('setInitialTrigger(0)'), isTrue);
    final gateway = File('lib/integration/backend/backend_presence_gateway.dart').readAsStringSync();
    expect(gateway.contains('latitude'), isFalse);
    expect(gateway.contains('longitude'), isFalse);
  });

  test('release: regras do R8 mantêm o ML Kit (checagem de rosto)', () {
    // Sem elas a checagem quebra só no APK de release (código face:error).
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle.contains('"proguard-rules.pro"'), isTrue);
    final rules = File('android/app/proguard-rules.pro').readAsStringSync();
    expect(rules.contains('-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }'), isTrue);
    expect(rules.contains('-keep class com.google.mlkit.** { *; }'), isTrue);
  });

  test('não desenha relógio/bateria falsos', () {
    for (final f in files) {
      expect(f.readAsStringSync().contains('09:41'), isFalse, reason: rel(f));
    }
  });
}
