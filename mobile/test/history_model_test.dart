import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_roles.dart';
import 'package:casa_futuro_colaborador/features/records/history_calendar.dart';
import 'package:casa_futuro_colaborador/features/records/history_model.dart';
import 'package:casa_futuro_colaborador/features/records/records_models.dart';
import 'package:casa_futuro_colaborador/features/streak/streak_models.dart';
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

  test('dias do mais recente ao mais antigo; no dia, da batida mais recente para a primeira; correções aprovadas aplicadas', () {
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
    expect(days[1].entries.map((e) => e.time), ['17:00', '12:00', '08:00'], reason: 'a mais recente primeiro');
    final ten = days[1].entries.reversed.toList();
    expect(ten.map((e) => e.time), ['08:00', '12:00', '17:00']);
    expect(ten[0].situation, 'Válida');
    expect(ten[0].ok, isTrue);
    expect(ten[1].origin, 'Incluída por ajuste');
    expect(ten[1].situation, 'Incluída por ajuste');
    expect(ten[1].note, 'Aprovada por Pessoa RH: Esqueci.');
    expect(ten[2].situation, 'Desconsiderada por ajuste');
    expect(ten[2].note, 'Desconsiderada por Pessoa RH: Repetida.');
  });

  test('confirmada com foto pela própria pessoa: conta no dia e não diz que alguém aprovou', () {
    final effects = AttendanceEffects(included: [
      IncludedEffect(adjustmentId: 'x', workDate: '2026-11-10', at: DateTime.utc(2026, 11, 10, 15), reason: 'Começou a bater às 12:00 dentro da área e confirmou com foto.', decidedByName: 'Ana', selfConfirmed: true)
    ]);
    final day = buildHistory([p('a', DateTime.utc(2026, 11, 10, 11))], effects).single;
    final e = day.entries.first;
    expect((e.situation, e.ok, e.note), ('Confirmada com foto', true, 'Começou a bater às 12:00 dentro da área e confirmou com foto.'));
    expect(dayMark('2026-11-10', day, today: '2026-11-11'), DayMark.corrected);
    expect(daySummary(day), '2 batidas · 4h00');
  });

  test('correção de uma correção: a batida incluída e depois desconsiderada continua, mas não vale', () {
    final effects = AttendanceEffects(
      included: [
        IncludedEffect(itemId: 'i1', adjustmentId: 'x', workDate: '2026-11-10', at: DateTime.utc(2026, 11, 10, 11, 30), reason: 'Esqueci.', decidedByName: 'Pessoa RH'),
        IncludedEffect(itemId: 'i2', adjustmentId: 'y', workDate: '2026-11-10', at: DateTime.utc(2026, 11, 10, 11), reason: 'Era 08:00.', decidedByName: 'Pessoa RH'),
      ],
      disregarded: const [DisregardedEffect(punchId: 'i1', workDate: '2026-11-10', reason: 'Era 08:00.', decidedByName: 'Pessoa RH')],
    );
    final e = buildHistory(const [], effects).single.entries.reversed.toList();
    expect(e.map((x) => x.time), ['08:00', '08:30']);
    expect(e[0].situation, 'Incluída por ajuste');
    expect(e[0].ok, isTrue);
    expect(e[1].situation, 'Desconsiderada por ajuste');
    expect(e[1].ok, isFalse);
    expect(e[1].note, 'Desconsiderada por Pessoa RH: Era 08:00.');
  });

  test('origem e sinalizações como no portal', () {
    final days = buildHistory([
      p('t1', DateTime.utc(2026, 11, 10, 11), terminal: true, verdict: LocationVerdict.unavailable, area: null),
      p('t2', DateTime.utc(2026, 11, 10, 12), terminal: true, byCode: true, notThePerson: true, verdict: LocationVerdict.unavailable, area: null),
      p('a1', DateTime.utc(2026, 11, 10, 13), verdict: LocationVerdict.outside, distance: 900),
      p('a2', DateTime.utc(2026, 11, 10, 14), mock: true),
    ], const AttendanceEffects());
    final e = days.single.entries.reversed.toList();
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
    final e = days.single.entries.reversed.toList();
    expect(e[0].receiptPunchId, 'a');
    expect(e[0].nsr, 7);
    expect(e[1].receiptPunchId, isNull);
  });

  test('papel de cada batida: almoço e fim do expediente nos dias encerrados; hoje sem escala, a última saída fica "Saída"', () {
    final ontem = [
      p('a', DateTime.utc(2026, 11, 10, 11)),
      p('b', DateTime.utc(2026, 11, 10, 15), kind: PunchKind.exit),
      p('c', DateTime.utc(2026, 11, 10, 16)),
      p('d', DateTime.utc(2026, 11, 10, 20), kind: PunchKind.exit),
    ];
    final hoje = [
      p('e', DateTime.utc(2026, 11, 11, 11)),
      p('f', DateTime.utc(2026, 11, 11, 15), kind: PunchKind.exit),
      p('g', DateTime.utc(2026, 11, 11, 15, 30), kind: PunchKind.exit, confirmed: false),
    ];
    final days = buildHistory([...ontem, ...hoje], const AttendanceEffects(included: [], disregarded: []), today: '2026-11-11');
    expect(days[1].entries.map((e) => e.title), ['Saída do expediente', 'Volta do almoço', 'Saída para o almoço', 'Entrada']);
    expect(days[0].entries.map((e) => e.title), ['Saída', 'Saída', 'Entrada']);
    expect(days[0].entries[0].role, isNull, reason: 'a provisória não ganha papel');

    final comEscala = buildHistory(hoje, const AttendanceEffects(included: [], disregarded: []),
        today: '2026-11-11', live: const {'f': PunchRole.lunchOut});
    expect(comEscala.single.entries[1].title, 'Saída para o almoço');
  });

  group('batida esquecida', () {
    const none = AttendanceEffects();
    Occurrence o(String date, OccurrenceKind kind, {bool excused = false}) => Occurrence(date: date, kind: kind, excused: excused);
    ServerGaps server(List<Occurrence> occ) => ServerGaps(from: '2026-11-01', to: '2026-11-10', occurrences: occ);

    test('fora do que o servidor apurou: só a batida sem par, e nunca hoje', () {
      final days = buildHistory([
        p('a', DateTime.utc(2026, 10, 30, 11)),
        p('b', DateTime.utc(2026, 10, 29, 11)),
        p('c', DateTime.utc(2026, 10, 29, 20), kind: PunchKind.exit),
        p('d', DateTime.utc(2026, 11, 11, 11)),
      ], none, today: '2026-11-11');
      expect({for (final d in days) d.date: d.gap}, {'2026-11-11': null, '2026-10-30': DayGap.unpaired, '2026-10-29': null});
    });

    test('no mês apurado quem diz é o servidor; justificado pelo RH não avisa', () {
      final days = buildHistory([
        p('a', DateTime.utc(2026, 11, 10, 11)),
        p('b', DateTime.utc(2026, 11, 10, 20), kind: PunchKind.exit),
        p('c', DateTime.utc(2026, 11, 9, 11)),
        p('e', DateTime.utc(2026, 11, 6, 11)),
      ], none, today: '2026-11-11', server: server([
        o('2026-11-10', OccurrenceKind.breakMissing),
        o('2026-11-09', OccurrenceKind.missingExit, excused: true),
        o('2026-11-06', OccurrenceKind.lateEntry),
      ]));
      expect({for (final d in days) d.date: d.gap}, {'2026-11-10': DayGap.breakMissing, '2026-11-09': null, '2026-11-06': null});
    });

    test('dia de trabalho sem batida entra na lista (só a partir de from); pedido aguardando marca o dia', () {
      final days = buildHistory(const [], none,
          today: '2026-11-11', from: '2026-11-05', requested: {'2026-11-07'},
          server: server([o('2026-11-07', OccurrenceKind.absence), o('2026-11-03', OccurrenceKind.absence)]));
      expect(days.single.date, '2026-11-07');
      expect(days.single.entries, isEmpty);
      expect(days.single.gap, DayGap.absence);
      expect(days.single.requested, isTrue);
    });
  });
}
