import 'package:casa_futuro_colaborador/features/profile/email_alerts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/real_app.dart';
import 'support.dart';

/// Alertas por e-mail (GET/PUT /v1/me/notification-preferences), igual ao
/// portal: só o que a própria pessoa pode escolher.
void main() {
  setUpAll(loadAppFonts);

  Future<void> open(WidgetTester t) async {
    await openSettings(t);
    await tapText(t, 'Alertas por e-mail');
  }

  bool switchOn(WidgetTester t, String kind) => t.widget<Switch>(find.byKey(ValueKey('alert-$kind'))).value;

  Future<void> toggle(WidgetTester t, String kind) async {
    final f = find.byKey(ValueKey('alert-$kind'));
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  test('filtro igual ao do portal: sem avisos do RH e sem obrigatórios; grupos na ordem do portal', () {
    const items = [
      EmailAlert(kind: 'adjustment.decided', label: 'Pedido de ajuste decidido', audience: 'employee', mandatory: false, enabled: true),
      EmailAlert(kind: 'punch.receipt', label: 'Comprovante da batida', audience: 'employee', mandatory: false, enabled: true),
      EmailAlert(kind: 'punch.code_used', label: 'Batida feita com o seu código', audience: 'employee', mandatory: true, enabled: true),
      EmailAlert(kind: 'digest.daily', label: 'Resumo do dia para o RH', audience: 'hr', mandatory: false, enabled: true),
      EmailAlert(kind: 'novo.tipo', label: 'Tipo novo', audience: 'employee', mandatory: false, enabled: false),
    ];
    final groups = groupEmailAlerts(items);
    expect([for (final g in groups) g.title], ['Batidas', 'Pedidos de ajuste', 'Outros']);
    expect([for (final g in groups) for (final a in g.items) a.kind], ['punch.receipt', 'adjustment.decided', 'novo.tipo']);
    expect(emailAlertHint('punch.receipt'),
        'A confirmação das batidas registradas: uma por batida ou um resumo no fim do dia, conforme a empresa.');
  });

  testWidgets('Mais → Configurações → Alertas por e-mail: e-mail da conta, só o que se escolhe, alterna e salva', (t) async {
    final app = await pumpRealApp(t);
    await open(t);
    expect(find.text('Alertas por e-mail'), findsWidgets);
    expect(find.text('Quero receber por e-mail'), findsOneWidget);
    expect(find.text('Os avisos vão para ana@casadofuturo.com.br.'), findsOneWidget);
    expect(find.text('Comprovante da batida'), findsOneWidget);
    expect(find.text('Esquecimento da entrada'), findsOneWidget);
    expect(find.text('Pedido de ajuste decidido'), findsOneWidget);
    for (final hidden in ['Batida feita com o seu código', 'Entrada por um aparelho novo', 'Resumo do dia para o RH', 'Pedido de ajuste novo para decidir']) {
      expect(find.text(hidden), findsNothing, reason: hidden);
    }
    final get = app.records.requests.last;
    expect(get.url.path, '/v1/me/notification-preferences');
    expect(get.headers['x-tenant-id'], isNotEmpty);

    expect(switchOn(t, 'punch.receipt'), isTrue);
    await toggle(t, 'punch.receipt');
    expect(switchOn(t, 'punch.receipt'), isFalse);
    await tapText(t, 'Salvar avisos');
    expect(app.records.alertPuts.single, {
      'items': [
        {'kind': 'punch.receipt', 'enabled': false}
      ]
    });
    expect(find.text('Avisos salvos.'), findsOneWidget);
    expect(switchOn(t, 'punch.receipt'), isFalse);
    expect(find.text('Desfazer'), findsNothing);
  });

  testWidgets('erro ao salvar: mensagem, nada perdido; Desfazer volta ao que veio do servidor', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => r.alertPutError = (500, 'internal_error'));
    await open(t);
    await toggle(t, 'attendance.missed_entry');
    await tapText(t, 'Salvar avisos');
    expect(find.text('Não foi possível salvar agora. Nada foi alterado.'), findsOneWidget);
    expect(switchOn(t, 'attendance.missed_entry'), isTrue);
    await tapText(t, 'Desfazer');
    expect(switchOn(t, 'attendance.missed_entry'), isFalse);
    expect(app.records.alertPuts, isEmpty);
  });

  testWidgets('erro do servidor ao abrir: aviso e tentar de novo', (t) async {
    final app = await pumpRealApp(t);
    app.records.failWith = (503, 'x');
    await open(t);
    expect(find.text('O servidor não respondeu como esperado. Tente de novo em instantes.'), findsOneWidget);
    app.records.failWith = null;
    await tapText(t, 'Tentar de novo');
    expect(find.text('Comprovante da batida'), findsOneWidget);
  });

  testWidgets('organização suspensa: vai para "Acesso suspenso"', (t) async {
    final app = await pumpRealApp(t);
    await openSettings(t);
    // Suspensa só agora: o Mais já busca o saldo do banco ao abrir.
    app.records.failWith = (403, 'tenant_suspended');
    await tapText(t, 'Alertas por e-mail');
    expect(find.text('Acesso suspenso'), findsOneWidget);
  });
}
