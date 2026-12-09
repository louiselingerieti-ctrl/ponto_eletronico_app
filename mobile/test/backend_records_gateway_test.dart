import 'dart:convert';

import 'package:casa_futuro_colaborador/features/records/records_models.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_records_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_records_server.dart';

void main() {
  late FakeRecordsServer server;
  late MemorySessionStore store;
  late BackendRecordsGateway gw;
  const tenant = FakeRecordsServer.tenant;
  const link = FakeRecordsServer.link;

  setUp(() {
    server = FakeRecordsServer();
    store = MemorySessionStore()..value = '__Secure-ponto.session_token=tok.sig';
    gw = BackendRecordsGateway(baseUrl: Uri.parse('https://api.exemplo.test'), store: store, client: server.client);
  });

  Future<RecordsFailure> failureOf(Future<Object?> f) async {
    try {
      await f;
    } on RecordsException catch (e) {
      return e.failure;
    }
    fail('esperava RecordsException');
  }

  test('histórico: GET /v1/me/punches com vínculo e período, lê situação, origem, NSR e localização', () async {
    server.punches.addAll([
      FakeRecordsServer.punch(1, '2026-11-10T11:00:00.000Z', nsr: 7),
      FakeRecordsServer.punch(2, '2026-11-10T20:00:00.000Z', kind: 'exit', status: 'pending_face', locationStatus: 'outside', distanceM: 900, mock: true),
      FakeRecordsServer.punch(3, '2026-11-11T11:00:00.000Z', source: 'terminal', method: 'code', locationStatus: 'unavailable', areaName: null,
          review: {'status': 'not_the_person', 'note': null, 'reviewedAt': '2026-11-11T12:00:00.000Z', 'reviewerName': 'RH'}),
    ]);
    final list = await gw.punches(tenant, link, from: '2026-11-10', to: '2026-11-11');
    final req = server.requests.single;
    expect(req.url.queryParameters, {'employmentLinkId': link, 'from': '2026-11-10', 'to': '2026-11-11'});
    expect(req.headers['x-tenant-id'], tenant);
    expect(list.length, 3);
    expect(list[0].confirmed, isTrue);
    expect(list[0].nsr, 7);
    expect(list[0].workDate, '2026-11-10');
    expect(list[0].recordedAt, DateTime.utc(2026, 11, 10, 11));
    expect(list[1].confirmed, isFalse);
    expect(list[1].nsr, isNull);
    expect(list[1].flagged, isTrue);
    expect(list[1].mockLocation, isTrue);
    expect(list[2].fromTerminal, isTrue);
    expect(list[2].byCode, isTrue);
    expect(list[2].notThePerson, isTrue);
  });

  test('efeitos aprovados: incluídas e desconsideradas', () async {
    server.effects = {
      'included': [
        {'itemId': FakeRecordsServer.id(50), 'adjustmentId': FakeRecordsServer.id(40), 'workDate': '2026-11-10', 'at': '2026-11-10T21:00:00.000Z', 'reason': 'Esqueci.', 'decidedAt': '2026-11-11T12:00:00.000Z', 'decidedByName': 'Pessoa RH'}
      ],
      'disregarded': [
        {'itemId': FakeRecordsServer.id(51), 'adjustmentId': FakeRecordsServer.id(40), 'workDate': '2026-11-10', 'at': '2026-11-10T20:00:00.000Z', 'reason': 'Repetida.', 'decidedAt': '2026-11-11T12:00:00.000Z', 'decidedByName': 'Pessoa RH', 'punchId': FakeRecordsServer.id(2)}
      ],
    };
    final e = await gw.effects(tenant, link, from: '2026-11-01', to: '2026-11-11');
    expect(server.requests.single.url.path, '/v1/me/attendance-effects');
    expect(e.included.single.at, DateTime.utc(2026, 11, 10, 21));
    expect(e.included.single.decidedByName, 'Pessoa RH');
    expect(e.disregarded.single.punchId, FakeRecordsServer.id(2));
  });

  test('comprovante: todos os campos; provisório → receiptNotAvailable', () async {
    server.punches.addAll([
      FakeRecordsServer.punch(1, '2026-11-11T11:01:00.000Z'),
      FakeRecordsServer.punch(2, '2026-11-11T12:00:00.000Z', status: 'pending_face'),
    ]);
    final r = await gw.receipt(tenant, FakeRecordsServer.id(1));
    expect(server.requests.single.url.path, '/v1/me/punches/${FakeRecordsServer.id(1)}/receipt');
    expect(r.employerName, 'Empresa Exemplo Ltda');
    expect(r.employerCnpj, '11222333000181');
    expect(r.place, 'Loja Centro');
    expect(r.employeeName, 'Pessoa Exemplo');
    expect(r.employeeCpf, '12345678909');
    expect(r.markedAtLocal, '11/11/2026 08:01');
    expect(r.nsr, 12);
    expect(r.hash, 'a' * 64);
    expect(r.fromTerminal, isFalse);
    expect(await failureOf(gw.receipt(tenant, FakeRecordsServer.id(2))), RecordsFailure.receiptNotAvailable);
  });

  test('solicitações: lista com paginação e o que pode ser feito', () async {
    server.adjustments.addAll([
      FakeRecordsServer.adjustment(10),
      FakeRecordsServer.adjustment(11, status: 'rejected', decisionNote: 'Sem registro na câmera.'),
    ]);
    server.nextCursor = FakeRecordsServer.id(11);
    final page = await gw.adjustments(tenant, link);
    final q = server.requests.single.url.queryParameters;
    expect(q['employmentLinkId'], link);
    expect(q['limit'], '50');
    expect(q.containsKey('cursor'), isFalse);
    expect(page.nextCursor, FakeRecordsServer.id(11));
    expect(page.items.first.status, AdjustmentStatus.pending);
    expect(page.items.first.canCancel, isTrue);
    expect(page.items.first.items.single.kind, AdjustmentItemKind.include);
    expect(page.items.last.status, AdjustmentStatus.rejected);
    expect(page.items.last.decisionNote, 'Sem registro na câmera.');
    expect(page.items.last.decidedByName, 'Pessoa do RH');
    await gw.adjustments(tenant, link, cursor: FakeRecordsServer.id(11));
    expect(server.requests.last.url.queryParameters['cursor'], FakeRecordsServer.id(11));
  });

  test('pedir correção: POST com Origin, itens no formato do servidor', () async {
    final a = await gw.createAdjustment(tenant,
        employmentLinkId: link,
        workDate: '2026-11-10',
        reason: 'Esqueci de bater a saída.',
        items: [const AdjustmentItemInput.include('18:00'), AdjustmentItemInput.disregard(FakeRecordsServer.id(2))]);
    final req = server.requests.single;
    expect(req.method, 'POST');
    expect(req.headers['origin'], 'https://api.exemplo.test');
    expect(jsonDecode(req.body), {
      'employmentLinkId': link,
      'workDate': '2026-11-10',
      'reason': 'Esqueci de bater a saída.',
      'items': [
        {'kind': 'include', 'time': '18:00', 'nextDay': false},
        {'kind': 'disregard', 'punchId': FakeRecordsServer.id(2)},
      ],
    });
    expect(a.status, AdjustmentStatus.pending);
  });

  test('recusas do pedido viram os textos do portal', () async {
    final cases = {
      (409, 'adjustment_pending_conflict'): RecordsFailure.pendingConflict,
      (422, 'invalid_work_date'): RecordsFailure.invalidWorkDate,
      (422, 'work_date_outside_employment'): RecordsFailure.outsideEmployment,
      (422, 'adjustment_in_future'): RecordsFailure.inFuture,
      (422, 'adjustment_punch_already_disregarded'): RecordsFailure.alreadyDisregarded,
      (422, 'company_inactive'): RecordsFailure.companyInactive,
    };
    for (final MapEntry(key: e, value: failure) in cases.entries) {
      server.createError = e;
      expect(
          await failureOf(gw.createAdjustment(tenant, employmentLinkId: link, workDate: '2026-11-10', reason: 'Motivo válido.', items: [const AdjustmentItemInput.include('08:00')])),
          failure,
          reason: e.$2);
    }
    expect(RecordsFailure.pendingConflict.message, 'Já existe uma solicitação pendente para este funcionário neste dia.');
  });

  test('cancelar um pedido', () async {
    server.adjustments.add(FakeRecordsServer.adjustment(10));
    final a = await gw.cancelAdjustment(tenant, FakeRecordsServer.id(10));
    expect(server.requests.single.url.path, '/v1/attendance-adjustments/${FakeRecordsServer.id(10)}/cancel');
    expect(a.status, AdjustmentStatus.cancelled);
  });

  test('sessão encerrada, organização suspensa, sem rede e resposta fora do contrato', () async {
    server.failWith = (401, 'unauthenticated');
    expect(await failureOf(gw.punches(tenant, link, from: '2026-11-01', to: '2026-11-11')), RecordsFailure.sessionExpired);
    server.failWith = (403, 'tenant_suspended');
    expect(await failureOf(gw.adjustments(tenant, link)), RecordsFailure.tenantSuspended);
    server.failWith = (500, 'internal_error');
    expect(await failureOf(gw.effects(tenant, link, from: '2026-11-01', to: '2026-11-11')), RecordsFailure.server);
    store.value = null;
    expect(await failureOf(gw.adjustments(tenant, link)), RecordsFailure.sessionExpired);
  });

  group('alertas por e-mail', () {
    test('GET /v1/me/notification-preferences com X-Tenant-Id; lê o catálogo', () async {
      final list = await gw.emailAlerts(tenant);
      final req = server.requests.single;
      expect(req.method, 'GET');
      expect(req.url.path, '/v1/me/notification-preferences');
      expect(req.headers['x-tenant-id'], tenant);
      expect(list.length, server.alerts.length);
      final receipt = list.first;
      expect(receipt.kind, 'punch.receipt');
      expect(receipt.label, 'Comprovante da batida');
      expect(receipt.audience, 'employee');
      expect(receipt.mandatory, isFalse);
      expect(receipt.enabled, isTrue);
    });

    test('PUT com {items: [{kind, enabled}]}, X-Tenant-Id e Origin; devolve o estado salvo', () async {
      final list = await gw.updateEmailAlerts(tenant, {'punch.receipt': false, 'attendance.missed_entry': true});
      final req = server.requests.single;
      expect(req.method, 'PUT');
      expect(req.url.path, '/v1/me/notification-preferences');
      expect(req.headers['x-tenant-id'], tenant);
      expect(req.headers['origin'], 'https://api.exemplo.test');
      expect(req.headers['content-type'], startsWith('application/json'));
      expect(jsonDecode(req.body), {
        'items': [
          {'kind': 'punch.receipt', 'enabled': false},
          {'kind': 'attendance.missed_entry', 'enabled': true},
        ]
      });
      expect(list.firstWhere((a) => a.kind == 'punch.receipt').enabled, isFalse);
    });

    test('organização suspensa e aviso obrigatório', () async {
      server.failWith = (403, 'tenant_suspended');
      expect(await failureOf(gw.emailAlerts(tenant)), RecordsFailure.tenantSuspended);
      server.failWith = null;
      server.alertPutError = (400, 'notification_kind_mandatory');
      expect(await failureOf(gw.updateEmailAlerts(tenant, {'punch.code_used': false})), RecordsFailure.alertMandatory);
    });
  });
}
