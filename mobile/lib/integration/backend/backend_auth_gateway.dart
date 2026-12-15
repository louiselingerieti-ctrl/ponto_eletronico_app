import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../features/session/device_login.dart';
import '../../features/session/session_models.dart';
import 'session_store.dart';

/// Autenticação no backend REAL (NestJS + Better Auth), por cookie de sessão.
///
/// PROVISÓRIO até o backend aceitar token para o app (D-AUTH-1). Contrato
/// conferido no código do backend (somente leitura) em 11/11/2026:
/// - POST /v1/auth/sign-in/email {email, password} → Set-Cookie
///   `__Secure-ponto.session_token` (12 h). Enviado SEM cookie antigo, para
///   não cair na checagem de Origin do backend.
/// - POST /v1/auth/sign-in/social {provider: google, idToken} → mesmo cookie
///   (login com Google pelo app; só conta já cadastrada).
/// - GET /v1/me → {accountId, email, name, mustChangePassword, sessionExpiresAt, twoFactorEnabled}
/// - GET /v1/me/memberships → {items: [...]} (403 password_change_required)
///
/// - POST /v1/auth/change-password e /v1/auth/sign-out (com cookie): o Better
///   Auth exige um Origin confiável. Ele inclui por padrão a origem do próprio
///   baseURL (better-auth context/helpers.mjs:73-74); o app envia
///   `Origin: <origem da API>`. Funciona se BETTER_AUTH_URL de produção for
///   esse endereço (não verificável daqui). Se o servidor recusar, a troca
///   de senha cai no aviso de usar o portal e a saída apaga só o aparelho.
///   A solução definitiva é token para o app (D-AUTH-1).
///
/// Nunca registra (log) senha, cookie ou corpo de resposta.
class BackendAuthGateway implements AuthGateway, DeviceKeyGateway, TwoFactorGateway {
  BackendAuthGateway({
    required Uri baseUrl,
    required SessionStore store,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  })  : _base = _checkBase(baseUrl),
        // ignore: prefer_initializing_formals
        _store = store,
        _client = client ?? http.Client();

  final Uri _base;
  final SessionStore _store;
  final http.Client _client;
  final Duration timeout;

  static const _cookieNames = ['__Secure-ponto.session_token', 'ponto.session_token'];
  static const _twoFactorCookieNames = ['__Secure-ponto.two_factor', 'ponto.two_factor'];

  static Uri _checkBase(Uri u) {
    if (u.scheme != 'https') {
      throw ArgumentError('O endereço do servidor precisa usar https.');
    }
    return u.replace(path: '');
  }

  Uri _u(String path) => _base.replace(path: path);

