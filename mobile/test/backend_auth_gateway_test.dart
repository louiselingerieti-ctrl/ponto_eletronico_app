import 'dart:convert';

import 'package:casa_futuro_colaborador/features/session/session_models.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_auth_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Servidor FALSO que imita o backend (contrato lido no código do backend em
/// 11/11/2026). Não acessa a rede nem o servidor de produção.
class FakeBackend {
  String password = 'senha-correta-12';
  String accountStatus = 'active';
  bool mustChange = false;
  int signInStatus = 200;

  /// false = servidor sem GOOGLE_CLIENT_ID (o provedor não existe).
  bool googleEnabled = true;
  List<Map<String, Object?>> memberships = [
    {
      'tenantId': '00000000-0000-4000-8000-0000000000a1',
      'tenantSlug': 'casa-do-futuro',
      'tenantName': 'Casa do Futuro',
      'tenantStatus': 'active',
      'membershipStatus': 'active',
      'roles': ['employee'],
    }
  ];
  final requests = <http.Request>[];
  String? validToken = 'tok.sig';

  /// Conta com verificação em duas etapas (Better Auth, plugin twoFactor).
  bool twoFactor = false;

  /// Servidor antigo: recusa o Google em conta com 2FA em vez de pedir o código.
  bool googleRefusesTwoFactor = false;

  /// /v1/me informa a verificação em duas etapas ligada (sem pedir o código
  /// no login, para os testes da Gestão).
  bool reportTwoFactor = false;
  bool twoFactorChallengeExpired = false;
  int twoFactorFailures = 0;
  static const totpOk = '123456';
  static const backupOk = 'ABCDE-12345';
  static const twoFactorCookie = '__Secure-ponto.two_factor=2fa-abc.sig%3D';

  /// Ligar a verificação com a sessão aberta (plugin twoFactor, enable).
  bool _enabling = false;
  bool otherSessionsRevoked = false;

  http.Response _twoFactorVerify(http.Request r, String expected, {bool authed = false}) {
    if (authed && _enabling && expected == totpOk) {
      if (!_originOk) return http.Response('{"code":"MISSING_OR_NULL_ORIGIN"}', 403);
      if ((jsonDecode(r.body) as Map)['code'] != expected) return http.Response('{"code":"INVALID_CODE"}', 401);
      // O servidor apaga as sessões abertas e cria uma nova.
      reportTwoFactor = true;
      _enabling = false;
      validToken = 'apos-2fa.sig';
      return http.Response('{"token":"tok","user":{}}', 200, headers: {
        'set-cookie': '__Secure-ponto.session_token=$validToken; Max-Age=43200; Path=/; HttpOnly; Secure',
      });
    }
    if (r.headers['cookie'] != twoFactorCookie || twoFactorChallengeExpired) {
      return http.Response('{"code":"INVALID_TWO_FACTOR_COOKIE","message":"Invalid two factor cookie"}', 401);
    }
    if (!_originOk) return http.Response('{"code":"MISSING_OR_NULL_ORIGIN"}', 403);
    if (twoFactorFailures >= 5) {
      return http.Response('{"code":"TOO_MANY_ATTEMPTS_REQUEST_NEW_CODE","message":"Too many attempts"}', 400);
    }
    if ((jsonDecode(r.body) as Map)['code'] != expected) {
      twoFactorFailures++;
      return http.Response('{"code":"INVALID_CODE","message":"Invalid code"}', 401);
    }
    return http.Response('{"token":"tok","user":{}}', 200, headers: {
      'set-cookie': '__Secure-ponto.session_token=$validToken; Max-Age=43200; Path=/; HttpOnly; Secure,'
          '__Secure-ponto.two_factor=; Max-Age=0; Path=/',
    });
  }

  /// Entrar com a digital (rotas device-key do backend).
  static const deviceKeyId = '00000000-0000-4000-8000-0000000000d1';
  (int, String)? deviceKeyError;
  bool deviceKeyNeedsPassword = false;
  int _challenges = 0;

  /// "Esqueci minha senha": status e corpo que o servidor falso devolve.
  int resetStatus = 200;
  String resetBody = '{"status":true}';

