import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

import 'night_shift.dart';
import 'punch_models.dart';

/// "Vou sair mais cedo" e "Não volto mais hoje": a pessoa avisa e os alarmes
/// da jornada, dali em diante, não tocam. Fica SÓ neste aparelho, como o "Vou
/// ficar até mais tarde": não bate o ponto, não avisa o RH e não abona horas.
@immutable
class LeavePlan {
  const LeavePlan({required this.linkId, required this.workDate, required this.at, required this.remind});
  factory LeavePlan.fromJson(Map<String, dynamic> j) => LeavePlan(
        linkId: j['linkId'] as String,
        workDate: j['workDate'] as String,
        at: DateTime.parse(j['at'] as String),
        remind: j['remind'] as bool,
      );

  /// Onde os avisos de saída ficam neste aparelho.
  static const storageKey = 'cdf.leaveEarly';

  final String linkId;

  /// Dia da jornada (AAAA-MM-DD); no turno noturno, [at] pode ser no dia seguinte.
  final String workDate;

  /// A partir de quando nada toca: hora civil da operação, guardada como UTC
  /// "ingênuo" (como em plannedMarks).
  final DateTime at;

  /// A pessoa escolheu um horário à frente: nele, o celular lembra de bater a
  /// saída. false = já saiu ou está saindo agora.
  final bool remind;

  Map<String, Object?> toJson() => {'linkId': linkId, 'workDate': workDate, 'at': at.toIso8601String(), 'remind': remind};

  static String encodeAll(List<LeavePlan> l) => jsonEncode([for (final p in l) p.toJson()]);

  /// Conteúdo estragado vale como nada guardado.
  static List<LeavePlan> decodeAll(String? raw) {
    if (raw == null) return const [];
    try {
      return [for (final j in jsonDecode(raw) as List) LeavePlan.fromJson(j as Map<String, dynamic>)];
    } catch (_) {
      return const [];
    }
  }
}

/// Os textos que aparecem em mais de uma tela.
const stayOutLabel = 'Não volto mais hoje';
const leaveFailed = 'Não deu para mudar os alarmes. Tente de novo.';

/// Em que pé está o aviso de saída.
enum LeaveState {
  /// Ainda não chegou a hora que a pessoa escolheu.
  planned,

  /// Chegou a hora e a saída ainda não foi batida.
  due,

  /// Já saiu: nada mais toca nesta jornada.
  done,
}

/// Como está o aviso [p] agora ([now] na hora civil); null = não vale mais: a
/// pessoa voltou (bateu entrada depois da hora avisada), a jornada passou ou o
/// vínculo saiu.
LeaveState? leaveState(LeavePlan p, Attendance a, DateTime now, {List<NightShift> nights = const []}) {
  final link = a.links.where((l) => l.employmentLinkId == p.linkId && l.canPunch).firstOrNull;
  if (link == null) return null;
  final shift = shiftOf(a, link, p.workDate, nights);
  if (shift == null) return null;
  final last = shift.punches.lastOrNull;
  if (last != null && last.kind == PunchKind.exit) {
    if (!now.isBefore(p.at)) return LeaveState.done;
    // Saiu antes da hora avisada: é só o intervalo se ainda há volta prevista até lá.
    final out = _civil(last.recordedAt);
    final backBefore = plannedMarks(shift.day).any((m) => m.$1 == PunchMark.breakIn && m.$2.isAfter(out) && m.$2.isBefore(p.at));
    return backBefore ? LeaveState.planned : LeaveState.done;
  }
  if (last != null && _civil(last.recordedAt).isAfter(p.at)) return null;
  return now.isBefore(p.at) ? LeaveState.planned : LeaveState.due;
}

/// O aviso [p] cala um alarme das [when] sobre a marcação das [markAt]?
bool leaveSilences(LeavePlan? p, {required DateTime markAt, required DateTime when}) =>
    p != null && (!markAt.isBefore(p.at) || !when.isBefore(p.at));

/// Hora civil da operação (UTC−3 fixo), como nos demais avisos.
DateTime _civil(DateTime utc) => utc.toUtc().subtract(const Duration(hours: 3));
