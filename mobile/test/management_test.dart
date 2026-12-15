import 'dart:convert';

import 'package:casa_futuro_colaborador/features/management/management_models.dart';
import 'package:casa_futuro_colaborador/features/management/overtime_models.dart';
import 'package:casa_futuro_colaborador/features/management/team_models.dart';
import 'package:casa_futuro_colaborador/features/records/records_models.dart' show AdjustmentItemInput, AttendanceEffects;
import 'package:casa_futuro_colaborador/integration/backend/backend_management_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'backend_auth_gateway_test.dart' show FakeBackend;
import 'fakes/fake_records_server.dart';
import 'fakes/real_app.dart';
import 'punch_flow_test.dart' show FakePunchServer;
import 'support.dart';

const _tenant = '00000000-0000-4000-8000-0000000000a1';
const _company = '00000000-0000-4000-8000-0000000000b1';

ManagedAdjustment _adj(String id, String name, String date, String includeUtc, {bool canDecide = true}) => ManagedAdjustment(
      id: id,
      tenantId: _tenant,
      companyId: _company,
      employmentLinkId: 'link-$id',
      personName: name,
      registrationCode: '0142',
      workDate: date,
      items: [ManagedAdjustmentItem(kind: AdjustmentItemKind.include, at: DateTime.parse(includeUtc))],
      reason: 'Esqueci de bater a entrada.',
      status: 'pending',
      createdAt: DateTime.parse('${date}T15:00:00Z'),
      canDecide: canDecide,
    );

OvertimeItem overtimeItem(String link, String name, String date, int pending, {bool canDecide = true, bool viewer = true, bool before = false}) => OvertimeItem(
      companyId: _company,
      employmentLinkId: link,
      personName: name,
      date: date,
      plannedMin: 480,
      workedMin: 480 + pending,
      pendingMin: pending,
      canDecide: canDecide,
      viewerCanDecide: viewer,
      decidedBefore: before,
      asOf: '2026-11-10',
    );

/// Servidor da Gestão em memória.
class FakeManagement implements ManagementGateway {
  List<ManagedAdjustment> pending = [
    // 08:41 em São Paulo = 11:41 UTC.
    _adj('a1', 'Bruno Lima', '2026-11-07', '2026-11-07T11:00:00Z'),
    _adj('a2', 'Carla Dias', '2026-11-06', '2026-11-06T11:41:00Z'),
  ];
  PresenceOfDay? presenceResult = PresenceOfDay(events: [
    ManagedPresenceEvent(move: PresenceMove.enter, at: DateTime.parse('2026-11-07T11:41:00Z'), areaName: 'Loja Centro', workDate: '2026-11-07'),
  ], covered: true);
  ManagementFailure? decideFails;
  final decisions = <(String, bool, String?)>[];
  int listCalls = 0;

  List<OvertimeItem> overtimeItems = [];
  List<TeamPerson> people = [];
  ManagementFailure? teamFails;
  int teamCalls = 0;

  @override
  Future<TeamToday> teamToday(String tenantId, String companyId) async {
    teamCalls++;
    final f = teamFails;
    if (f != null) throw ManagementException(f);
    return TeamToday(date: '2026-11-10', asOf: DateTime.parse('2026-11-10T15:20:00Z'), people: people);
  }

  ManagementFailure? overtimeFails;
  ManagementFailure? overtimeDecideFails;
  final overtimeDecisions = <(String, bool, int?, String?)>[];
  final undone = <String>[];
  ManagementFailure? correctFails;
  final corrections = <(String, String, List<Map<String, Object?>>)>[];

  @override
  Future<OvertimeQueue> overtime(String tenantId, String companyId) async {
    final f = overtimeFails;
    if (f != null) throw ManagementException(f);
    return OvertimeQueue(asOf: '2026-11-10', items: List.of(overtimeItems));
  }

  @override
  Future<void> decideOvertime(String tenantId, OvertimeItem item, {required bool approve, int? minutes, String? reason}) async {
    final f = overtimeDecideFails;
    if (f != null) throw ManagementException(f);
    overtimeDecisions.add((item.key, approve, minutes, reason));
  }

  @override
  Future<void> undoOvertime(String tenantId, OvertimeItem item) async => undone.add(item.key);

  @override
  Future<AttendanceEffects> effects(String tenantId, ManagedAdjustment a) async => const AttendanceEffects();

  @override
  Future<void> rejectAndCorrect(String tenantId, String adjustmentId, {required String note, required List<AdjustmentItemInput> items}) async {
    final f = correctFails;
    if (f != null) throw ManagementException(f);
    corrections.add((adjustmentId, note, [for (final i in items) i.toJson()]));
    pending = [for (final p in pending) if (p.id != adjustmentId) p];
  }

