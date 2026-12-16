import 'punch_models.dart';

/// O papel de cada batida no dia, para a pessoa não confundir a saída para o
/// almoço com a saída do expediente. Só muda o NOME na tela: quem decide se a
/// batida é entrada ou saída continua sendo o servidor, pela sequência (como
/// no terminal), e o comprovante oficial (AFD) segue dizendo Entrada/Saída.
enum PunchRole {
  entry('Entrada'),
  lunchOut('Saída para o almoço'),
  lunchIn('Volta do almoço'),
  breakOut('Saída para o intervalo'),
  breakIn('Volta do intervalo'),
  end('Saída do expediente'),

  /// Saída que não dá para classificar (duas saídas seguidas, sem entrada no meio).
  exit('Saída');

  const PunchRole(this.label);
  final String label;

  bool get isEntry => this == entry || this == lunchIn || this == breakIn;
  bool get isBreakOut => this == lunchOut || this == breakOut;
}

/// Uma batida do dia, na ordem: o instante real e o tipo decidido pelo servidor.
typedef DayPunch = ({DateTime at, PunchKind kind});

/// Os papéis das batidas de UM dia, na mesma ordem de [punches] (ordenadas
/// pelo horário).
///
/// - Uma saída seguida de uma entrada é uma pausa: a 1ª é o almoço, as
///   outras são intervalo; a entrada seguinte é a volta.
/// - A última saída de um dia já encerrado ([closed]) é a do expediente.
/// - A última saída de HOJE (ainda sem volta) é almoço só se a escala tem
///   almoço ainda não feito e o horário cai na janela dele (de 2 h antes do
///   início até o meio do caminho entre a volta prevista e o fim do
///   expediente); senão é a do expediente. Assim quem esqueceu de bater o
///   almoço não vê "Saída para o almoço" no fim do dia.
List<PunchRole> dayRoles(List<DayPunch> punches, {DayPlan? plan, bool closed = false}) {
  final roles = <PunchRole>[];
  var pauses = 0;
  for (var i = 0; i < punches.length; i++) {
    final p = punches[i];
    if (p.kind == PunchKind.entry) {
      final prev = roles.isEmpty ? null : roles.last;
      roles.add(prev == PunchRole.lunchOut
          ? PunchRole.lunchIn
          : prev == PunchRole.breakOut
              ? PunchRole.breakIn
              : PunchRole.entry);
      continue;
    }
    final isLast = i == punches.length - 1;
    final PunchRole role;
    if (!isLast && punches[i + 1].kind == PunchKind.entry) {
      role = pauses == 0 ? PunchRole.lunchOut : PunchRole.breakOut;
    } else if (!isLast) {
      role = PunchRole.exit;
    } else if (!closed && _inPauseWindow(plan, p.at, pauses)) {
      role = pauses == 0 ? PunchRole.lunchOut : PunchRole.breakOut;
    } else {
      role = PunchRole.end;
    }
    if (role.isBreakOut) pauses++;
    roles.add(role);
  }
  return roles;
}

/// O papel da PRÓXIMA batida de hoje, se ela fosse feita agora ([now]), com o
/// tipo que o servidor anunciou ([nextKind]).
PunchRole nextRole(List<DayPunch> punches, PunchKind nextKind, {DayPlan? plan, required DateTime now}) =>
    dayRoles([...punches, (at: now, kind: nextKind)], plan: plan).last;

/// O horário previsto da batida com este papel na escala de hoje (HH:MM), se houver.
String? plannedTime(DayPlan? plan, PunchRole role, {int pausesDone = 0}) {
  if (plan == null || plan.kind != DayKind.work) return null;
  final breaks = plan.agreedBreaks;
  final b = pausesDone < breaks.length ? breaks[pausesDone] : null;
  return switch (role) {
    PunchRole.entry => plan.agreedStart,
    PunchRole.lunchOut || PunchRole.breakOut => b?.startsAt,
    PunchRole.lunchIn || PunchRole.breakIn => pausesDone > 0 && pausesDone - 1 < breaks.length ? breaks[pausesDone - 1].endsAt : null,
    PunchRole.end => plan.agreedEnd,
    PunchRole.exit => null,
  };
}

/// Hora "ingênua" no fuso da operação (UTC−3 fixo, sem horário de verão), a
/// mesma aproximação dos avisos do ponto.
DateTime _operationTime(DateTime at) => at.toUtc().subtract(const Duration(hours: 3));

bool _inPauseWindow(DayPlan? plan, DateTime at, int pausesDone) {
  if (plan == null) return false;
  final marks = plannedMarks(plan);
  final outs = [for (final m in marks) if (m.$1 == PunchMark.breakOut) m.$2];
  final ins = [for (final m in marks) if (m.$1 == PunchMark.breakIn) m.$2];
  if (pausesDone >= outs.length || pausesDone >= ins.length) return false;
  final end = marks.last.$2;
  final from = outs[pausesDone].subtract(const Duration(hours: 2));
  final until = ins[pausesDone].add(end.difference(ins[pausesDone]) ~/ 2);
  final t = _operationTime(at);
  return !t.isBefore(from) && t.isBefore(until);
}
