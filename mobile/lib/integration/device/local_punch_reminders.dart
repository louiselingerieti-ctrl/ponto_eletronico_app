import 'dart:typed_data';

import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../../features/punch/punch_models.dart';

/// Modo do alarme: exato quando a pessoa liberou "Alarmes e lembretes"
/// (Android 12+); sem a permissão, aproximado (o Android pode atrasar alguns
/// minutos para poupar bateria). Nunca deixa de agendar por falta dela.
AndroidScheduleMode scheduleModeFor({required bool exactAllowed}) =>
    exactAllowed ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle;

const _actionRegister = 'registrar';
const _actionSnooze = 'adiar';
const _actionDismiss = 'dispensar';
const _actionStay = 'ficar';

/// Payload do aviso parado da saída: abre o app no início.
const _openHome = 'inicio';

/// Botões "Adiar" e "Dispensar" tocados na notificação com o app fechado:
/// rodam num isolate separado, sem tela.
@pragma('vm:entry-point')
Future<void> punchAlarmBackground(NotificationResponse r) async {
  final a = AlarmScreenData.fromPayload(r.payload);
  if (a == null) return;
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(
    settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
    onDidReceiveBackgroundNotificationResponse: punchAlarmBackground,
  );
  if (r.actionId == _actionSnooze) {
    await LocalPunchReminders._snooze(plugin, a);
  } else if (r.actionId == _actionDismiss) {
    if (a.followUpId case final f?) await plugin.cancel(id: f);
  }
}

/// Avisos LOCAIS do ponto, agendados no próprio aparelho a partir da escala
/// recebida do servidor (nenhum servidor de push):
///  - 5 min antes: lembrete que vibra;
///  - na hora e 10 min depois: ALARME, com o som de alarme em repetição,
///    tela cheia por cima da tela bloqueada e os botões Registrar ponto,
///    Adiar 5 min (só o da hora) e Dispensar. Na saída do expediente, 5 e
///    10 min depois, também "Vou ficar" (ver stay_later.dart). Toca por até [alarmRingFor];
///    depois fica um aviso parado.
/// O som usa o volume de ALARME: toca mesmo com o celular no silencioso.
class LocalPunchReminders implements PunchReminders {
  LocalPunchReminders({FlutterLocalNotificationsPlugin? plugin}) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();
  final FlutterLocalNotificationsPlugin _plugin;
  Future<void>? _ready;

  /// Tela por cima da tela bloqueada e desbloqueio (MainActivity.kt).
  static const _window = MethodChannel('br.com.ponto.colaborador/alarm');

  void Function()? _onTap;
  bool _tapPending = false;
  void Function(AlarmScreenData)? _onAlarm;
  AlarmScreenData? _alarmPending;
  void Function(AlarmScreenData)? _onStay;
  AlarmScreenData? _stayPending;
  void Function()? _onOpenHome;
  bool _homePending = false;

  /// Canal novo: o Android não deixa mudar vibração nem importância de um
  /// canal já criado. O antigo ('ponto_horario') é apagado no início.
  static const _oldChannelId = 'ponto_horario';

  /// O canal do alarme que toca (o mesmo nome está em AlarmWindow.kt).
  static const _alarmChannelId = 'ponto_alarme';
  static const _reminderChannelId = 'ponto_horario_v2';
  static final _reminderChannel = AndroidNotificationDetails(
    _reminderChannelId,
    'Avisos do ponto',
    channelDescription: 'Vibra 5 minutos antes de cada marcação da sua escala.',
    importance: Importance.max,
    priority: Priority.max,
    enableVibration: true,
    vibrationPattern: Int64List.fromList([0, 600, 250, 600, 250, 600]),
    category: AndroidNotificationCategory.reminder,
  );

  /// FLAG_INSISTENT do Android: o som repete até a pessoa mexer (ou o tempo acabar).
  static final _insistent = Int32List.fromList([4]);

