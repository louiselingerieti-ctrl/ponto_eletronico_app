import '../records/history_model.dart' show civilSp, clockSp;
import 'overtime_models.dart' show minutesText;

/// Equipe hoje: a situação de cada pessoa, calculada pelo SERVIDOR com a
/// mesma regra da Visão geral do portal. Aqui só se escolhe o texto.
enum TeamStatus { working, onBreak, finished, noRecordYet, possibleDayOff, onLeave, dayOff }

/// Cor do selo.
enum TeamTone { ok, neutral, warn, danger }

class TeamPerson {
  const TeamPerson({
    required this.employmentLinkId,
    required this.name,
    required this.status,
    required this.date,
    this.late = false,
    this.lateMin,
    this.overdue = false,
    this.punchedOnLeave = false,
    this.punchedUnscheduled = false,
    this.firstEntryAt,
    this.lastPunchAt,
    this.shiftStart,
    this.leaveUntil,
  });

  final String employmentLinkId;
  final String name;
  final TeamStatus status;

  /// O dia da consulta, AAAA-MM-DD.
  final String date;

  /// A primeira entrada passou da tolerância.
  final bool late;
  final int? lateMin;

  /// Já devia ter entrado e não há registro.
  final bool overdue;
  final bool punchedOnLeave;
  final bool punchedUnscheduled;
  final DateTime? firstEntryAt;

  /// Última batida, de hoje ou de ONTEM.
  final DateTime? lastPunchAt;
  final String? shiftStart;
  final String? leaveUntil;

  bool get needsAttention => overdue || late || punchedOnLeave || punchedUnscheduled;

  String get initials {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.first.isEmpty) return '?';
    return (parts.first[0] + (parts.length > 1 ? parts.last[0] : '')).toUpperCase();
  }

  (String, TeamTone) get badge {
    if (punchedOnLeave) return ('Bateu afastado', TeamTone.warn);
    if (overdue) return ('Sem registro', TeamTone.danger);
    if (late) return (lateMin == null ? 'Atrasou' : 'Atrasou ${minutesText(lateMin!)}', TeamTone.warn);
    if (punchedUnscheduled) return ('Sem escala', TeamTone.warn);
    return switch (status) {
      TeamStatus.working => ('Trabalhando', TeamTone.ok),
      TeamStatus.onBreak => ('Intervalo', TeamTone.neutral),
      TeamStatus.finished => ('Encerrou', TeamTone.neutral),
      TeamStatus.noRecordYet => ('A começar', TeamTone.neutral),
      TeamStatus.possibleDayOff => ('Folga a definir', TeamTone.neutral),
      TeamStatus.onLeave => ('Afastado', TeamTone.neutral),
      TeamStatus.dayOff => ('Folga', TeamTone.neutral),
    };
  }

  String _clock(DateTime at) => '${civilSp(at) == date ? '' : 'ontem '}às ${clockSp(at)}';

  String get _entered {
    final first = firstEntryAt, last = lastPunchAt;
    if (first != null) return 'Entrou às ${clockSp(first)}';
    return last == null ? 'Com registro hoje' : 'Entrou ${_clock(last)}';
  }

  /// A linha de apoio, embaixo do nome.
  String get detail {
    final last = lastPunchAt;
    if (punchedOnLeave) return '$_entered, mas está afastado';
    if (overdue) return 'Entrada prevista às $shiftStart';
    if (punchedUnscheduled) return '$_entered, sem escala cadastrada';
    final now = switch (status) {
      TeamStatus.onBreak when last != null => 'no intervalo desde ${clockSp(last)}',
      TeamStatus.finished when last != null => 'saiu ${_clock(last)}',
      _ => null,
    };
    if (late) return [_entered, if (shiftStart != null) 'previsto $shiftStart', ?now].join(' · ');
    return switch (status) {
      TeamStatus.working => _entered,
      TeamStatus.onBreak || TeamStatus.finished => now == null ? _entered : '${now[0].toUpperCase()}${now.substring(1)}',
      TeamStatus.noRecordYet => shiftStart == null ? 'Ainda sem registro' : 'Entrada prevista às $shiftStart',
      TeamStatus.possibleDayOff => 'Sem registro, pode ser a folga da semana',
      TeamStatus.onLeave => leaveUntil == null ? 'Sem data de retorno' : 'Até ${leaveUntil!.substring(8, 10)}/${leaveUntil!.substring(5, 7)}',
      TeamStatus.dayOff => 'Não trabalha hoje',
    };
  }
}

class TeamToday {
  const TeamToday({required this.date, required this.asOf, required this.people, this.holidayName});
  final String date;
  final DateTime asOf;
  final String? holidayName;
  final List<TeamPerson> people;

  /// Junta as empresas visíveis numa lista só, por nome.
  static TeamToday? merge(List<TeamToday> all) {
    if (all.isEmpty) return null;
    return TeamToday(
      date: all.first.date,
      // A hora mostrada é a da parte mais antiga.
      asOf: all.map((t) => t.asOf).reduce((a, b) => a.isBefore(b) ? a : b),
      holidayName: all.map((t) => t.holidayName).nonNulls.firstOrNull,
      people: [for (final t in all) ...t.people]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
    );
  }

  int count(Set<TeamStatus> s) => people.where((p) => s.contains(p.status)).length;
  int get lateCount => people.where((p) => p.late).length;
  bool get anyOverdue => people.any((p) => p.overdue);

  /// Quem já devia ter entrado vem primeiro.
  List<TeamPerson> get attention => [
    for (final p in people)
      if (p.overdue) p,
    for (final p in people)
      if (p.needsAttention && !p.overdue) p,
  ];
  List<TeamPerson> get others => [
    for (final p in people)
      if (!p.needsAttention) p,
  ];
}
