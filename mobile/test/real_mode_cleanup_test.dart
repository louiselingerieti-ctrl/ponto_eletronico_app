import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/real_app.dart';
import 'punch_flow_test.dart' show FakeCamera;
import 'support.dart';

/// Modo real: nada fictício nem de demonstração em nenhuma tela; o Perfil só
/// com dados do servidor e o que é feito pelo portal (senha e 2FA).
void main() {
  setUpAll(loadAppFonts);

  Future<void> noDemoText(WidgetTester t) async {
    for (final pattern in ['emonstra', 'fictíci', 'simulad', 'simulaç']) {
      expect(find.textContaining(pattern), findsNothing, reason: 'texto "$pattern" no modo real');
    }
  }

  testWidgets('nenhuma tela do modo real fala em demonstração ou dados fictícios', (t) async {
    await pumpRealApp(t);
    await noDemoText(t);
    expect(find.text('Atividade recente'), findsNothing, reason: 'detecções simuladas');
    expect(find.text('Tudo enviado'), findsNothing, reason: 'fila simulada');
    for (final tab in ['Histórico', 'Registrar', 'Solicitações', 'Mais']) {
      await tapNav(t, tab);
      await noDemoText(t);
    }
    await openSettings(t);
    await noDemoText(t);
    await openProfile(t);
    await noDemoText(t);
    await tapText(t, 'Consultar áreas');
    await noDemoText(t);
  });

  testWidgets('Perfil: nome, e-mail, empresa e estabelecimento do servidor; senha e 2FA em Configurações', (t) async {
    await pumpRealApp(t);
    await openProfile(t);
    expect(find.text('Ana Souza'), findsOneWidget);
    expect(find.text('ana@casadofuturo.com.br'), findsOneWidget);
    expect(find.text('Casa do Futuro'), findsWidgets);
    expect(find.text('Loja Centro'), findsOneWidget);
    expect(find.text('Sincronização'), findsNothing);
    // Senha e 2FA saíram do perfil: ficam em Configurações.
    expect(find.text('Alterar senha'), findsNothing);
    await openSettings(t);
    expect(find.text('Sincronização'), findsNothing);
    // Mesmo sem PORTAL_URL no build, os botões aparecem (portal de produção).
    expect(find.byKey(const ValueKey('profile-change-password')), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-forgot-password')), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-two-factor')), findsOneWidget);
  });

  testWidgets('Configurações: senha e 2FA abrem Minha conta no navegador', (t) async {
    final opened = <Uri>[];
    await pumpRealApp(t, setup: (auth, _, _) => auth.reportTwoFactor = true, portalUrl: Uri.parse('https://portal.exemplo.test'), openUrl: (u) async {
      opened.add(u);
      return true;
    });
    await openSettings(t);
    await t.ensureVisible(find.byKey(const ValueKey('profile-two-factor')));
    await t.tap(find.byKey(const ValueKey('profile-two-factor')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('profile-change-password')));
    await t.pumpAndSettle();
    expect(opened.map((u) => u.toString()), ['https://portal.exemplo.test/conta', 'https://portal.exemplo.test/conta']);
    expect(find.textContaining('Link copiado'), findsNothing);
  });

  testWidgets('Configurações: sem navegador, copia o link de Minha conta e avisa', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await pumpRealApp(t, openUrl: (_) async => false);
    await openSettings(t);
    final button = find.byKey(const ValueKey('profile-change-password'));
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pumpAndSettle();
    expect(copied, 'https://ponto.margemshop.com.br/conta');
    expect(find.textContaining('Link copiado'), findsOneWidget);
  });

  testWidgets('Configurações: "Esqueci minha senha" abre o envio do link já com o e-mail da conta', (t) async {
    await pumpRealApp(t);
    await openSettings(t);
    await t.ensureVisible(find.byKey(const ValueKey('profile-forgot-password')));
    await t.tap(find.byKey(const ValueKey('profile-forgot-password')));
    await t.pumpAndSettle();
    expect(find.text('Recuperar seu acesso'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'ana@casadofuturo.com.br'), findsOneWidget);
    expect(find.text('Voltar às configurações'), findsOneWidget);
    await t.tap(find.text('Voltar às configurações'));
    await t.pumpAndSettle();
    expect(find.text('Como o app funciona para você'), findsOneWidget);
  });

  testWidgets('Minhas áreas: abre as configurações do app em vez das permissões simuladas', (t) async {
    final camera = FakeCamera();
    await pumpRealApp(t, camera: camera);
    await tapText(t, 'Consultar minhas áreas autorizadas');
    expect(find.text('Ver permissões do celular'), findsNothing);
    await tapText(t, 'Abrir configurações do app');
    expect(camera.settings, 1);
  });
}
