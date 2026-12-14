import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_records_server.dart';
import 'fakes/real_app.dart';
import 'support.dart';

/// Histórico REAL (GET /v1/me/punches + correções aprovadas) e comprovante.
void main() {
  setUpAll(loadAppFonts);

  void seed(FakeRecordsServer r) {
    r.punches.addAll([
      FakeRecordsServer.punch(1, '2026-11-10T11:00:00.000Z', nsr: 7),
      FakeRecordsServer.punch(2, '2026-11-10T20:00:00.000Z', kind: 'exit'),
      FakeRecordsServer.punch(4, '2026-11-10T21:00:00.000Z', kind: 'exit', locationStatus: 'outside', distanceM: 900),
      FakeRecordsServer.punch(3, '2026-11-11T11:00:00.000Z', status: 'pending_face'),
    ]);
    r.effects = {
      'included': <Object>[],
      'disregarded': [
        {'itemId': FakeRecordsServer.id(51), 'adjustmentId': FakeRecordsServer.id(40), 'workDate': '2026-11-10', 'at': '2026-11-10T20:00:00.000Z', 'reason': 'Repetida.', 'decidedAt': '2026-11-11T12:00:00.000Z', 'decidedByName': 'Pessoa RH', 'punchId': FakeRecordsServer.id(2)}
      ],
    };
  }

  testWidgets('mostra os dias do servidor com a situação de cada ponto, sem nada de demonstração', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => seed(r));
    await tapNav(t, 'Histórico');
    expect(find.text('Meu histórico'), findsOneWidget);
    expect(find.textContaining('qua, 11/11'), findsOneWidget);
    expect(find.textContaining('ter, 10/11'), findsOneWidget);
    expect(find.text('Provisória (sem selfie)'), findsOneWidget);
    expect(find.text('Desconsiderada por ajuste'), findsOneWidget);
    expect(find.text('Válida'), findsNWidgets(2));
    expect(find.textContaining('Desconsiderada por Pessoa RH: Repetida.'), findsOneWidget);
    expect(find.textContaining('Fora da área de trabalho (a 900 m de Loja Centro)'), findsOneWidget);
    expect(find.textContaining('emonstração'), findsNothing);
    expect(find.textContaining('fictíc'), findsNothing);
    final q = app.records.requests.firstWhere((r) => r.url.path == '/v1/me/punches').url.queryParameters;
    expect(q['employmentLinkId'], FakeRecordsServer.link);
    expect(q['to'], '2026-11-11');
    expect(q['from'], '2026-10-29');
  });

  testWidgets('comprovante da batida que vale: campos da Portaria 671 com NSR', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => seed(r));
    await tapNav(t, 'Histórico');
    // No dia, a mais recente vem primeiro: o comprovante das 08:00 é o último.
    final receipt = find.text('Ver comprovante').last;
    await t.ensureVisible(receipt);
    await t.pumpAndSettle();
    await t.tap(receipt);
    await settleSimulated(t);
    expect(app.records.requests.last.url.path, '/v1/me/punches/${FakeRecordsServer.id(1)}/receipt');
    expect(find.text('Comprovante de Registro de Ponto do Trabalhador'), findsOneWidget);
    expect(find.text('Empresa Exemplo Ltda'), findsOneWidget);
    expect(find.text('11.222.333/0001-81'), findsOneWidget);
    expect(find.text('Loja Centro'), findsOneWidget);
    expect(find.text('Pessoa Exemplo'), findsOneWidget);
    expect(find.text('123.456.789-09'), findsOneWidget);
    expect(find.text('11/11/2026 08:01'), findsOneWidget);
    expect(find.text('Aplicativo do colaborador'), findsOneWidget);
    expect(find.text('000000012'), findsOneWidget);
    expect(find.text('a' * 64), findsOneWidget);
    expect(find.text('Comprovante emitido pelo sistema de ponto (REP-P), ainda sem assinatura digital.'), findsOneWidget);
  });

  testWidgets('carregar dias anteriores busca a janela de antes', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => r.punches.add(FakeRecordsServer.punch(9, '2026-10-20T11:00:00.000Z')));
    await tapNav(t, 'Histórico');
    expect(find.text('Nenhum ponto nestes dias.'), findsOneWidget);
    await tapText(t, 'Ver dias anteriores');
    final q = app.records.requests.where((r) => r.url.path == '/v1/me/punches').last.url.queryParameters;
    expect(q['to'], '2026-10-28');
    expect(q['from'], '2026-10-15');
    expect(find.textContaining('ter, 20/10'), findsOneWidget);
  });

  testWidgets('ponto de hoje atualizado (ex.: depois de registrar): o histórico busca de novo', (t) async {
    final app = await pumpRealApp(t);
    await tapNav(t, 'Histórico');
    expect(find.text('Nenhum ponto nestes dias.'), findsOneWidget);
    app.records.punches.add(FakeRecordsServer.punch(5, '2026-11-11T11:00:00.000Z', nsr: 20));
    await app.services.punch!.refresh();
    await t.pumpAndSettle();
    expect(find.textContaining('NSR 000000020'), findsOneWidget);
  });

  testWidgets('ponto de hoje recarregado durante "Ver dias anteriores": a janela velha é descartada e hoje volta', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => r.punches.add(FakeRecordsServer.punch(9, '2026-10-20T11:00:00.000Z')));
    await tapNav(t, 'Histórico');
    final gate = Completer<void>();
    app.records.hold = gate.future;
    await t.tap(find.text('Ver dias anteriores'));
    await t.pump();
    app.records.hold = null;
    app.records.punches.add(FakeRecordsServer.punch(5, '2026-11-11T11:00:00.000Z', nsr: 20));
    await app.services.punch!.refresh();
    await t.pump();
    await t.pump();
    gate.complete();
    await t.pumpAndSettle();
    expect(find.textContaining('NSR 000000020'), findsOneWidget, reason: 'os últimos 14 dias voltam');
    expect(find.textContaining('ter, 20/10'), findsNothing, reason: 'a janela antiga da busca descartada não entra');
  });

  testWidgets('falha ao buscar: avisa e tenta de novo', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => r.failWith = (500, 'internal_error'));
    await tapNav(t, 'Histórico');
    expect(find.text('O servidor não respondeu como esperado. Tente de novo em instantes.'), findsOneWidget);
    app.records.failWith = null;
    await tapText(t, 'Tentar de novo');
    expect(find.text('Nenhum ponto nestes dias.'), findsOneWidget);
  });

  testWidgets('dia que passou com batida esquecida: aviso no dia; tocar abre o pedido já no dia, com a dica', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) {
      r.punches.add(FakeRecordsServer.punch(1, '2026-11-10T11:00:00.000Z', nsr: 7));
      r.score = {
        'today': '2026-11-11',
        'streak': {'current': 0, 'best': 0, 'status': 'none', 'recent': <Object>[]},
        'month': {
          'from': '2026-11-01', 'to': '2026-11-10', 'score': null, 'tier': null, 'parts': null, //
          'scheduledDays': 0, 'presentDays': 0, 'absences': 1, 'onTimeDays': 0, 'completeDays': 0, 'achievements': <Object>[],
          'occurrences': [
            {'date': '2026-11-05', 'kind': 'absence', 'lateMin': null, 'excused': false},
            {'date': '2026-11-10', 'kind': 'missing_exit', 'lateMin': null, 'excused': false},
          ],
        },
      };
    });
    await tapNav(t, 'Histórico');
    expect(find.text('Saída do expediente não batida'), findsOneWidget);
    expect(find.text('Dia sem nenhuma batida'), findsOneWidget);
    expect(find.textContaining('qui, 05/11'), findsOneWidget, reason: 'o dia sem batida entra na lista');
    expect(find.byKey(const ValueKey('gap-2026-11-11')), findsNothing, reason: 'hoje ainda dá para bater');

    await t.tap(find.text('Saída do expediente não batida'));
    await settleSimulated(t);
    expect(find.text('Pedir correção do ponto'), findsOneWidget);
    expect(find.text('ter, 10/11'), findsOneWidget);
    expect(find.text('Faltou a saída do expediente. Inclua o horário em que você realmente bateu.'), findsOneWidget);
    expect(app.records.requests.where((r) => r.url.path == '/v1/me/punches').last.url.queryParameters['from'], '2026-11-10');
  });

  testWidgets('dia esquecido com pedido aguardando o RH: aviso neutro, sem abrir outro pedido', (t) async {
    await pumpRealApp(t, setup: (_, _, r) {
      r.punches.add(FakeRecordsServer.punch(1, '2026-11-10T11:00:00.000Z', nsr: 7));
      r.adjustments.add(FakeRecordsServer.adjustment(70, workDate: '2026-11-10'));
    });
    await tapNav(t, 'Histórico');
    expect(find.text('Correção pedida'), findsOneWidget);
    expect(find.text('Aguardando o RH responder.'), findsOneWidget);
    expect(find.text('Corrigir ›'), findsNothing);
  });
  testWidgets('calendário: o mês inteiro, hoje escolhido; tocar num dia mostra as batidas e o resumo; setas trocam o mês', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) {
      r.punches.addAll([
        FakeRecordsServer.punch(1, '2026-11-10T11:00:00.000Z', nsr: 7),
        FakeRecordsServer.punch(2, '2026-11-10T20:00:00.000Z', kind: 'exit', source: 'terminal', method: 'face'),
      ]);
    });
    await tapNav(t, 'Histórico');
    await t.ensureVisible(find.byKey(const ValueKey('history-view-calendar')));
    await t.tap(find.byKey(const ValueKey('history-view-calendar')));
    await settleSimulated(t);
    expect(find.text('Novembro de 2026'), findsOneWidget);
    final q = app.records.requests.where((r) => r.url.path == '/v1/me/punches').last.url.queryParameters;
    expect([q['from'], q['to']], ['2026-11-01', '2026-11-11']);
    expect(find.textContaining('Hoje · qua, 11/11'), findsOneWidget);
    expect(find.text('Nenhuma batida neste dia.'), findsOneWidget);

    await t.ensureVisible(find.byKey(const ValueKey('cal-2026-11-10')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('cal-2026-11-10')));
    await t.pumpAndSettle();
    expect(find.text('ter, 10/11'), findsOneWidget);
    expect(find.text('2 batidas · 9h00'), findsOneWidget);
    expect(find.textContaining('Terminal · rosto'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^ter, 10/11: batidas em ordem$')), findsOneWidget);

    expect(find.bySemanticsLabel('Próximo mês'), findsOneWidget);
    await t.ensureVisible(find.bySemanticsLabel('Mês anterior'));
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Mês anterior'));
    await settleSimulated(t);
    expect(find.text('Outubro de 2026'), findsOneWidget);
    final q2 = app.records.requests.where((r) => r.url.path == '/v1/me/punches').last.url.queryParameters;
    expect([q2['from'], q2['to']], ['2026-10-01', '2026-10-31']);
    expect(find.text('Toque num dia para ver as batidas.'), findsOneWidget);

    await t.ensureVisible(find.byKey(const ValueKey('history-view-list')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('history-view-list')));
    await settleSimulated(t);
    expect(find.text('Ver dias anteriores'), findsOneWidget, reason: 'a lista continua como era');
  });
}
