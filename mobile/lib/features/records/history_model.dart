import 'package:flutter/foundation.dart' show immutable;

import '../punch/punch_models.dart' show PunchKind, LocationVerdict;
import '../punch/punch_roles.dart';
import '../streak/streak_models.dart' show Occurrence, OccurrenceKind;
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
    this.role,
    this.note,
    this.receiptPunchId,
    this.nsr,
  });

  final DateTime at;
  String get time => clockSp(at);
  final PunchKind? kind;

  /// Papel da batida no dia (só nas que valem).
  final PunchRole? role;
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
  const HistoryDay(this.date, this.entries, {this.gap, this.requested = false});
  final String date;
  final List<HistoryEntry> entries;

  /// Batida esquecida num dia que já passou (null = dia em ordem).
  final DayGap? gap;

  /// Já há pedido de correção aguardando o RH para este dia.
  final bool requested;
}

/// O que ficou faltando num dia que já passou. Nos dias que o servidor
/// apura (o mês atual), quem diz é ele, pela escala; nos outros, o app só
/// percebe a batida que ficou sem par.
enum DayGap {
  missingExit('Saída do expediente não batida', 'Faltou a batida do fim do dia.', 'Faltou a saída do expediente.'),
  breakMissing('Almoço não batido', 'Faltou bater a saída ou a volta do almoço.', 'Faltou batida do almoço.'),
  unpaired('Batida faltando', 'Faltou uma batida neste dia.', 'Faltou uma batida neste dia.'),
  absence('Dia sem nenhuma batida', 'Era dia de trabalho e nenhum ponto foi batido.', 'Faltaram os horários do dia.');

  const DayGap(this.title, this.text, this.missing);
  final String title, text;

  /// Começo da dica da solicitação.
  final String missing;
}

/// Os dias que o servidor apurou (o mês até ontem) e o que faltou em cada um.
@immutable
class ServerGaps {
  const ServerGaps({required this.from, required this.to, required this.occurrences});
  final String from, to;
  final List<Occurrence> occurrences;

  bool covers(String date) => date.compareTo(from) >= 0 && date.compareTo(to) <= 0;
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
/// recente ao mais antigo (e, dentro do dia, da batida mais recente para a
/// primeira), com o que as solicitações aprovadas decidiram (a
/// batida original nunca some; a desconsiderada continua, com a situação).
///
/// Cada batida válida ganha o papel no dia (Saída para o almoço, Saída do
/// expediente…). Os dias anteriores a [today] estão encerrados; os papéis de
/// hoje vêm de [live] (calculados com a escala de hoje) e, sem eles, a última
/// saída de hoje fica só "Saída", para não chutar almoço ou fim do expediente.
///
/// Dias que já passaram com batida esquecida ganham [HistoryDay.gap]: pelo
/// que o servidor apurou ([server]) ou, fora dele, pela batida sem par. O dia
/// de trabalho sem nenhuma batida entra na lista (a partir de [from]).
/// [requested]: dias com pedido de correção aguardando o RH.
List<HistoryDay> buildHistory(List<OwnPunch> punches, AttendanceEffects effects,
    {String? today, Map<String, PunchRole> live = const {}, ServerGaps? server, Set<String> requested = const {}, String? from}) {
  final disregarded = {for (final d in effects.disregarded) d.punchId: d};
  final roles = _rolesByPunch(punches, disregarded.keys.toSet(), today: today, live: live);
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
          title: roles[p.id]?.label ?? p.kind.label,
          role: roles[p.id],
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
          title: i.selfConfirmed ? 'Batida confirmada' : 'Batida incluída',
          origin: i.selfConfirmed ? 'Confirmada com foto' : 'Incluída por ajuste',
          situation: d != null ? 'Desconsiderada por ajuste' : (i.selfConfirmed ? 'Confirmada com foto' : 'Incluída por ajuste'),
          ok: d == null,
          note: d != null ? 'Desconsiderada por ${d.decidedByName}: ${d.reason}' : (i.selfConfirmed ? i.reason : 'Aprovada por ${i.decidedByName}: ${i.reason}'),
        ));
  }
  // Dia de trabalho sem nenhuma batida: só aparece pelo que o servidor apurou,
  // e só dentro dos dias já buscados ([from] em diante).
  final gaps = _gaps(server, today);
  if (from != null) {
    for (final MapEntry(key: date, value: gap) in gaps.gaps.entries) {
      if (gap == DayGap.absence && date.compareTo(from) >= 0) byDay.putIfAbsent(date, () => []);
    }
  }
  final days = [
    for (final MapEntry(key: date, value: entries) in byDay.entries)
      HistoryDay(
        date,
        entries..sort((a, b) => b.at.compareTo(a.at)),
        gap: _gapOf(date, entries, gaps, server, today),
        requested: requested.contains(date),
      ),
  ]..sort((a, b) => b.date.compareTo(a.date));
  return days;
}

/// O que o servidor apurou como esquecido, por dia, e os dias que o RH
/// justificou (esses não ganham aviso).
({Map<String, DayGap> gaps, Set<String> excused}) _gaps(ServerGaps? server, String? today) {
  final gaps = <String, DayGap>{};
  final excused = <String>{};
  for (final o in server?.occurrences ?? const <Occurrence>[]) {
    if (today != null && o.date.compareTo(today) >= 0) continue;
    final gap = switch (o.kind) {
      OccurrenceKind.absence => DayGap.absence,
      OccurrenceKind.missingExit => DayGap.missingExit,
      OccurrenceKind.breakMissing => DayGap.breakMissing,
      _ => null,
    };
    if (gap == null) continue;
    if (o.excused) {
      excused.add(o.date);
      continue;
    }
    // A saída do expediente pesa mais que o almoço no aviso.
    final cur = gaps[o.date];
    if (cur == null || gap.index < cur.index) gaps[o.date] = gap;
  }
  return (gaps: gaps, excused: excused);
}

DayGap? _gapOf(String date, List<HistoryEntry> entries, ({Map<String, DayGap> gaps, Set<String> excused}) g, ServerGaps? server, String? today) {
  if (today == null || date.compareTo(today) >= 0 || g.excused.contains(date)) return null;
  if (server != null && server.covers(date)) return g.gaps[date];
  // Fora do que o servidor apurou: só a batida que ficou sem par.
  final valid = entries.where((e) => const {'Válida', 'Incluída por ajuste', 'Confirmada com foto'}.contains(e.situation)).length;
  return valid.isOdd ? DayGap.unpaired : null;
}

/// O papel de cada batida válida (confirmada, reconhecida e não
/// desconsiderada), dia a dia. As que não valem ficam com Entrada/Saída.
Map<String, PunchRole> _rolesByPunch(List<OwnPunch> punches, Set<String> disregarded, {String? today, Map<String, PunchRole> live = const {}}) {
  final byDay = <String, List<OwnPunch>>{};
  for (final p in punches) {
    if (!p.confirmed || p.notThePerson || disregarded.contains(p.id)) continue;
    byDay.putIfAbsent(p.workDate, () => []).add(p);
  }
  final out = <String, PunchRole>{};
  for (final MapEntry(key: date, value: day) in byDay.entries) {
    day.sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
    final closed = today != null && date.compareTo(today) < 0;
    final roles = dayRoles([for (final p in day) (at: p.recordedAt, kind: p.kind)], closed: closed);
    for (final (i, p) in day.indexed) {
      var role = roles[i];
      // Hoje, sem a escala, a última saída não tem como ser classificada.
      if (!closed && role == PunchRole.end) role = PunchRole.exit;
      out[p.id] = live[p.id] ?? role;
    }
  }
  return out;
}
