import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:casa_futuro_colaborador/app/shell.dart';
import 'fakes/fake_records_server.dart';
import 'fakes/real_app.dart';
import 'punch_flow_test.dart' show FakeLocation;
import 'support.dart';

/// Minhas solicitações REAIS (/v1/me/attendance-adjustments), com os textos do portal.
void main() {
  setUpAll(loadAppFonts);

  testWidgets('lista: dia, situação, o que foi pedido, motivo, decisão; nada de demonstração', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) {
      r.adjustments.addAll([
        FakeRecordsServer.adjustment(10),
        FakeRecordsServer.adjustment(11, status: 'rejected', workDate: '2026-11-09', decisionNote: 'Sem registro na câmera.'),
      ]);
    });
    await tapNav(t, 'Solicitações');
    expect(find.text('Minhas solicitações'), findsOneWidget);
    expect(find.text('Corrija o seu ponto ou envie um documento que justifica a ausência.'), findsOneWidget);
    expect(find.text('ter, 10/11'), findsOneWidget);
    expect(find.text('Pendente'), findsOneWidget);
    expect(find.text('Incluir batida às 18:00'), findsNWidgets(2));
    expect(find.text('Esqueci de registrar a saída.'), findsNWidgets(2));
    expect(find.text('Enviada em 10/11/2026 às 19:00'), findsNWidgets(2));
    expect(find.text('Recusada'), findsOneWidget);
    expect(find.text('Recusada por Pessoa do RH em 11/11/2026 às 10:00'), findsOneWidget);
    expect(find.text('Sem registro na câmera.'), findsOneWidget);
    expect(find.textContaining('emonstração'), findsNothing);
    expect(app.records.requests.first.url.queryParameters['employmentLinkId'], FakeRecordsServer.link);
  });

  testWidgets('recusada e corrigida pelo RH: as duas aparecem ligadas, com o aviso', (t) async {
    await pumpRealApp(t, setup: (_, _, r) {
      r.adjustments.addAll([
        FakeRecordsServer.adjustment(20, status: 'approved', byEmployee: false, appliedDirectly: true, reason: 'A saída foi às 17:00.', correctsAdjustmentId: FakeRecordsServer.id(21)),
        FakeRecordsServer.adjustment(21, status: 'rejected', decisionNote: 'A saída foi às 17:00.', correctedByAdjustmentId: FakeRecordsServer.id(20)),
      ]);
    });
    await tapNav(t, 'Solicitações');
    expect(find.text('Correção do RH'), findsOneWidget);
    expect(find.text('Recusada e corrigida'), findsOneWidget);
    expect(find.text('Ajuste direto'), findsNothing);
    expect(find.text('O RH aplicou a correção certa no seu ponto deste dia. Ela aparece logo acima, como "Correção do RH".'), findsOneWidget);
  });

  testWidgets('sem pedidos: texto do portal', (t) async {
    await pumpRealApp(t);
    await tapNav(t, 'Solicitações');
    expect(find.text('Nenhuma solicitação ainda'), findsOneWidget);
    expect(find.text('Se uma batida ficou faltando ou saiu errada, use “Pedir correção”.'), findsOneWidget);
  });

  testWidgets('cancelar um pedido pendente', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => r.adjustments.add(FakeRecordsServer.adjustment(10)));
    await tapNav(t, 'Solicitações');
    await tapText(t, 'Cancelar pedido');
    expect(app.records.cancelled, [FakeRecordsServer.id(10)]);
    expect(find.text('Cancelada'), findsOneWidget);
    expect(find.text('Cancelar pedido'), findsNothing);
  });

  testWidgets('carregar mais pedidos', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) {
      r.adjustments.add(FakeRecordsServer.adjustment(10));
      r.nextCursor = FakeRecordsServer.id(10);
    });
    await tapNav(t, 'Solicitações');
    await tapText(t, 'Carregar mais');
    expect(app.records.requests.last.url.queryParameters['cursor'], FakeRecordsServer.id(10));
  });

  Future<void> openNew(WidgetTester t) async {
    await tapNav(t, 'Solicitações');
    await tapText(t, 'Pedir correção');
    expect(find.text('Pedir correção do ponto'), findsOneWidget);
    expect(find.text('Marque o que está errado no dia. O RH ou a gestão analisa o pedido.'), findsOneWidget);
  }

  testWidgets('pedir correção: desconsiderar uma batida e incluir outra, com o motivo', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) {
      r.punches.addAll([
        FakeRecordsServer.punch(1, '2026-11-11T10:30:00.000Z'),
        FakeRecordsServer.punch(2, '2026-11-11T10:31:00.000Z', status: 'pending_face'),
      ]);
    });
    await openNew(t);
    // O dia começa em hoje e as batidas do dia vêm do servidor (de D a D+1).
    final q = app.records.requests.lastWhere((r) => r.url.path == '/v1/me/punches').url.queryParameters;
    expect((q['from'], q['to']), ('2026-11-11', '2026-11-12'));
    expect(find.text('07:30 · Entrada'), findsOneWidget);
    expect(find.text('07:31 · Entrada'), findsNothing, reason: 'provisória não pode ser desconsiderada');
    await tapText(t, 'Desconsiderar');
    await tapText(t, 'Incluir batida');
    await pickTime(t, 0, '07:00');
    await t.enterText(find.byKey(const ValueKey('reason')), 'Bati duas vezes; cheguei às 7h.');
    await tapText(t, 'Enviar pedido');
    expect(jsonDecode(app.records.requests.lastWhere((r) => r.method == 'POST').body), {
      'employmentLinkId': FakeRecordsServer.link,
      'workDate': '2026-11-11',
      'reason': 'Bati duas vezes; cheguei às 7h.',
      'items': [
        {'kind': 'disregard', 'punchId': FakeRecordsServer.id(1)},
        {'kind': 'include', 'time': '07:00', 'nextDay': false},
      ],
    });
    expect(find.text('Pedido enviado. Você acompanha a decisão aqui.'), findsOneWidget);
    expect(find.text('Minhas solicitações'), findsOneWidget);
    expect(find.text('Pendente'), findsOneWidget);
  });

  testWidgets('pedir correção: validações antes de enviar', (t) async {
    final app = await pumpRealApp(t);
    await openNew(t);
    await tapText(t, 'Enviar pedido');
    expect(find.text('Marque uma batida para desconsiderar ou inclua uma batida.'), findsOneWidget);
    expect(find.text('Explique o motivo em pelo menos 5 caracteres.'), findsOneWidget);
    await tapText(t, 'Incluir batida');
    await pickTime(t, 0, '09:00');
    await t.enterText(find.byKey(const ValueKey('reason')), 'Motivo qualquer.');
    await tapText(t, 'Enviar pedido');
    expect(find.text('A batida incluída não pode ser num horário que ainda não chegou.'), findsOneWidget);
    expect(app.records.requests.where((r) => r.method == 'POST'), isEmpty);
  });

  testWidgets('pedir correção: recusa do servidor com o texto do portal', (t) async {
    await pumpRealApp(t, setup: (_, _, r) => r.createError = (409, 'adjustment_pending_conflict'));
    await openNew(t);
    await tapText(t, 'Incluir batida');
    await pickTime(t, 0, '07:00');
    await t.enterText(find.byKey(const ValueKey('reason')), 'Esqueci de bater.');
    await tapText(t, 'Enviar pedido');
    expect(find.text('Já existe uma solicitação pendente para este funcionário neste dia.'), findsOneWidget);
    expect(find.text('Pedir correção do ponto'), findsOneWidget);
  });

  testWidgets('"Relatar um problema" no Registrar abre o pedido de correção real e volta à lista', (t) async {
    final app = await pumpRealApp(t, location: FakeLocation()..result = const LocationResult.failed(LocationProblem.denied));
    await tapNav(t, 'Registrar');
    await tapText(t, 'Relatar um problema');
    expect(find.text('Pedir correção do ponto').hitTestable(), findsOneWidget);
    await tapText(t, 'Incluir batida');
    await pickTime(t, 0, '07:00');
    await t.enterText(find.byKey(const ValueKey('reason')), 'Sem sinal de GPS na entrada.');
    await tapText(t, 'Enviar pedido');
    expect(app.records.requests.where((r) => r.method == 'POST'), hasLength(1));
    expect(find.text('Pedido enviado. Você acompanha a decisão aqui.').hitTestable(), findsOneWidget);
    expect(find.text('Pendente').hitTestable(), findsOneWidget);
  });

  testWidgets('"Relatar um problema" sem vínculo carregado: vai para Solicitações, nunca para a tela da demonstração', (t) async {
    await pumpRealApp(t, setup: (_, p, _) => p.links = []);
    t.state<AppShellState>(find.byType(AppShell)).openNewRequest();
    await t.pumpAndSettle();
    expect(find.text('Minhas solicitações').hitTestable(), findsOneWidget);
    expect(find.textContaining('emonstração'), findsNothing);
  });

  testWidgets('recarregar durante "Carregar mais": a resposta velha é descartada e a lista volta da primeira página', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) {
      r.adjustments.add(FakeRecordsServer.adjustment(10));
      r.olderAdjustments.add(FakeRecordsServer.adjustment(20, workDate: '2026-11-01'));
      r.nextCursor = FakeRecordsServer.id(10);
    });
    await tapNav(t, 'Solicitações');
    final gate = Completer<void>();
    app.records.hold = gate.future;
    await t.tap(find.text('Carregar mais'));
    await t.pump();
    app.records.hold = null;
    app.services.adjustmentSent();
    await t.pump();
    await t.pump();
    gate.complete();
    await t.pumpAndSettle();
    expect(find.text('ter, 10/11'), findsOneWidget);
    expect(find.text('dom, 01/11'), findsNothing);
    expect(find.text('Carregar mais'), findsOneWidget);
  });

  testWidgets('horário da batida a incluir: o campo abre o seletor de horário (24 h), não pede digitação', (t) async {
    await pumpRealApp(t);
    await tapNav(t, 'Solicitações');
    await tapText(t, 'Pedir correção');
    await tapText(t, 'Incluir batida');
    expect(find.byType(TextField).evaluate().where((e) => (e.widget as TextField).keyboardType == TextInputType.datetime), isEmpty);
    expect(find.text('Escolher horário'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('include-0')));
    await t.pumpAndSettle();
    expect(find.text('Horário da batida'), findsOneWidget, reason: 'o seletor abriu');
    await t.tap(find.text('Cancelar').last);
    await t.pumpAndSettle();
    expect(find.text('Escolher horário'), findsOneWidget, reason: 'cancelar não muda nada');
    await pickTime(t, 0, '18:05');
    expect(find.text('18:05'), findsOneWidget);
  });
}

/// Escolhe o horário pelo seletor (no modo de digitação do próprio seletor).
Future<void> pickTime(WidgetTester t, int index, String hhmm) async {
  final field = find.byKey(ValueKey('include-$index'));
  await t.ensureVisible(field);
  await t.pumpAndSettle();
  await t.tap(field);
  await t.pumpAndSettle();
  await t.tap(find.byIcon(Icons.keyboard_outlined));
  await t.pumpAndSettle();
  final inputs = find.descendant(of: find.byType(Dialog), matching: find.byType(TextField));
  await t.enterText(inputs.at(0), hhmm.substring(0, 2));
  await t.enterText(inputs.at(1), hhmm.substring(3));
  await t.tap(find.text('OK'));
  await t.pumpAndSettle();
}
