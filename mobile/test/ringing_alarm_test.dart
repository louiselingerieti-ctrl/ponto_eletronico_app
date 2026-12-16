import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:casa_futuro_colaborador/integration/device/local_punch_reminders.dart';

/// O alarme está tocando? Aqui a resposta da biblioteca é a do Android de
/// verdade: os avisos na barra vêm SEM o payload. Contar com ele fazia a tela
/// do alarme fechar sozinha em 3 segundos, com o som ainda tocando.
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const plugin = MethodChannel('dexterous.com/flutter/local_notifications');
  const window = MethodChannel('br.com.ponto.colaborador/alarm');
  const alarm = AlarmScreenData(id: 100, baseId: 100, title: 'Hora de bater a entrada', subtitle: 'Empresa Teste · escala das 08:00', canSnooze: true);

  late List<Map<String, Object?>> active;
  String? ringing;

  Map<String, Object?> shown(int id, String channel) => {'id': id, 'channelId': channel, 'tag': null, 'groupKey': null, 'title': 't', 'body': 'b', 'bigText': null};

  setUp(() {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    active = [];
    ringing = null;
    messenger.setMockMethodCallHandler(plugin, (c) async => switch (c.method) {
          'initialize' => true,
          'getActiveNotifications' => active,
          _ => null,
        });
    messenger.setMockMethodCallHandler(window, (c) async => c.method == 'ringing' ? ringing : null);
  });

  test('alarme na barra: ainda toca', () async {
    active = [shown(100, 'ponto_alarme')];
    expect(await LocalPunchReminders().isRinging(alarm), isTrue);
  });

  test('sem o alarme na barra, ou só com outro aviso: parou', () async {
    final r = LocalPunchReminders();
    expect(await r.isRinging(alarm), isFalse);
    active = [shown(101, 'ponto_alarme'), shown(100, 'ponto_alarme_parado')];
    expect(await r.isRinging(alarm), isFalse);
  });

  test('qual alarme toca: vem do Android, não da biblioteca', () async {
    final r = LocalPunchReminders();
    expect(await r.ringingAlarm(), isNull);
    ringing = alarm.toPayload();
    expect((await r.ringingAlarm())?.id, 100);
  });
}
