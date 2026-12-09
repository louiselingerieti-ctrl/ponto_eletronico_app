import 'package:flutter/foundation.dart' show immutable;

import '../punch/punch_models.dart' show PunchKind, LocationVerdict;
import 'records_models.dart';

/// Fuso da operação (America/Sao_Paulo, sem horário de verão desde 2019): os
/// horários aparecem como no portal e no comprovante, não no fuso do aparelho.
const _offset = Duration(hours: -3);
DateTime _sp(DateTime utc) => utc.toUtc().add(_offset);
String _two(int v) => v.toString().padLeft(2, '0');

/// "08:01"
String clockSp(DateTime utc) {
  final d = _sp(utc);
  return '${_two(d.hour)}:${_two(d.minute)}';
}

/// "2026-11-10"
String civilSp(DateTime utc) {
  final d = _sp(utc);
  return '${d.year}-${_two(d.month)}-${_two(d.day)}';
}

DateTime _civil(String date) => DateTime.utc(int.parse(date.substring(0, 4)), int.parse(date.substring(5, 7)), int.parse(date.substring(8, 10)));

String addDays(String date, int days) {
  final d = _civil(date).add(Duration(days: days));
  return '${d.year}-${_two(d.month)}-${_two(d.day)}';
}

const _weekShort = ['seg', 'ter', 'qua', 'qui', 'sex', 'sáb', 'dom'];

/// Data civil como "sex, 27/11" (igual ao portal).
String shortDay(String date) {
  final d = _civil(date);
  return '${_weekShort[d.weekday - 1]}, ${_two(d.day)}/${_two(d.month)}';
}

/// "11/11/2026 às 08:01" no fuso da operação.
String dateTimeSp(DateTime utc) {
  final d = _sp(utc);
  return '${_two(d.day)}/${_two(d.month)}/${d.year} às ${clockSp(utc)}';
}

/// Uma linha do histórico: uma batida original ou uma incluída por ajuste.
@immutable
class HistoryEntry {
  const HistoryEntry({
    required this.at,
    required this.title,
    required this.origin,
    required this.situation,
    required this.ok,
    this.kind,
    this.note,
    this.receiptPunchId,
    this.nsr,
  });

  final DateTime at;
  String get time => clockSp(at);
  final PunchKind? kind;
  final String title;
  final String origin;
  final String situation;

  /// Conta como ponto válido, sem nada a avisar.
  final bool ok;
  final String? note;

  /// Só a batida que vale tem comprovante.
  final String? receiptPunchId;
  final int? nsr;
}

@immutable
class HistoryDay {
  const HistoryDay(this.date, this.entries);
  final String date;
  final List<HistoryEntry> entries;
}

String originText(OwnPunch p) {
  if (p.fromTerminal) return p.byCode ? 'Terminal · código' : 'Terminal · rosto';
  return p.areaName == null ? 'Aplicativo' : 'Aplicativo · ${p.areaName}';
}

String? _locationNote(OwnPunch p) {
  if (!p.flagged) return null;
  if (p.mockLocation) return 'Localização simulada no aparelho · sinalizado para o RH';
  final where = switch (p.verdict) {
    LocationVerdict.outside => 'Fora da área de trabalho${p.distanceM == null ? '' : ' (a ${_distance(p.distanceM!)} de ${p.areaName ?? 'a mais próxima'})'}',
    _ => 'Sem localização do aparelho',
  };
  return '$where · sinalizado para o RH';
}

String _distance(int m) => m >= 1000 ? '${(m / 1000).toStringAsFixed(1).replaceAll('.', ',')} km' : '$m m';

/// O histórico do próprio colaborador, como o portal mostra: dias do mais
/// recente ao mais antigo, com o que as solicitações aprovadas decidiram (a
/// batida original nunca some; a desconsiderada continua, com a situação).
List<HistoryDay> buildHistory(List<OwnPunch> punches, AttendanceEffects effects) {
  final disregarded = {for (final d in effects.disregarded) d.punchId: d};
  final byDay = <String, List<HistoryEntry>>{};
  for (final p in punches) {
    final d = disregarded[p.id];
    final String situation;
    if (d != null) {
      situation = 'Desconsiderada por ajuste';
    } else if (p.notThePerson) {
      situation = 'Não reconhecida pelo RH';
    } else if (!p.confirmed) {
      situation = 'Provisória (sem selfie)';
    } else {
      situation = 'Válida';
    }
    final ok = situation == 'Válida';
    byDay.putIfAbsent(p.workDate, () => []).add(HistoryEntry(
          at: p.recordedAt,
          kind: p.kind,
          title: p.kind.label,
          origin: originText(p),
          situation: situation,
          ok: ok && !p.flagged,
          note: d != null ? 'Desconsiderada por ${d.decidedByName}: ${d.reason}' : _locationNote(p),
          receiptPunchId: p.confirmed && p.nsr != null ? p.id : null,
          nsr: p.nsr,
        ));
  }
  for (final i in effects.included) {
    // Correção de uma correção: outro ajuste pode desconsiderar a batida incluída (pelo id do item).
    final d = i.itemId == null ? null : disregarded[i.itemId];
    byDay.putIfAbsent(i.workDate, () => []).add(HistoryEntry(
          at: i.at,
          title: 'Batida incluída',
          origin: 'Incluída por ajuste',
          situation: d != null ? 'Desconsiderada por ajuste' : 'Incluída por ajuste',
          ok: d == null,
          note: d != null ? 'Desconsiderada por ${d.decidedByName}: ${d.reason}' : 'Aprovada por ${i.decidedByName}: ${i.reason}',
        ));
  }
  final days = [
    for (final MapEntry(key: date, value: entries) in byDay.entries) HistoryDay(date, entries..sort((a, b) => a.at.compareTo(b.at))),
  ]..sort((a, b) => b.date.compareTo(a.date));
  return days;
}
