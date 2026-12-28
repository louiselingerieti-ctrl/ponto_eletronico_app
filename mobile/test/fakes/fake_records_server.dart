import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Servidor FALSO das rotas do próprio colaborador (histórico, efeitos de
/// ajustes, comprovante e solicitações), com o contrato do backend
/// (punch.contracts.ts e adjustment.contracts.ts). Dados 100% fictícios.
class FakeRecordsServer {
  static const tenant = '00000000-0000-4000-8000-0000000000a1';
  static const link = '00000000-0000-4000-8000-0000000000b1';
  static String id(int n) => '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

  final requests = <http.Request>[];
  String cookie = '__Secure-ponto.session_token=tok.sig';

  /// Erro forçado em todas as rotas (status, código).
  (int, String)? failWith;
  (int, String)? createError;

  final punches = <Map<String, Object?>>[];
  Map<String, Object?> effects = {'included': <Object>[], 'disregarded': <Object>[]};
  final adjustments = <Map<String, Object?>>[];
  /// Página seguinte (com cursor) da lista de solicitações.
  final olderAdjustments = <Map<String, Object?>>[];

  /// Segura as respostas até completar (para testar resposta atrasada).
  Future<void>? hold;
  String? nextCursor;
  final created = <Map<String, Object?>>[];
  final cancelled = <String>[];

  /// Alertas por e-mail (GET/PUT /v1/me/notification-preferences), no
  /// formato do backend: o catálogo inteiro, inclusive o do RH e os obrigatórios.
  final alerts = <Map<String, Object?>>[
    {'kind': 'punch.receipt', 'label': 'Comprovante da batida', 'audience': 'employee', 'mandatory': false, 'scheduled': false, 'enabled': true},
    {'kind': 'punch.code_used', 'label': 'Batida feita com o seu código', 'audience': 'employee', 'mandatory': true, 'scheduled': false, 'enabled': true},
    {'kind': 'attendance.missed_entry', 'label': 'Esquecimento da entrada', 'audience': 'employee', 'mandatory': false, 'scheduled': true, 'enabled': false},
    {'kind': 'adjustment.requested', 'label': 'Pedido de ajuste novo para decidir', 'audience': 'hr', 'mandatory': false, 'scheduled': false, 'enabled': true},
    {'kind': 'adjustment.decided', 'label': 'Pedido de ajuste decidido', 'audience': 'employee', 'mandatory': false, 'scheduled': false, 'enabled': true},
    {'kind': 'security.new_login', 'label': 'Entrada por um aparelho novo', 'audience': 'account', 'mandatory': true, 'scheduled': false, 'enabled': true},
    {'kind': 'digest.daily', 'label': 'Resumo do dia para o RH', 'audience': 'hr', 'mandatory': false, 'scheduled': true, 'enabled': true},
  ];
  final alertPuts = <Map<String, Object?>>[];

  /// Foto da ficha (GET /v1/me/photo). Imagem SINTÉTICA (PNG 1x1).
  static const pngBase64 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
  Map<String, Object?>? photo;

  /// Servidor antigo, ainda sem a rota: 404 genérico, sem código.
  bool photoRouteMissing = false;
  int photoGets = 0;
  (int, String)? alertPutError;

  /// Ofensiva e assiduidade (GET /v1/me/attendance-score). null = servidor
  /// antigo, sem a rota (404 genérico, sem código).
  Map<String, Object?>? score;

  /// Banco de horas (GET /v1/me/hour-bank). null = servidor antigo, sem a rota.
  Map<String, Object?>? hourBank;
  int scoreGets = 0;

  /// Minha escala (GET /v1/me/schedule) por mês (AAAA-MM). null = servidor antigo, sem a rota.
  Map<String, Object?> Function(String month)? schedule;

  /// Um mês comercial (seg a sex, 08:00 às 17:00), com os dias de [changes] no lugar.
  static Map<String, Object?> month(String month, {String today = '2026-11-11', Map<String, Map<String, Object?>> changes = const {}, int undefinedWeeks = 0}) {
    final first = DateTime.utc(int.parse(month.substring(0, 4)), int.parse(month.substring(5, 7)));
    final days = <Map<String, Object?>>[];
    for (var d = first; d.month == first.month; d = d.add(const Duration(days: 1))) {
      final date = d.toIso8601String().substring(0, 10);
      final works = d.weekday <= 5;
      days.add({
        'date': date,
        'kind': works ? 'work' : 'off',
        'startsAt': works ? '08:00' : null,
        'endsAt': works ? '17:00' : null,
        'breakMinutes': works ? 60 : 0,
        'breaks': [
          if (works) {'startsAt': '12:00', 'endsAt': '13:00'}
        ],
        'overnight': false,
        'scheduleName': 'Comercial',
        'leave': null,
        'holiday': null,
        'minutes': works ? 480 : 0,
        'usual': null,
        ...?changes[date],
      });
    }
    final work = days.where((d) => d['kind'] == 'work').toList();
    return {
      'employmentLinkId': link,
      'month': month,
      'today': today,
      'days': days,
      'minutes': work.fold<int>(0, (n, d) => n + (d['minutes']! as int)),
      'workDays': work.length,
      'daysOff': days.length - work.length,
      'undefinedWeeks': undefinedWeeks,
    };
  }

  static Map<String, Object?> punch(int n, String recordedAt, {String kind = 'entry', String status = 'confirmed', String source = 'app',
          String locationStatus = 'inside', String? areaName = 'Loja Centro', int? distanceM = 30, bool mock = false, int? nsr, String? workDate,
          String? method, Map<String, Object?>? review}) =>
      {
        'id': id(n),
        'companyId': id(900),
        'employmentLinkId': link,
        'establishmentId': null,
        'personName': 'Pessoa Exemplo',
        'registrationCode': null,
        'kind': kind,
        'source': source,
        'recordedAt': recordedAt,
        'receivedAt': recordedAt,
        'deviceId': null,
        'clockQuality': null,
        'workDate': workDate ?? recordedAt.substring(0, 10),
        'status': status,
        'confirmedAt': status == 'confirmed' ? recordedAt : null,
        'faceDeadline': null,
        'locationStatus': locationStatus,
        'areaId': null,
        'areaName': areaName,
        'distanceM': distanceM,
        'mockLocation': mock,
        'location': null,
        'canSeeEvidence': true,
        'identificationMethod': method,
        'hasPhoto': true,
        'review': review,
        'nsr': status == 'confirmed' ? (nsr ?? n) : null,
      };

  static Map<String, Object?> adjustment(int n, {String status = 'pending', String workDate = '2026-11-10', List<Map<String, Object?>>? items,
          String reason = 'Esqueci de registrar a saída.', bool canCancel = true, String? decisionNote, bool byEmployee = true,
          bool appliedDirectly = false, String? correctsAdjustmentId, String? correctedByAdjustmentId}) =>
      {
        'correctsAdjustmentId': correctsAdjustmentId,
        'correctedByAdjustmentId': correctedByAdjustmentId,
        'id': id(n),
        'companyId': id(900),
        'employmentLinkId': link,
        'establishmentId': null,
        'personName': 'Pessoa Exemplo',
        'registrationCode': null,
        'workDate': workDate,
        'requestedEntry': null,
        'requestedExit': null,
        'items': items ??
            [
              {'id': id(n + 500), 'kind': 'include', 'at': '${workDate}T21:00:00.000Z', 'punchId': null}
            ],
        'createdByEmployee': byEmployee,
        'appliedDirectly': appliedDirectly,
        'reason': reason,
        'status': status,
        'decisionNote': decisionNote,
        'createdBy': {'accountId': id(700), 'name': byEmployee ? 'Pessoa Exemplo' : 'Pessoa do RH'},
        'decidedBy': status == 'pending' ? null : {'accountId': id(701), 'name': 'Pessoa do RH'},
        'decidedAt': status == 'pending' ? null : '2026-11-11T13:00:00.000Z',
        'createdAt': '2026-11-10T22:00:00.000Z',
        'updatedAt': '2026-11-10T22:00:00.000Z',
        'permissions': {'canDecide': false, 'canCancel': status == 'pending' && canCancel},
      };

  /// Atestados (/v1/me/medical-certificates). null = servidor antigo, sem a rota.
  List<Map<String, Object?>>? certificates;
  (int, String)? certificateError;
  Map<String, Object?> certificateFile = {'mime': 'image/png', 'dataBase64': pngBase64};
  final certificatesCancelled = <String>[];

  static Map<String, Object?> certificate(int n, {String status = 'pending', String startsOn = '2026-11-10', String endsOn = '2026-11-11',
          String? approvedStartsOn, String? approvedEndsOn, String? decisionNote, bool leaveCancelled = false, String? kind = 'sick_leave', String? approvedKind,
          (String, String)? hours, (String, String)? approvedHours}) =>
      {
        'id': id(n),
        // kind null = servidor de antes dos motivos: os dois campos não existem.
        if (kind != null) ...{'kind': kind, 'approvedKind': status == 'approved' ? approvedKind ?? kind : null},
        'companyId': id(900),
        'employmentLinkId': link,
        'establishmentId': null,
        'personName': 'Pessoa Exemplo',
        'startsOn': startsOn,
        'endsOn': endsOn,
        'approvedStartsOn': approvedStartsOn,
        'approvedEndsOn': approvedEndsOn,
        if (hours != null) ...{'startsAt': hours.$1, 'endsAt': hours.$2, 'approvedStartsAt': approvedHours?.$1, 'approvedEndsAt': approvedHours?.$2},
        'note': null,
        'status': status,
        'leaveCancelled': leaveCancelled,
        'decisionNote': decisionNote,
        'decidedBy': status == 'pending' ? null : {'accountId': id(701), 'name': 'Pessoa do RH'},
        'decidedAt': status == 'pending' ? null : '2026-11-11T13:00:00.000Z',
        'createdAt': '2026-11-10T22:00:00.000Z',
        'fileMime': status == 'cancelled' ? null : 'image/jpeg',
        'permissions': {'canDecide': false, 'canCancel': status == 'pending'},
      };

  Map<String, Object?> receipt(String punchId) => {
        'punchId': punchId,
        'title': 'Comprovante de Registro de Ponto do Trabalhador',
        'employer': {'name': 'Empresa Exemplo Ltda', 'cnpj': '11222333000181'},
        'place': 'Loja Centro',
        'employee': {'name': 'Pessoa Exemplo', 'cpf': '12345678909'},
        'markedAt': '2026-11-11T11:01:00.000Z',
        'markedAtLocal': '11/11/2026 08:01',
        'timeZone': 'America/Sao_Paulo',
        'kind': 'entry',
        'nsr': 12,
        'hash': 'a' * 64,
        'collector': 'app',
        'rep': {'type': 'REP-P', 'inpiRegistration': null},
        'signed': false,
      };

  http.Response _json(Object body, [int status = 200]) =>
      http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json; charset=utf-8'});
  http.Response _error(int status, String code) => _json({
        'error': {'code': code, 'message': 'x'}
      }, status);

  MockClient get client => MockClient((r) async {
        requests.add(r);
        final h = hold;
        if (h != null) await h;
        if (r.headers['cookie'] != cookie) return _error(401, 'unauthenticated');
        if (r.headers['x-tenant-id'] != tenant) return _error(400, 'tenant_required');
        if (r.method != 'GET' && r.headers['origin'] != 'https://api.exemplo.test') return _error(403, 'origin_not_allowed');
        final f = failWith;
        if (f != null) return _error(f.$1, f.$2);
        final path = r.url.path;
        final q = r.url.queryParameters;
        if (r.method == 'GET' && path == '/v1/me/punches') {
          final from = q['from']!, to = q['to']!;
          return _json({
            'items': [
              for (final p in punches)
                if ((p['workDate'] as String).compareTo(from) >= 0 && (p['workDate'] as String).compareTo(to) <= 0) p
            ]
          });
        }
        if (r.method == 'GET' && path == '/v1/me/attendance-effects') return _json(effects);
        final sc = score;
        if (r.method == 'GET' && path == '/v1/me/attendance-score' && sc != null) {
          scoreGets++;
          if (q['employmentLinkId'] != link) return _error(404, 'employment_link_not_found');
          return _json(sc);
        }
        final hb = hourBank;
        if (r.method == 'GET' && path == '/v1/me/hour-bank' && hb != null) return _json(hb);
        final sch = schedule;
        if (r.method == 'GET' && path == '/v1/me/schedule' && sch != null) {
          if (q['employmentLinkId'] != link) return _error(404, 'employment_link_not_found');
          return _json(sch(q['month']!));
        }
        if (r.method == 'GET' && path == '/v1/me/photo' && !photoRouteMissing) {
          photoGets++;
          if (q['employmentLinkId'] != link) return _error(404, 'employment_link_not_found');
          final ph = photo;
          return ph == null ? _error(404, 'photo_not_found') : _json(ph);
        }
        final receiptMatch = RegExp(r'^/v1/me/punches/([0-9a-f-]+)/receipt$').firstMatch(path);
        if (r.method == 'GET' && receiptMatch != null) {
          final p = punches.where((x) => x['id'] == receiptMatch.group(1)).firstOrNull;
          if (p == null) return _error(404, 'time_punch_not_found');
          if (p['status'] != 'confirmed') return _error(404, 'receipt_not_available');
          return _json(receipt(p['id'] as String));
        }
        if (r.method == 'GET' && path == '/v1/me/attendance-adjustments') {
          return _json({
            'items': q['cursor'] == null ? adjustments : olderAdjustments,
            'page': {'nextCursor': q['cursor'] == null ? nextCursor : null}
          });
        }
        if (r.method == 'POST' && path == '/v1/me/attendance-adjustments') {
          final e = createError;
          if (e != null) return _error(e.$1, e.$2);
          final b = jsonDecode(r.body) as Map<String, Object?>;
          created.add(b);
          final a = adjustment(300 + created.length, workDate: b['workDate'] as String, reason: b['reason'] as String, items: [
            for (final (n, i) in (b['items'] as List).cast<Map<String, Object?>>().indexed)
              if (i['kind'] == 'include')
                {
                  'id': id(600 + n),
                  'kind': 'include',
                  'at': DateTime.parse('${b['workDate']}T${i['time']}:00Z').add(Duration(hours: i['nextDay'] == true ? 27 : 3)).toIso8601String(),
                  'punchId': null,
                }
              else
                {'id': id(600 + n), 'kind': 'disregard', 'at': '${b['workDate']}T11:00:00.000Z', 'punchId': i['punchId']}
          ]);
          adjustments.insert(0, a);
          return _json(a, 201);
        }
        if (path == '/v1/me/notification-preferences') {
          if (r.method == 'GET') return _json({'items': alerts});
          if (r.method == 'PUT') {
            final e = alertPutError;
            if (e != null) return _error(e.$1, e.$2);
            final b = jsonDecode(r.body) as Map<String, Object?>;
            alertPuts.add(b);
            for (final i in (b['items'] as List).cast<Map<String, Object?>>()) {
              alerts.firstWhere((a) => a['kind'] == i['kind'])['enabled'] = i['enabled'];
            }
            return _json({'items': alerts});
          }
        }
        final cert = certificates;
        const certPath = '/v1/me/medical-certificates';
        if (cert != null && path.startsWith(certPath)) {
          if (r.method == 'GET' && path == certPath) return _json({'items': cert, 'page': {'nextCursor': null}});
          if (r.method == 'GET' && path.endsWith('/file')) return _json(certificateFile);
          final e = certificateError;
          if (e != null) return _error(e.$1, e.$2);
          if (path == certPath) {
            final a = certificate(400 + cert.length);
            cert.insert(0, a);
            return _json(a, 201);
          }
          final certId = path.split('/')[4];
          certificatesCancelled.add(certId);
          final at = cert.indexWhere((x) => x['id'] == certId);
          cert[at] = {...cert[at], 'status': 'cancelled', 'fileMime': null, 'permissions': {'canDecide': false, 'canCancel': false}};
          return _json(cert[at]);
        }
        final cancel = RegExp(r'^/v1/attendance-adjustments/([0-9a-f-]+)/cancel$').firstMatch(path);
        if (r.method == 'POST' && cancel != null) {
          cancelled.add(cancel.group(1)!);
          final a = adjustments.firstWhere((x) => x['id'] == cancel.group(1));
          a['status'] = 'cancelled';
          a['permissions'] = {'canDecide': false, 'canCancel': false};
          return _json(a);
        }
        return http.Response('not found', 404);
      });
}
