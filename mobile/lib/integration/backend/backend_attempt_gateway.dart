import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../features/attempts/attempt_models.dart';
import 'session_store.dart';

/// Ponto começado e não terminado no backend REAL (módulo punch-attempts,
/// migração 0064), com a mesma sessão por cookie do login:
/// - POST /v1/me/punch-attempts              → etapas (repetir completa a mesma tentativa)
/// - GET  /v1/me/punch-attempts              → as que ficaram pela metade
/// - POST /v1/me/punch-attempts/{id}/dismiss → "não era para bater"
/// - POST /v1/me/punch-attempts/{id}/confirm → a foto faz valer o que começou dentro da área
/// Nunca registra (log) cookie, foto ou corpo de resposta.
class BackendAttemptGateway implements AttemptGateway {
  BackendAttemptGateway({required Uri baseUrl, required SessionStore store, http.Client? client, this.timeout = const Duration(seconds: 20)})
      : _base = baseUrl.replace(path: ''),
        // ignore: prefer_initializing_formals
        _store = store,
        _client = client ?? http.Client();

  final Uri _base;
  final SessionStore _store;
  final http.Client _client;
  final Duration timeout;

  static const _path = '/v1/me/punch-attempts';

  /// Sessão, espera e servidor fora do ar passam; o resto dos 4xx (inclusive
  /// servidor ainda sem esta rota) não muda insistindo.
  static bool _retry(int status) => status < 400 || status >= 500 || const {401, 403, 408, 429}.contains(status);

  Future<http.Response> _call(String tenantId, String path, {Object? body, required int expect}) async {
    final cookie = await _store.read();
    if (cookie == null) throw const AttemptException(retry: true);
    final headers = {
      'accept': 'application/json',
      'cookie': cookie,
      'x-tenant-id': tenantId,
      if (body != null) 'content-type': 'application/json',
      if (body != null) 'origin': _base.origin,
    };
    final url = _base.replace(path: path);
    final http.Response r;
    try {
      r = await (body == null ? _client.get(url, headers: headers) : _client.post(url, headers: headers, body: jsonEncode(body))).timeout(timeout);
    } on TimeoutException {
      throw const AttemptException(retry: true);
    } on http.ClientException {
      throw const AttemptException(retry: true);
    }
    if (r.statusCode != expect) throw AttemptException(retry: _retry(r.statusCode), code: _code(r));
    return r;
  }

  static String? _code(http.Response r) {
    try {
      return ((jsonDecode(utf8.decode(r.bodyBytes)) as Map)['error'] as Map)['code'] as String?;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> send(String tenantId, List<AttemptDraft> attempts, DateTime sentAt) => _call(tenantId, _path, expect: 200, body: {
        'channel': 'mobile',
        'sentAt': sentAt.toUtc().toIso8601String(),
        'attempts': [for (final a in attempts) a.toJson()],
      });

  @override
  Future<List<UnfinishedAttempt>> own(String tenantId) async {
    final r = await _call(tenantId, _path, expect: 200);
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, Object?>;
      return [for (final a in j['items']! as List) ?_attempt(a)];
    } catch (_) {
      throw const AttemptException(retry: true);
    }
  }

  @override
  Future<void> dismiss(String tenantId, String id) => _call(tenantId, '$_path/$id/dismiss', body: const <String, Object?>{}, expect: 204);

  @override
  Future<DateTime?> confirm(String tenantId, String id, Uint8List photo) async {
    final r = await _call(tenantId, '$_path/$id/confirm', body: {'dataBase64': base64Encode(photo)}, expect: 201);
    try {
      final items = (jsonDecode(utf8.decode(r.bodyBytes)) as Map)['items'] as List;
      return DateTime.parse('${(items.single as Map)['at']}').toUtc();
    } catch (_) {
      return null; // já vale; só não veio a hora
    }
  }

  static UnfinishedAttempt? _attempt(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final opened = DateTime.tryParse('${raw['openedAt']}'), last = DateTime.tryParse('${raw['lastAt']}');
    if (opened == null || last == null) return null;
    return UnfinishedAttempt(
      id: '${raw['id']}',
      employmentLinkId: raw['employmentLinkId'] as String?,
      workDate: '${raw['workDate']}',
      stage: '${raw['stage']}',
      problem: AttemptProblem.parse(raw['problem']),
      openedAt: opened.toUtc(),
      lastAt: last.toUtc(),
      confirmableAt: raw['confirmableAt'] is String ? DateTime.tryParse(raw['confirmableAt'] as String)?.toUtc() : null,
    );
  }
}
