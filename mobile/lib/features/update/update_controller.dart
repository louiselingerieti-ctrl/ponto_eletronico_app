import 'package:flutter/foundation.dart';

import 'update_models.dart';

/// Confere a versão oficial ao abrir o app e ao voltar ao primeiro plano (no
/// máximo uma vez a cada 6 h; sempre, enquanto a última resposta disse que a
/// atualização é obrigatória). Sem internet ou erro na checagem nada é
/// bloqueado: fica a última decisão desta sessão (ao abrir, nenhuma).
/// Nada é instalado sem a pessoa confirmar na tela do Android.
class UpdateController extends ChangeNotifier {
  UpdateController({required UpdateSource source, required UpdateStore store, required UpdateInstaller installer, DateTime Function()? now})
      // ignore: prefer_initializing_formals
      : _source = source,
        // ignore: prefer_initializing_formals
        _store = store,
        // ignore: prefer_initializing_formals
        _installer = installer,
        _now = now ?? DateTime.now;

  static const interval = Duration(hours: 6);

  final UpdateSource _source;
  final UpdateStore _store;
  final UpdateInstaller _installer;
  final DateTime Function() _now;

  int? _installed;
  bool _installedRead = false;
  DateTime? _lastCheck;
  Future<void>? _checking;

  UpdateNeed _need = UpdateNeed.none;
  UpdateNeed get need => _need;

  UpdateManifest? _manifest;
  UpdateManifest? get manifest => _manifest;

  /// Baixando/conferindo/abrindo o instalador.
  bool _busy = false;
  bool get busy => _busy;

  /// Aviso da última tentativa de atualizar (null = nenhum).
  String? _error;
  String? get error => _error;

  /// A pessoa fechou o aviso da versão opcional (volta se surgir outra).
  int? _dismissedCode;

  /// Mostrar o aviso "Nova versão disponível".
  bool get showOptional => _need == UpdateNeed.optional && _manifest?.versionCode != _dismissedCode;

  Future<void> check() => _checking ??= _check().whenComplete(() => _checking = null);

  Future<void> _check() async {
    if (!_installedRead) {
      try {
        _installed = await _installer.installedVersionCode();
      } catch (_) {
        _installed = null;
      }
      _installedRead = true;
    }
    final installed = _installed;
    if (installed == null) return;
    final last = _lastCheck;
    if (_need != UpdateNeed.mandatory && last != null && _now().difference(last) < interval) return;
    final UpdateManifest? m;
    try {
      m = await _source.latest();
    } catch (_) {
      return; // sem rede: segue normal e tenta na próxima
    }
    _lastCheck = _now();
    _manifest = m;
    _need = decideUpdate(installed, m);
    notifyListeners();
  }

  void dismiss() {
    _dismissedCode = _manifest?.versionCode;
    notifyListeners();
  }

  /// Baixa, confere tamanho e SHA-256 e abre o instalador do Android.
  Future<void> update() async {
    final m = _manifest;
    if (m == null || _busy || _need == UpdateNeed.none) return;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      final r = await _store.fetch(m);
      switch (r) {
        case DownloadResult.ok:
          if (!await _installer.canInstall()) {
            await _installer.openPermissionSettings();
            _error = 'Permita que este app instale atualizações (“Instalar apps desconhecidos”) e toque de novo em Atualizar.';
          } else {
            await _installer.install(_store.pathOf(m));
          }
        case DownloadResult.hashMismatch || DownloadResult.tooLarge:
          _error = 'O arquivo baixado não confere com a versão publicada e não foi instalado. Tente de novo mais tarde.';
        case DownloadResult.failed:
          _error = 'Não foi possível baixar a atualização. Confira a internet e tente de novo.';
      }
    } catch (_) {
      _error = 'Não foi possível abrir o instalador. Tente de novo.';
    } finally {
      _busy = false;
      notifyListeners();
    }
  }
}
