import 'dart:convert';

import 'package:casa_futuro_colaborador/features/management/correction_model.dart';
import 'package:casa_futuro_colaborador/features/management/management_models.dart';
import 'package:casa_futuro_colaborador/features/management/overtime_models.dart';
import 'package:casa_futuro_colaborador/features/records/records_models.dart' show AdjustmentItemInput, AttendanceEffects;
import 'package:casa_futuro_colaborador/integration/backend/backend_management_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes/real_app.dart';
import 'management_test.dart' show FakeManagement, overtimeItem, rolesSetup;
import 'support.dart';

const _tenant = '00000000-0000-4000-8000-0000000000a1';
const _company = '00000000-0000-4000-8000-0000000000b1';

Finder _key(String k) => find.byKey(ValueKey(k));

Future<void> _tapKey(WidgetTester t, String k) async {
  await t.ensureVisible(_key(k));
  await t.pumpAndSettle();
  await t.tap(_key(k));
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  Future<FakeManagement> open(WidgetTester t, {List<OvertimeItem>? overtime, List<String> roles = const ['tenant_admin'], void Function(FakeManagement)? prepare}) async {
    final m = FakeManagement()
      ..overtimeItems = overtime ?? [overtimeItem('l1', 'Bruno Lima', '2026-11-09', 45), overtimeItem('l2', 'Carla Dias', '2026-11-06', 130)];
    prepare?.call(m);
    await pumpRealApp(t, management: m, setup: rolesSetup(roles));
    await t.pumpAndSettle();
    return m;
  }

  group('hora a mais', () {
    testWidgets('painel soma a hora a mais e abre direto na aba certa; o menu mostra o total', (t) async {
      await open(t);
      expect(find.text('2 h 55 min esperando aprovação'), findsOneWidget);
      expect(find.bySemanticsLabel('Pedidos, 4 pendentes'), findsOneWidget);
      await _tapKey(t, 'tile-overtime');
      expect(find.text('Hora a mais (2)'), findsOneWidget);
      expect(find.text('+45 min'), findsOneWidget);
      expect(find.text('Trabalhou 8 h 45 min. O previsto era 8 h.'), findsOneWidget);
      // Volta ao painel e abre os ajustes: a aba troca.
      await tapText(t, 'Painel');
      await _tapKey(t, 'tile-adjustments');
      expect(_key('adjustment-a1'), findsOneWidget);
      expect(find.text('+45 min'), findsNothing);
    });

    testWidgets('aprovar tudo: vai sem minutos, sai da lista e dá para desfazer', (t) async {
      final m = await open(t);
      await _tapKey(t, 'tile-overtime');
      await _tapKey(t, 'approve-l1|2026-11-09');
      expect(m.overtimeDecisions, [('l1|2026-11-09', true, null, null)]);
      expect(find.text('Bruno Lima'), findsNothing);
      expect(find.text('Hora a mais (1)'), findsOneWidget);
      expect(find.text('Hora a mais de Bruno Lima aprovada: 45 min.'), findsOneWidget);
      await t.tap(find.text('Desfazer'));
      await t.pumpAndSettle();
      expect(m.undone, ['l1|2026-11-09']);
      expect(find.text('Bruno Lima'), findsOneWidget);
    });

    testWidgets('dia que já tinha decisão: não oferece desfazer (apagaria a anterior)', (t) async {
      final m = await open(t, overtime: [overtimeItem('l1', 'Bruno Lima', '2026-11-09', 45, before: true)]);
      await _tapKey(t, 'tile-overtime');
      await _tapKey(t, 'approve-l1|2026-11-09');
      expect(m.overtimeDecisions, hasLength(1));
      expect(find.text('Desfazer'), findsNothing);
    });

    testWidgets('recusar: o motivo é opcional e vai junto', (t) async {
      final m = await open(t);
      await _tapKey(t, 'tile-overtime');
      await _tapKey(t, 'reject-l1|2026-11-09');
      await t.enterText(_key('overtime-reason'), '  Não foi combinado  ');
      await _tapKey(t, 'overtime-reject-confirm');
      await _tapKey(t, 'reject-l2|2026-11-06');
      await _tapKey(t, 'overtime-reject-confirm');
      expect(m.overtimeDecisions, [('l1|2026-11-09', false, null, 'Não foi combinado'), ('l2|2026-11-06', false, null, null)]);
      expect(find.text('Nada para decidir'), findsOneWidget);
    });

    testWidgets('aprovar só uma parte: confere o limite e manda os minutos', (t) async {
      final m = await open(t, overtime: [overtimeItem('l2', 'Carla Dias', '2026-11-06', 130)]);
      await _tapKey(t, 'tile-overtime');
      await tapText(t, 'Aprovar só uma parte');
      await _tapKey(t, 'part-confirm');
      expect(find.text('Informe um tempo entre 1 min e 2 h 10 min.'), findsOneWidget);
      await t.enterText(_key('part-hours'), '3');
      await _tapKey(t, 'part-confirm');
      expect(find.text('Informe um tempo entre 1 min e 2 h 10 min.'), findsOneWidget);
      await t.enterText(_key('part-hours'), '1');
      await t.enterText(_key('part-minutes'), '30');
      await t.pumpAndSettle();
      expect(find.text('Aprova 1 h 30 min. Os outros 40 min ficam recusados.'), findsOneWidget);
      await _tapKey(t, 'part-confirm');
      expect(m.overtimeDecisions, [('l2|2026-11-06', true, 90, null)]);
    });

    testWidgets('a própria hora e quem só consulta: sem botões', (t) async {
      await open(t, overtime: [overtimeItem('l1', 'Ana Souza', '2026-11-09', 45, canDecide: false)]);
      expect(find.text('Nada para você decidir. Toque para consultar.'), findsOneWidget);
      await _tapKey(t, 'tile-overtime');
      expect(find.text('É a sua própria hora: outra pessoa do RH decide.'), findsOneWidget);
      expect(_key('approve-l1|2026-11-09'), findsNothing);
    });

    testWidgets('gestor só consulta: explica e não mostra botões', (t) async {
      await open(t, roles: ['manager'], overtime: [overtimeItem('l1', 'Bruno Lima', '2026-11-09', 45, canDecide: false, viewer: false)]);
      await _tapKey(t, 'tile-overtime');
      expect(find.textContaining('só o RH e a administração aprovam'), findsOneWidget);
      expect(_key('approve-l1|2026-11-09'), findsNothing);
      expect(find.textContaining('sua própria hora'), findsNothing);
    });

    testWidgets('já decidida por outra pessoa: mostra o motivo', (t) async {
      final m = await open(t);
      m.overtimeDecideFails = ManagementFailure.overtimeChanged;
      await _tapKey(t, 'tile-overtime');
      await _tapKey(t, 'approve-l1|2026-11-09');
      expect(find.text(ManagementFailure.overtimeChanged.message), findsOneWidget);
    });

    testWidgets('falha só na hora a mais: os ajustes continuam na tela', (t) async {
      await open(t, prepare: (m) => m.overtimeFails = ManagementFailure.server);
      expect(_key('tile-adjustments'), findsOneWidget);
      expect(find.textContaining('Hora a mais: Não foi possível'), findsOneWidget);
    });
  });

  group('recusar e corrigir', () {
    Future<FakeManagement> openCorrection(WidgetTester t) async {
      final m = await open(t, overtime: const []);
      await tapText(t, 'Pedidos');
      await _tapKey(t, 'adjustment-a1');
      await _tapKey(t, 'adjustment-correct');
      return m;
    }

    Future<void> pickTime(WidgetTester t, String key, String hour, String minute) async {
      await _tapKey(t, key);
      await t.tap(find.byIcon(Icons.keyboard_outlined));
      await t.pumpAndSettle();
      final fields = find.descendant(of: find.byType(Dialog), matching: find.byType(TextField));
      await t.enterText(fields.at(0), hour);
      await t.enterText(fields.at(1), minute);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
    }

    testWidgets('mostra o pedido, a chegada do celular e o dia como vai ficar', (t) async {
      await openCorrection(t);
      expect(find.text('Corrigir o horário'), findsOneWidget);
      expect(find.text('O celular chegou à Loja Centro às 08:41'), findsOneWidget);
      expect(find.text('08:00'), findsOneWidget);
      expect(find.text('12:03'), findsOneWidget);
      expect(find.text('Motivo (Bruno vai ver)'), findsOneWidget);
    });

    testWidgets('aplica o horário certo com o motivo, numa operação só', (t) async {
      final m = await openCorrection(t);
      await pickTime(t, 'correction-time-0', '08', '41');
      expect(find.text('08:41'), findsOneWidget);
      await _tapKey(t, 'correction-submit');
      expect(find.text('Explique em pelo menos 5 caracteres.'), findsOneWidget);
      expect(m.corrections, isEmpty);
      await t.enterText(_key('correction-note'), 'O celular chegou às 08:41.');
      await _tapKey(t, 'correction-submit');
      expect(m.corrections, hasLength(1));
      final (id, note, items) = m.corrections.single;
      expect(id, 'a1');
      expect(note, 'O celular chegou às 08:41.');
      expect(items, [
        {'kind': 'include', 'time': '08:41', 'nextDay': false},
      ]);
      expect(m.decisions, isEmpty, reason: 'não recusa à parte');
      expect(find.text('Pedido de Bruno Lima recusado e horário corrigido.'), findsOneWidget);
      expect(_key('adjustment-a1'), findsNothing);
      expect(_key('adjustment-a2'), findsOneWidget);
    });

    testWidgets('sem mudar nada do que foi pedido: avisa para aprovar', (t) async {
      final m = await openCorrection(t);
      await t.enterText(_key('correction-note'), 'Motivo válido');
      await _tapKey(t, 'correction-submit');
      expect(find.textContaining('Estes são os horários que a pessoa pediu'), findsOneWidget);
      expect(m.corrections, isEmpty);
    });

    testWidgets('batida depois da meia-noite: abre o pedido no portal', (t) async {
      final opened = <String>[];
      await pumpRealApp(
        t,
        management: FakeManagement(),
        setup: rolesSetup(['hr']),
        portalUrl: Uri.parse('https://portal.exemplo.test'),
        openUrl: (u) async {
          opened.add(u.toString());
          return true;
        },
      );
      await t.pumpAndSettle();
      await tapText(t, 'Pedidos');
      await _tapKey(t, 'adjustment-a1');
      await _tapKey(t, 'adjustment-correct');
      await tapText(t, 'Faltou uma batida depois da meia-noite? Corrija no portal');
      expect(opened, ['https://portal.exemplo.test/solicitacoes?pedido=a1']);
    });

    testWidgets('servidor recusa: o aviso aparece e nada se perde', (t) async {
      final m = await openCorrection(t);
      m.correctFails = ManagementFailure.timesRejected;
      await pickTime(t, 'correction-time-0', '08', '41');
      await t.enterText(_key('correction-note'), 'Chegou às 08:41.');
      await _tapKey(t, 'correction-submit');
      expect(find.text(ManagementFailure.timesRejected.message), findsOneWidget);
      expect(find.text('08:41'), findsOneWidget);
    });
  });

  group('rascunho da correção', () {
    ManagedAdjustment swap() => ManagedAdjustment(
      id: 'x',
      tenantId: _tenant,
      companyId: _company,
      employmentLinkId: 'l',
      personName: 'Ana',
      workDate: '2026-11-07',
      items: [
        ManagedAdjustmentItem(kind: AdjustmentItemKind.disregard, at: DateTime.parse('2026-11-07T11:30:00Z'), punchId: 'p1'),
        ManagedAdjustmentItem(kind: AdjustmentItemKind.include, at: DateTime.parse('2026-11-07T11:00:00Z')),
      ],
      reason: 'Motivo',
      status: 'pending',
      createdAt: DateTime.parse('2026-11-07T15:00:00Z'),
      canDecide: true,
    );
    ManagedPunch punch(String id, String utc, {bool notThePerson = false}) =>
        ManagedPunch(id: id, recordedAt: DateTime.parse(utc), workDate: '2026-11-07', confirmed: true, notThePerson: notThePerson);
    final now = DateTime.parse('2026-11-10T12:00:00Z');

    test('trocar horário: desconsidera a antiga e inclui a certa', () {
      final d = CorrectionDraft.from(swap(), [punch('p1', '2026-11-07T11:30:00Z'), punch('p2', '2026-11-07T21:00:00Z')], const AttendanceEffects());
      expect(d.rows.map((r) => r.time), ['08:00', '18:00']);
      d.rows.first.time = '08:15';
      expect(d.problem(now), isNull);
      expect([for (final i in d.items) i.toJson()], [
        {'kind': 'disregard', 'punchId': 'p1'},
        {'kind': 'include', 'time': '08:15', 'nextDay': false},
      ]);
    });

    test('voltar ao horário original não é mudança', () {
      final d = CorrectionDraft.from(swap(), [punch('p1', '2026-11-07T11:30:00Z')], const AttendanceEffects());
      d.rows.first.time = '08:30';
      expect(d.problem(now), 'Mude pelo menos uma batida do dia.');
    });

    test('dois horários iguais são barrados; batida de outra pessoa fica fora', () {
      final d = CorrectionDraft.from(swap(), [
        punch('p1', '2026-11-07T11:30:00Z'),
        punch('p2', '2026-11-07T21:00:00Z'),
        punch('p3', '2026-11-07T13:00:00Z', notThePerson: true),
      ], const AttendanceEffects());
      expect(d.rows, hasLength(2));
      d.rows.first.time = '18:00';
      expect(d.problem(now), 'Há duas batidas no mesmo horário.');
    });
  });

  testWidgets('Mais da Gestão: os atalhos abrem as páginas certas do portal', (t) async {
    final opened = <String>[];
    await pumpRealApp(
      t,
      management: FakeManagement(),
      setup: rolesSetup(['hr']),
      portalUrl: Uri.parse('https://portal.exemplo.test'),
      openUrl: (u) async {
        opened.add(u.toString());
        return true;
      },
    );
    await t.pumpAndSettle();
    await tapText(t, 'Mais');
    for (final k in ['employees', 'schedules', 'hour-bank', 'reports', 'help']) {
      await _tapKey(t, 'management-$k');
    }
    expect(opened, [
      for (final p in ['funcionarios', 'jornada-da-equipe', 'banco-de-horas', 'relatorios', 'ajuda']) 'https://portal.exemplo.test/$p',
    ]);
    await _tapKey(t, 'management-settings');
    expect(_key('profile-two-factor'), findsOneWidget);
  });

  group('adaptador do servidor', () {
    late http.Request seen;
    var status = 200;
    var body = '{}';
    Future<BackendManagementGateway> gw() async {
      final store = MemorySessionStore();
      await store.write('__Secure-ponto.session_token=tok.sig');
      return BackendManagementGateway(
        baseUrl: Uri.parse('https://api.exemplo.test'),
        store: store,
        client: MockClient((r) async {
          seen = r;
          return http.Response(body, status);
        }),
      );
    }

    Future<ManagementFailure> failure(int s, String code, Future<void> Function() call) async {
      status = s;
      body = jsonEncode({
        'error': {'code': code},
      });
      try {
        await call();
      } on ManagementException catch (e) {
        return e.failure;
      }
      fail('devia falhar');
    }

    test('hora a mais: lê a fila, decide e desfaz', () async {
      final g = await gw();
      status = 200;
      body = jsonEncode({
        'configured': true,
        'asOf': '2026-11-10',
        'canDecide': true,
        'items': [
          {
            'employmentLinkId': 'l1', 'personName': 'Bruno Lima', 'date': '2026-11-09', 'plannedMin': 480, 'workedMin': 525, 'balanceMin': 45,
            'pendingMin': 45, 'approvedMin': 0, 'rejectedMin': 0, 'decision': null, 'canDecide': true, 'expiresOn': '2026-11-20',
          },
        ],
      });
      final o = (await g.overtime(_tenant, _company)).items.single;
      expect(seen.url.path, '/v1/companies/$_company/hour-bank/overtime');
      expect(o.canDecide, isTrue);
      expect(o.decidedBefore, isFalse);
      expect(o.expiryNotice, 'Se aprovar, vence em 20/11.');

      await g.decideOvertime(_tenant, o, approve: true, minutes: 30);
      expect(seen.url.path, '/v1/companies/$_company/hour-bank/overtime/decisions');
      expect(seen.headers['origin'], 'https://api.exemplo.test');
      final sent = ((jsonDecode(seen.body) as Map)['items'] as List).single as Map;
      expect(sent['employmentLinkId'], 'l1');
      expect(sent['date'], '2026-11-09');
      expect(sent['decision'], 'approved');
      expect(sent['approvedMinutes'], 30);

      status = 204;
      body = '';
      await g.undoOvertime(_tenant, o);
      expect(seen.method, 'DELETE');
      expect(seen.url.path, '/v1/companies/$_company/hour-bank/overtime/decisions/l1/2026-11-09');

      expect(await failure(409, 'overtime_decision_conflict', () => g.decideOvertime(_tenant, o, approve: true)), ManagementFailure.overtimeChanged);
      expect(await failure(422, 'invalid_approved_minutes', () => g.decideOvertime(_tenant, o, approve: true)), ManagementFailure.overtimeMinutes);
    });

    test('recusar e corrigir: manda o motivo e os itens', () async {
      final g = await gw();
      status = 200;
      body = '{}';
      Future<void> send() => g.rejectAndCorrect(_tenant, 'a1', note: 'Motivo certo', items: const [AdjustmentItemInput.include('08:41')]);
      await send();
      expect(seen.url.path, '/v1/attendance-adjustments/a1/reject-and-correct');
      expect(jsonDecode(seen.body), {
        'note': 'Motivo certo',
        'items': [
          {'kind': 'include', 'time': '08:41', 'nextDay': false},
        ],
      });
      expect(await failure(422, 'invalid_clock_time', send), ManagementFailure.timesRejected);
      expect(await failure(409, 'adjustment_already_closed', send), ManagementFailure.stale);
    });
  });
}
