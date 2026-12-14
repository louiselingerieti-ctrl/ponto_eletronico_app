import 'package:casa_futuro_colaborador/features/records/history_calendar.dart';
import 'package:casa_futuro_colaborador/features/records/history_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Histórico em calendário: grade do mês, marcador do dia e resumo. Dados fictícios.
HistoryEntry e(int hourUtc, {String situation = 'Válida'}) =>
    HistoryEntry(at: DateTime.utc(2026, 12, 10, hourUtc), title: 'x', origin: 'Aplicativo', situation: situation, ok: situation == 'Válida');

void main() {
  test('meses: primeiro e último dia, virada de ano e título', () {
    expect(monthOf('2026-12-14'), '2026-12-01');
    expect(addMonths('2026-12-01', 1), '2027-01-01');
    expect(addMonths('2026-01-01', -1), '2025-12-01');
    expect(addMonths('2026-03-01', -14), '2025-01-01');
    expect(monthLast('2026-02-01'), '2026-02-28');
    expect(monthLast('2028-02-01'), '2028-02-29');
    expect(monthTitle('2026-12-01'), 'Dezembro de 2026');
  });

  test('grade começa no domingo: dezembro de 2026 começa na terça', () {
    final weeks = monthWeeks('2026-12-01');
    expect(weeks, hasLength(5));
    expect(weeks.first, [null, null, '2026-12-01', '2026-12-02', '2026-12-03', '2026-12-04', '2026-12-05']);
    expect(weeks.last, ['2026-12-27', '2026-12-28', '2026-12-29', '2026-12-30', '2026-12-31', null, null]);
    expect(monthWeeks('2026-11-01').first.first, '2026-11-01', reason: 'novembro de 2026 começa no domingo');
  });

  test('marcador do dia segue as regras da lista', () {
    const today = '2026-12-14';
    expect(dayMark('2026-12-15', null, today: today), DayMark.future);
    expect(dayMark('2026-12-13', null, today: today), DayMark.empty);
    expect(dayMark('2026-12-10', HistoryDay('2026-12-10', [e(11), e(20)]), today: today), DayMark.complete);
    expect(dayMark('2026-12-10', HistoryDay('2026-12-10', [e(11)], gap: DayGap.missingExit), today: today), DayMark.forgot);
    expect(dayMark('2026-12-05', const HistoryDay('2026-12-05', [], gap: DayGap.absence), today: today), DayMark.forgot);
    expect(dayMark('2026-12-10', HistoryDay('2026-12-10', [e(11), e(20, situation: 'Incluída por ajuste')]), today: today), DayMark.corrected);
  });

  test('resumo do dia: batidas que valem e tempo entre os pares', () {
    expect(daySummary(HistoryDay('2026-12-10', [e(11), e(15), e(16), e(20, situation: 'Desconsiderada por ajuste')])), '3 batidas · 4h00');
    expect(daySummary(HistoryDay('2026-12-10', [e(11)])), '1 batida');
    expect(daySummary(HistoryDay('2026-12-10', [e(11), e(20)])), '2 batidas · 9h00');
  });
}
