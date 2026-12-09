import 'package:casa_futuro_colaborador/integration/backend/backend_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PORTAL_URL: só https com host; sem barra final; vazio ou inválido = sem link', () {
    expect(BackendConfig.parsePortalUrl('https://portal.exemplo.test/'), Uri.parse('https://portal.exemplo.test'));
    expect(BackendConfig.parsePortalUrl(' https://portal.exemplo.test '), Uri.parse('https://portal.exemplo.test'));
    expect(BackendConfig.parsePortalUrl(''), isNull);
    expect(BackendConfig.parsePortalUrl('http://portal.exemplo.test'), isNull);
    expect(BackendConfig.parsePortalUrl('portal.exemplo.test'), isNull);
  });
}