  @override
  Future<List<ManagedCompany>> companies(String tenantId) async => const [ManagedCompany(id: _company, name: 'Casa do Futuro')];

  @override
  Future<AdjustmentPage> pendingAdjustments(String tenantId, String companyId, {String? cursor}) async {
    listCalls++;
    return AdjustmentPage(items: List.of(pending), pendingCount: pending.length);
  }

  @override
  Future<List<ManagedPunch>> dayPunches(String tenantId, ManagedAdjustment a) async => [
        ManagedPunch(id: 'p1', recordedAt: DateTime.parse('${a.workDate}T15:03:00Z'), workDate: a.workDate, confirmed: true),
      ];

  @override
  Future<PresenceOfDay?> presence(String tenantId, ManagedAdjustment a) async => presenceResult;

  @override
  Future<void> decide(String tenantId, String adjustmentId, {required bool approve, String? note}) async {
    final f = decideFails;
    if (f != null) throw ManagementException(f);
    decisions.add((adjustmentId, approve, note));
    pending = [for (final p in pending) if (p.id != adjustmentId) p];
  }
}

void Function(FakeBackend, FakePunchServer, FakeRecordsServer) rolesSetup(List<String> roles, {bool twoFactor = true}) => (auth, _, _) {
      auth.memberships = [
        {...auth.memberships.single, 'roles': roles}
      ];
      auth.reportTwoFactor = twoFactor;
    };

