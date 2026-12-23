import 'dart:async';
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:http/http.dart' as http;
import 'package:workmanager/workmanager.dart';

import '../../features/punch/alarm_refresh.dart';
import '../../features/punch/punch_models.dart';
import '../backend/backend_config.dart';
import '../backend/backend_punch_gateway.dart';
import '../backend/session_store.dart';
import 'local_punch_reminders.dart';
import 'secure_preferences.dart';

const _task = 'cdf.alarmRefresh';
const _port = 'cdf.alarmRefresh.app';

/// Quanto a tarefa espera o app responder antes de conferir sozinha.
const _appAnswersIn = Duration(seconds: 45);

/// Chamada pelo Android com o app fechado (outro isolate, sem tela).
@pragma('vm:entry-point')
void alarmRefreshTask() {
  Workmanager().executeTask((_, _) async {
    try {
      if (!await _askApp()) await _refreshAlone();
    } catch (_) {
      // A próxima conferência tenta de novo; os alarmes de antes continuam.
    }
    return true;
  });
}

/// Com o app vivo, quem mexe nos alarmes é ele: dois ao mesmo tempo poderiam
/// apagar o lembrete que a pessoa acabou de pedir.
Future<bool> _askApp() async {
  final app = IsolateNameServer.lookupPortByName(_port);
  if (app == null) return false;
  final reply = ReceivePort();
  try {
    app.send(reply.sendPort);
    await reply.first.timeout(_appAnswersIn);
    return true;
  } on TimeoutException {
    return false; // porta de um app que já fechou
  } finally {
    reply.close();
  }
}

Future<void> _refreshAlone() async {
  final base = BackendConfig.baseUrl;
  if (base == null) return;
  final client = http.Client();
  try {
    await refreshAlarmsInBackground(
      gateway: BackendPunchGateway(baseUrl: base, store: SecureSessionStore(), client: client),
      prefs: SecurePreferences(),
      reminders: LocalPunchReminders(),
    );
  } finally {
    client.close();
  }
}

/// Chamada pelo Android quando um alarme vai tocar, ANTES do som (AlarmGate.kt,
/// que guarda este nome e o deste arquivo): responde se a marcação já foi batida.
/// Qualquer falha responde não, e o alarme toca.
@pragma('vm:entry-point')
Future<void> alarmGate() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('br.com.ponto.colaborador/alarm-gate');
  var punched = false;
  try {
    final base = BackendConfig.baseUrl;
    final alarm = AlarmScreenData.fromPayload(await channel.invokeMethod<String>('payload'));
    if (base != null && alarm != null) {
      final client = http.Client();
      try {
        punched = await silenceIfPunched(
          alarm,
          gateway: BackendPunchGateway(baseUrl: base, store: SecureSessionStore(), client: client),
          prefs: SecurePreferences(),
          reminders: LocalPunchReminders(),
        );
      } finally {
        client.close();
      }
    }
  } catch (_) {
    // toca
  }
  await channel.invokeMethod<void>('answer', punched);
}

/// Conferência da escala de hora em hora pelo WorkManager do Android, só com
/// rede. O Android pode atrasar para poupar bateria. Continua depois de
/// reiniciar o celular; sai quando a pessoa sai do app.
class WorkManagerRefresh implements BackgroundRefresh {
  Future<void>? _ready;
  Future<void> _init() => _ready ??= Workmanager().initialize(alarmRefreshTask);

  @override
  Future<void> start() async {
    await _init();
    await Workmanager().registerPeriodicTask(
      _task,
      _task,
      frequency: const Duration(hours: 1),
      initialDelay: const Duration(hours: 1),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  }

  @override
  Future<void> stop() async {
    await _init();
    await Workmanager().cancelByUniqueName(_task);
  }

  @override
  void onRefresh(Future<void> Function() handler) {
    final port = ReceivePort();
    IsolateNameServer.removePortNameMapping(_port);
    IsolateNameServer.registerPortWithName(port.sendPort, _port);
    port.listen((reply) async {
      try {
        await handler();
      } catch (_) {
        // a próxima conferência tenta de novo
      }
      if (reply is SendPort) reply.send(true);
    });
  }
}
