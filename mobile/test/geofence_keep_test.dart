import 'package:casa_futuro_colaborador/features/punch/punch_models.dart' show WorkArea;
import 'package:casa_futuro_colaborador/integration/device/android_geofence_device.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Cadastrar a área de novo apaga a chegada que o Android ainda ia avisar:
/// abrir o app só cadastra quando algo mudou. Dados sintéticos.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('br.com.ponto.colaborador/presence');
  const loja = WorkArea(id: 'a1', name: 'Loja', latitude: -23.5, longitude: -46.6, radiusM: 150);
  const galpao = WorkArea(id: 'a2', name: 'Galpão', latitude: -23.6, longitude: -46.7, radiusM: 200);

  late DateTime now;
  late int starts;
  String? watched;
  late int watchedAt;

  setUp(() {
    now = DateTime.utc(2026, 12, 30, 11);
    starts = 0;
    watched = null;
    watchedAt = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return {'watched': watched, 'watchedAtMs': watchedAt};
        case 'start':
          starts++;
          watched = (call.arguments as Map)['config'] as String;
          watchedAt = now.millisecondsSinceEpoch;
          return true;
      }
      return null;
    });
  });

  Future<bool> open({List<WorkArea> areas = const [loja, galpao], String link = 'l1'}) =>
      AndroidGeofenceDevice(now: () => now).start(tenantId: 't1', employmentLinkId: link, areas: areas);

  test('abrir o app de novo, inclusive no dia seguinte, não cadastra outra vez', () async {
    expect(await open(), isTrue);
    now = now.add(const Duration(days: 1));
    expect(await open(), isTrue);
    expect(await open(areas: const [galpao, loja]), isTrue, reason: 'a ordem do servidor não é mudança');
    expect(starts, 1);
  });

  test('área ou vínculo diferente cadastra de novo', () async {
    await open();
    await open(areas: const [loja]);
    await open(areas: const [loja], link: 'l2');
    expect(starts, 3);
  });

  test('o sistema largou as áreas: cadastra de novo', () async {
    await open();
    watched = null;
    await open();
    expect(starts, 2);
  });

  test('renova depois de 30 dias, ou se o relógio do celular voltou', () async {
    await open();
    now = now.add(const Duration(days: 30));
    await open();
    expect(starts, 2);
    now = now.subtract(const Duration(days: 2));
    await open();
    expect(starts, 3);
  });
}
