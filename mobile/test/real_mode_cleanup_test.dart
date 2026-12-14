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
    for (final tab in ['Histórico', 'Registrar', 'Solicitações', 'Perfil']) {
      await tapNav(t, tab);
      await noDemoText(t);
    }
    await tapText(t, 'Consultar áreas');
    await noDemoText(t);
  });

  testWidgets('Perfil: nome, e-mail, empresa e estabelecimento do servidor; senha e 2FA com botão', (t) async {
    await pumpRealApp(t);
    await tapNav(t, 'Perfil');
    expect(find.text('Ana Souza'), findsOneWidget);
    expect(find.text('ana@casadofuturo.com.br'), findsOneWidget);
    expect(find.text('Casa do Futuro'), findsWidgets);
    expect(find.text('Loja Centro'), findsOneWidget);
    expect(find.text('Sincronização'), findsNothing);
    expect(find.text('Alterar senha'), findsOneWidget);
    expect(find.text('Esqueci minha senha'), findsOneWidget);
    expect(find.text('Verificação em duas etapas'), findsOneWidget);
    // Mesmo sem PORTAL_URL no build, os botões aparecem (portal de produção).
    expect(find.text('Abrir no portal'), findsNWidgets(2));
    expect(find.text('Receber link por e-mail'), findsOneWidget);
  });

  testWidgets('Perfil: "Abrir no portal" abre Minha conta no navegador', (t) async {
    final opened = <Uri>[];
    await pumpRealApp(t, portalUrl: Uri.parse('https://portal.exemplo.test'), openUrl: (u) async {
      opened.add(u);
      return true;
    });
    await tapNav(t, 'Perfil');
    await t.ensureVisible(find.descendant(of: find.byKey(const ValueKey('profile-two-factor')), matching: find.text('Abrir no portal')));
    await t.tap(find.descendant(of: find.byKey(const ValueKey('profile-two-factor')), matching: find.text('Abrir no portal')));
    await t.pumpAndSettle();
    await t.tap(find.descendant(of: find.byKey(const ValueKey('profile-change-password')), matching: find.text('Abrir no portal')));
    await t.pumpAndSettle();
    expect(opened.map((u) => u.toString()), ['https://portal.exemplo.test/conta', 'https://portal.exemplo.test/conta']);
    expect(find.textContaining('Link copiado'), findsNothing);
  });

  testWidgets('Perfil: sem navegador, copia o link de Minha conta e avisa', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await pumpRealApp(t, openUrl: (_) async => false);
    await tapNav(t, 'Perfil');
    final button = find.descendant(of: find.byKey(const ValueKey('profile-change-password')), matching: find.text('Abrir no portal'));
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pumpAndSettle();
    expect(copied, 'https://ponto.margemshop.com.br/conta');
    expect(find.textContaining('Link copiado'), findsOneWidget);
  });

  testWidgets('Perfil: "Esqueci minha senha" abre o envio do link já com o e-mail da conta', (t) async {
    await pumpRealApp(t);
    await tapNav(t, 'Perfil');
    await t.ensureVisible(find.text('Receber link por e-mail'));
    await t.tap(find.text('Receber link por e-mail'));
    await t.pumpAndSettle();
    expect(find.text('Recuperar seu acesso'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'ana@casadofuturo.com.br'), findsOneWidget);
    expect(find.text('Voltar ao perfil'), findsOneWidget);
    await t.tap(find.text('Voltar ao perfil'));
    await t.pumpAndSettle();
    expect(find.text('Meu perfil'), findsOneWidget);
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
