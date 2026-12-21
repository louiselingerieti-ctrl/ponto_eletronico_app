import 'package:casa_futuro_colaborador/app/local_preferences.dart';
import 'package:casa_futuro_colaborador/features/punch/night_shift.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_controller.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'punch_flow_test.dart' show FakeCamera, FakeLocation, FakeReminders;

/// Turno da noite: o servidor só manda de hoje em diante. Depois da meia-noite,
/// o alarme da saída da jornada que começou ontem continua. Dados sintéticos.
const _link = '00000000-0000-4000-8000-0000000000b1';

DayPlan _night(String date, {bool notExpected = false, List<BreakPlan> breaks = const [], BankDayOff? bankOff}) =>
    DayPlan(date: date, kind: DayKind.work, startsAt: '22:00', endsAt: '06:00', overnight: true, notExpected: notExpected, breaks: breaks, bankOff: bankOff);

/// [clock] e as batidas na hora civil da operação (UTC−3). O tipo vem como o
/// servidor grava: alternância dentro do dia civil.
Attendance _att(String clock, {required List<DayPlan> days, List<String> punches = const []}) {
  DateTime at(String s) => DateTime.parse('${s}Z').add(const Duration(hours: 3));
  return Attendance(
    serverTime: at(clock),
    today: clock.substring(0, 10),
    timeZone: 'America/Sao_Paulo',
    faceWindowSeconds: 300,
    links: [
      LinkAttendance(
        employmentLinkId: _link,
        companyName: 'Empresa Exemplo',
        canPunch: true,
        nextKind: PunchKind.entry,
        areas: const [],
        days: days,
        punchesToday: [
          for (final (i, p) in punches.indexed)
            PunchRecord(id: '$i', kind: i.isEven ? PunchKind.entry : PunchKind.exit, recordedAt: at(p), status: PunchStatus.confirmed, verdict: LocationVerdict.inside),
        ],
      ),
    ],
  );
}

