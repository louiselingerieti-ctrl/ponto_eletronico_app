import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:casa_futuro_colaborador/features/records/history_model.dart';
import 'package:casa_futuro_colaborador/features/records/records_models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Dados fictícios.
OwnPunch p(String id, DateTime at, {PunchKind kind = PunchKind.entry, bool confirmed = true, bool terminal = false, bool byCode = false,
        LocationVerdict verdict = LocationVerdict.inside, String? area = 'Loja Centro', int? distance, bool mock = false, bool notThePerson = false, int? nsr = 1}) =>
    OwnPunch(
      id: id,
      kind: kind,
      recordedAt: at,
      workDate: civilSp(at),
      confirmed: confirmed,
      fromTerminal: terminal,
      byCode: byCode,
      verdict: verdict,
      areaName: area,
      distanceM: distance,
      mockLocation: mock,
      notThePerson: notThePerson,
      nsr: confirmed ? nsr : null,
    );

void main() {
  test('horário e dia no fuso da operação (UTC−3), qualquer que seja o fuso do aparelho', () {
    expect(clockSp(DateTime.utc(2026, 11, 11, 2, 5)), '23:05');
    expect(civilSp(DateTime.utc(2026, 11, 11, 2, 5)), '2026-11-10');
    expect(shortDay('2026-11-27'), 'sex, 27/11');
    expect(addDays('2026-11-01', -1), '2026-10-31');
  });

  test('dias do mais recente ao mais antigo; batidas do dia em ordem; correções aprovadas aplicadas', () {
    final punches = [
      p('a', DateTime.utc(2026, 11, 10, 11)),
      p('b', DateTime.utc(2026, 11, 10, 20), kind: PunchKind.exit),
      p('c', DateTime.utc(2026, 11, 11, 11), confirmed: false),
    ];
    final effects = AttendanceEffects(
      included: [IncludedEffect(adjustmentId: 'x', workDate: '2026-11-10', at: DateTime.utc(2026, 11, 10, 15), reason: 'Esqueci.', decidedByName: 'Pessoa RH')],
      disregarded: const [DisregardedEffect(punchId: 'b', workDate: '2026-11-10', reason: 'Repetida.', decidedByName: 'Pessoa RH')],
    );
    final days = buildHistory(punches, effects);
    expect(days.map((d) => d.date), ['2026-11-11', '2026-11-10']);
    expect(days[0].entries.single.situation, 'Provisória (sem selfie)');
    expect(days[0].entries.single.ok, isFalse);
    final ten = days[1].entries;
    expect(ten.map((e) => e.time), ['08:00', '12:00', '17:00']);
    expect(ten[0].situation, 'Válida');
    expect(ten[0].ok, isTrue);
    expect(ten[1].origin, 'Incluída por ajuste');
    expect(ten[1].situation, 'Incluída por ajuste');
    expect(ten[1].note, 'Aprovada por Pessoa RH: Esqueci.');
    expect(ten[2].situation, 'Desconsiderada por ajuste');
    expect(ten[2].note, 'Desconsiderada por Pessoa RH: Repetida.');
  });

  test('origem e sinalizações como no portal', () {
    final days = buildHistory([
      p('t1', DateTime.utc(2026, 11, 10, 11), terminal: true, verdict: LocationVerdict.unavailable, area: null),
      p('t2', DateTime.utc(2026, 11, 10, 12), terminal: true, byCode: true, notThePerson: true, verdict: LocationVerdict.unavailable, area: null),
      p('a1', DateTime.utc(2026, 11, 10, 13), verdict: LocationVerdict.outside, distance: 900),
      p('a2', DateTime.utc(2026, 11, 10, 14), mock: true),
    ], const AttendanceEffects());
    final e = days.single.entries;
    expect(e[0].origin, 'Terminal · rosto');
    expect(e[0].note, isNull, reason: 'terminal não tem localização do aparelho');
    expect(e[1].origin, 'Terminal · código');
    expect(e[1].situation, 'Não reconhecida pelo RH');
    expect(e[2].origin, 'Aplicativo · Loja Centro');
    expect(e[2].note, 'Fora da área de trabalho (a 900 m de Loja Centro) · sinalizado para o RH');
    expect(e[3].note, 'Localização simulada no aparelho · sinalizado para o RH');
  });

  test('comprovante só para o ponto que vale (com NSR)', () {
    final days = buildHistory([
      p('a', DateTime.utc(2026, 11, 10, 11), nsr: 7),
      p('b', DateTime.utc(2026, 11, 10, 12), confirmed: false),
    ], const AttendanceEffects());
    expect(days.single.entries[0].receiptPunchId, 'a');
    expect(days.single.entries[0].nsr, 7);
    expect(days.single.entries[1].receiptPunchId, isNull);
  });
}
