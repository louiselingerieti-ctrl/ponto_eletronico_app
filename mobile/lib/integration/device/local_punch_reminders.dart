import 'dart:typed_data';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../features/punch/punch_models.dart';

/// Modo do alarme: exato quando a pessoa liberou "Alarmes e lembretes"
/// (Android 12+); sem a permissão, aproximado (o Android pode atrasar alguns
/// minutos para poupar bateria). Nunca deixa de agendar por falta dela.
AndroidScheduleMode scheduleModeFor({required bool exactAllowed}) =>
    exactAllowed ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle;

/// Avisos LOCAIS do ponto: o celular vibra forte e mostra a mensagem 5 min
/// antes, na hora e 10 min depois de cada marcação da escala. São agendados
/// no próprio aparelho, a partir da escala recebida do servidor; nenhum
/// servidor de push é usado. Tocar no aviso abre o app no + Registrar.
class LocalPunchReminders implements PunchReminders {
  LocalPunchReminders({FlutterLocalNotificationsPlugin? plugin}) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();
  final FlutterLocalNotificationsPlugin _plugin;
  Future<void>? _ready;

  void Function()? _onTap;
  bool _tapPending = false;

  /// Canal novo: o Android não deixa mudar vibração nem importância de um
  /// canal já criado. O antigo ('ponto_horario') é apagado no início.
  static const _oldChannelId = 'ponto_horario';
  static final _channel = AndroidNotificationDetails(
    'ponto_horario_v2',
    'Avisos do ponto',
    channelDescription: 'Vibra 5 minutos antes, na hora e 10 minutos depois de cada marcação da sua escala.',
    importance: Importance.max,
    priority: Priority.max,
    enableVibration: true,
    vibrationPattern: Int64List.fromList([0, 600, 250, 600, 250, 600]),
    category: AndroidNotificationCategory.reminder,
  );

  Future<void> _init() => _ready ??= () async {
        tzdata.initializeTimeZones();
        await _plugin.initialize(
          settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
          onDidReceiveNotificationResponse: (_) => _tapped(),
        );
        try {
          await _android?.deleteNotificationChannel(channelId: _oldChannelId);
        } catch (_) {
          // canal antigo já não existe
        }
        try {
          final launch = await _plugin.getNotificationAppLaunchDetails();
          if (launch?.didNotificationLaunchApp ?? false) _tapped();
        } catch (_) {
          // sem detalhes de abertura: segue normal
        }
      }();

  void _tapped() {
    final h = _onTap;
    if (h == null) {
      _tapPending = true;
    } else {
      h();
    }
  }

  @override
  void onTap(void Function() handler) {
    _onTap = handler;
    if (_tapPending) {
      _tapPending = false;
      handler();
    }
  }

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  @override
  Future<bool> enabled() async {
    try {
      await _init();
      return await _android?.areNotificationsEnabled() ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> request() async {
    try {
      await _init();
      return await _android?.requestNotificationsPermission() ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> exactEnabled() async {
    try {
      await _init();
      return await _android?.canScheduleExactNotifications() ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestExact() async {
    try {
      await _init();
      final android = _android;
      if (android == null) return false;
      if (await android.canScheduleExactNotifications() ?? false) return true;
      await android.requestExactAlarmsPermission();
      return await android.canScheduleExactNotifications() ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> schedule(List<PunchReminder> reminders, {required String timeZone}) async {
    await _init();
    await _plugin.cancelAllPendingNotifications();
    final tz.Location location;
    try {
      location = tz.getLocation(timeZone);
    } catch (_) {
      return; // fuso desconhecido: melhor não avisar do que avisar na hora errada
    }
    var mode = scheduleModeFor(exactAllowed: await exactEnabled());
    final now = tz.TZDateTime.now(location);
    for (final r in reminders) {
      final when = tz.TZDateTime(
        location,
        int.parse(r.date.substring(0, 4)),
        int.parse(r.date.substring(5, 7)),
        int.parse(r.date.substring(8, 10)),
        int.parse(r.time.substring(0, 2)),
        int.parse(r.time.substring(3, 5)),
      );
      if (!when.isAfter(now)) continue;
      Future<void> add(AndroidScheduleMode m) => _plugin.zonedSchedule(
            id: r.id,
            scheduledDate: when,
            notificationDetails: NotificationDetails(android: _channel),
            androidScheduleMode: m,
            title: r.title,
            body: r.body,
            payload: 'registrar',
          );
      try {
        await add(mode);
      } on PlatformException {
        // A permissão de alarme exato foi retirada no meio do caminho: segue
        // no modo aproximado (nunca deixa de avisar por isso).
        if (mode == AndroidScheduleMode.inexactAllowWhileIdle) rethrow;
        mode = AndroidScheduleMode.inexactAllowWhileIdle;
        await add(mode);
      }
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _init();
      await _plugin.cancelAll();
    } catch (_) {
      // sem avisos para apagar
    }
  }
}
