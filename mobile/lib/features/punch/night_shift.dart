import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

import 'punch_models.dart';

/// Quanto depois da saída prevista uma batida ainda é da jornada da noite (a
/// mesma margem da apuração no servidor, NIGHT_MARGIN_MIN).
const nightMargin = Duration(hours: 4);

/// Jornada que termina no dia seguinte, guardada SÓ neste aparelho. O servidor
/// manda de hoje em diante: depois da meia-noite, a jornada que começou ontem
/// não vem mais, e sem isto o alarme da saída dela seria apagado.
@immutable
class NightShift {
  const NightShift({required this.linkId, required this.day, required this.punches});
  final String linkId;
  final DayPlan day;

  /// Os pontos confirmados no dia em que ela começou, na última leitura.
  final List<PunchRecord> punches;

  static NightShift _fromJson(Map<String, dynamic> j) {
    final d = j['day'] as Map<String, dynamic>;
    return NightShift(
      linkId: j['linkId'] as String,
      day: DayPlan(
        date: d['date'] as String,
        kind: DayKind.work,
        startsAt: d['startsAt'] as String,
        endsAt: d['endsAt'] as String,
        overnight: d['overnight'] as bool,
        notExpected: d['notExpected'] as bool,
        breaks: [for (final b in d['breaks'] as List) BreakPlan(startsAt: (b as List)[0] as String, endsAt: b[1] as String)],
        bankOff: BankDayOff.parse(d['bankOff']),
      ),
      punches: _alternate([for (final p in j['punches'] as List) _punch(DateTime.parse(p as String))]),
    );
  }

  Map<String, Object?> _toJson() => {
        'linkId': linkId,
        'day': {
          'date': day.date,
          'startsAt': day.startsAt,
          'endsAt': day.endsAt,
          'overnight': day.overnight,
          'notExpected': day.notExpected,
          'breaks': [for (final b in day.breaks) [b.startsAt, b.endsAt]],
          if (day.bankOff case final o?)
            'bankOff': {
              'kind': switch (o.kind) { BankDayOffKind.full => 'full', BankDayOffKind.lateEntry => 'late_entry', BankDayOffKind.earlyExit => 'early_exit' },
              'at': o.at,
              'usesMinutes': o.usesMinutes,
            },
        },
        // Só a hora: nem local, nem área.
        'punches': [for (final p in punches) p.recordedAt.toIso8601String()],
      };

  /// null = nada a guardar (quem não trabalha à noite não grava nada).
  static String? encodeAll(List<NightShift> l) => l.isEmpty ? null : jsonEncode([for (final n in l) n._toJson()]);

  /// Conteúdo estragado vale como nada guardado.
  static List<NightShift> decodeAll(String? raw) {
    if (raw == null) return const [];
    try {
      return [for (final j in jsonDecode(raw) as List) _fromJson(j as Map<String, dynamic>)];
    } catch (_) {
      return const [];
    }
  }
}

/// O que guardar depois de ler a jornada [a]: a que começou ontem, como estava,
/// e as da noite de hoje em diante, como o servidor mandou agora.
List<NightShift> nightShiftsToKeep(Attendance a, List<NightShift> saved) => [
      for (final link in a.links) ...[
        ?_startedYesterday(a, link, saved),
        for (final d in link.days)
          if (_endsNextDay(d))
            NightShift(
              linkId: link.employmentLinkId,
              day: d,
              punches: d.date == a.today ? splitNight(a, link, saved).today : const [],
            ),
      ],
    ];

/// Separa a jornada da noite que começou ontem e os pontos que são de hoje. A
/// batida da madrugada volta para a noite, como na apuração do servidor; as que
/// sobram recomeçam a alternância (a 1ª é a entrada).
({DayPlan? night, List<PunchRecord> ofNight, List<PunchRecord> today}) splitNight(Attendance a, LinkAttendance link, List<NightShift> saved) {
  final today = [...link.punchesToday.where((p) => p.confirmed)]..sort((x, y) => x.recordedAt.compareTo(y.recordedAt));
  final n = _startedYesterday(a, link, saved);
  if (n == null) return (night: null, ofNight: const [], today: today);
  final until = plannedMarks(n.day).last.$2.add(nightMargin);
  // Hora civil da operação (UTC−3 fixo), como nos demais avisos.
  bool early(PunchRecord p) => !p.recordedAt.toUtc().subtract(const Duration(hours: 3)).isAfter(until);
  // Sem a entrada de ontem, a batida é de hoje (regra do servidor). Ela pode ter
  // sido no tablet, sem o app saber: já havendo batida, a noite não toca mais.
  if (n.punches.isEmpty) return (night: today.any(early) ? null : n.day, ofNight: const [], today: today);
  final moved = today.where(early).toList();
  if (moved.isEmpty) return (night: n.day, ofNight: n.punches, today: today);
  return (night: n.day, ofNight: _alternate([...n.punches, ...moved]), today: _alternate(today.skip(moved.length).toList()));
}

NightShift? _startedYesterday(Attendance a, LinkAttendance link, List<NightShift> saved) {
  final yesterday = DateTime.parse('${a.today}T00:00:00Z').subtract(const Duration(days: 1)).toIso8601String().substring(0, 10);
  return saved.where((n) => n.linkId == link.employmentLinkId && n.day.date == yesterday && _endsNextDay(n.day)).firstOrNull;
}

bool _endsNextDay(DayPlan d) => d.agreedOvernight && plannedMarks(d).isNotEmpty;

List<PunchRecord> _alternate(List<PunchRecord> punches) => [
      for (final (i, p) in punches.indexed) _punch(p.recordedAt, i.isEven ? PunchKind.entry : PunchKind.exit),
    ];

/// Só o que os avisos usam: a hora e o tipo.
PunchRecord _punch(DateTime at, [PunchKind kind = PunchKind.entry]) =>
    PunchRecord(id: '', kind: kind, recordedAt: at, status: PunchStatus.confirmed, verdict: LocationVerdict.inside);
