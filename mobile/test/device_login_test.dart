import 'dart:convert';

import 'package:casa_futuro_colaborador/app/app.dart';
import 'package:casa_futuro_colaborador/app/app_services.dart';
import 'package:casa_futuro_colaborador/app/local_preferences.dart';
import 'package:casa_futuro_colaborador/features/session/device_login.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_auth_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:casa_futuro_colaborador/integration/device/android_biometric_key.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'backend_auth_gateway_test.dart' show FakeBackend;
import 'support.dart';

/// Chave do aparelho falsa: "assina" devolvendo a mensagem em base64, para o
/// teste conferir o que foi assinado.
class FakeBiometricKey implements BiometricKey {
  BiometricStatus current = BiometricStatus.ready;

  /// Próxima resposta da janela da digital (null = reconheceu).
  BiometricFailure? failWith;
  final keys = <String>{};
  final prompts = <String>[];
  int _n = 0;

  @override
  Future<BiometricStatus> status() async => current;

  @override
  Future<NewBiometricKey> create() async {
    final alias = 'ponto.login.${++_n}';
    keys.add(alias);
    return (alias: alias, publicKey: 'publica-$_n', deviceName: 'Celular de teste');
  }

  @override
  Future<String> sign(String alias, String message, {required String personName}) async {
    prompts.add(personName);
    final f = failWith;
    if (f != null) throw BiometricException(f);
    if (!keys.contains(alias)) throw const BiometricException(BiometricFailure.changed);
    return base64Encode(utf8.encode(message));
  }

  @override
  Future<void> delete(String alias) async => keys.remove(alias);
}

