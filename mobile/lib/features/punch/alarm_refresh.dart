import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

import '../../app/local_preferences.dart';
import 'leave_early.dart';
import 'lunch_return.dart';
import 'night_shift.dart';
import 'punch_models.dart';
import 'stay_later.dart';

/// Manter o alarme em dia com o app FECHADO: de tempos em tempos o celular
/// confere a escala no servidor e reagenda os alarmes, para tocar no horário
/// que o RH acabou de mudar no calendário.
///
/// A conferência não usa o login: usa uma chave que só lê a escala da própria
/// pessoa ([AlarmKey]). Usar o login a cada hora faria a sessão nunca vencer.

/// A chave deste celular, guardada no armazenamento seguro.
@immutable
class AlarmKey {
  const AlarmKey({required this.accountId, required this.tenantId, required this.key, required this.issuedAt});
  final String accountId;
  final String tenantId;
  final String key;
  final DateTime issuedAt;

  static const storageKey = 'cdf.alarmKey';

  /// O servidor dá 90 dias; com o app em uso, a troca acontece bem antes.
  static const renewAfter = Duration(days: 30);

  bool belongsTo(String account, String tenant) => accountId == account && tenantId == tenant;

  String encode() => jsonEncode({'accountId': accountId, 'tenantId': tenantId, 'key': key, 'issuedAt': issuedAt.toUtc().toIso8601String()});

  /// Conteúdo estragado vale como nenhuma chave.
  static AlarmKey? decode(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return AlarmKey(
        accountId: j['accountId'] as String,
        tenantId: j['tenantId'] as String,
        key: j['key'] as String,
        issuedAt: DateTime.parse(j['issuedAt'] as String),
      );
    } catch (_) {
      return null;
    }
  }
}

/// A chave não vale mais (vencida, ou a senha ou a conta mudou): só abrindo o
/// app nasce outra. Qualquer outra falha chega como [PunchException].
class AlarmKeyInvalid implements Exception {
  const AlarmKeyInvalid();
}

/// O servidor, do lado do alarme.
abstract interface class AlarmScheduleGateway {
  /// Cria a chave deste celular, com a sessão aberta.
  Future<String> issueKey(String tenantId);

  /// A escala da pessoa, só com a chave (sem login e sem áreas).
  Future<Attendance> schedule(String key);

  Future<void> revokeKey(String key);
}

/// A tarefa do aparelho que confere a escala com o app fechado.
abstract interface class BackgroundRefresh {
  Future<void> start();
  Future<void> stop();

  /// Com o app vivo, a conferência passa por ele em vez de correr ao lado.
  void onRefresh(Future<void> Function() handler);
}

/// Hora local (HH:MM) do instante do servidor. O servidor informa só o dia
/// civil; a hora é aproximada pelo fuso fixo da operação (UTC−3, sem
/// horário de verão). Serve apenas para não agendar aviso que já passou.
String localTimeOf(DateTime utc) {
  final local = utc.toUtc().subtract(const Duration(hours: 3));
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

const _nightKey = 'cdf.nightShifts';
Future<void> clearNightShifts(LocalPreferences prefs) => prefs.write(_nightKey, null);

/// As jornadas da noite guardadas neste aparelho, já com as desta leitura.
/// Sem conseguir ler ou gravar, os avisos seguem com o que o servidor mandou.
Future<List<NightShift>> keepNightShifts(LocalPreferences prefs, Attendance a) async {
  try {
    final raw = await prefs.read(_nightKey);
    final nights = nightShiftsToKeep(a, NightShift.decodeAll(raw));
    final next = NightShift.encodeAll(nights);
    if (next != raw) await prefs.write(_nightKey, next);
    return nights;
  } catch (_) {
    return const [];
  }
}

/// A volta do almoço que a pessoa contou: com ela, a saída já batida não toca mais.
Future<List<ReturnNote>> _returns(LocalPreferences prefs) async {
  try {
    return ReturnNote.decodeAll(await prefs.read(ReturnNote.storageKey));
  } catch (_) {
    return const [];
  }
}

/// Na hora de tocar: a marcação deste alarme já foi batida em outro lugar (no
/// tablet, por exemplo)? O celular só sabe disso perguntando ao servidor. Na
/// dúvida (sem chave, sem rede, servidor fora) responde não, e o alarme toca.
/// Já batida: apaga os outros avisos dela.
Future<bool> silenceIfPunched(AlarmScreenData alarm, {required AlarmScheduleGateway gateway, required LocalPreferences prefs, required PunchReminders reminders}) async {
  final key = AlarmKey.decode(await prefs.read(AlarmKey.storageKey));
  if (key == null) return false;
  final Attendance a;
  try {
    a = withReturns(await gateway.schedule(key.key), await _returns(prefs));
  } on AlarmKeyInvalid {
    return false; // quem esquece a chave é a conferência de hora em hora
  } on PunchException {
    return false;
  }
  final punched = alarmPunched(
    alarm,
    a,
    now: a.serverTime.toUtc().subtract(const Duration(hours: 3)),
    stays: StayPlan.decodeAll(await prefs.read(StayPlan.storageKey)),
    leaves: LeavePlan.decodeAll(await prefs.read(LeavePlan.storageKey)),
    nights: NightShift.decodeAll(await prefs.read(_nightKey)),
  );
  if (punched) await reminders.cancelMark(alarm);
  return punched;
}

/// Confere a escala e reagenda os alarmes SEM o app aberto. O app aberto tem o
/// mesmo caminho em PunchController.refreshAlarms, dentro da fila dele.
Future<void> refreshAlarmsInBackground({required AlarmScheduleGateway gateway, required LocalPreferences prefs, required PunchReminders reminders}) async {
  final raw = await prefs.read(AlarmKey.storageKey);
  final key = AlarmKey.decode(raw);
  if (key == null || !await reminders.enabled()) return;
  final Attendance a;
  try {
    a = withReturns(await gateway.schedule(key.key), await _returns(prefs));
  } on AlarmKeyInvalid {
    if (await prefs.read(AlarmKey.storageKey) == raw) await prefs.write(AlarmKey.storageKey, null);
    return; // os alarmes já agendados ficam como estão
  } on PunchException {
    return; // sem rede: a próxima conferência tenta de novo
  }
  final civilNow = a.serverTime.toUtc().subtract(const Duration(hours: 3));
  List<StayPlan> stays;
  try {
    stays = [for (final p in StayPlan.decodeAll(await prefs.read(StayPlan.storageKey))) if (!stayIsOver(p, a, civilNow)) p];
  } catch (_) {
    stays = const [];
  }
  List<LeavePlan> leaves;
  try {
    leaves = LeavePlan.decodeAll(await prefs.read(LeavePlan.storageKey));
  } catch (_) {
    leaves = const [];
  }
  final nights = await keepNightShifts(prefs, a);
  // A pessoa saiu ou outra entrou enquanto o servidor respondia.
  if (await prefs.read(AlarmKey.storageKey) != raw) return;
  await reminders.schedule(buildReminders(a, nowDate: a.today, nowTime: localTimeOf(a.serverTime), stays: stays, leaves: leaves, nights: nights), timeZone: a.timeZone);
}
