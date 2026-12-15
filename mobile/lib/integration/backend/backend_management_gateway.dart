import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../features/management/management_models.dart';
import '../../features/management/overtime_models.dart';
import '../../features/management/team_models.dart';
import '../../features/records/history_model.dart' show civilSp;
import '../../features/records/records_models.dart' show AdjustmentItemInput, AttendanceEffects, DisregardedEffect, IncludedEffect;
import 'session_store.dart';

/// Gestão no backend REAL, com a mesma sessão por cookie do login. Só rotas
/// que o portal já usa; quem pode o quê é decidido pelo servidor:
/// - GET  /v1/companies?status=active                         → empresas visíveis
/// - GET  /v1/companies/{id}/attendance-adjustments?status=pending
/// - GET  /v1/companies/{id}/punches?employmentLinkId&from&to → batidas do dia
/// - GET  /v1/employment-links/{id}/presence-events?from&to   → chegada ao local (RH; gestor 403)
/// - GET  /v1/employment-links/{id}/attendance-effects?from&to → ajustes já aprovados
/// - POST /v1/attendance-adjustments/{id}/decision             → aprovar/recusar
/// - POST /v1/attendance-adjustments/{id}/reject-and-correct   → recusar e corrigir
/// - GET  /v1/companies/{id}/hour-bank/overtime                → hora a mais pendente
/// - POST /v1/companies/{id}/hour-bank/overtime/decisions      → aprovar/recusar
/// - DELETE .../overtime/decisions/{vínculo}/{dia}             → desfazer
/// Nunca registra (log) cookie ou corpo de resposta.
class BackendManagementGateway implements ManagementGateway {
  BackendManagementGateway({required Uri baseUrl, required SessionStore store, http.Client? client, this.timeout = const Duration(seconds: 20)})
      : _base = baseUrl.replace(path: ''),
        // ignore: prefer_initializing_formals
        _store = store,
        _client = client ?? http.Client();

  final Uri _base;
  final SessionStore _store;
  final http.Client _client;
  final Duration timeout;

  static const _maxPages = 20;

  Uri _u(String path, [Map<String, String>? query]) => _base.replace(path: path, queryParameters: query);

  Future<Map<String, String>> _headers(String tenantId, {bool write = false}) async {
    final cookie = await _store.read();
    if (cookie == null) throw const ManagementException(ManagementFailure.sessionExpired);
    return {
      'accept': 'application/json',
      'cookie': cookie,
      'x-tenant-id': tenantId,
      if (write) 'content-type': 'application/json',
      if (write) 'origin': _base.origin,
    };
  }

  Future<http.Response> _send(Future<http.Response> Function() call) async {
    try {
      return await call().timeout(timeout);
    } on TimeoutException {
      throw const ManagementException(ManagementFailure.network);
    } on http.ClientException {
      throw const ManagementException(ManagementFailure.network);
    }
  }

  static String? _code(http.Response r) {
    try {
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      if (d is Map && d['error'] is Map) return (d['error'] as Map)['code'] as String?;
      if (d is Map) return d['code'] as String?;
    } catch (_) {
      // sem corpo legível
    }
    return null;
  }

  static ManagementException _error(http.Response r) {
    final code = _code(r);
    return ManagementException(switch ((r.statusCode, code)) {
      (_, 'adjustment_already_closed') => ManagementFailure.stale,
      (409, 'adjustment_punch_already_disregarded') => ManagementFailure.stale,
      (_, 'adjustment_self_decision') => ManagementFailure.selfDecision,
      (_, 'adjustment_own_punch' || 'own_overtime') => ManagementFailure.ownPunch,
      (_, 'overtime_decision_conflict' || 'no_overtime' || 'overtime_decision_not_found' || 'overtime_day_not_closed' || 'hour_bank_not_configured') => ManagementFailure.overtimeChanged,
      (_, 'invalid_approved_minutes') => ManagementFailure.overtimeMinutes,
      (_, 'company_inactive') => ManagementFailure.companyInactive,
      (_, 'decision_note_required') => ManagementFailure.noteRequired,
      (401, _) => ManagementFailure.sessionExpired,
      (403, _) => ManagementFailure.forbidden,
      (404, _) => ManagementFailure.notFound,
      (422, final c?) when c.startsWith('adjustment_') || c.contains('work_date') || c == 'invalid_clock_time' => ManagementFailure.timesRejected,
      _ => ManagementFailure.server,
    });
  }

