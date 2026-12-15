import 'package:casa_futuro_colaborador/features/session/session_models.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_auth_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'backend_auth_gateway_test.dart' show FakeBackend;
import 'fakes/real_app.dart';
import 'management_test.dart' show FakeManagement, rolesSetup;
import 'support.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

void main() {
  setUpAll(loadAppFonts);

  group('servidor', () {
    late FakeBackend fake;
    late MemorySessionStore store;
    late BackendAuthGateway gw;

    setUp(() async {
      fake = FakeBackend();
      store = MemorySessionStore();
      gw = BackendAuthGateway(baseUrl: Uri.parse('https://api.exemplo.test'), store: store, client: fake.client);
      await gw.signIn('ana@casadofuturo.com.br', 'senha-correta-12');
    });

    Future<AuthFailure> failure(Future<void> Function() call) async {
      try {
        await call();
      } on AuthException catch (e) {
        return e.failure;
      }
      fail('devia falhar');
    }

    test('liga e guarda a sessão nova (a antiga deixa de valer)', () async {
      final setup = await gw.enableTwoFactor('senha-correta-12');
      expect(setup.secret, 'ABCDEFGH2345');
      expect(setup.backupCodes, ['aaaaa-11111', 'bbbbb-22222']);
      await gw.confirmTwoFactor('123456');
      expect(await store.read(), '__Secure-ponto.session_token=apos-2fa.sig');
      expect(fake.otherSessionsRevoked, isTrue);
      expect((await gw.restore())!.twoFactorEnabled, isTrue);
    });

    test('senha errada e código errado não ligam nada nem encerram a sessão', () async {
      expect(await failure(() => gw.enableTwoFactor('errada')), AuthFailure.wrongPassword);
      await gw.enableTwoFactor('senha-correta-12');
      expect(await failure(() => gw.confirmTwoFactor('000000')), AuthFailure.twoFactorInvalidCode);
      expect((await gw.restore())!.twoFactorEnabled, isFalse);
    });
  });

  testWidgets('RH liga pelo app e a Gestão abre sozinha, com os códigos de reserva mostrados antes', (t) async {
    final m = FakeManagement();
    final opened = <Uri>[];
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final app = await pumpRealApp(
      t,
      management: m,
      setup: rolesSetup(['employee', 'hr'], twoFactor: false),
      openAuthenticator: (u) async {
        opened.add(u);
        return true;
      },
    );
    await t.pumpAndSettle();
    await tapText(t, 'Gestão');
    await tapText(t, 'Ativar agora');

    await t.enterText(_key('setup-password'), 'errada');
    await tapText(t, 'Continuar');
    expect(find.text('Senha incorreta.'), findsOneWidget);
    await t.enterText(_key('setup-password'), 'senha-correta-12');
    await tapText(t, 'Continuar');

    await tapText(t, 'Abrir no app autenticador');
    expect(opened.single.scheme, 'otpauth');
    expect(find.text('ABCD EFGH 2345'), findsOneWidget);
    await tapText(t, 'Copiar a chave');
    expect(copied, 'ABCDEFGH2345');

    await t.enterText(_key('setup-code'), '000000');
    await tapText(t, 'Ligar a verificação');
    expect(find.text(AuthFailure.twoFactorInvalidCode.message), findsOneWidget);
    await t.enterText(_key('setup-code'), '123456');
    await tapText(t, 'Ligar a verificação');

    expect(find.text('Guarde os códigos de reserva'), findsOneWidget);
    expect(find.text('aaaaa-11111'), findsOneWidget);
    expect(m.listCalls, 0);
    // Voltar do Android não some com os códigos.
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('aaaaa-11111'), findsOneWidget);

    await tapText(t, 'Já guardei os códigos');
    expect(app.services.twoFactorOn, isTrue);
    expect(find.text('Para decidir'), findsOneWidget);
    expect(m.listCalls, greaterThan(0));
  });

  testWidgets('sem app autenticador no celular: explica o que fazer', (t) async {
    await pumpRealApp(t, management: FakeManagement(), setup: rolesSetup(['hr'], twoFactor: false), openAuthenticator: (_) async => false);
    await t.pumpAndSettle();
    await tapText(t, 'Ativar agora');
    await t.enterText(_key('setup-password'), 'senha-correta-12');
    await tapText(t, 'Continuar');
    await tapText(t, 'Abrir no app autenticador');
    expect(find.textContaining('Não encontramos um app autenticador'), findsOneWidget);
  });
}
