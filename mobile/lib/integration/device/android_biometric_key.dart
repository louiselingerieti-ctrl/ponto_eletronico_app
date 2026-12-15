import 'package:flutter/services.dart';

import '../../features/session/device_login.dart';

/// Chave do aparelho no Android Keystore, pelo canal nativo (DeviceKey.kt).
/// Fora do Android responde "sem leitor".
class AndroidBiometricKey implements BiometricKey {
  const AndroidBiometricKey();

  static const _channel = MethodChannel('br.com.ponto.colaborador/device-key');

  Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      throw const BiometricException(BiometricFailure.failed);
    } on PlatformException catch (e) {
      throw BiometricException(BiometricFailure.values.asNameMap()[e.code] ?? BiometricFailure.failed);
    }
  }

  @override
  Future<BiometricStatus> status() async => BiometricStatus.values.asNameMap()[await _call<String>('status')] ?? BiometricStatus.unsupported;

  @override
  Future<NewBiometricKey> create() async {
    final r = await _call<Map<Object?, Object?>>('create');
    final alias = r?['alias'], publicKey = r?['publicKey'], deviceName = r?['deviceName'];
    if (alias is! String || publicKey is! String || deviceName is! String) throw const BiometricException(BiometricFailure.failed);
    return (alias: alias, publicKey: publicKey, deviceName: deviceName);
  }

  @override
  Future<String> sign(String alias, String message, {required String personName}) async =>
      await _call<String>('sign', {'alias': alias, 'message': message, 'subtitle': personName}) ?? (throw const BiometricException(BiometricFailure.failed));

  @override
  Future<void> delete(String alias) => _call<void>('delete', {'alias': alias});
}
