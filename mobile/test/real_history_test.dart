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

  Future<void> pickDay(WidgetTester t, String date) async {
    final f = find.byKey(ValueKey('cal-$date'));
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets('mostra os dias do servidor com a situação de cada ponto, sem nada de demonstração', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => seed(r));
    await tapNav(t, 'Histórico');
    expect(find.text('Meu histórico'), findsOneWidget);
    expect(find.textContaining('qua, 11/11'), findsOneWidget, reason: 'hoje já vem escolhido no calendário');
    expect(find.text('Provisória (sem selfie)'), findsOneWidget);
    await pickDay(t, '2026-11-10');
    expect(find.textContaining('ter, 10/11'), findsOneWidget);
    expect(find.text('Desconsiderada por ajuste'), findsOneWidget);
    expect(find.text('Válida'), findsNWidgets(2));
    expect(find.textContaining('Desconsiderada por Pessoa RH: Repetida.'), findsOneWidget);
    expect(find.textContaining('Fora da área de trabalho (a 900 m de Loja Centro)'), findsOneWidget);
    expect(find.textContaining('emonstração'), findsNothing);
    expect(find.textContaining('fictíc'), findsNothing);
    final q = app.records.requests.lastWhere((r) => r.url.path == '/v1/me/punches' && r.url.queryParameters['to'] == '2026-11-11').url.queryParameters;
    expect(q['employmentLinkId'], FakeRecordsServer.link);
    expect(q['to'], '2026-11-11');
    expect(q['from'], '2026-11-01');
  });

  testWidgets('comprovante da batida que vale: campos da Portaria 671 com NSR', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => seed(r));
    await tapNav(t, 'Histórico');
    await pickDay(t, '2026-11-10');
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

  group('folga do banco ("Pagar horas")', () {
    Map<String, Object?> plan(String date, Map<String, Object?>? bankOff, {Object? leave}) => {
          'date': date, 'kind': 'work', 'startsAt': '08:00', 'endsAt': '17:00', 'breaks': <Object>[], 'breakMinutes': 60, 'minutes': 480, //
          'leave': leave, 'holiday': null, 'floating': null, 'usual': null, 'bankOff': bankOff,
        };
    Map<String, Object?> month(List<Object> days) => {'month': '2026-11', 'today': '2026-11-11', 'days': days, 'minutes': 0, 'workDays': 0, 'daysOff': 0, 'undefinedWeeks': 0};
    const full = {'kind': 'full', 'at': null, 'usesMinutes': 480};
    const card = ValueKey('history-bank-off');

    testWidgets('dia inteiro sem batida: diz que é folga do banco; o dia comum continua como era', (t) async {
      await pumpRealApp(t, setup: (_, _, r) => r.schedule = (_) => month([plan('2026-11-06', full), plan('2026-11-05', null), plan('2026-11-04', full, leave: {'kind': 'vacation'})]));
      await tapNav(t, 'Histórico');
      expect(find.bySemanticsLabel('sex, 06/11: folga do banco'), findsOneWidget);
      await pickDay(t, '2026-11-06');
      expect(find.text('Folga do banco'), findsOneWidget);
      expect(find.text('Combinada com o RH. Não conta como falta. Usa 8h do seu banco de horas.'), findsOneWidget);
      expect(find.text('Nenhuma batida neste dia.'), findsNothing);
      for (final date in ['2026-11-05', '2026-11-04']) {
        await pickDay(t, date);
        expect(find.byKey(card), findsNothing);
        expect(find.text('Nenhuma batida neste dia.'), findsOneWidget);
      }
    });

    testWidgets('parte do dia e folga trabalhada: aparecem junto das batidas', (t) async {
      await pumpRealApp(t, setup: (_, _, r) {
        r.punches.addAll([FakeRecordsServer.punch(1, '2026-11-10T13:00:00.000Z'), FakeRecordsServer.punch(2, '2026-11-09T11:00:00.000Z')]);
        r.schedule = (_) => month([plan('2026-11-10', {'kind': 'late_entry', 'at': '10:00', 'usesMinutes': 120}), plan('2026-11-09', full)]);
      });
      await tapNav(t, 'Histórico');
      await pickDay(t, '2026-11-10');
      expect(find.text('Entrada combinada às 10:00'), findsOneWidget);
      expect(find.text('Combinada com o RH. Usa 2h do seu banco de horas.'), findsOneWidget);
      expect(find.text('Válida'), findsOneWidget);
      await pickDay(t, '2026-11-09');
      expect(find.text('Folga do banco'), findsOneWidget);
      expect(find.text('Combinada com o RH.'), findsOneWidget);
      expect(find.text('Válida'), findsOneWidget);
    });

    testWidgets('servidor sem a escala: o histórico segue igual', (t) async {
      await pumpRealApp(t);
      await tapNav(t, 'Histórico');
      await pickDay(t, '2026-11-06');
      expect(find.byKey(card), findsNothing);
      expect(find.text('Nenhuma batida neste dia.'), findsOneWidget);
    });
  });

  group('chegada na área a tempo', () {
    const card = ValueKey('arrival-card');
    const text = 'Localização identificada às 08:04, dentro da tolerância.';
    Map<String, Object?> score(List<Object> arrivals) => {
          'today': '2026-11-11',
          'streak': {'current': 1, 'best': 1, 'status': 'active', 'recent': <Object>[]},
          'month': {
            'from': '2026-11-01', 'to': '2026-11-10', 'score': 100, 'tier': 'great', 'parts': null, 'scheduledDays': 1, 'presentDays': 1, 'absences': 0, //
            'onTimeDays': 1, 'completeDays': 1, 'justifiedDays': 0, 'achievements': <Object>[], 'occurrences': <Object>[], 'arrivals': arrivals,
          },
        };

    testWidgets('histórico: só o dia avisado mostra que o atraso não foi descontado; a batida continua 08:07', (t) async {
      await pumpRealApp(t, setup: (_, _, r) {
        r.punches.addAll([FakeRecordsServer.punch(1, '2026-11-10T11:07:00.000Z'), FakeRecordsServer.punch(2, '2026-11-09T11:07:00.000Z')]);
        r.score = score([{'date': '2026-11-10', 'locatedAt': '2026-11-10T11:04:00.000Z'}]);
      });
      await tapNav(t, 'Histórico');
      await pickDay(t, '2026-11-10');
      expect(find.byKey(card), findsOneWidget);
      expect(find.text('Atraso não descontado'), findsOneWidget);
      expect(find.text(text), findsOneWidget);
      expect(find.text('08:07'), findsOneWidget);
      await pickDay(t, '2026-11-09');
      expect(find.byKey(card), findsNothing);
    });

    Future<RealApp> register(WidgetTester t, {DateTime? locatedAt, Map<String, Object?>? body}) async {
      final app = await pumpRealApp(t, setup: (_, p, r) {
        p.now = DateTime.utc(2026, 11, 11, 11, 7);
        p.locatedAt = locatedAt;
        r.score = body;
      });
      await tapNav(t, 'Registrar');
      await tapText(t, 'Tirar foto');
      await tapText(t, 'Usar esta foto');
      await tapText(t, 'Registrar ponto');
      await settleSimulated(t);
      expect(find.text('Recebido pelo servidor'), findsOneWidget);
      return app;
    }

    final today = score([{'date': '2026-11-11', 'locatedAt': '2026-11-11T11:04:00.000Z'}]);
    testWidgets('ao registrar: a tela de confirmação já avisa', (t) async {
      await register(t, locatedAt: DateTime.utc(2026, 11, 11, 11, 4), body: today);
      expect(find.text(text), findsOneWidget);
    });
    testWidgets('ao registrar com servidor antigo, sem atraso perdoado ou sem resposta: tudo como antes', (t) async {
      await register(t, body: today);
      expect(find.byKey(card), findsNothing);
    });
    testWidgets('servidor diz que não se aplica: nada aparece', (t) async {
      await register(t, locatedAt: DateTime.utc(2026, 11, 11, 11, 6), body: score([]));
      expect(find.byKey(card), findsNothing);
    });
    testWidgets('sem a resposta da assiduidade: o ponto vale e nada aparece', (t) async {
      await register(t, locatedAt: DateTime.utc(2026, 11, 11, 11, 4));
      expect(find.byKey(card), findsNothing);
    });
  });

  testWidgets('a seta do mês anterior busca o mês de antes', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => r.punches.add(FakeRecordsServer.punch(9, '2026-10-20T11:00:00.000Z')));
    await tapNav(t, 'Histórico');
    expect(find.text('Nenhuma batida neste dia.'), findsOneWidget);
    await t.ensureVisible(find.bySemanticsLabel('Mês anterior'));
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Mês anterior'));
    await settleSimulated(t);
    final q = app.records.requests.where((r) => r.url.path == '/v1/me/punches').last.url.queryParameters;
    expect([q['from'], q['to']], ['2026-10-01', '2026-10-31']);
    await pickDay(t, '2026-10-20');
    expect(find.text('ter, 20/10'), findsOneWidget);
    expect(find.text('Válida'), findsOneWidget);
  });

  testWidgets('ponto de hoje atualizado (ex.: depois de registrar): o histórico busca de novo', (t) async {
    final app = await pumpRealApp(t);
    await tapNav(t, 'Histórico');
    expect(find.text('Nenhuma batida neste dia.'), findsOneWidget);
    app.records.punches.add(FakeRecordsServer.punch(5, '2026-11-11T11:00:00.000Z', nsr: 20));
    await app.services.punch!.refresh();
    await t.pumpAndSettle();
    expect(find.textContaining('NSR 000000020'), findsOneWidget);
  });

  testWidgets('ponto de hoje recarregado durante a busca do mês: a resposta velha é descartada e nada se repete', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => r.punches.add(FakeRecordsServer.punch(9, '2026-10-20T11:00:00.000Z')));
    await tapNav(t, 'Histórico');
    final gate = Completer<void>();
    app.records.hold = gate.future;
    await t.ensureVisible(find.bySemanticsLabel('Mês anterior'));
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Mês anterior'));
    await t.pump();
    app.records.hold = null;
    await app.services.punch!.refresh();
    await t.pump();
    await t.pump();
    gate.complete();
    await t.pumpAndSettle();
    expect(find.text('Outubro de 2026'), findsOneWidget);
    await pickDay(t, '2026-10-20');
    expect(find.text('Válida'), findsOneWidget, reason: 'a busca descartada não soma batidas repetidas');
  });

  testWidgets('falha ao buscar: avisa e tenta de novo', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => r.failWith = (500, 'internal_error'));
    await tapNav(t, 'Histórico');
    expect(find.text('O servidor não respondeu como esperado. Tente de novo em instantes.'), findsOneWidget);
    app.records.failWith = null;
    await tapText(t, 'Tentar de novo');
    expect(find.text('Nenhuma batida neste dia.'), findsOneWidget);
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
    expect(find.byKey(const ValueKey('gap-2026-11-11')), findsNothing, reason: 'hoje ainda dá para bater');
    expect(find.bySemanticsLabel(RegExp(r'^qui, 05/11: batida esquecida$')), findsOneWidget, reason: 'o dia sem batida entra no calendário');
    await pickDay(t, '2026-11-05');
    expect(find.text('Dia sem nenhuma batida'), findsOneWidget);
    await pickDay(t, '2026-11-10');
    expect(find.text('Saída do expediente não batida'), findsOneWidget);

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
    await pickDay(t, '2026-11-10');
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
    expect(find.bySemanticsLabel('Ver Histórico'), findsOneWidget);
    expect(find.bySemanticsLabel('Ver Banco de horas'), findsOneWidget);
    expect(find.text('Lista'), findsNothing, reason: 'a visão de lista saiu');
    expect(find.text('Novembro de 2026'), findsOneWidget);
    final q = app.records.requests.where((r) => r.url.path == '/v1/me/punches').last.url.queryParameters;
    expect([q['from'], q['to']], ['2026-11-01', '2026-11-11']);
    expect(find.textContaining('Hoje · qua, 11/11'), findsOneWidget);
    expect(find.text('Nenhuma batida neste dia.'), findsOneWidget);

    await pickDay(t, '2026-11-10');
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
  });
}
