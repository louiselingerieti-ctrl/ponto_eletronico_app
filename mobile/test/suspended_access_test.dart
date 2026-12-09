import 'package:casa_futuro_colaborador/app/app.dart';
import 'package:casa_futuro_colaborador/app/app_services.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_controller.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_auth_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_punch_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'backend_auth_gateway_test.dart' show FakeBackend;
import 'punch_flow_test.dart' show FakePunchServer, FakeLocation, FakeCamera, FakeReminders;
import 'support.dart';

/// Organização suspensa pela plataforma: tela "Acesso suspenso" (como a do portal).
void main() {
  setUpAll(loadAppFonts);
  final base = Uri.parse('https://api.exemplo.test');

  Future<(AppServices, FakeBackend, FakePunchServer, MemorySessionStore)> pumpReal(WidgetTester t,
      {void Function(FakeBackend, FakePunchServer)? setup}) async {
    t.view.physicalSize = const Size(400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final auth = FakeBackend();
    final server = FakePunchServer();
    setup?.call(auth, server);
    final store = MemorySessionStore();
    final s = AppServices(
      now: () => demoNow,
      auth: BackendAuthGateway(baseUrl: base, store: store, client: auth.client),
      punch: PunchDeps(
        gateway: BackendPunchGateway(baseUrl: base, store: store, client: server.client),
        location: FakeLocation(),
        camera: FakeCamera(),
        reminders: FakeReminders(),
        now: () => server.now,
      ),
    );
    addTearDown(s.dispose);
    await t.pumpWidget(CasaFuturoApp(services: s, themeMode: ThemeMode.light));
    await s.init();
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField).first, 'ana@casadofuturo.com.br');
    await t.enterText(find.byType(TextFormField).last, 'senha-correta-12');
    await tapText(t, 'Entrar');
    return (s, auth, server, store);
  }

  testWidgets('só organização suspensa: mostra "Acesso suspenso" com o nome; Sair volta ao login', (t) async {
    final (_, _, _, store) = await pumpReal(t, setup: (a, _) {
      a.memberships = [
        {...a.memberships.single, 'tenantStatus': 'suspended'}
      ];
    });
    expect(find.text('Acesso suspenso'), findsOneWidget);
    expect(find.textContaining('O acesso da Casa do Futuro ao ponto está suspenso.'), findsOneWidget);
    expect(find.textContaining('Nenhum dado foi apagado.'), findsOneWidget);
    expect(find.text('Bom dia, Ana.'), findsNothing);
    await tapText(t, 'Sair');
    expect(find.text('Entrar'), findsOneWidget);
    expect(store.value, isNull);
  });

  testWidgets('servidor responde 403 tenant_suspended com o app aberto: vai para "Acesso suspenso"', (t) async {
    final (s, _, server, _) = await pumpReal(t);
    expect(find.text('Bom dia, Ana.'), findsOneWidget);
    server
      ..attendanceStatus = 403
      ..attendanceErrorCode = 'tenant_suspended';
    await s.punch!.refresh();
    await t.pumpAndSettle();
    expect(find.text('Acesso suspenso'), findsOneWidget);
  });
}