  /// Alarme: canal próprio com o som e o volume de ALARME.
  static AndroidNotificationDetails _alarmDetails({List<AndroidNotificationAction>? actions, Duration ringFor = alarmRingFor, bool fullScreen = true}) =>
      AndroidNotificationDetails(
        _alarmChannelId,
        'Alarme do ponto',
        channelDescription: 'Toca na hora e 10 minutos depois de cada marcação da sua escala, mesmo no silencioso.',
        importance: Importance.max,
        priority: Priority.max,
        playSound: true,
        sound: const UriAndroidNotificationSound('content://settings/system/alarm_alert'),
        audioAttributesUsage: AudioAttributesUsage.alarm,
        enableVibration: true,
        vibrationPattern: Int64List.fromList([0, 800, 400, 800, 400, 800]),
        category: AndroidNotificationCategory.alarm,
        visibility: NotificationVisibility.public,
        fullScreenIntent: fullScreen,
        additionalFlags: _insistent,
        timeoutAfter: ringFor.inMilliseconds,
        actions: actions,
      );

  static NotificationDetails _alarmFor(AlarmScreenData a) => NotificationDetails(
        android: _alarmDetails(actions: [
          const AndroidNotificationAction(_actionRegister, 'Registrar ponto', showsUserInterface: true),
          if (a.asksToStay) const AndroidNotificationAction(_actionStay, 'Vou ficar', showsUserInterface: true),
          if (a.canSnooze) AndroidNotificationAction(_actionSnooze, 'Adiar ${snoozeFor.inMinutes} min'),
          const AndroidNotificationAction(_actionDismiss, 'Dispensar'),
        ]),
      );

  /// Aviso parado: o alarme parou sozinho e a marcação continua pendente.
  static const _stopped = NotificationDetails(
    android: AndroidNotificationDetails(
      'ponto_alarme_parado',
      'Alarme que parou de tocar',
      channelDescription: 'Fica na barra de notificações quando o alarme do ponto para sozinho.',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      playSound: false,
      enableVibration: false,
      category: AndroidNotificationCategory.reminder,
    ),
  );
  static const _stoppedBody = 'O alarme tocou e parou. Toque para registrar o ponto.';
  static const _stoppedExitBody = 'O alarme tocou e parou. Toque para bater a saída ou dizer até que horas fica.';

  Future<void> _init() => _ready ??= () async {
        tzdata.initializeTimeZones();
        await _plugin.initialize(
          settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
          onDidReceiveNotificationResponse: _response,
          onDidReceiveBackgroundNotificationResponse: punchAlarmBackground,
        );
        try {
          await _android?.deleteNotificationChannel(channelId: _oldChannelId);
        } catch (_) {
          // canal antigo já não existe
        }
        try {
          final launch = await _plugin.getNotificationAppLaunchDetails();
          final r = launch?.notificationResponse;
          if ((launch?.didNotificationLaunchApp ?? false) && r != null) _response(r);
        } catch (_) {
          // sem detalhes de abertura: segue normal
        }
      }();

  /// Toque no aviso, num botão dele, ou o alarme abrindo a tela cheia.
  void _response(NotificationResponse r) {
    if (r.payload == _openHome) {
      final h = _onOpenHome;
      return h == null ? _homePending = true : h();
    }
    final a = AlarmScreenData.fromPayload(r.payload);
    if (a == null) return _tapped();
    switch (r.actionId) {
      case _actionRegister:
        _cancelFollowUp(a);
        _tapped();
      case _actionSnooze:
        _snooze(_plugin, a).catchError((_) {});
      case _actionDismiss:
        _cancelFollowUp(a);
      case _actionStay:
        final h = _onStay;
        h == null ? _stayPending = a : h(a);
      default:
        _alarmed(a);
    }
  }

  void _cancelFollowUp(AlarmScreenData a) {
    if (a.followUpId case final f?) _plugin.cancel(id: f).catchError((_) {});
  }

  void _tapped() {
    final h = _onTap;
    if (h == null) {
      _tapPending = true;
    } else {
      h();
    }
  }

  void _alarmed(AlarmScreenData a) {
    final h = _onAlarm;
    if (h == null) {
      _alarmPending = a;
    } else {
      h(a);
    }
  }

  @override
  void onTap(void Function() handler) {
    // Inicia já na abertura do app: o toque ou o alarme que abriu o app é
    // lido na hora, sem esperar a conta e a escala carregarem.
    _init().catchError((_) {});
    _onTap = handler;
    if (_tapPending) {
      _tapPending = false;
      handler();
    }
  }

  @override
  void onAlarm(void Function(AlarmScreenData alarm) handler) {
    _init().catchError((_) {});
    _onAlarm = handler;
    final a = _alarmPending;
    if (a != null) {
      _alarmPending = null;
      handler(a);
    }
  }

  @override
  void onOpenHome(void Function() handler) {
    _init().catchError((_) {});
    _onOpenHome = handler;
    if (_homePending) {
      _homePending = false;
      handler();
    }
  }

