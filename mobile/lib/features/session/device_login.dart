import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../app/local_preferences.dart';
import 'session_models.dart';

/// A digital neste celular: pronta, sem digital cadastrada no Android, ou
/// celular sem leitor (ou Android antigo).
enum BiometricStatus { ready, notEnrolled, unsupported }

/// Por que a chave não assinou.
enum BiometricFailure {
  /// A pessoa fechou a janela do Android.
  cancelled,

  /// As digitais do celular mudaram: a chave deixou de existir.
  changed,

  /// O Android travou o leitor depois de muitas tentativas.
  lockout,
  failed,
}

final class BiometricException implements Exception {
  const BiometricException(this.failure);
  final BiometricFailure failure;
  @override
  String toString() => 'BiometricException(${failure.name})';
}

typedef NewBiometricKey = ({String alias, String publicKey, String deviceName});

/// Porta para a chave do aparelho (Android Keystore). A parte privada nunca sai
/// do celular e cada assinatura abre a janela da digital. O app não recebe nada
/// da digital. Implementação real em lib/integration/device.
abstract interface class BiometricKey {
  Future<BiometricStatus> status();
  Future<NewBiometricKey> create();

  /// Pede a digital e assina [message]. Lança [BiometricException].
  Future<String> sign(String alias, String message, {required String personName});
  Future<void> delete(String alias);
}

/// Porta para as rotas da chave do aparelho no servidor.
abstract interface class DeviceKeyGateway {
  /// Registra a chave pública da conta logada e devolve o id dela. Login
  /// antigo pede a senha: AuthException(deviceKeyPasswordRequired).
  Future<String> registerDeviceKey({required String publicKey, required String signature, required String deviceName, String? password});

  /// Desliga a chave (só a da própria conta).
  Future<void> revokeDeviceKey(String deviceKeyId);

  /// Desafio de uso único para o login.
  Future<String> deviceKeyChallenge(String deviceKeyId);

  /// Entra com o desafio assinado.
  Future<SessionUser> signInWithDeviceKey({required String deviceKeyId, required String challenge, required String signature});
}

/// Quem entra com a digital neste celular. Guardado só no aparelho, no
/// armazenamento seguro do SO. Sem senha, sem cookie e sem a chave.
@immutable
class DeviceLogin {
  const DeviceLogin({required this.deviceKeyId, required this.alias, required this.accountId, required this.email, required this.name, required this.initials});
  final String deviceKeyId, alias, accountId, email, name, initials;

  String encode() => jsonEncode({'id': deviceKeyId, 'alias': alias, 'accountId': accountId, 'email': email, 'name': name, 'initials': initials});