/// Entrar com a digital: convite, login, Configurações e cancelamentos.
void main() {
  setUpAll(loadAppFonts);

  const account = '00000000-0000-4000-8000-0000000000c1';
  const invite = 'Entrar com a digital neste celular?';

  late FakeBackend fake;
  late FakeBiometricKey key;
  late MemorySessionStore store;
  late MemoryPreferences prefs;

  setUp(() {
    fake = FakeBackend();
    key = FakeBiometricKey();
    store = MemorySessionStore();
    prefs = MemoryPreferences();
  });

  /// Abre o app (de novo, se já foi aberto: o aparelho guarda o que guardou).
  Future<AppServices> open(WidgetTester t, {Size size = const Size(400, 1000)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final auth = BackendAuthGateway(baseUrl: Uri.parse('https://api.exemplo.test'), store: store, client: fake.client);
    final s = AppServices(now: () => demoNow, auth: auth, preferences: prefs, deviceKey: (key: key, gateway: auth));
    addTearDown(s.dispose);
    await t.pumpWidget(RepaintBoundary(
      key: rootKey,
      child: CasaFuturoApp(key: ValueKey(s), services: s, themeMode: ThemeMode.light),
    ));
    await s.init();
    await t.pumpAndSettle();
    return s;
  }

  Future<void> password(WidgetTester t) async {
    await t.enterText(find.byType(TextFormField).first, 'ana@casadofuturo.com.br');
    await t.enterText(find.byType(TextFormField).last, 'senha-correta-12');
    await tapText(t, 'Entrar');
  }

  /// Entra com a senha e aceita o convite; a sessão vence e o app reabre.
  Future<AppServices> activateAndReopen(WidgetTester t) async {
    await open(t);
    await password(t);
    await tapText(t, 'Ativar a digital');
    expect(find.text('Digital ativada neste celular.'), findsOneWidget);
    fake.validToken = null;
    return open(t);
  }

  List<String> paths() => [for (final r in fake.requests) r.url.path];

  testWidgets('convite depois da senha; no dia seguinte entra só com a digital', (t) async {
    final s = await activateAndReopen(t);
    final register = fake.requests.firstWhere((r) => r.url.path.endsWith('/device-key/register'));
    final body = jsonDecode(register.body) as Map<String, Object?>;
    expect(utf8.decode(base64Decode(body['signature']! as String)), 'ponto:device-key:register:v1:$account:publica-1');
    expect(body.containsKey('password'), isFalse);
    expect(register.headers['origin'], 'https://api.exemplo.test');

    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('Ana Souza'), findsOneWidget);
    expect(find.text('ana@casadofuturo.com.br'), findsOneWidget);
    await tapText(t, 'Entrar com a digital');
    expect(s.signedIn, isTrue);
    expect(find.text(invite), findsNothing);
    final login = fake.requests.lastWhere((r) => r.url.path.endsWith('/sign-in/device-key'));
    expect(login.headers.containsKey('cookie'), isFalse);
    expect(utf8.decode(base64Decode((jsonDecode(login.body) as Map)['signature'] as String)), 'ponto:device-key:sign-in:v1:${FakeBackend.deviceKeyId}:desafio-1');
  });

  testWidgets('a senha não fica guardada no aparelho', (t) async {
    await activateAndReopen(t);
    expect(prefs.values.values.any((v) => v.contains('senha-correta-12')), isFalse);
  });

  testWidgets('"Agora não": não ativa e não convida de novo', (t) async {
    await open(t);
    await password(t);
    expect(find.text(invite), findsOneWidget);
    await tapText(t, 'Agora não');
    expect(key.keys, isEmpty);
    fake.validToken = null;
    await open(t);
    fake.validToken = 'tok.sig';
    await password(t);
    expect(find.text(invite), findsNothing);
  });

  testWidgets('sem digital pronta no celular, ou sessão retomada: sem convite', (t) async {
    key.current = BiometricStatus.notEnrolled;
    await open(t);
    await password(t);
    expect(find.text(invite), findsNothing);
    key.current = BiometricStatus.ready;
    final s = await open(t);
    expect(s.signedIn, isTrue);
    expect(find.text(invite), findsNothing);
  });

  testWidgets('desistir da digital ao ativar não deixa chave solta', (t) async {
    await open(t);
    await password(t);
    key.failWith = BiometricFailure.cancelled;
    await tapText(t, 'Ativar a digital');
    expect(find.text(invite), findsOneWidget);
    expect(key.keys, isEmpty);
    expect(paths().any((p) => p.endsWith('/device-key/register')), isFalse);
  });

  testWidgets('cancelar no login não mostra aviso e mantém a digital', (t) async {
    final s = await activateAndReopen(t);
    key.failWith = BiometricFailure.cancelled;
    await tapText(t, 'Entrar com a digital');
    expect(s.lastFailure, isNull);
    expect(s.deviceLogin!.saved, isNotNull);
    key.failWith = BiometricFailure.lockout;
    await tapText(t, 'Entrar com a digital');
    expect(find.textContaining('O Android travou o leitor'), findsOneWidget);
    expect(s.deviceLogin!.saved, isNotNull);
  });

  testWidgets('digital nova no celular: explica, pede a senha e convida de novo', (t) async {
    await activateAndReopen(t);
    key.failWith = BiometricFailure.changed;
    await tapText(t, 'Entrar com a digital');
    expect(find.textContaining('As digitais deste celular mudaram'), findsOneWidget);
    expect(key.keys, isEmpty);
    expect(t.widget<TextFormField>(find.byType(TextFormField).first).controller!.text, 'ana@casadofuturo.com.br');
    key.failWith = null;
    fake.validToken = 'tok.sig';
    await password(t);
    expect(find.text(invite), findsOneWidget);
  });

  testWidgets('chave desligada no servidor (senha trocada): pede a senha', (t) async {
    final s = await activateAndReopen(t);
    fake.deviceKeyError = (401, 'device_key_invalid');
    await tapText(t, 'Entrar com a digital');
    expect(find.textContaining('A entrada com a digital foi desligada neste celular'), findsOneWidget);
    expect(s.deviceLogin!.saved, isNull);
    expect(find.byType(TextFormField), findsNWidgets(2));
  });

  testWidgets('servidor sem resposta certa: mantém a digital para tentar de novo', (t) async {
    final s = await activateAndReopen(t);
    fake.deviceKeyError = (503, 'device_key_unavailable');
    await tapText(t, 'Entrar com a digital');
    expect(find.textContaining('não está disponível agora'), findsOneWidget);
    expect(s.deviceLogin!.saved, isNotNull);
  });

  testWidgets('entrar com a senha ou trocar de conta, e voltar à digital', (t) async {
    await activateAndReopen(t);
    await tapText(t, 'Entrar com a senha');
    expect(t.widget<TextFormField>(find.byType(TextFormField).first).controller!.text, 'ana@casadofuturo.com.br');
    await tapText(t, 'Entrar com a digital');
    expect(find.byType(TextFormField), findsNothing);
    await tapText(t, 'Não é você? Trocar de conta');
    expect(t.widget<TextFormField>(find.byType(TextFormField).first).controller!.text, isEmpty);
  });

  testWidgets('Configurações: desliga no servidor e no celular, e liga de novo', (t) async {
    final s = await activateAndReopen(t);
    await tapText(t, 'Entrar com a digital');
    await openSettings(t);
    expect(find.text('Ligada neste celular'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('device-login-switch')));
    await settleSimulated(t);
    expect(paths().last, '/v1/auth/device-key/revoke');
    expect(key.keys, isEmpty);
    expect(s.deviceLogin!.saved, isNull);

    // Login antigo: pede a senha; errada, pergunta de novo. Uma digital só.
    fake.deviceKeyNeedsPassword = true;
    key.prompts.clear();
    await t.tap(find.byKey(const ValueKey('device-login-switch')));
    await settleSimulated(t);
    expect(find.text('Confirme a sua senha'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('device-login-password')), 'senha-errada-123');
    await tapText(t, 'Confirmar');
    expect(find.text('Senha incorreta.'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('device-login-password')), 'senha-correta-12');
    await tapText(t, 'Confirmar');
    expect(find.text('Ligada neste celular'), findsOneWidget);
    expect(key.prompts, ['Ana Souza']);
  });

  testWidgets('celular sem leitor: a opção não aparece', (t) async {
    key.current = BiometricStatus.unsupported;
    await open(t);
    await password(t);
    await openSettings(t);
    expect(find.text('Alterar senha'), findsOneWidget);
    expect(find.text('Entrar com a digital'), findsNothing);
  });

  testWidgets('sair da conta mantém a digital para a próxima entrada', (t) async {
    final s = await activateAndReopen(t);
    await tapText(t, 'Entrar com a digital');
    await s.signOut();
    await t.pumpAndSettle();
    expect(find.text('Entrar com a digital'), findsOneWidget);
    await tapText(t, 'Entrar com a digital');
    expect(s.signedIn, isTrue);
  });

  testWidgets('telas cabem no celular pequeno com letra grande', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await activateAndReopen(t);
    await open(t, size: const Size(320, 533));
    expect(t.takeException(), isNull);
    await tapText(t, 'Entrar com a digital');
    expect(t.takeException(), isNull);
  });

  test('guardado estragado é ignorado', () {
    expect(DeviceLogin.decode(null), isNull);
    expect(DeviceLogin.decode('{"id":1}'), isNull);
    expect(DeviceLogin.decode('lixo'), isNull);
  });

  group('canal nativo', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('br.com.ponto.colaborador/device-key');
    void reply(Future<Object?>? Function(MethodCall) handler) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, handler);
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    }

    test('erros do Android viram o motivo certo; desconhecido vira falha', () async {
      for (final (code, expected) in [
        ('changed', BiometricFailure.changed),
        ('cancelled', BiometricFailure.cancelled),
        ('lockout', BiometricFailure.lockout),
        ('outro', BiometricFailure.failed),
      ]) {
        reply((_) async => throw PlatformException(code: code));
        await expectLater(
          const AndroidBiometricKey().sign('ponto.login.x', 'm', personName: 'Ana'),
          throwsA(isA<BiometricException>().having((e) => e.failure, 'motivo', expected)),
        );
      }
    });

    test('situação do leitor', () async {
      reply((_) async => 'notEnrolled');
      expect(await const AndroidBiometricKey().status(), BiometricStatus.notEnrolled);
      reply((_) async => 'novidade');
      expect(await const AndroidBiometricKey().status(), BiometricStatus.unsupported);
    });
  });

  // Capturas das telas reais (build/screenshots/).
  testWidgets('22-convite-digital e 23-login-digital', (t) async {
    await open(t, size: const Size(400, 860));
    await password(t);
    await capture(t, '22-convite-digital');
    await tapText(t, 'Ativar a digital');
    fake.validToken = null;
    await open(t, size: const Size(400, 860));
    await capture(t, '23-login-digital');
    key.failWith = BiometricFailure.changed;
    await tapText(t, 'Entrar com a digital');
    await capture(t, '24-digital-mudou');
  });

  testWidgets('25-configuracoes-digital', (t) async {
    await activateAndReopen(t);
    await tapText(t, 'Entrar com a digital');
    await openSettings(t);
    await capture(t, '25-configuracoes-digital');
  });
}
