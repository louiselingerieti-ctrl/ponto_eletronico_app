import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../features/update/update_models.dart';

/// APK baixado numa pasta privada do app (`<files>/updates`, a mesma que o
/// FileProvider do Android entrega ao instalador). Só fica o arquivo que
/// bate com o tamanho e o SHA-256 publicados; o resto é apagado.
class FileUpdateStore implements UpdateStore {
  FileUpdateStore(this._dir, {http.Client? client, this.timeout = const Duration(seconds: 30)}) : _client = client ?? http.Client();

  /// Pasta (pode ser descoberta só na hora: vem do Android).
  final Future<String> Function() _dir;
  final http.Client _client;

  /// Espera máxima pela resposta e entre pedaços do download.
  final Duration timeout;

  String? _path;

  @override
  String pathOf(UpdateManifest m) => '${_path ?? ''}/ponto-colaborador-${m.versionCode}.apk';

  @override
  Future<DownloadResult> fetch(UpdateManifest m) async {
    File? part;
    try {
      final dir = Directory(_path ??= await _dir())..createSync(recursive: true);
      // Uma versão por vez: apaga downloads antigos.
      for (final f in dir.listSync().whereType<File>()) {
        _delete(f);
      }
      part = File('${pathOf(m)}.part');
      final res = await _client.send(http.Request('GET', m.apkUrl)..headers['user-agent'] = 'ponto-colaborador').timeout(timeout);
      if (res.statusCode != 200) return DownloadResult.failed;
      final sink = part.openWrite();
      var received = 0, tooLarge = false;
      try {
        await for (final chunk in res.stream.timeout(timeout)) {
          received += chunk.length;
          if (received > m.sizeBytes) {
            tooLarge = true;
            break;
          }
          sink.add(chunk);
        }
      } finally {
        await sink.close();
      }
      if (tooLarge) {
        _delete(part);
        return DownloadResult.tooLarge;
      }
      if (received < m.sizeBytes) {
        _delete(part); // conexão caiu no meio
        return DownloadResult.failed;
      }
      final path = part.path;
      if (await Isolate.run(() async => (await sha256.bind(File(path).openRead()).first).toString()) != m.sha256) {
        _delete(part);
        return DownloadResult.hashMismatch;
      }
      part.renameSync(pathOf(m));
      return DownloadResult.ok;
    } catch (_) {
      if (part != null) _delete(part);
      return DownloadResult.failed;
    }
  }

  static void _delete(File f) {
    try {
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }
}
