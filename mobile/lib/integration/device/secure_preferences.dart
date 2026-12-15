import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../app/local_preferences.dart';

/// Preferências do aparelho no armazenamento seguro do SO (o mesmo do
/// cookie de sessão): escolhas de tela e quem entra com a digital neste
/// celular (nome e e-mail, para a tela de login). Nunca senha.
class SecurePreferences implements LocalPreferences {
  SecurePreferences([FlutterSecureStorage? storage]) : _s = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _s;

  @override
  Future<String?> read(String key) => _s.read(key: key);

  @override
  Future<void> write(String key, String? value) => value == null ? _s.delete(key: key) : _s.write(key: key, value: value);
}