  static DeviceLogin? decode(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw);
      if (j is! Map<String, Object?>) return null;
      return DeviceLogin(
        deviceKeyId: j['id']! as String,
        alias: j['alias']! as String,
        accountId: j['accountId']! as String,
        email: j['email']! as String,
        name: j['name']! as String,
        initials: j['initials']! as String,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Pede a senha para ativar com login antigo. [wrong] = a anterior não
/// conferiu. null = desistiu.
typedef AskPassword = Future<String?> Function({required bool wrong});

/// Entrar com a digital: ativa, desativa e entra. Uma pessoa por celular.
class DeviceLoginController extends ChangeNotifier {
  DeviceLoginController({required this.key, required this.gateway, required LocalPreferences preferences})
      // ignore: prefer_initializing_formals
      : _prefs = preferences;

  final BiometricKey key;
  final DeviceKeyGateway gateway;
  final LocalPreferences _prefs;

  static const _savedKey = 'cdf.deviceLogin';
  static String _inviteKey(String accountId) => 'cdf.deviceLogin.invited.$accountId';

  DeviceLogin? _saved;

  /// Quem entra com a digital neste celular; null = ninguém ativou.
  DeviceLogin? get saved => _saved;

  BiometricStatus _status = BiometricStatus.unsupported;
  BiometricStatus get status => _status;

  bool enabledFor(SessionUser? u) => u != null && _saved?.accountId == u.accountId;

  Future<void> load() async {
    try {
      _saved = DeviceLogin.decode(await _prefs.read(_savedKey));
    } catch (_) {
      _saved = null;
    }
    await refreshStatus();
  }

  /// A pessoa pode ter cadastrado uma digital no Android com o app aberto.
  Future<void> refreshStatus() async {
    try {
      _status = await key.status();
    } catch (_) {
      _status = BiometricStatus.unsupported;
    }
    notifyListeners();
  }

  /// O convite aparece uma vez por conta, só com a digital pronta para usar.
  Future<bool> shouldInvite(SessionUser u) async {
    if (enabledFor(u) || _status != BiometricStatus.ready) return false;
    try {
      return await _prefs.read(_inviteKey(u.accountId)) == null;
    } catch (_) {
      return false;
    }
  }

  Future<void> markInvited(SessionUser u) => _quiet(() => _prefs.write(_inviteKey(u.accountId), '1'));

  /// Cria a chave, pede a digital e registra no servidor. false = a pessoa
  /// desistiu. Lança [AuthException] ou [BiometricException].
  Future<bool> activate(SessionUser u, {required AskPassword askPassword}) async {
    final NewBiometricKey k;
    try {
      k = await key.create();
    } on BiometricException {
      rethrow;
    } catch (_) {
      throw const BiometricException(BiometricFailure.failed);
    }
    var done = false;
    try {
      final signature = await key.sign(k.alias, 'ponto:device-key:register:v1:${u.accountId}:${k.publicKey}', personName: u.name);
      String? password;
      while (true) {
        try {
          final id = await gateway.registerDeviceKey(publicKey: k.publicKey, signature: signature, deviceName: k.deviceName, password: password);
          final previous = _saved;
          final now = DeviceLogin(deviceKeyId: id, alias: k.alias, accountId: u.accountId, email: u.email, name: u.name, initials: u.initials);
          await _prefs.write(_savedKey, now.encode());
          _saved = now;
          done = true;
          if (previous != null) await _quiet(() => key.delete(previous.alias));
          notifyListeners();
          return true;
        } on AuthException catch (e) {
          final wrong = e.failure == AuthFailure.deviceKeyWrongPassword;
          if (!wrong && e.failure != AuthFailure.deviceKeyPasswordRequired) rethrow;
          password = await askPassword(wrong: wrong);
          if (password == null) return false;
        }
      }
    } on BiometricException catch (e) {
      if (e.failure == BiometricFailure.cancelled) return false;
      rethrow;
    } finally {
      // Ativação incompleta não deixa chave solta no celular.
      if (!done) await _quiet(() => key.delete(k.alias));
    }
  }

  /// Desliga. Sem rede, a chave some do celular do mesmo jeito e não entra mais.
  Future<void> deactivate() async {
    final s = _saved;
    if (s == null) return;
    await _quiet(() => gateway.revokeDeviceKey(s.deviceKeyId));
    await _forget(s);
  }

  /// Entra com a digital. Chave que não vale mais é esquecida, e o convite
  /// volta a aparecer depois do próximo login com a senha.
  Future<SessionUser> signIn() async {
    final s = _saved;
    if (s == null) throw const AuthException(AuthFailure.deviceKeyInvalid);
    try {
      final challenge = await gateway.deviceKeyChallenge(s.deviceKeyId);
      final signature = await key.sign(s.alias, 'ponto:device-key:sign-in:v1:${s.deviceKeyId}:$challenge', personName: s.name);
      return await gateway.signInWithDeviceKey(deviceKeyId: s.deviceKeyId, challenge: challenge, signature: signature);
    } on BiometricException catch (e) {
      if (e.failure == BiometricFailure.changed) await _forget(s, inviteAgain: true);
      rethrow;
    } on AuthException catch (e) {
      if (e.failure == AuthFailure.deviceKeyInvalid) await _forget(s, inviteAgain: true);
      rethrow;
    }
  }

  Future<void> _forget(DeviceLogin s, {bool inviteAgain = false}) async {
    _saved = null;
    await _quiet(() => _prefs.write(_savedKey, null));
    await _quiet(() => key.delete(s.alias));
    if (inviteAgain) await _quiet(() => _prefs.write(_inviteKey(s.accountId), null));
    notifyListeners();
  }

  /// Melhor esforço: falhar aqui não pode prender a pessoa.
  static Future<void> _quiet(Future<void> Function() run) async {
    try {
      await run();
    } catch (_) {}
  }
}
