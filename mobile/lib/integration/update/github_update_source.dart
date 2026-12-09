import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../features/update/update_models.dart';

/// Lê a release OFICIAL mais recente do repositório público do app
/// (`/releases/latest` ignora pré-releases) e o `update.json` anexado a ela.
/// Release sem `update.json` não oferece atualização. Falha de rede lança.
class GitHubUpdateSource implements UpdateSource {
  GitHubUpdateSource({required this.repo, this.apiBase = 'https://api.github.com', http.Client? client, this.timeout = const Duration(seconds: 20)})
      : _client = client ?? http.Client();

  /// `dono/repositorio`.
  final String repo;
  final String apiBase;
  final Duration timeout;
  final http.Client _client;

  @override
  Future<UpdateManifest?> latest() async {
    final release = await _getJson(Uri.parse('$apiBase/repos/$repo/releases/latest'));
    if (release is! Map) return null;
    final assets = <String, Uri>{};
    for (final a in (release['assets'] is List ? release['assets'] as List : const [])) {
      if (a is Map && a['name'] is String && a['browser_download_url'] is String) {
        final url = Uri.tryParse(a['browser_download_url'] as String);
        if (url != null) assets[a['name'] as String] = url;
      }
    }
    final manifestUrl = assets['update.json'];
    if (manifestUrl == null) return null;
    final json = await _getJson(manifestUrl);
    // O APK precisa vir por https.
    return UpdateManifest.fromJson(json, (name) {
      final url = assets[name];
      return url != null && url.scheme == 'https' ? url : null;
    });
  }

  /// 404 → null (repositório sem release). Outras falhas lançam.
  Future<Object?> _getJson(Uri url) async {
    final res = await _client.get(url, headers: {'accept': 'application/vnd.github+json', 'user-agent': 'ponto-colaborador'}).timeout(timeout);
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) throw http.ClientException('HTTP ${res.statusCode}', url);
    return jsonDecode(utf8.decode(res.bodyBytes));
  }
}