  /// Better Auth confia na origem do próprio baseURL; aqui, a da API falsa.
  String trustedOrigin = 'https://api.exemplo.test';
  bool get _originOk => requests.last.headers['origin'] == trustedOrigin;

  MockClient get client => MockClient((r) async {
        requests.add(r);
        final cookie = r.headers['cookie'];
        final authed = cookie == '__Secure-ponto.session_token=$validToken' && validToken != null;
        switch ('${r.method} ${r.url.path}') {
          case 'POST /v1/auth/sign-in/email':
            if (signInStatus != 200) return http.Response('{"message":"x"}', signInStatus);
            final b = jsonDecode(r.body) as Map;
            if (b['password'] != password) {
              return http.Response('{"message":"Invalid email or password","code":"INVALID_EMAIL_OR_PASSWORD"}', 401);
            }
            if (accountStatus != 'active') return http.Response('{"message":"forbidden"}', 403);
            if (twoFactor) {
              // A senha conferiu: o servidor apaga a sessão e devolve o desafio.
              return http.Response('{"twoFactorRedirect":true,"twoFactorMethods":["totp"]}', 200, headers: {
                'set-cookie': '__Secure-ponto.session_token=; Max-Age=0; Path=/; HttpOnly; Secure,'
                    '$twoFactorCookie; Max-Age=600; Path=/; HttpOnly; Secure; SameSite=Lax',
              });
            }
            return http.Response('{"redirect":false,"token":"tok","user":{}}', 200, headers: {
              // Vários Set-Cookie juntos, como o cliente HTTP os entrega.
              'set-cookie': '__Secure-ponto.session_token=$validToken; Max-Age=43200; Path=/; '
                  'HttpOnly; Secure; SameSite=Lax,__Secure-ponto.session_data=abc; Path=/; HttpOnly',
            });
          case 'POST /v1/auth/sign-in/social':
            // Respostas iguais às do backend (google-id-token.int-spec.ts).
            if (!googleEnabled) return http.Response('{"message":"Provider not found","code":"PROVIDER_NOT_FOUND"}', 404);
            if (signInStatus != 200) return http.Response('{"message":"x"}', signInStatus);
            final b = jsonDecode(r.body) as Map;
            final token = b['provider'] == 'google' && b['idToken'] is Map ? (b['idToken'] as Map)['token'] : null;
            switch (token) {
              case 'id-token-da-ana':
                break;
              case 'id-token-sem-cadastro':
                return http.Response('{"message":"signup disabled","code":"OAUTH_LINK_ERROR"}', 401);
              case 'id-token-nao-vinculavel':
                return http.Response('{"message":"account not linked","code":"OAUTH_LINK_ERROR"}', 401);
              case 'id-token-email-nao-verificado':
                return http.Response('{"message":"Email not verified","code":"EMAIL_NOT_VERIFIED"}', 403);
              default:
                return http.Response('{"message":"Invalid token","code":"INVALID_TOKEN"}', 401);
            }
            if (accountStatus != 'active') return http.Response('{"message":"forbidden"}', 403);
            if (twoFactor && !googleRefusesTwoFactor && r.headers['x-two-factor-challenge'] == '1') {
              // Mesmo desafio da senha (two-factor-google.ts).
              return http.Response('{"twoFactorRedirect":true,"twoFactorMethods":["totp"]}', 200, headers: {
                'set-cookie': '__Secure-ponto.session_token=; Max-Age=0; Path=/; HttpOnly; Secure,'
                    '$twoFactorCookie; Max-Age=600; Path=/; HttpOnly; Secure; SameSite=Lax',
              });
            }
            if (twoFactor) {
              // Servidor antigo, ou app que não avisa que sabe pedir o código.
              return http.Response(
                  '{"code":"two_factor_use_password","message":"Esta conta usa verificação em duas etapas: entre com e-mail e senha."}', 403,
                  headers: {'content-type': 'application/json; charset=utf-8'});
            }
            return http.Response('{"redirect":false,"token":"tok","user":{}}', 200, headers: {
              'set-cookie': '__Secure-ponto.session_token=$validToken; Max-Age=43200; Path=/; '
                  'HttpOnly; Secure; SameSite=Lax,__Secure-ponto.session_data=abc; Path=/; HttpOnly',
            });
          case 'POST /v1/auth/two-factor/verify-totp':
            return _twoFactorVerify(r, totpOk, authed: authed);
          case 'POST /v1/auth/two-factor/enable':
            if (!authed) return http.Response('{"code":"UNAUTHORIZED"}', 401);
            if (!_originOk) return http.Response('{"code":"MISSING_OR_NULL_ORIGIN"}', 403);
            if ((jsonDecode(r.body) as Map)['password'] != password) {
              return http.Response('{"code":"INVALID_PASSWORD","message":"Invalid password"}', 400);
            }
            _enabling = true;
            return http.Response(
                jsonEncode({
                  'totpURI': 'otpauth://totp/Ponto:ana%40casadofuturo.com.br?secret=ABCDEFGH2345&issuer=Ponto&digits=6&period=30',
                  'backupCodes': ['aaaaa-11111', 'bbbbb-22222'],
                }),
                200);
          case 'POST /v1/auth/revoke-other-sessions':
            if (!authed || !_originOk) return http.Response('{"code":"UNAUTHORIZED"}', 401);
            otherSessionsRevoked = true;
            return http.Response('{"status":true}', 200);
          case 'POST /v1/auth/two-factor/verify-backup-code':
            return _twoFactorVerify(r, backupOk);
          case 'POST /v1/auth/device-key/register':
            if (!authed) return http.Response('{"code":"UNAUTHORIZED"}', 401);
            if (!_originOk) return http.Response('{"code":"MISSING_OR_NULL_ORIGIN"}', 403);
            final typed = (jsonDecode(r.body) as Map)['password'];
            if (deviceKeyNeedsPassword && typed != password) {
              return http.Response('{"code":"${typed == null ? 'device_key_password_required' : 'device_key_wrong_password'}"}', 403);
            }
            return http.Response('{"deviceKeyId":"$deviceKeyId"}', 200);
          case 'POST /v1/auth/device-key/revoke':
            if (!authed || !_originOk) return http.Response('{"code":"UNAUTHORIZED"}', 401);
            return http.Response('{"success":true}', 200);
          case 'POST /v1/auth/device-key/challenge':
            return http.Response('{"challenge":"desafio-${++_challenges}"}', 200);
          case 'POST /v1/auth/sign-in/device-key':
            final e = deviceKeyError;
            if (e != null) return http.Response('{"code":"${e.$2}"}', e.$1);
            validToken = 'digital.sig';
            return http.Response('{"success":true}', 200, headers: {
              'set-cookie': '__Secure-ponto.session_token=$validToken; Max-Age=43200; Path=/; HttpOnly; Secure; SameSite=Lax',
            });
          case 'GET /v1/me':
            if (!authed) return http.Response('{"error":{"code":"unauthenticated"}}', 401);
            if (accountStatus != 'active') {
              return http.Response('{"error":{"code":"account_inactive"}}', 401);
            }
            return http.Response(
                jsonEncode({
                  'accountId': '00000000-0000-4000-8000-0000000000c1',
                  'email': 'ana@casadofuturo.com.br',
                  'name': 'Ana Souza',
                  'mustChangePassword': mustChange,
                  'sessionExpiresAt': '2026-11-11T23:00:00.000Z',
                  'twoFactorEnabled': twoFactor || reportTwoFactor,
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'});
          case 'POST /v1/auth/change-password':
            if (!authed) return http.Response('{"message":"Unauthorized"}', 401);
            if (!_originOk) {
              return http.Response('{"message":"Invalid origin","code":"MISSING_OR_NULL_ORIGIN"}', 403);
            }
            final b = jsonDecode(r.body) as Map;
            if (b['currentPassword'] != password) {
              return http.Response('{"message":"Invalid password","code":"INVALID_PASSWORD"}', 400);
            }
            if ((b['newPassword'] as String).length < 12) {
              return http.Response('{"message":"Password too short","code":"PASSWORD_TOO_SHORT"}', 400);
            }
            password = b['newPassword'] as String;
            mustChange = false;
            // revokeOtherSessions: sessão nova.
            validToken = b['revokeOtherSessions'] == true ? 'novo.sig' : validToken;
            return http.Response('{"token":"novo"}', 200, headers: {
              'set-cookie': '__Secure-ponto.session_token=$validToken; Max-Age=43200; Path=/; HttpOnly; Secure',
            });
          case 'POST /v1/auth/request-password-reset':
            if (!_originOk) return http.Response('{"code":"MISSING_OR_NULL_ORIGIN"}', 403);
            return http.Response(resetBody, resetStatus);
          case 'POST /v1/auth/sign-out':
            if (!_originOk) return http.Response('{"code":"MISSING_OR_NULL_ORIGIN"}', 403);
            if (authed) validToken = null; // sessão encerrada no servidor
            return http.Response('{"success":true}', 200);
          case 'GET /v1/me/memberships':
            if (!authed) return http.Response('{"error":{"code":"unauthenticated"}}', 401);
            if (mustChange) {
              return http.Response('{"error":{"code":"password_change_required"}}', 403);
            }
            return http.Response(jsonEncode({'items': memberships}), 200,
                headers: {'content-type': 'application/json; charset=utf-8'});
        }
        return http.Response('not found', 404);
      });
}

void main() {
  late FakeBackend fake;
  late MemorySessionStore store;
  late BackendAuthGateway gw;
  final base = Uri.parse('https://api.exemplo.test');

  setUp(() {
    fake = FakeBackend();
    store = MemorySessionStore();
    gw = BackendAuthGateway(baseUrl: base, store: store, client: fake.client);
  });

  Future<AuthFailure> failureOf(Future<Object?> f) async {
    try {
      await f;
    } on AuthException catch (e) {
      return e.failure;
    }
    fail('esperava AuthException');
  }

  test('login: guarda só nome=valor do cookie de sessão e lê /v1/me', () async {
    final u = await gw.signIn(' ana@casadofuturo.com.br ', 'senha-correta-12');
    expect(u.name, 'Ana Souza');
    expect(u.firstName, 'Ana');
    expect(u.initials, 'AS');
    expect(store.value, '__Secure-ponto.session_token=tok.sig');
    final signIn = fake.requests.first;
    expect(signIn.url.toString(), 'https://api.exemplo.test/v1/auth/sign-in/email');
    expect(signIn.headers.containsKey('cookie'), isFalse,
        reason: 'login sem cookie antigo (checagem de Origin do backend)');
    expect((jsonDecode(signIn.body) as Map)['email'], 'ana@casadofuturo.com.br');
    expect(fake.requests[1].headers['cookie'], '__Secure-ponto.session_token=tok.sig');
  });

  test('senha errada: invalidCredentials e nada guardado', () async {
    expect(await failureOf(gw.signIn('ana@casadofuturo.com.br', 'errada')),
        AuthFailure.invalidCredentials);
    expect(store.value, isNull);
  });

  test('conta desativada no login (403) e em sessão existente (401 account_inactive)', () async {
    fake.accountStatus = 'disabled';
    expect(await failureOf(gw.signIn('a@b.co', 'senha-correta-12')), AuthFailure.accountInactive);
    store.value = '__Secure-ponto.session_token=tok.sig';
    expect(await failureOf(gw.restore()), AuthFailure.accountInactive);
    expect(store.value, isNull);
  });

  group('login com Google (ID token)', () {
    test('envia só o token, sem cookie nem Origin, guarda a sessão e lê /v1/me', () async {
      store.value = '__Secure-ponto.session_token=sessao-antiga';
      final u = await gw.signInWithGoogleIdToken('id-token-da-ana');
      expect(u.name, 'Ana Souza');
      expect(store.value, '__Secure-ponto.session_token=tok.sig');
      final r = fake.requests.first;
      expect(r.url.toString(), 'https://api.exemplo.test/v1/auth/sign-in/social');
      expect(jsonDecode(r.body), {
        'provider': 'google',
        'idToken': {'token': 'id-token-da-ana'},
      });
      expect(r.headers.containsKey('cookie'), isFalse, reason: 'a sessão anterior não acompanha o login');
      expect(r.headers.containsKey('origin'), isFalse);
      expect(fake.requests[1].headers['cookie'], '__Secure-ponto.session_token=tok.sig');
    });

    test('cada recusa do servidor vira a mensagem certa, e nada fica guardado', () async {
      final cases = {
        'id-token-sem-cadastro': AuthFailure.googleNoAccount,
        'id-token-nao-vinculavel': AuthFailure.googleNotLinked,
        'id-token-email-nao-verificado': AuthFailure.googleNotLinked,
        'id-token-forjado': AuthFailure.googleUnavailable,
      };
      for (final MapEntry(key: token, value: failure) in cases.entries) {
        store.value = '__Secure-ponto.session_token=sessao-antiga';
        expect(await failureOf(gw.signInWithGoogleIdToken(token)), failure, reason: token);
        expect(store.value, isNull, reason: token);
      }
    });

    test('conta desativada, Google desligado no servidor, 429 e 500', () async {
      fake.accountStatus = 'disabled';
      expect(await failureOf(gw.signInWithGoogleIdToken('id-token-da-ana')), AuthFailure.accountInactive);
      fake
        ..accountStatus = 'active'
        ..googleEnabled = false;
      expect(await failureOf(gw.signInWithGoogleIdToken('id-token-da-ana')), AuthFailure.googleUnavailable);
      fake
        ..googleEnabled = true
        ..signInStatus = 429;
      expect(await failureOf(gw.signInWithGoogleIdToken('id-token-da-ana')), AuthFailure.rateLimited);
      fake.signInStatus = 500;
      expect(await failureOf(gw.signInWithGoogleIdToken('id-token-da-ana')), AuthFailure.server);
    });

    test('sem rede: network', () async {
      final g = BackendAuthGateway(
        baseUrl: base,
        store: store,
        client: MockClient((_) async => throw http.ClientException('sem rede')),
      );
      expect(await failureOf(g.signInWithGoogleIdToken('id-token-da-ana')), AuthFailure.network);
    });
  });

  test('excesso de tentativas (429) e falha do servidor (500)', () async {
    fake.signInStatus = 429;
    expect(await failureOf(gw.signIn('a@b.co', 'x')), AuthFailure.rateLimited);
    fake.signInStatus = 500;
    expect(await failureOf(gw.signIn('a@b.co', 'x')), AuthFailure.server);
  });

  test('login sem cookie de sessão na resposta: erro de servidor', () async {
    final g = BackendAuthGateway(
      baseUrl: base,
      store: store,
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    expect(await failureOf(g.signIn('a@b.co', 'x')), AuthFailure.server);
    expect(store.value, isNull);
  });

  test('sem rede: network, e a sessão guardada não é apagada', () async {
    store.value = '__Secure-ponto.session_token=tok.sig';
    final g = BackendAuthGateway(
      baseUrl: base,
      store: store,
      client: MockClient((_) async => throw http.ClientException('sem rede')),
    );
    expect(await failureOf(g.restore()), AuthFailure.network);
    expect(store.value, isNotNull);
  });

  test('retomar sessão: válida → usuário; expirada → null e apaga', () async {
    store.value = '__Secure-ponto.session_token=tok.sig';
    expect((await gw.restore())!.email, 'ana@casadofuturo.com.br');
    fake.validToken = null;
    expect(await gw.restore(), isNull);
    expect(store.value, isNull);
  });

  test('acessos: lê memberships; senha temporária → passwordChangeRequired', () async {
    await gw.signIn('a@b.co', 'senha-correta-12');
    final ms = await gw.memberships();
    expect(ms.single.tenantName, 'Casa do Futuro');
    expect(ms.single.usable, isTrue);
    fake.mustChange = true;
    expect(await failureOf(gw.memberships()), AuthFailure.passwordChangeRequired);
  });

  test('resposta fora do contrato vira erro de servidor (não é aceita)', () async {
    await gw.signIn('a@b.co', 'senha-correta-12');
    fake.memberships = [
      {'tenantId': 1, 'roles': 'employee'}
    ];
    expect(await failureOf(gw.memberships()), AuthFailure.server);
  });

  test('sair encerra a sessão no servidor (com Origin da API) e apaga do aparelho', () async {
    await gw.signIn('a@b.co', 'senha-correta-12');
    await gw.signOut();
    expect(store.value, isNull);
    final out = fake.requests.last;
    expect(out.url.path, '/v1/auth/sign-out');
    expect(out.headers['origin'], 'https://api.exemplo.test');
    expect(fake.validToken, isNull, reason: 'servidor encerrou a sessão');
  });

  test('sair sem rede ou com origem recusada ainda apaga do aparelho', () async {
    await gw.signIn('a@b.co', 'senha-correta-12');
    fake.trustedOrigin = 'https://outra.origem';
    await gw.signOut();
    expect(store.value, isNull);
  });

  group('troca de senha temporária', () {
    setUp(() async {
      fake
        ..mustChange = true
        ..password = 'temporaria-123';
      await gw.signIn('a@b.co', 'temporaria-123');
    });

    test('sucesso: envia cookie e Origin, guarda a sessão nova e a conta sai do modo temporário',
        () async {
      final u = await gw.changePassword('temporaria-123', 'minha-nova-senha-segura');
      expect(u.mustChangePassword, isFalse);
      expect(store.value, '__Secure-ponto.session_token=novo.sig');
      final req = fake.requests.firstWhere((r) => r.url.path == '/v1/auth/change-password');
      expect(req.headers['origin'], 'https://api.exemplo.test');
      expect(req.headers['cookie'], '__Secure-ponto.session_token=tok.sig');
      expect((jsonDecode(req.body) as Map)['revokeOtherSessions'], isTrue);
    });

    test('senha temporária errada', () async {
      expect(await failureOf(gw.changePassword('errada', 'minha-nova-senha-segura')),
          AuthFailure.currentPasswordWrong);
    });

    test('nova senha curta (regra do servidor)', () async {
      expect(await failureOf(gw.changePassword('temporaria-123', 'curta')),
          AuthFailure.weakPassword);
    });

    test('servidor recusa a origem: troca indisponível, sem travar', () async {
      fake.trustedOrigin = 'https://portal.exemplo.test';
      expect(await failureOf(gw.changePassword('temporaria-123', 'minha-nova-senha-segura')),
          AuthFailure.passwordChangeUnavailable);
      expect(store.value, isNotNull, reason: 'sessão mantida para tentar de novo');
    });
  });

  group('verificação em duas etapas', () {
    setUp(() => fake.twoFactor = true);

    test('senha certa com 2FA: pede o código e não guarda sessão', () async {
      await expectLater(gw.signIn('a@b.co', 'senha-correta-12'), throwsA(isA<TwoFactorRequired>()));
      expect(store.value, isNull);
    });

    test('código do app certo: envia o cookie do desafio com Origin, guarda a sessão e lê /v1/me', () async {
      await expectLater(gw.signIn('a@b.co', 'senha-correta-12'), throwsA(isA<TwoFactorRequired>()));
      final u = await gw.verifyTotp(' 123456 ');
      expect(u.name, 'Ana Souza');
      expect(store.value, '__Secure-ponto.session_token=tok.sig');
      final req = fake.requests.firstWhere((r) => r.url.path == '/v1/auth/two-factor/verify-totp');
      expect(req.headers['cookie'], FakeBackend.twoFactorCookie);
      expect(req.headers['origin'], 'https://api.exemplo.test');
      expect(jsonDecode(req.body), {'code': '123456'});
    });

    test('código de reserva certo também entra', () async {
      await expectLater(gw.signIn('a@b.co', 'senha-correta-12'), throwsA(isA<TwoFactorRequired>()));
      final u = await gw.verifyBackupCode('ABCDE-12345');
      expect(u.email, 'ana@casadofuturo.com.br');
      expect(fake.requests.any((r) => r.url.path == '/v1/auth/two-factor/verify-backup-code'), isTrue);
    });

    test('código errado: twoFactorInvalidCode e pode tentar de novo', () async {
      await expectLater(gw.signIn('a@b.co', 'senha-correta-12'), throwsA(isA<TwoFactorRequired>()));
      expect(await failureOf(gw.verifyTotp('000000')), AuthFailure.twoFactorInvalidCode);
      expect(store.value, isNull);
      expect((await gw.verifyTotp('123456')).name, 'Ana Souza');
    });

    test('tentativas demais e desafio vencido voltam ao e-mail e senha', () async {
      await expectLater(gw.signIn('a@b.co', 'senha-correta-12'), throwsA(isA<TwoFactorRequired>()));
      fake.twoFactorFailures = 5;
      expect(await failureOf(gw.verifyTotp('123456')), AuthFailure.twoFactorTooManyAttempts);
      fake
        ..twoFactorFailures = 0
        ..twoFactorChallengeExpired = true;
      expect(await failureOf(gw.verifyTotp('123456')), AuthFailure.twoFactorExpired);
    });

    test('sem desafio aberto (sem login antes): desafio vencido', () async {
      expect(await failureOf(gw.verifyTotp('123456')), AuthFailure.twoFactorExpired);
    });

    test('Google em conta com 2FA: pede o código, sem sessão guardada, e entra com ele', () async {
      await expectLater(gw.signInWithGoogleIdToken('id-token-da-ana'), throwsA(isA<TwoFactorRequired>()));
      expect(store.value, isNull);
      final u = await gw.verifyTotp('123456');
      expect(u.twoFactorEnabled, isTrue);
      expect(store.value, '__Secure-ponto.session_token=tok.sig');
    });

    test('servidor antigo recusa o Google em conta com 2FA: pede e-mail e senha', () async {
      fake.googleRefusesTwoFactor = true;
      expect(await failureOf(gw.signInWithGoogleIdToken('id-token-da-ana')), AuthFailure.googleTwoFactor);
      expect(AuthFailure.googleTwoFactor.message, 'Esta conta usa verificação em duas etapas: entre com e-mail e senha.');
    });
  });

  test('só aceita https', () {
    expect(() => BackendAuthGateway(baseUrl: Uri.parse('http://api.exemplo.test'), store: store),
        throwsArgumentError);
  });

  test('a senha nunca aparece em mensagem de erro', () async {
    const segredo = 'minha-senha-secreta';
    try {
      await gw.signIn('a@b.co', segredo);
    } on AuthException catch (e) {
      expect(e.toString().contains(segredo), isFalse);
      expect(e.failure.message.contains(segredo), isFalse);
    }
  });

  group('esqueci minha senha', () {
    final redirect = Uri.parse('https://portal.exemplo.test/redefinir-senha');

    test('POST com e-mail aparado e minúsculo, redirectTo, JSON e Origin da API', () async {
      await gw.requestPasswordReset('  Pessoa.Teste@Exemplo.TEST ', redirectTo: redirect);
      final r = fake.requests.single;
      expect(r.method, 'POST');
      expect(r.url.toString(), 'https://api.exemplo.test/v1/auth/request-password-reset');
      expect(jsonDecode(r.body), {
        'email': 'pessoa.teste@exemplo.test',
        'redirectTo': 'https://portal.exemplo.test/redefinir-senha',
      });
      expect(r.headers['content-type'], startsWith('application/json'));
      expect(r.headers['accept'], 'application/json');
      expect(r.headers['origin'], 'https://api.exemplo.test');
      expect(r.headers.containsKey('cookie'), isFalse);
    });

    Future<AuthFailure?> failureFor(int status, String body) async {
      fake
        ..resetStatus = status
        ..resetBody = body;
      try {
        await gw.requestPasswordReset('pessoa@exemplo.test', redirectTo: redirect);
        return null;
      } on AuthException catch (e) {
        return e.failure;
      }
    }

    test('429: muitas tentativas', () async {
      expect(await failureFor(429, '{"message":"Too many requests"}'), AuthFailure.resetRateLimited);
    });

    test('RESET_PASSWORD_DISABLED: envio indisponível', () async {
      expect(await failureFor(400, '{"code":"RESET_PASSWORD_DISABLED","message":"Reset password is not enabled"}'),
          AuthFailure.resetUnavailable);
      expect(await failureFor(400, '{"error":{"code":"reset_password_disabled"}}'), AuthFailure.resetUnavailable);
    });

    test('outros erros: genérico', () async {
      expect(await failureFor(500, 'x'), AuthFailure.resetFailed);
      expect(await failureFor(400, '{"code":"INVALID_EMAIL"}'), AuthFailure.resetFailed);
    });

    test('sem rede: sem conexão', () async {
      final off = BackendAuthGateway(
          baseUrl: base, store: store, client: MockClient((_) async => throw http.ClientException('offline')));
      await expectLater(off.requestPasswordReset('pessoa@exemplo.test', redirectTo: redirect),
          throwsA(isA<AuthException>().having((e) => e.failure, 'failure', AuthFailure.network)));
    });
  });
}
