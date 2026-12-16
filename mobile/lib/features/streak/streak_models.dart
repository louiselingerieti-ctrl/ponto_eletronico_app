/// Ofensiva e assiduidade do PRÓPRIO colaborador (GET /v1/me/attendance-score).
/// A conta é do servidor, com a mesma regra do score do portal; o app só mostra.
/// Regra da ofensiva (decidida em 10/12/2026): só a falta apaga; atraso não
/// apaga; atestado, férias, folga e feriado pausam; hoje sem ponto ainda não
/// apaga. Da justificativa do RH o app vê só "Justificado pelo RH", nunca o motivo.
library;

/// lit = trabalhou (sol aceso); missed = falta; pending = hoje, ainda sem
/// ponto; paused = afastado ou folga do banco; rest = folga, feriado ou sem escala.
enum StreakDayState {
  lit,
  missed,
  pending,
  paused,
  rest;

  static StreakDayState parse(Object? v) => switch (v) {
        'lit' => lit,
        'missed' => missed,
        'pending' => pending,
        'paused' => paused,
        _ => rest,
      };
}

/// active = valendo; pending = valendo, falta o ponto de hoje; paused =
/// afastado ou de folga do banco hoje; lost = a última falta zerou; none = ainda sem dia com ponto.
enum StreakStatus {
  active,
  pending,
  paused,
  lost,
  none;

  static StreakStatus parse(Object? v) => switch (v) {
        'active' => active,
        'pending' => pending,
        'paused' => paused,
        'lost' => lost,
        _ => none,
      };
}

class StreakDay {
  const StreakDay(this.date, this.state);

  /// AAAA-MM-DD.
  final String date;
  final StreakDayState state;

  /// Letra do dia da semana (D S T Q Q S S).
  String get weekdayLetter {
    final d = DateTime.utc(int.parse(date.substring(0, 4)), int.parse(date.substring(5, 7)), int.parse(date.substring(8, 10)));
    return const ['S', 'T', 'Q', 'Q', 'S', 'S', 'D'][d.weekday - 1];
  }
}

enum OccurrenceKind {
  absence,
  lateEntry,
  missingExit,
  breakMissing,
  included;

  static OccurrenceKind? parse(Object? v) => switch (v) {
        'absence' => absence,
        'late' => lateEntry,
        'missing_exit' => missingExit,
        'break_missing' => breakMissing,
        'included' => included,
        _ => null,
      };
}

class Occurrence {
  const Occurrence({required this.date, required this.kind, required this.excused, this.lateMin});
  final String date;
  final OccurrenceKind kind;
  final int? lateMin;

  /// Justificado pelo RH: atraso não tira pontos; batida esquecida vale meio dia. O motivo não vem.
  final bool excused;

  String get label => switch (kind) {
        OccurrenceKind.absence => 'Falta',
        OccurrenceKind.lateEntry => 'Atraso de ${lateMin ?? 0} min na entrada',
        OccurrenceKind.missingExit => 'Saída não batida',
        OccurrenceKind.breakMissing => 'Intervalo não batido',
        OccurrenceKind.included => 'Batida incluída ou corrigida por ajuste',
      };

  /// 03/12.
  String get shortDate => '${date.substring(8, 10)}/${date.substring(5, 7)}';
}

enum ScoreTier {
  great('Excelente'),
  good('Bom'),
  attention('Pede atenção');

  const ScoreTier(this.label);
  final String label;

  static ScoreTier? parse(Object? v) => switch (v) {
        'great' => great,
        'good' => good,
        'attention' => attention,
        _ => null,
      };
}

class ScoreParts {
  const ScoreParts({required this.onTime, required this.presence, required this.complete});
  final double onTime, presence, complete;
}

class MonthScore {
  const MonthScore({
    required this.from,
    required this.to,
    required this.score,
    required this.tier,
    required this.parts,
    required this.scheduledDays,
    required this.presentDays,
    required this.absences,
    required this.onTimeDays,
    required this.completeDays,
    this.justifiedDays = 0,
    required this.achievements,
    required this.occurrences,
  });
  final String from, to;

  /// null = nenhum dia de trabalho previsto até ontem neste mês.
  final int? score;
  final ScoreTier? tier;
  final ScoreParts? parts;
  final int scheduledDays, presentDays, absences, onTimeDays, completeDays;

  /// Dias com batida esquecida justificada pelo RH: cada um vale meio dia em
  /// "ponto completo" (14/12/2026). Servidor antigo não manda: 0.
  final int justifiedDays;
  final List<String> achievements;
  final List<Occurrence> occurrences;
}

class AttendanceScore {
  const AttendanceScore({required this.today, required this.current, required this.best, required this.status, required this.recent, required this.month});
  final String today;
  final int current;
  final int best;
  final StreakStatus status;
  final List<StreakDay> recent;
  final MonthScore month;

  /// O sol do Início aceso (há ofensiva valendo, mesmo pausada).
  bool get lit => current > 0;

  String get title => switch (status) {
        StreakStatus.paused => 'Ofensiva pausada: ${_days(current)}',
        StreakStatus.lost || StreakStatus.none => 'Comece uma nova ofensiva',
        _ => '${_days(current)} de ofensiva',
      };

  String get message => switch (status) {
        StreakStatus.active => 'Você está em dia. Volte no próximo dia de trabalho para manter o sol aceso.',
        StreakStatus.pending => 'Hoje ainda não tem batida. O sol de hoje acende quando você registrar o ponto.',
        StreakStatus.paused => 'Você está afastado ou de folga do banco de horas. A ofensiva fica guardada e continua quando você voltar.',
        StreakStatus.lost => 'Um dia de trabalho passou sem nenhuma batida. Bata o ponto no próximo dia de trabalho para acender o primeiro sol.',
        StreakStatus.none => 'Cada dia de trabalho com ponto batido acende um sol.',
      };

  static String _days(int n) => n == 1 ? '1 dia' : '$n dias';
}

/// "34,3" (uma casa, vírgula; sem casa quando é inteiro).
String scorePart(double v) {
  final r = (v * 10).round() / 10;
  return r == r.roundToDouble() ? r.toInt().toString() : r.toStringAsFixed(1).replaceAll('.', ',');
}

/// Nome do mês da data AAAA-MM-DD, em minúsculas.
String monthName(String date) => const [
      'janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', //
      'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro',
    ][int.parse(date.substring(5, 7)) - 1];