  @override
  Future<SessionUser> signIn(String email, String password) async {
    // Sessão anterior (e desafio de 2FA anterior) é descartada antes: a nova
    // não pode herdar nada.
    await _store.clear();
    _twoFactorCookie = null;
    final http.Response r;
    try {
      r = await _client
          .post(
            _u('/v1/auth/sign-in/email'),
            headers: const {'content-type': 'application/json', 'accept': 'application/json'},
            body: jsonEncode({'email': email.trim(), 'password': password}),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const AuthException(AuthFailure.network);
    } on http.ClientException {
      throw const AuthException(AuthFailure.network);
    }

    switch (r.statusCode) {
      case 200:
        _throwIfTwoFactor(r);
        break;
      case 401:
      case 400:
        throw const AuthException(AuthFailure.invalidCredentials);
      case 403:
        // Ex.: conta desativada (hook do backend recusa criar a sessão).
        throw const AuthException(AuthFailure.accountInactive);
      case 429:
        throw const AuthException(AuthFailure.rateLimited);
      default:
        throw const AuthException(AuthFailure.server);
    }

    return _openSession(r);
  }

  /// O primeiro passo conferiu, mas falta o código: guarda o desafio e avisa.
  void _throwIfTwoFactor(http.Response r) {
    if (!_isTwoFactorChallenge(r)) return;
    // Só em memória: o desafio vale 10 min no servidor e não sobrevive ao app
    // ser fechado.
    _twoFactorCookie = _extractCookie(r.headers['set-cookie'], _twoFactorCookieNames);
    if (_twoFactorCookie == null) throw const AuthException(AuthFailure.server);
    throw const TwoFactorRequired();
  }

  static bool _isTwoFactorChallenge(http.Response r) {
    try {
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      return d is Map && d['twoFactorRedirect'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Cookie assinado do desafio de duas etapas (`ponto.two_factor`).
  String? _twoFactorCookie;

  @override
  Future<SessionUser> verifyTotp(String code) => _verifyTwoFactor('verify-totp', code);

  @override
  Future<SessionUser> verifyBackupCode(String code) => _verifyTwoFactor('verify-backup-code', code);

  /// POST /v1/auth/two-factor/{verify-totp|verify-backup-code} {code}, com o
  /// cookie do desafio e `Origin` da API (checagem do Better Auth). Sucesso →
  /// Set-Cookie da sessão. Erros do plugin twoFactor: INVALID_CODE /
  /// INVALID_BACKUP_CODE (fica no passo), TOO_MANY_ATTEMPTS_REQUEST_NEW_CODE e
  /// INVALID_TWO_FACTOR_COOKIE (o servidor descartou a senha conferida).
  Future<SessionUser> _verifyTwoFactor(String path, String code) async {
    final challenge = _twoFactorCookie;
    if (challenge == null) throw const AuthException(AuthFailure.twoFactorExpired);
    final http.Response r;
    try {
      r = await _client
          .post(
            _u('/v1/auth/two-factor/$path'),
            headers: {
              'content-type': 'application/json',
              'accept': 'application/json',
              'cookie': challenge,
              'origin': _origin,
            },
            body: jsonEncode({'code': code.trim()}),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const AuthException(AuthFailure.network);
    } on http.ClientException {
      throw const AuthException(AuthFailure.network);
    }
    if (r.statusCode == 200) {
      _twoFactorCookie = null;
      return _openSession(r);
    }
    final errorCode = (_errorCode(r) ?? '').toUpperCase();
    if (errorCode == 'TOO_MANY_ATTEMPTS_REQUEST_NEW_CODE' || errorCode == 'INVALID_TWO_FACTOR_COOKIE') {
      _twoFactorCookie = null;
      throw AuthException(errorCode == 'INVALID_TWO_FACTOR_COOKIE'
          ? AuthFailure.twoFactorExpired
          : AuthFailure.twoFactorTooManyAttempts);
    }
    if (r.statusCode == 429) throw const AuthException(AuthFailure.rateLimited);
    if (r.statusCode == 400 || r.statusCode == 401 || r.statusCode == 403) {
      throw const AuthException(AuthFailure.twoFactorInvalidCode);
    }
    throw const AuthException(AuthFailure.server);
  }

  /// Guarda o cookie da sessão recém-criada e confirma a conta em /v1/me.
  Future<SessionUser> _openSession(http.Response r) async {
    final cookie = _extractSessionCookie(r.headers['set-cookie']);
    if (cookie == null) throw const AuthException(AuthFailure.server);
    await _store.write(cookie);
    try {
      final me = await _me(cookie);
      if (me == null) throw const AuthException(AuthFailure.sessionExpired);
      return me;
    } on AuthException {
      await _store.clear();
      rethrow;
    }
  }

  /// POST /v1/auth/sign-in/social {provider: google, idToken: {token}} →
  /// Set-Cookie da sessão. Enviado sem cookie e sem Origin, como o login por
  /// senha. O servidor confere assinatura, emissor, público e validade do
  /// token; e-mail sem conta → 401 OAUTH_LINK_ERROR "signup disabled".
  /// Contrato coberto no backend por test/integration/google-id-token.int-spec.ts.
  @override
  Future<SessionUser> signInWithGoogleIdToken(String idToken) async {
    await _store.clear();
    _twoFactorCookie = null;
    final http.Response r;
    try {
      r = await _client
          .post(
            _u('/v1/auth/sign-in/social'),
            headers: const {
              'content-type': 'application/json',
              'accept': 'application/json',
              // Este app sabe pedir o código depois do Google.
              'x-two-factor-challenge': '1',
            },
            body: jsonEncode({
              'provider': 'google',
              'idToken': {'token': idToken},
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const AuthException(AuthFailure.network);
    } on http.ClientException {
      throw const AuthException(AuthFailure.network);
    }

    final code = (_errorCode(r) ?? '').toUpperCase();
    switch (r.statusCode) {
      case 200:
        _throwIfTwoFactor(r);
        return _openSession(r);
      case 401:
        // Sem OAUTH_LINK_ERROR o token foi recusado (ex.: client ID do app
        // diferente do da API).
        if (code != 'OAUTH_LINK_ERROR') throw const AuthException(AuthFailure.googleUnavailable);
        throw AuthException(_errorMessage(r) == 'signup disabled'
            ? AuthFailure.googleNoAccount
            : AuthFailure.googleNotLinked);
      case 403:
        // Servidor antigo: conta com duas etapas só entra por senha + código;
        // e-mail não verificado pelo Google, ou conta desativada (hook do backend).
        if (code == 'TWO_FACTOR_USE_PASSWORD') throw const AuthException(AuthFailure.googleTwoFactor);
        throw AuthException(
            code == 'EMAIL_NOT_VERIFIED' ? AuthFailure.googleNotLinked : AuthFailure.accountInactive);
      case 429:
        throw const AuthException(AuthFailure.rateLimited);
      case 400:
      case 404:
        // Login com Google desligado no servidor.
        throw const AuthException(AuthFailure.googleUnavailable);
      default:
        throw const AuthException(AuthFailure.server);
    }
  }

  // ---- Ligar a verificação em duas etapas ----

  Future<http.Response> _postTwoFactor(String path, Map<String, Object?> body) async {
    final cookie = await _store.read();
    if (cookie == null) throw const AuthException(AuthFailure.sessionExpired);
    try {
      return await _client
          .post(
            _u('/v1/auth/$path'),
            headers: {'content-type': 'application/json', 'accept': 'application/json', 'cookie': cookie, 'origin': _origin},
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const AuthException(AuthFailure.network);
    } on http.ClientException {
      throw const AuthException(AuthFailure.network);
    }
  }

  /// POST /v1/auth/two-factor/enable {password} → {totpURI, backupCodes}.
  @override
  Future<TwoFactorSetup> enableTwoFactor(String password) async {
    final r = await _postTwoFactor('two-factor/enable', {'password': password});
    if (r.statusCode == 200) {
      final j = _json(r);
      final uri = j['totpURI'] is String ? Uri.tryParse(j['totpURI'] as String) : null;
      final codes = j['backupCodes'];
      if (uri == null || uri.scheme != 'otpauth' || (uri.queryParameters['secret'] ?? '').isEmpty || codes is! List || codes.any((c) => c is! String)) {
        throw const AuthException(AuthFailure.server);
      }
      return TwoFactorSetup(totpUri: uri, backupCodes: List.unmodifiable(codes.cast<String>()));
    }
    if ((_errorCode(r) ?? '').toUpperCase() == 'INVALID_PASSWORD') throw const AuthException(AuthFailure.wrongPassword);
    throw AuthException(switch (r.statusCode) {
      401 => AuthFailure.sessionExpired,
      429 => AuthFailure.rateLimited,
      _ => AuthFailure.twoFactorSetupFailed,
    });
  }

  /// POST /v1/auth/two-factor/verify-totp com o cookie da SESSÃO: liga a
  /// verificação. O servidor apaga as sessões abertas e manda uma nova, que
  /// precisa ser guardada (a antiga deixa de valer).
  @override
  Future<void> confirmTwoFactor(String code) async {
    final r = await _postTwoFactor('two-factor/verify-totp', {'code': code.trim()});
    if (r.statusCode != 200) {
      final errorCode = (_errorCode(r) ?? '').toUpperCase();
      throw AuthException(switch ((r.statusCode, errorCode)) {
        (_, 'INVALID_CODE') => AuthFailure.twoFactorInvalidCode,
        (_, 'TOO_MANY_ATTEMPTS_REQUEST_NEW_CODE') || (429, _) => AuthFailure.rateLimited,
        (401, _) => AuthFailure.sessionExpired,
        _ => AuthFailure.twoFactorSetupFailed,
      });
    }
    // A verificação já está ligada: daqui em diante nada pode esconder os
    // códigos de reserva da pessoa, então nenhuma falha é lançada.
    final renewed = _extractSessionCookie(r.headers['set-cookie']);
    if (renewed == null) return;
    await _store.write(renewed);
    try {
      await _postTwoFactor('revoke-other-sessions', const {});
    } on AuthException {
      // Melhor esforço, como no portal: o servidor já apagou as anteriores.
    }
  }

  // ---- Entrar com a digital (chave do aparelho) ----
  // Contrato coberto no backend por test/integration/device-key.int-spec.ts.
  // Com cookie vai o `Origin` da API; o login vai sem os dois, como por senha.

  Future<http.Response> _postDeviceKey(String path, Map<String, Object?> body, {String? cookie}) async {
    try {
      return await _client
          .post(
            _u('/v1/auth/$path'),
            headers: {
              'content-type': 'application/json',
              'accept': 'application/json',
              if (cookie != null) ...{'cookie': cookie, 'origin': _origin},
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const AuthException(AuthFailure.network);
    } on http.ClientException {
      throw const AuthException(AuthFailure.network);
    }
  }

  static AuthException _deviceKeyFailure(http.Response r) => AuthException(switch (_errorCode(r)) {
        'device_key_invalid' => AuthFailure.deviceKeyInvalid,
        'device_key_challenge_expired' => AuthFailure.deviceKeyChallengeExpired,
        'device_key_password_required' => AuthFailure.deviceKeyPasswordRequired,
        'device_key_wrong_password' => AuthFailure.deviceKeyWrongPassword,
        'account_inactive' => AuthFailure.accountInactive,
        _ => r.statusCode == 429 ? AuthFailure.rateLimited : AuthFailure.deviceKeyUnavailable,
      });

  @override
  Future<String> registerDeviceKey(
      {required String publicKey, required String signature, required String deviceName, String? password}) async {
    final cookie = await _store.read();
    if (cookie == null) throw const AuthException(AuthFailure.sessionExpired);
    final r = await _postDeviceKey(
      'device-key/register',
      {
        'publicKey': publicKey,
        'signature': signature,
        'deviceName': deviceName,
        'password': ?password,
      },
      cookie: cookie,
    );
    if (r.statusCode == 200) {
      final id = _json(r)['deviceKeyId'];
      if (id is! String) throw const AuthException(AuthFailure.server);
      return id;
    }
    if (r.statusCode == 401 && _errorCode(r) != 'account_inactive') {
      throw const AuthException(AuthFailure.sessionExpired);
    }
    throw _deviceKeyFailure(r);
  }

  @override
  Future<void> revokeDeviceKey(String deviceKeyId) async {
    final cookie = await _store.read();
    if (cookie == null) return;
    final r = await _postDeviceKey('device-key/revoke', {'deviceKeyId': deviceKeyId}, cookie: cookie);
    if (r.statusCode != 200) throw _deviceKeyFailure(r);
  }

  @override
  Future<String> deviceKeyChallenge(String deviceKeyId) async {
    final r = await _postDeviceKey('device-key/challenge', {'deviceKeyId': deviceKeyId});
    if (r.statusCode != 200) throw _deviceKeyFailure(r);
    final challenge = _json(r)['challenge'];
    if (challenge is! String) throw const AuthException(AuthFailure.server);
    return challenge;
  }

  @override
  Future<SessionUser> signInWithDeviceKey(
      {required String deviceKeyId, required String challenge, required String signature}) async {
    await _store.clear();
    final r = await _postDeviceKey(
        'sign-in/device-key', {'deviceKeyId': deviceKeyId, 'challenge': challenge, 'signature': signature});
    if (r.statusCode != 200) throw _deviceKeyFailure(r);
    return _openSession(r);
  }

  @override
  Future<SessionUser?> restore() async {
    final cookie = await _store.read();
    if (cookie == null) return null;
    try {
      final me = await _me(cookie);
      if (me == null) await _store.clear();
      return me;
    } on AuthException catch (e) {
      if (e.failure == AuthFailure.accountInactive) await _store.clear();
      rethrow;
    }
  }

  /// null = sessão inválida/expirada (401 sem código de conta inativa).
  Future<SessionUser?> _me(String cookie) async {
    final r = await _get('/v1/me', cookie);
    if (r.statusCode == 401) {
      if (_errorCode(r) == 'account_inactive') {
        throw const AuthException(AuthFailure.accountInactive);
      }
      return null;
    }
    if (r.statusCode != 200) throw const AuthException(AuthFailure.server);
    final j = _json(r);
    final accountId = j['accountId'];
    final email = j['email'];
    final name = j['name'];
    final must = j['mustChangePassword'];
    final expires = j['sessionExpiresAt'];
    if (accountId is! String || email is! String || name is! String || must is! bool ||
        expires is! String || DateTime.tryParse(expires) == null) {
      throw const AuthException(AuthFailure.server);
    }
    return SessionUser(
      accountId: accountId,
      email: email,
      name: name,
      mustChangePassword: must,
      sessionExpiresAt: DateTime.parse(expires),
      // Opcional: servidor antigo não envia (vale "desligada").
      twoFactorEnabled: j['twoFactorEnabled'] == true,
    );
  }

  @override
  Future<List<Membership>> memberships() async {
    final cookie = await _store.read();
    if (cookie == null) throw const AuthException(AuthFailure.sessionExpired);
    final r = await _get('/v1/me/memberships', cookie);
    if (r.statusCode == 401) {
      await _store.clear();
      throw AuthException(_errorCode(r) == 'account_inactive'
          ? AuthFailure.accountInactive
          : AuthFailure.sessionExpired);
    }
    if (r.statusCode == 403 && _errorCode(r) == 'password_change_required') {
      throw const AuthException(AuthFailure.passwordChangeRequired);
    }
    if (r.statusCode != 200) throw const AuthException(AuthFailure.server);
    final items = _json(r)['items'];
    if (items is! List) throw const AuthException(AuthFailure.server);
    final out = <Membership>[];
    for (final raw in items) {
      if (raw is! Map) throw const AuthException(AuthFailure.server);
      final roles = raw['roles'];
      if (raw['tenantId'] is! String || raw['tenantSlug'] is! String ||
          raw['tenantName'] is! String || raw['tenantStatus'] is! String ||
          raw['membershipStatus'] is! String || roles is! List ||
          roles.any((x) => x is! String)) {
        throw const AuthException(AuthFailure.server);
      }
      out.add(Membership(
        tenantId: raw['tenantId'] as String,
        tenantSlug: raw['tenantSlug'] as String,
        tenantName: raw['tenantName'] as String,
        tenantActive: raw['tenantStatus'] == 'active',
        tenantSuspended: raw['tenantStatus'] == 'suspended',
        membershipActive: raw['membershipStatus'] == 'active',
        roles: List.unmodifiable(roles.cast<String>()),
      ));
    }
    return out;
  }

  String get _origin => _base.origin;

  @override
  Future<SessionUser> changePassword(String currentPassword, String newPassword) async {
    final cookie = await _store.read();
    if (cookie == null) throw const AuthException(AuthFailure.sessionExpired);
    final http.Response r;
    try {
      r = await _client
          .post(
            _u('/v1/auth/change-password'),
            headers: {
              'content-type': 'application/json',
              'accept': 'application/json',
              'cookie': cookie,
              'origin': _origin,
            },
            body: jsonEncode({
              'currentPassword': currentPassword,
              'newPassword': newPassword,
              // A senha temporária pode ser conhecida por quem a criou.
              'revokeOtherSessions': true,
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const AuthException(AuthFailure.network);
    } on http.ClientException {
      throw const AuthException(AuthFailure.network);
    }
    if (r.statusCode != 200) {
      final code = (_errorCode(r) ?? '').toUpperCase();
      if (r.statusCode == 401) {
        await _store.clear();
        throw const AuthException(AuthFailure.sessionExpired);
      }
      if (code == 'INVALID_PASSWORD') throw const AuthException(AuthFailure.currentPasswordWrong);
      if (code == 'PASSWORD_TOO_SHORT' || code == 'PASSWORD_TOO_LONG') {
        throw const AuthException(AuthFailure.weakPassword);
      }
      if (r.statusCode == 429) throw const AuthException(AuthFailure.rateLimited);
      // 403 de origem não confiável, ou qualquer outro: troca indisponível.
      throw const AuthException(AuthFailure.passwordChangeUnavailable);
    }
    // Com revokeOtherSessions o servidor emite uma sessão nova.
    final renewed = _extractSessionCookie(r.headers['set-cookie']);
    final active = renewed ?? cookie;
    if (renewed != null) await _store.write(renewed);
    final me = await _me(active);
    if (me == null) {
      await _store.clear();
      throw const AuthException(AuthFailure.sessionExpired);
    }
    return me;
  }

  /// POST /v1/auth/request-password-reset {email, redirectTo}, sem cookie e
  /// com `Origin` da API (checagem do Better Auth), como o portal. 200 vem
  /// igual exista ou não a conta. RESET_PASSWORD_DISABLED = servidor sem
  /// envio de e-mail configurado.
  @override
  Future<void> requestPasswordReset(String email, {required Uri redirectTo}) async {
    final http.Response r;
    try {
      r = await _client
          .post(
            _u('/v1/auth/request-password-reset'),
            headers: {
              'content-type': 'application/json',
              'accept': 'application/json',
              'origin': _origin,
            },
            body: jsonEncode({'email': email.trim().toLowerCase(), 'redirectTo': redirectTo.toString()}),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const AuthException(AuthFailure.network);
    } on http.ClientException {
      throw const AuthException(AuthFailure.network);
    }
    if (r.statusCode == 200) return;
    if (r.statusCode == 429) throw const AuthException(AuthFailure.resetRateLimited);
    if ((_errorCode(r) ?? '').toUpperCase() == 'RESET_PASSWORD_DISABLED') {
      throw const AuthException(AuthFailure.resetUnavailable);
    }
    throw const AuthException(AuthFailure.resetFailed);
  }

  @override
  Future<void> signOut() async {
    final cookie = await _store.read();
    // Apaga do aparelho primeiro: sair nunca depende da rede.
    await _store.clear();
    if (cookie == null) return;
    try {
      await _client.post(
        _u('/v1/auth/sign-out'),
        headers: {'cookie': cookie, 'origin': _origin, 'content-type': 'application/json'},
        body: '{}',
      ).timeout(timeout);
    } catch (_) {
      // Melhor esforço: sem rede ou origem recusada, a sessão expira no
      // servidor em até 12 h.
    }
  }

  Future<http.Response> _get(String path, String cookie) async {
    try {
      return await _client
          .get(_u(path), headers: {'accept': 'application/json', 'cookie': cookie})
          .timeout(timeout);
    } on TimeoutException {
      throw const AuthException(AuthFailure.network);
    } on http.ClientException {
      throw const AuthException(AuthFailure.network);
    }
  }

  static Map<String, Object?> _json(http.Response r) {
    try {
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      if (d is Map<String, Object?>) return d;
    } on FormatException {
      // cai no erro abaixo
    }
    throw const AuthException(AuthFailure.server);
  }

  static String? _errorCode(http.Response r) {
    try {
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      if (d is Map && d['error'] is Map) return (d['error'] as Map)['code'] as String?;
      if (d is Map) return d['code'] as String?;
    } catch (_) {
      // sem corpo legível
    }
    return null;
  }

  static String? _errorMessage(http.Response r) {
    try {
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      if (d is Map && d['error'] is Map) return (d['error'] as Map)['message'] as String?;
      if (d is Map) return d['message'] as String?;
    } catch (_) {
      // sem corpo legível
    }
    return null;
  }

  /// Extrai só `nome=valor` do cookie de sessão. Vários Set-Cookie podem vir
  /// juntos, separados por vírgula; o valor do cookie não tem vírgula.
  static String? _extractSessionCookie(String? header) => _extractCookie(header, _cookieNames);

  static String? _extractCookie(String? header, List<String> names) {
    if (header == null) return null;
    for (final name in names) {
      final m = RegExp('(?:^|[,;\\s])${RegExp.escape(name)}=([^;,\\s]+)').firstMatch(header);
      if (m != null && m.group(1)!.isNotEmpty) return '$name=${m.group(1)}';
    }
    return null;
  }
}
