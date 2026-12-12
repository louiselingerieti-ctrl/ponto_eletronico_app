import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_roles.dart';
import 'package:flutter_test/flutter_test.dart';

/// Escala de exemplo: 08:00 às 17:00, almoço 12:00 às 13:00 (fuso da operação, UTC−3).
const plan = DayPlan(
  date: '2026-12-12',
  kind: DayKind.work,
  startsAt: '08:00',
  endsAt: '17:00',
  breaks: [BreakPlan(startsAt: '12:00', endsAt: '13:00')],
);

/// HH:MM no fuso da operação → instante real (UTC).
DateTime at(String hm) => DateTime.utc(2026, 12, 12, int.parse(hm.substring(0, 2)) + 3, int.parse(hm.substring(3, 5)));
DayPunch inAt(String hm) => (at: at(hm), kind: PunchKind.entry);
DayPunch outAt(String hm) => (at: at(hm), kind: PunchKind.exit);

void main() {
  test('dia completo: entrada, saída para o almoço, volta do almoço, saída do expediente', () {
    expect(dayRoles([inAt('08:01'), outAt('12:02'), inAt('13:00'), outAt('17:03')], plan: plan, closed: true),
        [PunchRole.entry, PunchRole.lunchOut, PunchRole.lunchIn, PunchRole.end]);
  });

  test('sem escala (histórico de dias passados): a saída com volta é o almoço; a última é a do expediente', () {
    expect(dayRoles([inAt('08:01'), outAt('12:02'), inAt('13:00'), outAt('17:03')], closed: true),
        [PunchRole.entry, PunchRole.lunchOut, PunchRole.lunchIn, PunchRole.end]);
    expect(dayRoles([inAt('07:58'), outAt('17:05')], closed: true), [PunchRole.entry, PunchRole.end]);
  });

  test('duas pausas: a 1ª é o almoço, a 2ª é intervalo', () {
    expect(dayRoles([inAt('08:00'), outAt('10:00'), inAt('10:15'), outAt('12:00'), inAt('13:00'), outAt('17:00')], closed: true), [
      PunchRole.entry,
      PunchRole.lunchOut,
      PunchRole.lunchIn,
      PunchRole.breakOut,
      PunchRole.breakIn,
      PunchRole.end,
    ]);
  });

  test('hoje, última saída ainda sem volta: na janela do almoço é almoço; no fim da tarde é expediente', () {
    expect(dayRoles([inAt('08:01'), outAt('12:02')], plan: plan).last, PunchRole.lunchOut);
    expect(dayRoles([inAt('08:01'), outAt('14:59')], plan: plan).last, PunchRole.lunchOut);
    // Meio do caminho entre a volta (13:00) e o fim (17:00) = 15:00.
    expect(dayRoles([inAt('08:01'), outAt('15:00')], plan: plan).last, PunchRole.end);
    // Esqueceu de bater o almoço.
    expect(dayRoles([inAt('08:01'), outAt('16:58')], plan: plan).last, PunchRole.end);
    // Saiu cedo demais para ser almoço (mais de 2 h antes).
    expect(dayRoles([inAt('08:01'), outAt('09:30')], plan: plan).last, PunchRole.end);
    // Já almoçou: a próxima saída é a do expediente.
    expect(dayRoles([inAt('08:01'), outAt('12:00'), inAt('13:00'), outAt('14:00')], plan: plan).last, PunchRole.end);
  });

  test('hoje, escala sem horário de almoço: a 1ª saída é a do expediente', () {
    const noBreak = DayPlan(date: '2026-12-12', kind: DayKind.work, startsAt: '08:00', endsAt: '17:00');
    expect(dayRoles([inAt('08:01'), outAt('12:02')], plan: noBreak).last, PunchRole.end);
    expect(dayRoles([inAt('08:01'), outAt('12:02')]).last, PunchRole.end);
  });

  test('duas saídas seguidas (entrada no meio esquecida): a do meio fica só "Saída"', () {
    expect(dayRoles([inAt('08:00'), outAt('12:00'), outAt('17:00')], closed: true), [PunchRole.entry, PunchRole.exit, PunchRole.end]);
  });

  test('próxima batida e o horário previsto', () {
    expect(nextRole(const [], PunchKind.entry, plan: plan, now: at('07:58')), PunchRole.entry);
    expect(nextRole([inAt('08:01')], PunchKind.exit, plan: plan, now: at('12:01')), PunchRole.lunchOut);
    expect(nextRole([inAt('08:01'), outAt('12:02')], PunchKind.entry, plan: plan, now: at('12:59')), PunchRole.lunchIn);
    expect(nextRole([inAt('08:01'), outAt('12:02'), inAt('13:00')], PunchKind.exit, plan: plan, now: at('17:02')), PunchRole.end);
    expect(nextRole([inAt('08:01')], PunchKind.exit, plan: plan, now: at('16:58')), PunchRole.end);
    expect(plannedTime(plan, PunchRole.lunchOut), '12:00');
    expect(plannedTime(plan, PunchRole.lunchIn, pausesDone: 1), '13:00');
    expect(plannedTime(plan, PunchRole.end, pausesDone: 1), '17:00');
    expect(plannedTime(null, PunchRole.end), isNull);
  });
}
