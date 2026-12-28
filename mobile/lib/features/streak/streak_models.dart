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
  const Occurrence({required this.date, required this.kind, required this.excused, this.lateMin, this.points});
  final String date;
  final OccurrenceKind kind;
  final int? lateMin;

  /// Justificado pelo RH: atraso não tira pontos; batida esquecida vale meio dia. O motivo não vem.
  final bool excused;

  /// Quanto tirou na regra por pontos da companhia; null = regra padrão.
  final double? points;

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

/// Regra da nota da companhia (23/12/2026). points null = padrão, a conta
/// 40/40/20; com pontos, a nota começa em 100 e cada coisa desconta o valor dela.
class ScoreRule {
  const ScoreRule({this.points, this.manualMax = 20});
  final Map<OccurrenceKind, double>? points;

  /// Máximo que as perdas lançadas pelo RH tiram por mês.
  final double manualMax;

  /// O que desconta, do maior para o menor.
  List<MapEntry<OccurrenceKind, double>> get ranked =>
      [...?points?.entries.where((e) => e.value > 0)]..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.index - b.key.index);
}

/// Perda de pontos lançada pelo RH, com o texto escrito para o colaborador ler.
class PointDeduction {
  const PointDeduction({required this.date, required this.name, required this.points, required this.note});
  final String date, name, note;
  final double points;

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

/// Dia em que a entrada passou da tolerância mas não é atraso nem débito: a
/// localização foi identificada na área a tempo.
class Arrival {
  const Arrival({required this.date, required this.locatedAt});
  final String date;

  /// Hora do servidor, em UTC. Não é batida.
  final DateTime locatedAt;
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
    this.rule = const ScoreRule(),
    this.manualLoss = 0,
    this.deductions = const [],
    this.arrivals = const [],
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

  /// Servidor antigo não manda os três: regra padrão, nenhuma perda.
  final ScoreRule rule;

  /// Pontos tirados pelas perdas do RH, já com o limite do mês.
  final double manualLoss;
  final List<PointDeduction> deductions;

  /// Até hoje. Servidor antigo não manda: nenhum.
  final List<Arrival> arrivals;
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

/// "1,8" / "0,45" (até duas casas, vírgula): valor de um desconto.
String pointsText(double v) => v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '').replaceAll('.', ',');

/// Nome do mês da data AAAA-MM-DD, em minúsculas.
String monthName(String date) => const [
      'janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho', //
      'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro',
    ][int.parse(date.substring(5, 7)) - 1];
