import 'package:casa_futuro_colaborador/integration/device/local_punch_reminders.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

class _Android implements AndroidFlutterLocalNotificationsPlugin {
  List<AndroidNotificationChannel> channels = const [];
  @override
  Future<List<AndroidNotificationChannel>?> getNotificationChannels() async => channels;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

class _Plugin implements FlutterLocalNotificationsPlugin {
  final android = _Android();
  @override
  Future<bool?> initialize({required InitializationSettings settings, onDidReceiveNotificationResponse, onDidReceiveBackgroundNotificationResponse}) async => true;
  @override
  T? resolvePlatformSpecificImplementation<T extends FlutterLocalNotificationsPlatform>() => android as T;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

/// O aviso de 5 min antes tem um interruptor próprio no Android.
void main() {
  AndroidNotificationChannel channel(String id, Importance i, {bool vibrates = true}) => AndroidNotificationChannel(id, 'x', importance: i, enableVibration: vibrates);
  final plugin = _Plugin();
  Future<bool> silenced(List<AndroidNotificationChannel> l) {
    plugin.android.channels = l;
    return LocalPunchReminders(plugin: plugin).beforeSilenced();
  }

  test('desligado, silencioso ou sem vibrar conta; ligado não', () async {
    expect(await silenced([channel('ponto_horario_v2', Importance.none)]), isTrue);
    expect(await silenced([channel('ponto_horario_v2', Importance.low)]), isTrue);
    expect(await silenced([channel('ponto_horario_v2', Importance.max, vibrates: false)]), isTrue);
    expect(await silenced([channel('ponto_horario_v2', Importance.max)]), isFalse);
  });

  test('aviso que nunca apareceu e o alarme desligado não contam', () async {
    expect(await silenced([]), isFalse);
    expect(await silenced([channel('ponto_alarme', Importance.none)]), isFalse);
  });
}