  static Map<String, Object?> _json(http.Response r) {
    try {
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      if (d is Map<String, Object?>) return d;
    } on FormatException {
      // cai no erro abaixo
    }
    throw const ManagementException(ManagementFailure.server);
  }

  static Never _bad() => throw const ManagementException(ManagementFailure.server);

  static String _str(Object? v) => v is String ? v : _bad();
  static String? _strOrNull(Object? v) => v == null ? null : _str(v);
  static DateTime _time(Object? v) => DateTime.tryParse(_str(v))?.toUtc() ?? _bad();
  static List<Object?> _list(Object? v) => v is List ? v : _bad();
  static String? _next(Map<String, Object?> j) {
    final p = j['page'];
    return p is Map ? p['nextCursor'] as String? : null;
  }

  @override
  Future<List<ManagedCompany>> companies(String tenantId) async {
    final h = await _headers(tenantId);
    final out = <ManagedCompany>[];
    String? cursor;
    for (var i = 0; i < _maxPages; i++) {
      final r = await _send(() => _client.get(_u('/v1/companies', {'limit': '100', 'status': 'active', 'cursor': ?cursor}), headers: h));
      if (r.statusCode != 200) throw _error(r);
      final j = _json(r);
      for (final raw in _list(j['items'])) {
        if (raw is! Map) _bad();
        final trade = _strOrNull(raw['tradeName']);
        out.add(ManagedCompany(id: _str(raw['id']), name: trade != null && trade.isNotEmpty ? trade : _str(raw['legalName'])));
      }
      cursor = _next(j);
      if (cursor == null) break;
    }
    return out;
  }

  static ManagedAdjustment _adjustment(String tenantId, Object? raw) {
    if (raw is! Map) _bad();
    final perms = raw['permissions'];
    final items = raw['items'] == null ? const <Object?>[] : _list(raw['items']);
    return ManagedAdjustment(
      id: _str(raw['id']),
      tenantId: tenantId,
      companyId: _str(raw['companyId']),
      employmentLinkId: _str(raw['employmentLinkId']),
      personName: _str(raw['personName']),
      registrationCode: _strOrNull(raw['registrationCode']),
      workDate: _str(raw['workDate']),
      requestedEntry: _strOrNull(raw['requestedEntry']),
      requestedExit: _strOrNull(raw['requestedExit']),
      items: [
        for (final i in items)
          if (i is Map)
            ManagedAdjustmentItem(
              kind: _str(i['kind']) == 'include' ? AdjustmentItemKind.include : AdjustmentItemKind.disregard,
              at: _time(i['at']),
              punchId: _strOrNull(i['punchId']),
            )
          else
            _bad(),
      ],
      reason: _str(raw['reason']),
      status: _str(raw['status']),
      createdAt: _time(raw['createdAt']),
      canDecide: perms is Map && perms['canDecide'] == true,
    );
  }

  @override
  Future<AdjustmentPage> pendingAdjustments(String tenantId, String companyId, {String? cursor}) async {
    final h = await _headers(tenantId);
    final r = await _send(() => _client.get(
        _u('/v1/companies/$companyId/attendance-adjustments', {'status': 'pending', 'limit': '50', 'cursor': ?cursor}),
        headers: h));
    if (r.statusCode != 200) throw _error(r);
    final j = _json(r);
    final count = j['pendingCount'];
    final items = [for (final raw in _list(j['items'])) _adjustment(tenantId, raw)];
    return AdjustmentPage(items: items, pendingCount: count is int ? count : items.length, nextCursor: _next(j));
  }

