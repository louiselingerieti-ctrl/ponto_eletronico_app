import 'package:flutter/foundation.dart' show immutable;

/// Atualização do app pela release OFICIAL do GitHub (mesmo mecanismo do
/// tablet): o anexo `update.json` diz a versão nova, o APK e o SHA-256.
/// O APK é conferido (tamanho e SHA-256) antes de ir para o instalador do
/// Android, que ainda confere a assinatura e pede "Instalar".
@immutable
class UpdateManifest {
  const UpdateManifest({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    required this.sha256,
    required this.sizeBytes,
    this.minVersionCode,
  });

  /// Número do build (o `--build-number` do CI). Só sobe.
  final int versionCode;
  final String versionName;
  final Uri apkUrl;

  /// SHA-256 do APK, 64 caracteres hexadecimais minúsculos.
  final String sha256;
  final int sizeBytes;

  /// Opcional: abaixo deste build o app fica bloqueado até atualizar.
  final int? minVersionCode;

  /// Teto de tamanho aceito.
  static const maxBytes = 300 * 1024 * 1024;

  static final _hex64 = RegExp(r'^[0-9a-f]{64}$');

  /// Lê o `update.json`. [assetUrl] acha o endereço do APK pelo nome do
  /// anexo da MESMA release; null quando falta algo ou vem fora do formato.
  static UpdateManifest? fromJson(Object? json, Uri? Function(String assetName) assetUrl) {
    if (json is! Map) return null;
    final code = json['versionCode'], name = json['versionName'], apk = json['apk'], sha = json['sha256'], size = json['sizeBytes'];
    final min = json['minVersionCode'];
    if (code is! int || code < 1) return null;
    if (name is! String || name.isEmpty || name.length > 40) return null;
    if (apk is! String || apk.isEmpty) return null;
    if (sha is! String || !_hex64.hasMatch(sha)) return null;
    if (size is! int || size < 1 || size > maxBytes) return null;
    if (min != null && (min is! int || min < 1)) return null;
    final url = assetUrl(apk);
    if (url == null) return null;
    return UpdateManifest(versionCode: code, versionName: name, apkUrl: url, sha256: sha, sizeBytes: size, minVersionCode: min as int?);
  }

  @override
  String toString() => 'UpdateManifest($versionName+$versionCode, min: $minVersionCode)';
}

/// O que a versão publicada pede deste aparelho.
enum UpdateNeed {
  /// Em dia (ou nada publicado).
  none,

  /// Há versão nova; a pessoa pode deixar para depois.
  optional,

  /// O build instalado está abaixo do mínimo: o app fica bloqueado.
  mandatory,
}

/// Compara o build instalado com o publicado. Só há o que fazer quando a
/// versão publicada é MAIOR que a instalada; ela é obrigatória quando o
/// instalado está abaixo de `minVersionCode`.
UpdateNeed decideUpdate(int installedCode, UpdateManifest? m) {
  if (m == null || m.versionCode <= installedCode) return UpdateNeed.none;
  final min = m.minVersionCode;
  return min != null && installedCode < min ? UpdateNeed.mandatory : UpdateNeed.optional;
}

enum DownloadResult { ok, hashMismatch, tooLarge, failed }

/// De onde vem a versão oficial mais recente. Lança em falha de rede.
abstract interface class UpdateSource {
  Future<UpdateManifest?> latest();
}

/// Onde o APK baixado fica até ser instalado (pasta privada do app).
abstract interface class UpdateStore {
  /// Baixa e confere tamanho e SHA-256; só fica o arquivo que bate.
  Future<DownloadResult> fetch(UpdateManifest m);
  String pathOf(UpdateManifest m);
}

/// O Android: build instalado e o instalador (a pessoa confirma "Instalar").
abstract interface class UpdateInstaller {
  /// O build instalado; null fora do Android (não confere atualização).
  Future<int?> installedVersionCode();

  /// O Android deixa este app pedir instalação ("instalar apps desconhecidos").
  Future<bool> canInstall();
  Future<void> openPermissionSettings();
  Future<void> install(String path);
}