  @override
  void onStay(void Function(AlarmScreenData alarm) handler) {
    _init().catchError((_) {});
    _onStay = handler;
    final a = _stayPending;
    if (a != null) {
      _stayPending = null;
      handler(a);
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
  Future<bool> fullScreenEnabled() async {
    try {
      return await _window.invokeMethod<bool>('fullScreenAllowed') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestFullScreen() async {
    try {
      await _init();
      if (await fullScreenEnabled()) return true;
      await _android?.requestFullScreenIntentPermission();
      return await fullScreenEnabled();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> overAppsEnabled() async {
    try {
      return await _window.invokeMethod<bool>('overAppsAllowed') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestOverApps() async {
    try {
      return await _window.invokeMethod<bool>('requestOverApps') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> beforeSilenced() async {
    try {
      await _init();
      final channels = await _android?.getNotificationChannels() ?? const <AndroidNotificationChannel>[];
      // Só existe depois do primeiro aviso; antes disso não há o que desligar.
      return channels.any((c) => c.id == _reminderChannelId && (c.importance.value <= Importance.low.value || !c.enableVibration));
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openBeforeSettings() async {
    try {
      await _window.invokeMethod<void>('openChannel', {'id': _reminderChannelId});
    } catch (_) {
      // sem a tela do Android: fica como está
    }
    return beforeSilenced();
  }

  @override
  Future<void> testAlarm() async {
    await _init();
    await _plugin.show(
      id: 999,
      title: 'Teste do alarme do ponto',
      body: 'É assim que o alarme toca. Ele para sozinho em 5 segundos.',
      notificationDetails: NotificationDetails(android: _alarmDetails(ringFor: const Duration(seconds: 5), fullScreen: false)),
    );
  }

  @override
  Future<AlarmScreenData?> ringingAlarm() async {
    // No Android a biblioteca lista os avisos SEM o payload: quem sabe qual
    // alarme está tocando é o receptor dele (AlarmWindow.kt).
    return AlarmScreenData.fromPayload(await _window.invokeMethod<String>('ringing'));
  }

  @override
  Future<bool> isRinging(AlarmScreenData alarm) async {
    await _init();
    final active = await _plugin.getActiveNotifications();
    return active.any((n) => n.id == alarm.id && n.channelId == _alarmChannelId);
  }

  @override
  Future<void> stopAlarm(AlarmScreenData alarm) async {
    try {
      await _init();
      await _plugin.cancel(id: alarm.id);
      if (alarm.followUpId case final f?) await _plugin.cancel(id: f);
    } catch (_) {
      // nada tocando
    }
  }

  @override
  Future<void> cancelMark(AlarmScreenData alarm) async {
    await _init();
    for (final id in alarm.markIds) {
      await _plugin.cancel(id: id);
    }
  }

  @override
  Future<void> cancelDay(AlarmScreenData alarm) async {
    await _init();
    await _plugin.cancel(id: alarm.id);
    final ids = alarm.dayIds;
    if (ids == null) return;
    for (final p in await _plugin.pendingNotificationRequests()) {
      if (p.id >= ids.from && p.id <= ids.to) await _plugin.cancel(id: p.id);
    }
  }

  @override
  Future<void> snoozeAlarm(AlarmScreenData alarm) async {
    await _init();
    await _snooze(_plugin, alarm);
  }

  /// Para o alarme e agenda o mesmo de novo daqui a [snoozeFor]. Só o alarme
  /// da hora adia, e ele não tem aviso parado (o de 10 min depois continua).
  /// Serve à tela do app e ao botão da notificação.
  static Future<void> _snooze(FlutterLocalNotificationsPlugin plugin, AlarmScreenData a) async {
    await plugin.cancel(id: a.id);
    if (a.snoozeOnlyStops) return;
    final s = a.snoozedCopy();
    final when = tz.TZDateTime.now(tz.UTC).add(snoozeFor);
    await _zoned(plugin, s.id, when, _alarmFor(s), s.title, s.subtitle, s.toPayload(), AndroidScheduleMode.exactAllowWhileIdle);
  }

  /// Agenda; se o alarme exato foi retirado no meio do caminho, segue no
  /// modo aproximado (nunca deixa de avisar por isso). Devolve o modo usado.
  static Future<AndroidScheduleMode> _zoned(FlutterLocalNotificationsPlugin plugin, int id, tz.TZDateTime when, NotificationDetails details, String title, String body,
      String payload, AndroidScheduleMode mode) async {
    Future<void> add(AndroidScheduleMode m) => plugin.zonedSchedule(
          id: id,
          scheduledDate: when,
          notificationDetails: details,
          androidScheduleMode: m,
          title: title,
          body: body,
          payload: payload,
        );
    try {
      await add(mode);
      return mode;
    } on PlatformException {
      if (mode == AndroidScheduleMode.inexactAllowWhileIdle) rethrow;
      await add(AndroidScheduleMode.inexactAllowWhileIdle);
      return AndroidScheduleMode.inexactAllowWhileIdle;
    }
  }

  @override
  Future<bool> unlock() async {
    try {
      return await _window.invokeMethod<bool>('unlock') ?? true;
    } catch (_) {
      return true;
    }
  }

  @override
  Future<void> leaveLockScreen() async {
    try {
      await _window.invokeMethod<void>('leave');
    } catch (_) {
      // sem a tela nativa: nada a devolver
    }
  }

  @override
  Future<void> schedule(List<PunchReminder> reminders, {required String timeZone}) async {
    await _init();
    // Um alarme adiado segue de pé enquanto a marcação dele não foi batida.
    final keep = <int>{};
    for (final p in await _plugin.pendingNotificationRequests()) {
      final a = AlarmScreenData.fromPayload(p.payload);
      if (a != null && keepSnoozedAlarm(a, reminders)) keep.add(a.id);
    }
    // Os que saíram da escala só são apagados DEPOIS de gravar os novos: com o
    // app fechado o Android pode interromper no meio, e antes disso a pessoa
    // ficaria sem alarme nenhum. O mesmo id é substituído no lugar.
    final written = <int>{};
    Future<void> cancelOthers() async {
      for (final p in await _plugin.pendingNotificationRequests()) {
        if (!keep.contains(p.id) && !written.contains(p.id)) await _plugin.cancel(id: p.id);
      }
    }

    final tz.Location location;
    try {
      location = tz.getLocation(timeZone);
    } catch (_) {
      return cancelOthers(); // fuso desconhecido: melhor não avisar do que avisar na hora errada
    }
    var mode = scheduleModeFor(exactAllowed: await exactEnabled());
    final now = tz.TZDateTime.now(location);
    for (final r in reminders) {
      if (keep.contains(r.id)) continue;
      final when = _whenOf(r, location);
      if (!when.isAfter(now)) continue;
      written.add(r.id);
      if (r.ringsAlarm) {
        if (r.followUpId case final f?) written.add(f);
        mode = await _alarm(r, when, mode);
      } else {
        mode = await _zoned(_plugin, r.id, when, NotificationDetails(android: _reminderChannel), r.title, r.body, _actionRegister, mode);
      }
    }
    await cancelOthers();
  }

  static tz.TZDateTime _whenOf(PunchReminder r, tz.Location location) => tz.TZDateTime(
        location,
        int.parse(r.date.substring(0, 4)),
        int.parse(r.date.substring(5, 7)),
        int.parse(r.date.substring(8, 10)),
        int.parse(r.time.substring(0, 2)),
        int.parse(r.time.substring(3, 5)),
      );

  /// Agenda o alarme e, se for o último da marcação, o aviso parado dele.
  Future<AndroidScheduleMode> _alarm(PunchReminder r, tz.TZDateTime when, AndroidScheduleMode mode) async {
    final a = AlarmScreenData.fromReminder(r);
    var used = await _zoned(_plugin, r.id, when, _alarmFor(a), a.title, a.subtitle, a.toPayload(), mode);
    if (r.followUpId case final f?) {
      final (body, payload) = a.asksToStay ? (_stoppedExitBody, _openHome) : (_stoppedBody, _actionRegister);
      used = await _zoned(_plugin, f, when.add(alarmFollowUpAfter), _stopped, a.title, body, payload, used);
    }
    return used;
  }

  @override
  Future<void> scheduleStay(PunchReminder reminder, {required List<int> replaces, required String timeZone}) async {
    await _init();
    final when = _whenOf(reminder, tz.getLocation(timeZone));
    await _alarm(reminder, when, scheduleModeFor(exactAllowed: await exactEnabled()));
    for (final id in replaces) {
      if (id != reminder.id && id != reminder.followUpId) await _plugin.cancel(id: id);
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
