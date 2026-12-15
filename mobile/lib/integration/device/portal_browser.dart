import 'package:flutter/services.dart';

/// Abre uma página do portal (senha, verificação em duas etapas) no navegador
/// do celular, pelo canal nativo. Devolve false quando não deu para abrir
/// (sem navegador, endereço que não é https ou fora do Android): a tela então
/// copia o link.
class PortalBrowser {
  PortalBrowser._();

  static const _channel = MethodChannel('br.com.ponto.colaborador/browser');

  /// Trocável nos testes.
  static Future<bool> Function(Uri url) open = _open;

  static Future<bool> _open(Uri url) async {
    if (url.scheme != 'https' || url.host.isEmpty) return false;
    return _invoke('open', url);
  }

  /// Chave da verificação em duas etapas no app autenticador do celular.
  static Future<bool> openAuthenticator(Uri uri) async {
    if (uri.scheme != 'otpauth' || uri.host != 'totp') return false;
    return _invoke('openAuthenticator', uri);
  }

  static Future<bool> _invoke(String method, Uri url) async {
    try {
      return await _channel.invokeMethod<bool>(method, {'url': url.toString()}) ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
