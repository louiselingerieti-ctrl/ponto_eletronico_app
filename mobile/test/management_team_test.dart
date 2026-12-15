import 'dart:convert';

import 'package:casa_futuro_colaborador/features/management/management_models.dart';
import 'package:casa_futuro_colaborador/features/management/team_models.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_management_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes/real_app.dart';
import 'management_test.dart' show FakeManagement, rolesSetup;
import 'support.dart';

DateTime _at(String clockUtc, [String day = '2026-11-10']) => DateTime.parse('${day}T$clockUtc:00Z');

TeamPerson _p(
  String name,
  TeamStatus status, {
  bool late = false,
  int? lateMin,
  bool overdue = false,
  bool onLeave = false,
  DateTime? first,
  DateTime? last,
  String? start = '08:00',
  String? until,
}) => TeamPerson(
  employmentLinkId: name,
  name: name,
  status: status,
  date: '2026-11-10',
  late: late,
  lateMin: lateMin,
  overdue: overdue,
  punchedOnLeave: onLeave,
  firstEntryAt: first,
  lastPunchAt: last ?? first,
  shiftStart: start,
  leaveUntil: until,
);

List<TeamPerson> sampleTeam() => [
  _p('Bruno Lima', TeamStatus.working, first: _at('10:58')),
  _p('Carla Dias', TeamStatus.working, late: true, lateMin: 27, first: _at('11:27')),
  _p('Diego Ramos', TeamStatus.noRecordYet, overdue: true, start: '12:00'),
  _p('Elisa Moraes', TeamStatus.onBreak, first: _at('11:00'), last: _at('15:02')),
  _p('Gabriela Alves', TeamStatus.dayOff, start: null),
  _p('Hugo Costa', TeamStatus.onLeave, until: '2026-11-12'),
];

void main() {
  setUpAll(loadAppFonts);

  testWidgets('painel conta a equipe e "Ver a equipe" abre a lista, com a atenção primeiro', (t) async {
    final m = FakeManagement()..people = sampleTeam();
    await pumpRealApp(t, management: m, setup: rolesSetup(['hr']));
    await t.pumpAndSettle();
    expect(find.text('Equipe agora'), findsOneWidget);
    for (final row in ['Trabalhando\n2', 'No intervalo\n1', 'Chegou atrasado\n1', 'Ainda sem registro\n1', 'De folga ou afastado\n2']) {
      expect(find.bySemanticsLabel(row), findsOneWidget, reason: row);
    }
    final calls = m.teamCalls;
    await t.ensureVisible(find.text('Ver a equipe'));
    await tapText(t, 'Ver a equipe');
    expect(m.teamCalls, calls + 1, reason: 'abrir a lista atualiza a equipe');
    expect(find.text('Terça, 10/11 · atualizado às 12:20'), findsOneWidget);
    final attention = find.byKey(const ValueKey('team-attention'));
    Finder inAttention(String s) => find.descendant(of: attention, matching: find.text(s));
    expect(inAttention('Sem registro'), findsOneWidget);
    expect(inAttention('Entrada prevista às 12:00'), findsOneWidget);
    expect(inAttention('Atrasou 27 min'), findsOneWidget);
    expect(inAttention('Entrou às 08:27 · previsto 08:00'), findsOneWidget);
    expect(inAttention('Bruno Lima'), findsNothing);
    expect(t.getTopLeft(find.text('Diego Ramos')).dy, lessThan(t.getTopLeft(find.text('Carla Dias')).dy));
    expect(find.text('No intervalo desde 12:02'), findsOneWidget);
    expect(find.text('Até 12/11'), findsOneWidget);
  });

  testWidgets('falha só na equipe: os pedidos continuam; depois a lista antiga fica com aviso', (t) async {
    final m = FakeManagement()..teamFails = ManagementFailure.server;
    await pumpRealApp(t, management: m, setup: rolesSetup(['hr']));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('tile-adjustments')), findsOneWidget);
    expect(find.text(ManagementFailure.server.message), findsOneWidget);
    m
      ..teamFails = null
      ..people = sampleTeam();
    await tapText(t, 'Equipe');
    expect(find.text('Bruno Lima'), findsOneWidget);
    m.teamFails = ManagementFailure.server;
    await tapText(t, 'Painel');
    await tapText(t, 'Equipe');
    expect(find.text('Bruno Lima'), findsOneWidget);
    expect(find.textContaining('Não deu para atualizar.'), findsOneWidget);
  });

  testWidgets('letra grande em celular estreito: o selo desce e o nome não quebra no meio', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpRealApp(t, management: FakeManagement()..people = sampleTeam(), setup: rolesSetup(['hr']), size: const Size(320, 900));
    await t.pumpAndSettle();
    await tapText(t, 'Equipe');
    expect(t.getTopLeft(find.text('Sem registro')).dy, greaterThan(t.getBottomLeft(find.text('Diego Ramos')).dy));
    expect(t.getSize(find.text('Diego Ramos')).height, lessThan(40));
  });

  test('textos: noturno de ontem, encerrado, afastado que bateu e folga a definir', () {
    expect(_p('A', TeamStatus.working, last: _at('01:00')).detail, 'Entrou ontem às 22:00');
    expect(_p('A', TeamStatus.finished, first: _at('11:00'), last: _at('20:00')).detail, 'Saiu às 17:00');
    final onLeave = _p('A', TeamStatus.working, onLeave: true, first: _at('11:00'));
    expect(onLeave.needsAttention, isTrue);
    expect(onLeave.detail, 'Entrou às 08:00, mas está afastado');
    expect(_p('A', TeamStatus.possibleDayOff).badge.$1, 'Folga a definir');
    expect(_p('A', TeamStatus.noRecordYet).needsAttention, isFalse, reason: 'ainda não passou da hora');
  });

  test('servidor: lê a equipe; situação desconhecida é erro, não palpite', () async {
    var status = 'working';
    late Uri seen;
    final store = MemorySessionStore();
    await store.write('__Secure-ponto.session_token=tok.sig');
    final g = BackendManagementGateway(
      baseUrl: Uri.parse('https://api.exemplo.test'),
      store: store,
      client: MockClient((r) async {
        seen = r.url;
        return http.Response(
          jsonEncode({
            'date': '2026-11-10',
            'asOf': '2026-11-10T15:20:00.000Z',
            'holidayName': null,
            'people': [
              {
                'employmentLinkId': 'l1', 'personName': 'Ana Souza', 'status': status, 'late': true, 'lateMin': 25, 'overdue': false,
                'punchedOnLeave': false, 'punchedUnscheduled': false, 'firstEntryAt': '2026-11-10T11:25:00.000Z',
                'lastPunchAt': '2026-11-10T11:25:00.000Z', 'shiftStart': '08:00', 'shiftEnd': '17:00', 'leaveUntil': null,
              },
            ],
          }),
          200,
        );
      }),
    );
    final team = await g.teamToday('t', 'c1');
    expect(seen.path, '/v1/companies/c1/team-today');
    expect(team.people.single.detail, 'Entrou às 08:25 · previsto 08:00');
    status = 'novo';
    await expectLater(g.teamToday('t', 'c1'), throwsA(isA<ManagementException>()));
  });
}
