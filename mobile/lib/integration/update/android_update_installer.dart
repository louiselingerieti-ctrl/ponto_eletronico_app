import 'package:flutter/services.dart';

import '../../features/update/update_models.dart';

/// Android pelo canal nativo (MainActivity, canal `update`): build
/// instalado, pasta dos APKs e a tela "Instalar?" do sistema (o APK sai da
/// pasta privada por um FileProvider). A assinatura precisa ser a mesma.
class AndroidUpdateInstaller implements UpdateInstaller {
  const AndroidUpdateInstaller();

  static const _channel = MethodChannel('br.com.ponto.colaborador/update');

  /// Pasta privada dos APKs (a que o FileProvider entrega ao instalador).
  static Future<String> updatesDir() async => (await _channel.invokeMethod<String>('dir'))!;

  @override
  Future<int?> installedVersionCode() async {
    try {
      return await _channel.invokeMethod<int>('versionCode');
    } on MissingPluginException {
      return null; // fora do Android
    }
  }

  @override
  Future<bool> canInstall() async => await _channel.invokeMethod<bool>('canInstall') ?? false;

  @override
  Future<void> openPermissionSettings() => _channel.invokeMethod<void>('openSettings');

  @override
  Future<void> install(String path) => _channel.invokeMethod<void>('install', {'path': path});
}