  static String _nextDay(String date) {
    final d = DateTime.parse('${date}T12:00:00Z').add(const Duration(days: 1));
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  @override
  Future<List<ManagedPunch>> dayPunches(String tenantId, ManagedAdjustment a) async {
    final h = await _headers(tenantId);
    final cited = {for (final i in a.items) ?i.punchId};
    final out = <ManagedPunch>[];
    String? cursor;
    for (var i = 0; i < _maxPages; i++) {
      final r = await _send(() => _client.get(
          _u('/v1/companies/${a.companyId}/punches', {
            'employmentLinkId': a.employmentLinkId,
            'from': a.workDate,
            // Até a madrugada seguinte: o pedido pode citar a saída de uma jornada noturna.
            'to': _nextDay(a.workDate),
            'limit': '50',
            'cursor': ?cursor,
          }),
          headers: h));
      if (r.statusCode != 200) throw _error(r);
      final j = _json(r);
      for (final raw in _list(j['items'])) {
        if (raw is! Map) _bad();
        final p = ManagedPunch(id: _str(raw['id']), recordedAt: _time(raw['recordedAt']), workDate: _str(raw['workDate']), confirmed: raw['status'] == 'confirmed', notThePerson: raw['review'] is Map && (raw['review'] as Map)['status'] == 'not_the_person');
        if (p.workDate == a.workDate || cited.contains(p.id)) out.add(p);
      }
      cursor = _next(j);
      if (cursor == null) break;
    }
    out.sort((x, y) => x.recordedAt.compareTo(y.recordedAt));
    return out;
  }

  @override
  Future<PresenceOfDay?> presence(String tenantId, ManagedAdjustment a) async {
    final h = await _headers(tenantId);
    final r = await _send(() => _client.get(
        _u('/v1/employment-links/${a.employmentLinkId}/presence-events', {'from': a.workDate, 'to': a.workDate}),
        headers: h));
    // Gestor (403) ou rota ausente: o bloco simplesmente não aparece.
    if (r.statusCode == 403 || r.statusCode == 404) return null;
    if (r.statusCode != 200) throw _error(r);
    final j = _json(r);
    final events = <ManagedPresenceEvent>[];
    for (final raw in _list(j['events'])) {
      if (raw is! Map) _bad();
      final date = _str(raw['workDate']);
      if (date != a.workDate) continue;
      events.add(ManagedPresenceEvent(
        move: _str(raw['transition']) == 'enter' ? PresenceMove.enter : PresenceMove.exit,
        at: _time(raw['observedAt']),
        areaName: _str(raw['areaName']),
        workDate: date,
      ));
    }
    events.sort((x, y) => x.at.compareTo(y.at));
    var covered = false;
    for (final raw in _list(j['consents'])) {
      if (raw is! Map) _bad();
      final from = civilSp(_time(raw['grantedAt']));
      final revoked = raw['revokedAt'];
      final to = revoked == null ? null : civilSp(_time(revoked));
      if (from.compareTo(a.workDate) <= 0 && (to == null || to.compareTo(a.workDate) >= 0)) covered = true;
    }
    return PresenceOfDay(events: events, covered: covered);
  }

  @override
  Future<void> decide(String tenantId, String adjustmentId, {required bool approve, String? note}) async {
    final h = await _headers(tenantId, write: true);
    final body = jsonEncode({'decision': approve ? 'approved' : 'rejected', 'note': note});
    final r = await _send(() => _client.post(_u('/v1/attendance-adjustments/$adjustmentId/decision'), headers: h, body: body));
    if (r.statusCode != 200) throw _error(r);
  }

  @override
  Future<AttendanceEffects> effects(String tenantId, ManagedAdjustment a) async {
    final h = await _headers(tenantId);
    final r = await _send(() => _client.get(
        _u('/v1/employment-links/${a.employmentLinkId}/attendance-effects', {'from': a.workDate, 'to': _nextDay(a.workDate)}),
        headers: h));
    if (r.statusCode != 200) throw _error(r);
    final j = _json(r);
    Map<Object?, Object?> map(Object? v) => v is Map ? v : _bad();
    return AttendanceEffects(
      included: [
        for (final raw in _list(j['included']).map(map))
          IncludedEffect(
            itemId: _strOrNull(raw['itemId']),
            adjustmentId: _str(raw['adjustmentId']),
            workDate: _str(raw['workDate']),
            at: _time(raw['at']),
            reason: _str(raw['reason']),
            decidedByName: _str(raw['decidedByName']),
          ),
      ],
      disregarded: [
        for (final raw in _list(j['disregarded']).map(map))
          DisregardedEffect(punchId: _str(raw['punchId']), workDate: _str(raw['workDate']), reason: _str(raw['reason']), decidedByName: _str(raw['decidedByName'])),
      ],
    );
  }

  @override
  Future<void> rejectAndCorrect(String tenantId, String adjustmentId, {required String note, required List<AdjustmentItemInput> items}) async {
    final h = await _headers(tenantId, write: true);
    final body = jsonEncode({'note': note, 'items': [for (final i in items) i.toJson()]});
    final r = await _send(() => _client.post(_u('/v1/attendance-adjustments/$adjustmentId/reject-and-correct'), headers: h, body: body));
    if (r.statusCode != 200) throw _error(r);
  }

  static int _int(Object? v) => v is int ? v : _bad();
  static DateTime? _timeOrNull(Object? v) => v == null ? null : _time(v);

  @override
  Future<TeamToday> teamToday(String tenantId, String companyId) async {
    final h = await _headers(tenantId);
    final r = await _send(() => _client.get(_u('/v1/companies/$companyId/team-today'), headers: h));
    if (r.statusCode != 200) throw _error(r);
    final j = _json(r);
    final date = _str(j['date']);
    return TeamToday(date: date, asOf: _time(j['asOf']), holidayName: _strOrNull(j['holidayName']), people: [
      for (final raw in _list(j['people']))
        if (raw is Map)
          TeamPerson(
            employmentLinkId: _str(raw['employmentLinkId']),
            name: _str(raw['personName']),
            status: TeamStatus.values.asNameMap()[_str(raw['status'])] ?? _bad(),
            date: date,
            late: raw['late'] == true,
            lateMin: raw['lateMin'] == null ? null : _int(raw['lateMin']),
            overdue: raw['overdue'] == true,
            punchedOnLeave: raw['punchedOnLeave'] == true,
            punchedUnscheduled: raw['punchedUnscheduled'] == true,
            firstEntryAt: _timeOrNull(raw['firstEntryAt']),
            lastPunchAt: _timeOrNull(raw['lastPunchAt']),
            shiftStart: _strOrNull(raw['shiftStart']),
            leaveUntil: _strOrNull(raw['leaveUntil']),
          )
        else
          _bad(),
    ]);
  }

  @override
  Future<OvertimeQueue> overtime(String tenantId, String companyId) async {
    final h = await _headers(tenantId);
    final r = await _send(() => _client.get(_u('/v1/companies/$companyId/hour-bank/overtime'), headers: h));
    if (r.statusCode != 200) throw _error(r);
    final j = _json(r);
    final canDecide = j['canDecide'] == true;
    return OvertimeQueue(asOf: _str(j['asOf']), items: [
      for (final raw in _list(j['items']))
        if (raw is Map)
          OvertimeItem(
            companyId: companyId,
            employmentLinkId: _str(raw['employmentLinkId']),
            personName: _str(raw['personName']),
            date: _str(raw['date']),
            plannedMin: _int(raw['plannedMin']),
            workedMin: _int(raw['workedMin']),
            pendingMin: _int(raw['pendingMin']),
            approvedMin: _int(raw['approvedMin']),
            rejectedMin: _int(raw['rejectedMin']),
            decidedBefore: raw['decision'] != null,
            canDecide: canDecide && raw['canDecide'] == true,
            viewerCanDecide: canDecide,
            expiresOn: _strOrNull(raw['expiresOn']),
            asOf: _str(j['asOf']),
          )
        else
          _bad(),
    ]);
  }

  @override
  Future<void> decideOvertime(String tenantId, OvertimeItem item, {required bool approve, int? minutes, String? reason}) async {
    final h = await _headers(tenantId, write: true);
    final body = jsonEncode({
      'items': [
        {
          'employmentLinkId': item.employmentLinkId,
          'date': item.date,
          'decision': approve ? 'approved' : 'rejected',
          if (approve) 'approvedMinutes': ?minutes,
          'reason': ?reason,
        }
      ],
    });
    final r = await _send(() => _client.post(_u('/v1/companies/${item.companyId}/hour-bank/overtime/decisions'), headers: h, body: body));
    if (r.statusCode != 200) throw _error(r);
  }

  @override
  Future<void> undoOvertime(String tenantId, OvertimeItem item) async {
    final h = await _headers(tenantId, write: true);
    final r = await _send(() => _client.delete(
        _u('/v1/companies/${item.companyId}/hour-bank/overtime/decisions/${item.employmentLinkId}/${item.date}'),
        headers: h));
    if (r.statusCode != 204 && r.statusCode != 200) throw _error(r);
  }
}