class _Gateway implements PunchGateway {
  late Attendance next;
  @override
  Future<Attendance> attendance(String tenantId) async => next;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

void main() {
  const d1 = '2026-11-11', d2 = '2026-11-12', d3 = '2026-11-13';
  late _Gateway server;
  late FakeReminders reminders;
  late MemoryPreferences prefs;

  /// Cada leitura é um app recém-aberto: só o que está no aparelho continua.
  Future<List<String>> open(Attendance a) async {
    server.next = a;
    final c = PunchController(PunchDeps(gateway: server, location: FakeLocation(), camera: FakeCamera(), reminders: reminders, now: () => a.serverTime), preferences: prefs);
    await c.load('t');
    await c.remindersSettled;
    c.dispose();
    expect({for (final r in reminders.scheduled) r.id}.length, reminders.scheduled.length, reason: 'ids únicos');
    return [for (final r in reminders.scheduled) if (r.stage == ReminderStage.onTime) '${r.mark.name} ${r.date} ${r.time}'];
  }

  setUp(() {
    server = _Gateway();
    reminders = FakeReminders()..on = true;
    prefs = MemoryPreferences();
  });

  test('entrou às 22:00 e abriu o app de madrugada: a saída das 06:00 continua, e a entrada da noite seguinte também', () async {
    expect(await open(_att('${d1}T22:01:00', days: [_night(d1), _night(d2)], punches: ['${d1}T22:00:00'])),
        ['exit $d2 06:00', 'entry $d2 22:00', 'exit $d3 06:00']);
    expect(await open(_att('${d2}T01:00:00', days: [_night(d2)])), ['exit $d2 06:00', 'entry $d2 22:00', 'exit $d3 06:00']);
    expect(reminders.scheduled.where((r) => r.exit?.workDate == d1).map((r) => r.stage), [ReminderStage.before, ReminderStage.onTime, ReminderStage.ask, ReminderStage.late]);
  });

  test('bateu a saída de madrugada: ela para, e não conta como a entrada da noite seguinte', () async {
    await open(_att('${d1}T22:01:00', days: [_night(d1), _night(d2)], punches: ['${d1}T22:00:00']));
    expect(await open(_att('${d2}T06:03:00', days: [_night(d2)], punches: ['${d2}T06:02:00'])), ['entry $d2 22:00', 'exit $d3 06:00']);
    // À noite entra de novo (o servidor grava "saída", pela alternância do dia civil).
    expect(await open(_att('${d2}T22:01:00', days: [_night(d2)], punches: ['${d2}T06:02:00', '${d2}T22:00:00'])), ['exit $d3 06:00']);
    // E a madrugada seguinte repete o mesmo caminho.
    expect(await open(_att('${d3}T01:00:00', days: const [DayPlan(date: d3, kind: DayKind.off)])), ['exit $d3 06:00']);
    expect(await open(_att('${d3}T06:01:00', days: const [DayPlan(date: d3, kind: DayKind.off)], punches: ['${d3}T06:00:00'])), isEmpty);
  });

  test('intervalo depois da meia-noite: toca só o que falta', () async {
    const breaks = [BreakPlan(startsAt: '02:00', endsAt: '03:00')];
    await open(_att('${d1}T22:01:00', days: [_night(d1, breaks: breaks)], punches: ['${d1}T22:00:00']));
    const off = [DayPlan(date: d2, kind: DayKind.off)];
    expect(await open(_att('${d2}T00:30:00', days: off)), ['breakOut $d2 02:00', 'breakIn $d2 03:00', 'exit $d2 06:00']);
    expect(await open(_att('${d2}T02:05:00', days: off, punches: ['${d2}T02:00:00'])), ['breakIn $d2 03:00', 'exit $d2 06:00']);
    expect(await open(_att('${d2}T03:05:00', days: off, punches: ['${d2}T02:00:00', '${d2}T03:00:00'])), ['exit $d2 06:00']);
  });

  test('saiu antes da meia-noite: nada toca de madrugada', () async {
    await open(_att('${d1}T23:31:00', days: [_night(d1)], punches: ['${d1}T22:00:00', '${d1}T23:30:00']));
    expect(await open(_att('${d2}T01:00:00', days: const [DayPlan(date: d2, kind: DayKind.off)])), isEmpty);
  });

  test('feriado na noite: só avisa quem entrou', () async {
    const off = [DayPlan(date: d2, kind: DayKind.off)];
    await open(_att('${d1}T20:00:00', days: [_night(d1, notExpected: true)]));
    expect(await open(_att('${d2}T01:00:00', days: off)), isEmpty);
    await open(_att('${d1}T22:01:00', days: [_night(d1, notExpected: true)], punches: ['${d1}T22:00:00']));
    expect(await open(_att('${d2}T01:00:00', days: off)), ['exit $d2 06:00']);
  });

  test('folga do banco para sair mais cedo: a saída combinada continua valendo depois da meia-noite', () async {
    await open(_att('${d1}T22:01:00', days: [_night(d1, bankOff: const BankDayOff(kind: BankDayOffKind.earlyExit, usesMinutes: 120, at: '04:00'))], punches: ['${d1}T22:00:00']));
    expect(await open(_att('${d2}T01:00:00', days: const [DayPlan(date: d2, kind: DayKind.off)])), ['exit $d2 04:00']);
  });

  test('entrada que o app não viu (tablet): a saída toca; com batida na madrugada, não', () async {
    const off = [DayPlan(date: d2, kind: DayKind.off)];
    await open(_att('${d1}T20:00:00', days: [_night(d1)]));
    expect(await open(_att('${d2}T01:00:00', days: off)), contains('exit $d2 06:00'));
    expect(await open(_att('${d2}T05:50:00', days: off, punches: ['${d2}T05:45:00'])), isEmpty);
  });

  test('quem trabalha de dia não guarda nada; sair da conta e conteúdo estragado', () async {
    const day = [DayPlan(date: d1, kind: DayKind.work, startsAt: '08:00', endsAt: '17:00')];
    expect(await open(_att('${d1}T07:00:00', days: day)), ['entry $d1 08:00', 'exit $d1 17:00']);
    expect(prefs.values, isEmpty);
    prefs.values['cdf.nightShifts'] = '[{"day":1}]';
    expect(await open(_att('${d1}T07:00:00', days: day)), ['entry $d1 08:00', 'exit $d1 17:00']);
    await open(_att('${d1}T22:01:00', days: [_night(d1)], punches: ['${d1}T22:00:00']));
    expect(NightShift.decodeAll(prefs.values['cdf.nightShifts']), hasLength(1));
    final c = PunchController(PunchDeps(gateway: server, location: FakeLocation(), camera: FakeCamera(), reminders: reminders), preferences: prefs);
    await c.reset();
    expect(prefs.values, isEmpty);
  });
}
