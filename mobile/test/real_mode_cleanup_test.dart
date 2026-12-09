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

  testWidgets('Perfil: nome, e-mail, empresa e estabelecimento do servidor; senha e 2FA pelo portal', (t) async {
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
    expect(find.textContaining('No portal, em Minha conta'), findsNWidgets(2));
    expect(find.textContaining('Na entrada do portal, em “Esqueci minha senha”'), findsOneWidget);
    expect(find.text('Copiar link'), findsNothing, reason: 'sem PORTAL_URL no build, só o texto');
  });

  testWidgets('Perfil com o endereço do portal: mostra e copia os links', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await pumpRealApp(t, portalUrl: Uri.parse('https://portal.exemplo.test'));
    await tapNav(t, 'Perfil');
    expect(find.text('https://portal.exemplo.test/conta'), findsNWidgets(2));
    expect(find.text('https://portal.exemplo.test/recuperar-acesso'), findsOneWidget);
    await t.tap(find.text('Copiar link').first);
    await t.pumpAndSettle();
    expect(copied, 'https://portal.exemplo.test/conta');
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