void main() {
  setUpAll(loadAppFonts);

  group('quem vê a Gestão', () {
    testWidgets('funcionário comum: o app fica igual, sem a chave e sem buscar a fila', (t) async {
      final m = FakeManagement();
      await pumpRealApp(t, management: m, setup: rolesSetup(['employee']));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('mode-switch')), findsNothing);
      expect(find.text('Registrar'), findsWidgets);
      expect(m.listCalls, 0);
    });

    testWidgets('RH que também bate ponto: chave "Meu ponto | Gestão" com o número de pendências', (t) async {
      final m = FakeManagement();
      await pumpRealApp(t, management: m, setup: rolesSetup(['employee', 'hr']));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('mode-switch')), findsOneWidget);
      expect(find.text('Meu ponto'), findsOneWidget);
      expect(find.text('2'), findsOneWidget, reason: 'número de pedidos na chave');
      // Começa no ponto, como sempre.
      expect(find.text('Registrar'), findsWidgets);
      await tapText(t, 'Gestão');
      expect(find.text('Para decidir'), findsOneWidget);
      expect(find.byKey(const ValueKey('management-nav')), findsOneWidget);
      expect(find.text('Registrar'), findsNothing, reason: 'o menu do ponto sai na Gestão');
      // E volta ao ponto com o estado guardado.
      await tapText(t, 'Meu ponto');
      expect(find.text('Registrar'), findsWidgets);
    });

    testWidgets('só gestão (administrador): entra direto no painel, sem a chave e sem o ponto', (t) async {
      final m = FakeManagement();
      await pumpRealApp(t, management: m, setup: rolesSetup(['tenant_admin']));
      await t.pumpAndSettle();
      expect(find.text('Para decidir'), findsOneWidget);
      expect(find.byKey(const ValueKey('mode-switch')), findsNothing);
      expect(find.text('Registrar'), findsNothing);
      // Mais da Gestão: a pessoa, atalhos do portal e a conta.
      await tapText(t, 'Mais');
      expect(find.text('Sair da conta'), findsOneWidget);
      expect(find.text('Funcionários'), findsOneWidget);
      // Meu perfil sem o que é de quem bate ponto.
      await tapText(t, 'Ver meu perfil');
      expect(find.text('Meu perfil'), findsOneWidget);
      expect(find.text('Áreas autorizadas'), findsNothing);
    });

    testWidgets('sem verificação em duas etapas: Gestão bloqueada e a fila nem é buscada', (t) async {
      final m = FakeManagement();
      await pumpRealApp(t, management: m, setup: rolesSetup(['employee', 'hr'], twoFactor: false));
      await t.pumpAndSettle();
      await tapText(t, 'Gestão');
      expect(find.text('Ative a verificação em duas etapas'), findsOneWidget);
      expect(find.text('Ativar agora'), findsOneWidget);
      expect(find.text('Prefiro ativar no portal'), findsOneWidget);
      expect(m.listCalls, 0);
    });
  });

  group('decidir pedido', () {
    Future<FakeManagement> openFirst(WidgetTester t) async {
      final m = FakeManagement();
      await pumpRealApp(t, management: m, setup: rolesSetup(['tenant_admin']));
      await t.pumpAndSettle();
      await tapText(t, 'Pedidos');
      expect(find.text('Bruno Lima'), findsOneWidget);
      expect(find.text('Carla Dias'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('adjustment-a1')));
      await t.pumpAndSettle();
      return m;
    }

    testWidgets('pedido aberto: o que pede, batidas do dia e a conferência com o celular', (t) async {
      await openFirst(t);
      expect(find.text('Incluir batida às 08:00'), findsWidgets);
      expect(find.text('BATIDAS DO DIA'), findsOneWidget);
      expect(find.text('12:03'), findsOneWidget);
      expect(find.text('NO LOCAL, PELO CELULAR · LOJA CENTRO'), findsOneWidget);
      expect(find.text('41 min antes da chegada registrada'), findsOneWidget);
    });

    testWidgets('aprovar: vai ao servidor, sai da fila e avisa', (t) async {
      final m = await openFirst(t);
      await t.tap(find.byKey(const ValueKey('adjustment-approve')));
      await t.pumpAndSettle();
      expect(m.decisions, [('a1', true, null)]);
      expect(find.text('Pedido de Bruno Lima aprovado.'), findsOneWidget);
      expect(find.text('Bruno Lima'), findsNothing);
      expect(find.text('Carla Dias'), findsOneWidget);
    });

    testWidgets('recusar: o motivo é obrigatório e vai junto', (t) async {
      final m = await openFirst(t);
      await t.tap(find.byKey(const ValueKey('adjustment-reject')));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('reject-note')), 'ok');
      await t.tap(find.byKey(const ValueKey('reject-confirm')));
      await t.pumpAndSettle();
      expect(find.text('Explique o motivo em pelo menos 5 caracteres.'), findsOneWidget);
      expect(m.decisions, isEmpty);
      await t.enterText(find.byKey(const ValueKey('reject-note')), 'O celular chegou às 08:41.');
      await t.tap(find.byKey(const ValueKey('reject-confirm')));
      await t.pumpAndSettle();
      expect(m.decisions, [('a1', false, 'O celular chegou às 08:41.')]);
      expect(find.text('Pedido de Bruno Lima recusado.'), findsOneWidget);
    });

    testWidgets('já decidido por outra pessoa: mostra o motivo e atualiza a fila', (t) async {
      final m = await openFirst(t);
      m.decideFails = ManagementFailure.stale;
      final calls = m.listCalls;
      await t.tap(find.byKey(const ValueKey('adjustment-approve')));
      await t.pumpAndSettle();
      expect(find.text(ManagementFailure.stale.message), findsOneWidget);
      expect(m.listCalls, greaterThan(calls));
    });

    testWidgets('gestor sem acesso à chegada ao local: o bloco do celular não aparece', (t) async {
      final m = FakeManagement()..presenceResult = null;
      await pumpRealApp(t, management: m, setup: rolesSetup(['manager']));
      await t.pumpAndSettle();
      await tapText(t, 'Pedidos');
      await t.tap(find.byKey(const ValueKey('adjustment-a1')));
      await t.pumpAndSettle();
      expect(find.text('BATIDAS DO DIA'), findsOneWidget);
      expect(find.textContaining('NO LOCAL'), findsNothing);
      expect(find.textContaining('Sem registro do celular'), findsNothing);
    });

    testWidgets('quem não pode decidir só consulta: sem botões', (t) async {
      final m = FakeManagement()..pending = [_adj('a9', 'Diego Alves', '2026-11-05', '2026-11-05T11:00:00Z', canDecide: false)];
      await pumpRealApp(t, management: m, setup: rolesSetup(['hr']));
      await t.pumpAndSettle();
      await tapText(t, 'Pedidos');
      await t.tap(find.byKey(const ValueKey('adjustment-a9')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('adjustment-approve')), findsNothing);
      expect(find.byKey(const ValueKey('adjustment-reject')), findsNothing);
    });
  });

  group('conferência com o celular', () {
    final a = _adj('x', 'Ana', '2026-11-07', '2026-11-07T11:40:00Z');
    PresenceOfDay at(String utc) =>
        PresenceOfDay(events: [ManagedPresenceEvent(move: PresenceMove.enter, at: DateTime.parse(utc), areaName: 'Loja Centro', workDate: '2026-11-07')], covered: true);

    test('até 5 min de diferença: bate', () => expect(checkWithPhone(a, at('2026-11-07T11:44:00Z'))!.tone, CheckTone.ok));
    test('pedida antes da chegada: aviso com os minutos', () {
      final c = checkWithPhone(a, at('2026-11-07T12:21:00Z'))!;
      expect(c.tone, CheckTone.warn);
      expect(c.title, '41 min antes da chegada registrada');
    });
    test('pedida depois da chegada: neutro', () => expect(checkWithPhone(a, at('2026-11-07T11:00:00Z'))!.tone, CheckTone.neutral));
    test('sem chegada ou sem permissão: nada', () {
      expect(checkWithPhone(a, null), isNull);
      expect(checkWithPhone(a, const PresenceOfDay(events: [], covered: false)), isNull);
    });
  });

  group('adaptador do servidor', () {
    final base = Uri.parse('https://api.exemplo.test');

    Future<BackendManagementGateway> gw(Future<http.Response> Function(http.Request) handler) async {
      final store = MemorySessionStore();
      await store.write('__Secure-ponto.session_token=tok.sig');
      return BackendManagementGateway(baseUrl: base, store: store, client: MockClient(handler));
    }

    test('fila: lê o pedido, os itens e o canDecide; manda tenant e cookie', () async {
      late http.Request seen;
      final g = await gw((r) async {
        seen = r;
        return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'a1', 'companyId': _company, 'employmentLinkId': 'l1', 'establishmentId': null, 'personName': 'Bruno Lima',
                  'registrationCode': null, 'workDate': '2026-11-07', 'requestedEntry': null, 'requestedExit': null,
                  'items': [{'id': 'i1', 'kind': 'include', 'at': '2026-11-07T11:00:00.000Z', 'punchId': null}],
                  'reason': 'Esqueci', 'status': 'pending', 'createdAt': '2026-11-07T15:00:00.000Z',
                  'permissions': {'canDecide': true, 'canCancel': false},
                }
              ],
              'page': {'nextCursor': null},
              'pendingCount': 3,
              'canRegister': true,
            }),
            200);
      });
      final page = await g.pendingAdjustments(_tenant, _company);
      expect(seen.url.path, '/v1/companies/$_company/attendance-adjustments');
      expect(seen.url.queryParameters['status'], 'pending');
      expect(seen.headers['x-tenant-id'], _tenant);
      expect(seen.headers['cookie'], '__Secure-ponto.session_token=tok.sig');
      expect(page.pendingCount, 3);
      expect(page.items.single.canDecide, isTrue);
      expect(page.items.single.describe, ['Incluir batida às 08:00']);
    });

    test('decisão: POST com origin e o motivo; erros do servidor viram mensagens', () async {
      late http.Request seen;
      var status = 200;
      var body = '{}';
      final g = await gw((r) async {
        seen = r;
        return http.Response(body, status);
      });
      await g.decide(_tenant, 'a1', approve: false, note: 'Motivo da recusa');
      expect(seen.method, 'POST');
      expect(seen.url.path, '/v1/attendance-adjustments/a1/decision');
      expect(seen.headers['origin'], 'https://api.exemplo.test');
      expect(jsonDecode(seen.body), {'decision': 'rejected', 'note': 'Motivo da recusa'});

      Future<ManagementFailure> failure(int s, String code) async {
        status = s;
        body = jsonEncode({'error': {'code': code}});
        try {
          await g.decide(_tenant, 'a1', approve: true);
        } on ManagementException catch (e) {
          return e.failure;
        }
        fail('devia falhar');
      }

      expect(await failure(409, 'adjustment_already_closed'), ManagementFailure.stale);
      expect(await failure(422, 'adjustment_self_decision'), ManagementFailure.selfDecision);
      expect(await failure(422, 'adjustment_own_punch'), ManagementFailure.ownPunch);
      expect(await failure(403, 'permission_denied'), ManagementFailure.forbidden);
      expect(await failure(401, 'unauthenticated'), ManagementFailure.sessionExpired);
    });

    test('chegada ao local: gestor (403) não vê; desligada no dia vira "off"', () async {
      var status = 403;
      var body = '{"error":{"code":"permission_denied"}}';
      final g = await gw((r) async => http.Response(body, status));
      final a = _adj('a1', 'Bruno', '2026-11-07', '2026-11-07T11:00:00Z');
      expect(await g.presence(_tenant, a), isNull);
      status = 200;
      body = jsonEncode({
        'events': <Object>[],
        'consents': [
          {'id': 'c1', 'textVersion': 'v1', 'grantedAt': '2026-11-08T12:00:00.000Z', 'revokedAt': null}
        ],
      });
      expect((await g.presence(_tenant, a))!.off, isTrue, reason: 'ligou depois do dia do pedido');
    });
  });
}
