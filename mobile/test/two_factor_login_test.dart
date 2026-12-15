import 'package:casa_futuro_colaborador/app/app.dart';
import 'package:casa_futuro_colaborador/app/app_services.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_auth_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'backend_auth_gateway_test.dart' show FakeBackend;
import 'google_login_flow_test.dart' show FakeGoogle;
import 'support.dart';

/// Login com verificação em duas etapas pela tela (mesmos textos do portal).
void main() {
  setUpAll(loadAppFonts);

  Future<(AppServices, FakeBackend, MemorySessionStore)> pumpReal(WidgetTester t) async {
    t.view.physicalSize = const Size(400, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final fake = FakeBackend()..twoFactor = true;
    final store = MemorySessionStore();
    final s = AppServices(
      now: () => demoNow,
      auth: BackendAuthGateway(baseUrl: Uri.parse('https://api.exemplo.test'), store: store, client: fake.client),
      google: FakeGoogle(),
    );
    addTearDown(s.dispose);
    await t.pumpWidget(CasaFuturoApp(services: s, themeMode: ThemeMode.light));
    await s.init();
    await t.pumpAndSettle();
    return (s, fake, store);
  }

  Future<void> login(WidgetTester t) async {
    await t.enterText(find.byType(TextFormField).first, 'ana@casadofuturo.com.br');
    await t.enterText(find.byType(TextFormField).last, 'senha-correta-12');
    await tapText(t, 'Entrar');
  }

  Future<void> typeCode(WidgetTester t, String code) async {
    await t.enterText(find.byType(TextFormField).first, code);
    await t.pumpAndSettle();
    await tapText(t, 'Entrar');
  }

  testWidgets('senha conferida: pede o código do app e entra com ele', (t) async {
    final (_, _, store) = await pumpReal(t);
    await login(t);
    expect(find.text('Digite o código do app'), findsOneWidget);
    expect(find.textContaining('Senha conferida'), findsOneWidget);
    expect(store.value, isNull);
    await typeCode(t, '123456');
    expect(find.text('Bom dia, Ana.'), findsOneWidget);
    expect(store.value, '__Secure-ponto.session_token=tok.sig');
  });

  testWidgets('o botão só libera com 6 dígitos', (t) async {
    final (_, fake, _) = await pumpReal(t);
    await login(t);
    await typeCode(t, '123');
    expect(fake.requests.where((r) => r.url.path.contains('two-factor')), isEmpty);
    expect(find.text('Digite o código do app'), findsOneWidget);
  });

  testWidgets('código errado: avisa e continua no passo do código', (t) async {
    await pumpReal(t);
    await login(t);
    await typeCode(t, '000000');
    expect(find.text('Código inválido. Confira e tente de novo.'), findsOneWidget);
    expect(find.text('Digite o código do app'), findsOneWidget);
    await typeCode(t, '123456');
    expect(find.text('Bom dia, Ana.'), findsOneWidget);
  });

  testWidgets('código de reserva: troca o passo e entra', (t) async {
    await pumpReal(t);
    await login(t);
    await tapText(t, 'Usar um código de reserva');
    expect(find.text('Use um código de reserva'), findsOneWidget);
    expect(find.textContaining('Procure o RH para liberar o seu acesso'), findsOneWidget);
    // Os códigos do Better Auth misturam maiúsculas e minúsculas e são
    // comparados exatamente: o teclado não pode forçar maiúsculas.
    final field = t.widget<TextField>(find.byType(TextField));
    expect(field.textCapitalization, TextCapitalization.none);
    expect((field.autocorrect, field.enableSuggestions), (false, false));
    await typeCode(t, 'ABCDE-12345');
    expect(find.text('Bom dia, Ana.'), findsOneWidget);
  });

  testWidgets('tentativas demais: volta ao e-mail e senha com o aviso', (t) async {
    final (_, fake, _) = await pumpReal(t);
    await login(t);
    fake.twoFactorFailures = 5;
    await typeCode(t, '123456');
    expect(find.text('Muitas tentativas com código errado. Entre de novo.'), findsOneWidget);
    expect(find.text('Digite o código do app'), findsNothing);
    expect(find.byType(TextFormField), findsNWidgets(2));
  });

  testWidgets('desafio vencido: volta ao e-mail e senha com o aviso', (t) async {
    final (_, fake, _) = await pumpReal(t);
    await login(t);
    fake.twoFactorChallengeExpired = true;
    await typeCode(t, '123456');
    expect(find.text('O tempo para digitar o código acabou. Entre de novo.'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(2));
  });

  testWidgets('voltar e entrar com outra conta', (t) async {
    await pumpReal(t);
    await login(t);
    await tapText(t, 'Voltar e entrar com outra conta');
    expect(find.text('Digite o código do app'), findsNothing);
    expect(find.byType(TextFormField), findsNWidgets(2));
  });

  testWidgets('Google em conta com 2FA: pede o código e entra, sem senha', (t) async {
    final (_, fake, store) = await pumpReal(t);
    await tapText(t, 'Entrar com Google');
    expect(find.text('Digite o código do app'), findsOneWidget);
    expect(find.textContaining('Conta Google conferida.'), findsOneWidget);
    expect(find.textContaining('Senha conferida'), findsNothing);
    expect(store.value, isNull);
    await typeCode(t, '123456');
    expect(find.text('Bom dia, Ana.'), findsOneWidget);
    expect(fake.requests.where((r) => r.url.path == '/v1/auth/sign-in/email'), isEmpty);
  });

  testWidgets('depois de voltar do código do Google, a senha mostra o texto da senha', (t) async {
    await pumpReal(t);
    await tapText(t, 'Entrar com Google');
    await tapText(t, 'Voltar e entrar com outra conta');
    await login(t);
    expect(find.textContaining('Senha conferida.'), findsOneWidget);
  });

  testWidgets('servidor antigo ainda recusa o Google em conta com 2FA: avisa', (t) async {
    final (_, fake, _) = await pumpReal(t);
    fake.googleRefusesTwoFactor = true;
    await tapText(t, 'Entrar com Google');
    expect(find.text('Esta conta usa verificação em duas etapas: entre com e-mail e senha.'), findsOneWidget);
    expect(find.text('Bom dia, Ana.'), findsNothing);
  });
}
