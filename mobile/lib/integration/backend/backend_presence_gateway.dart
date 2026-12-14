import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../features/presence/presence_models.dart';
import 'session_store.dart';

/// Chegada ao local no backend REAL (módulo presence, migração 0048), com a
/// mesma sessão por cookie do login:
/// - GET    /v1/me/presence?employmentLinkId=       → ligada ou não
/// - POST   /v1/me/presence/consent                 → liga (aceite)
/// - DELETE /v1/me/presence/consent?employmentLinkId= → desliga
/// - POST   /v1/me/presence/events                  → entradas/saídas do celular (idempotente)
/// - GET    /v1/me/presence/events                  → as já enviadas, por período
/// Nunca registra (log) cookie ou corpo de resposta.
class BackendPresenceGateway implements PresenceGateway {
  BackendPresenceGateway({required Uri baseUrl, required SessionStore store, http.Client? client, this.appVersion, this.timeout = const Duration(seconds: 20)})
      : _base = baseUrl.replace(path: ''),
        // ignore: prefer_initializing_formals
        _store = store,
        _client = client ?? http.Client();

  final Uri _base;
  final SessionStore _store;
  final http.Client _client;
  final String? appVersion;
  final Duration timeout;

  Uri _u(String path, [Map<String, String>? query]) => _base.replace(path: path, queryParameters: query);

  Future<Map<String, String>> _headers(String tenantId, {bool write = false}) async {
    final cookie = await _store.read();
    if (cookie == null) throw const PresenceException(PresenceFailure.sessionExpired);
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
      throw const PresenceException(PresenceFailure.network);
    } on http.ClientException {
      throw const PresenceException(PresenceFailure.network);
    }
  }

  static PresenceException _error(http.Response r) => PresenceException(switch (r.statusCode) {
        401 => PresenceFailure.sessionExpired,
        404 => PresenceFailure.notFound,
        _ => PresenceFailure.server,
      });

  static Map<String, Object?> _json(http.Response r) {
    try {
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      if (d is Map<String, Object?>) return d;
    } on FormatException {
      // cai no erro abaixo
    }
    throw const PresenceException(PresenceFailure.server);
  }

  @override
  Future<bool> enabled(String tenantId, String employmentLinkId) async {
    final h = await _headers(tenantId);
    final r = await _send(() => _client.get(_u('/v1/me/presence', {'employmentLinkId': employmentLinkId}), headers: h));
    if (r.statusCode != 200) throw _error(r);
    return _json(r)['consent'] is Map;
  }

  @override
  Future<void> grant(String tenantId, String employmentLinkId) async {
    final h = await _headers(tenantId, write: true);
    final body = jsonEncode({'employmentLinkId': employmentLinkId, 'textVersion': presenceConsentVersion});
    final r = await _send(() => _client.post(_u('/v1/me/presence/consent'), headers: h, body: body));
    if (r.statusCode != 201) throw _error(r);
  }

  @override
  Future<void> revoke(String tenantId, String employmentLinkId) async {
    final h = await _headers(tenantId, write: true)..remove('content-type');
    final r = await _send(() => _client.delete(_u('/v1/me/presence/consent', {'employmentLinkId': employmentLinkId}), headers: h));
    if (r.statusCode != 204) throw _error(r);
  }

  @override
  Future<PresenceSendResult> send(String tenantId, String employmentLinkId, List<PendingPresence> events) async {
    final h = await _headers(tenantId, write: true);
    final body = jsonEncode({
      'employmentLinkId': employmentLinkId,
      'appVersion': appVersion,
      'events': [
        for (final e in events)
          {'clientEventId': e.id, 'areaId': e.areaId, 'transition': e.transition.name, 'observedAt': e.observedAt.toUtc().toIso8601String()},
      ],
    });
    final r = await _send(() => _client.post(_u('/v1/me/presence/events'), headers: h, body: body));
    if (r.statusCode != 200) throw _error(r);
    final j = _json(r);
    final rejected = j['rejected'];
    return PresenceSendResult(
      accepted: (j['accepted'] as num?)?.toInt() ?? 0,
      duplicates: (j['duplicates'] as num?)?.toInt() ?? 0,
      rejected: rejected is List ? rejected.length : 0,
    );
  }

  @override
  Future<List<PresenceEvent>> events(String tenantId, String employmentLinkId, {required String from, required String to}) async {
    final h = await _headers(tenantId);
    final r = await _send(() => _client.get(_u('/v1/me/presence/events', {'employmentLinkId': employmentLinkId, 'from': from, 'to': to}), headers: h));
    if (r.statusCode != 200) throw _error(r);
    final list = _json(r)['events'];
    if (list is! List) throw const PresenceException(PresenceFailure.server);
    return [for (final e in list) ?_event(e)];
  }

  static PresenceEvent? _event(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final t = PresenceTransition.parse(raw['transition']);
    final at = DateTime.tryParse('${raw['observedAt']}');
    if (t == null || at == null) return null;
    return PresenceEvent(areaName: '${raw['areaName']}', transition: t, observedAt: at.toUtc(), workDate: '${raw['workDate']}');
  }
}
