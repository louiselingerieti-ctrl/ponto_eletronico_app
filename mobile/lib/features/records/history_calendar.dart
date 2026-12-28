import 'history_model.dart';

/// Histórico em calendário: o mês em grade (semana começando no domingo) e
/// um marcador por dia, tirado das MESMAS regras da lista (esquecido,
/// corrigido). Datas civis AAAA-MM-DD.

/// O que o ponto de um dia mostra no calendário.
enum DayMark {
  /// Batidas em ordem.
  complete('batidas em ordem'),

  /// Batida esquecida (o aviso de correção da lista).
  forgot('batida esquecida'),

  /// Um ajuste aprovado incluiu ou desconsiderou batida, e o dia ficou em ordem.
  corrected('corrigido pelo RH'),

  /// Sem batida e sem nada faltando: folga, feriado ou afastamento.
  empty('sem batida'),

  /// Ainda não chegou.
  future('dia futuro');

  const DayMark(this.spoken);

  /// Como o leitor de tela fala o dia.
  final String spoken;
}

const _adjusted = {'Incluída por ajuste', 'Confirmada com foto', 'Desconsiderada por ajuste'};
const _counts = {'Válida', 'Incluída por ajuste', 'Confirmada com foto'};

DayMark dayMark(String date, HistoryDay? day, {required String today}) {
  if (date.compareTo(today) > 0) return DayMark.future;
  if (day == null) return DayMark.empty;
  if (day.gap != null) return DayMark.forgot;
  if (day.entries.isEmpty) return DayMark.empty;
  if (day.entries.any((e) => _adjusted.contains(e.situation))) return DayMark.corrected;
  return DayMark.complete;
}

String _two(int v) => v.toString().padLeft(2, '0');

/// "2026-12-01" do mês da data.
String monthOf(String date) => '${date.substring(0, 7)}-01';

/// Primeiro dia do mês [n] meses depois (negativo = antes).
String addMonths(String month, int n) {
  final y = int.parse(month.substring(0, 4)), m = int.parse(month.substring(5, 7)) - 1 + n;
  final yy = y + (m / 12).floor(), mm = m % 12 + 1;
  return '$yy-${_two(mm)}-01';
}

/// Último dia do mês.
String monthLast(String month) => addDays(addMonths(month, 1), -1);

const _months = ['Janeiro', 'Fevereiro', 'Março', 'Abril', 'Maio', 'Junho', 'Julho', 'Agosto', 'Setembro', 'Outubro', 'Novembro', 'Dezembro'];

/// "Dezembro de 2026"
String monthTitle(String month) => '${_months[int.parse(month.substring(5, 7)) - 1]} de ${month.substring(0, 4)}';

/// As semanas do mês, de domingo a sábado; null = casa fora do mês.
List<List<String?>> monthWeeks(String month) {
  final first = DateTime.utc(int.parse(month.substring(0, 4)), int.parse(month.substring(5, 7)));
  final lead = first.weekday % 7; // DateTime: segunda = 1 … domingo = 7
  final last = int.parse(monthLast(month).substring(8, 10));
  final cells = <String?>[for (var i = 0; i < lead; i++) null, for (var d = 1; d <= last; d++) '${month.substring(0, 8)}${_two(d)}'];
  while (cells.length % 7 != 0) {
    cells.add(null);
  }
  return [for (var i = 0; i < cells.length; i += 7) cells.sublist(i, i + 7)];
}

/// "3 batidas · 4h02": as batidas que valem e o tempo entre entrada e saída
/// (pares em ordem; a batida sem par não soma).
String daySummary(HistoryDay day) {
  final valid = day.entries.where((e) => _counts.contains(e.situation)).map((e) => e.at).toList()..sort();
  var worked = Duration.zero;
  for (var i = 0; i + 1 < valid.length; i += 2) {
    worked += valid[i + 1].difference(valid[i]);
  }
  final n = valid.length;
  final count = n == 1 ? '1 batida' : '$n batidas';
  if (worked == Duration.zero) return count;
  final h = worked.inHours, m = worked.inMinutes % 60;
  return '$count · ${h == 0 ? '${m}min' : '${h}h${_two(m)}'}';
}
