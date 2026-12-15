import '../records/history_model.dart' show addDays;

/// Hora a mais: dias encerrados com saldo positivo esperando o RH. Só a
/// aprovada entra no banco de horas. Os minutos e quem pode decidir vêm do
/// SERVIDOR, que recalcula tudo na hora da decisão.
class OvertimeItem {
  const OvertimeItem({
    required this.companyId,
    required this.employmentLinkId,
    required this.personName,
    required this.date,
    required this.plannedMin,
    required this.workedMin,
    required this.pendingMin,
    required this.canDecide,
    required this.asOf,
    this.approvedMin = 0,
    this.rejectedMin = 0,
    this.decidedBefore = false,
    this.viewerCanDecide = true,
    this.expiresOn,
  });

  final String companyId;
  final String employmentLinkId;
  final String personName;

  /// Dia trabalhado, AAAA-MM-DD.
  final String date;
  final int plannedMin;
  final int workedMin;

  /// Minutos ainda sem decisão: é sobre eles que se decide.
  final int pendingMin;
  final int approvedMin;
  final int rejectedMin;

  /// O dia já tinha decisão e o saldo cresceu depois: a nova decisão vale só
  /// para a diferença.
  final bool decidedBefore;

  /// Pode decidir este dia (false no dia da própria pessoa).
  final bool canDecide;

  /// Pode decidir hora a mais nesta empresa (gestor só consulta).
  final bool viewerCanDecide;

  /// Último dia em que o crédito pode ser usado, se aprovado.
  final String? expiresOn;
  final String asOf;

  String get key => '$employmentLinkId|$date';

  /// "Trabalhou 8 h 45 min. O previsto era 8 h."
  String get explain => plannedMin == 0
      ? 'Trabalhou ${minutesText(workedMin)} em dia sem jornada prevista.'
      : 'Trabalhou ${minutesText(workedMin)}. O previsto era ${minutesText(plannedMin)}.';

  /// O que já foi decidido neste dia, quando ele voltou à fila.
  String? get earlier {
    if (!decidedBefore) return null;
    final parts = [
      if (approvedMin > 0) 'já aprovado ${minutesText(approvedMin)}',
      if (rejectedMin > 0) 'já recusado ${minutesText(rejectedMin)}',
    ].join(' · ');
    return 'O saldo deste dia cresceu depois da decisão${parts.isEmpty ? '' : ' ($parts)'}. Agora você decide só a diferença.';
  }

  /// Aviso de prazo: vencido, ou a menos de 30 dias de vencer.
  String? get expiryNotice {
    final e = expiresOn;
    if (e == null) return null;
    final day = '${e.substring(8, 10)}/${e.substring(5, 7)}';
    if (e.compareTo(asOf) < 0) return 'Prazo do banco venceu em $day: se aprovar, vira hora extra a pagar.';
    if (e.compareTo(addDays(asOf, 30)) < 0) return 'Se aprovar, vence em $day.';
    return null;
  }
}

class OvertimeQueue {
  const OvertimeQueue({required this.asOf, required this.items});
  final String asOf;
  final List<OvertimeItem> items;
}

/// "45 min", "1 h" ou "8 h 45 min".
String minutesText(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h $m min';
}
