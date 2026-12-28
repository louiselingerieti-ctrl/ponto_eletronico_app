import 'package:casa_futuro_colaborador/app/local_preferences.dart';
import 'package:casa_futuro_colaborador/features/punch/alarm_refresh.dart';
import 'package:casa_futuro_colaborador/features/punch/leave_early.dart';
import 'package:casa_futuro_colaborador/features/punch/night_shift.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_controller.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_roles.dart';
import 'package:casa_futuro_colaborador/features/punch/stay_later.dart';
import 'package:flutter_test/flutter_test.dart';

import 'punch_flow_test.dart' show FakeCamera, FakeLocation, FakeReminders;

/// "Vou sair mais cedo" e "Não volto mais hoje": quais alarmes deixam de
/// tocar. Dados sintéticos; escala 08:00–18:00 com almoço 12:00–13:00.
const _link = '00000000-0000-4000-8000-0000000000b1';
const _d1 = '2026-11-11', _d2 = '2026-11-12';
const _lunch = [BreakPlan(startsAt: '12:00', endsAt: '13:00')];

DayPlan _day(String d) => DayPlan(date: d, kind: DayKind.work, startsAt: '08:00', endsAt: '18:00', breaks: _lunch);
DayPlan _night(String d) => DayPlan(date: d, kind: DayKind.work, startsAt: '22:00', endsAt: '06:00', overnight: true);

/// Hora civil, como as telas usam.
DateTime _civil(String s) => DateTime.parse('${s.length == 5 ? '${_d1}T$s:00' : s}Z');
DateTime _utc(String s) => _civil(s).add(const Duration(hours: 3));

Attendance _att(String clock, List<String> punches, {List<DayPlan>? days, String? today}) => Attendance(
      serverTime: _utc(clock),
      today: today ?? _d1,
      timeZone: 'America/Sao_Paulo',
      faceWindowSeconds: 300,
      links: [
        LinkAttendance(
          employmentLinkId: _link,
          companyName: 'Empresa Exemplo',
          canPunch: true,
          nextKind: punches.length.isEven ? PunchKind.entry : PunchKind.exit,
          areas: const [],
          days: days ?? [_day(_d1), _day(_d2)],
          punchesToday: [
            for (final (i, p) in punches.indexed)
              PunchRecord(id: '$i', kind: i.isEven ? PunchKind.entry : PunchKind.exit, recordedAt: _utc(p), status: PunchStatus.confirmed, verdict: LocationVerdict.inside),
          ],
        ),
      ],
    );

class _Server implements PunchGateway, AlarmScheduleGateway {
  late Attendance next;
  @override
  Future<Attendance> attendance(String tenantId) async => next;
  @override
  Future<Attendance> schedule(String key) async => next;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

void main() {
  late _Server server;
  late FakeReminders reminders;
  late MemoryPreferences prefs;
  late DateTime now;

  PunchController build() => PunchController(
        PunchDeps(gateway: server, location: FakeLocation(), camera: FakeCamera(), reminders: reminders, now: () => now),
        preferences: prefs,
      );

  setUp(() async {
    server = _Server();
    reminders = FakeReminders()..on = true;
    prefs = MemoryPreferences();
  });

  /// O servidor responde assim a partir de agora, e o app lê de novo.
  Future<void> at(PunchController c, String clock, List<String> punches, {List<DayPlan>? days, String? today}) async {
    now = _utc(clock);
    server.next = _att(clock, punches, days: days, today: today);
    await c.load('t');
    await c.remindersSettled;
  }

  List<String> alarms([String date = _d1]) => [for (final r in reminders.scheduled.where((r) => r.date == date)) '${r.time} ${r.leave != null ? 'sair' : r.mark.name}'];
  LinkAttendance link(PunchController c) => c.attendance!.links.single;
  Future<AlarmScreenData> backAlarm(PunchController c) async =>
      AlarmScreenData.fromPayload(AlarmScreenData.fromReminder(reminders.scheduled.firstWhere((r) => r.mark == PunchMark.breakIn && r.stage == ReminderStage.onTime)).toPayload())!;

  group('Vou sair mais cedo', () {
    test('os avisos depois da hora viram um só; o almoço antes dela e amanhã seguem', () async {
      final c = build();
      await at(c, '10:20', ['08:00']);
      final tomorrow = alarms(_d2);
      expect(await c.leaveEarly(link(c), at: _civil('15:00')), isTrue);
      expect(alarms(), ['11:55 breakOut', '12:00 breakOut', '12:10 breakOut', '12:55 breakIn', '13:00 breakIn', '13:10 breakIn', '15:00 sair']);
      expect(alarms(_d2), tomorrow);
      expect({for (final r in reminders.scheduled) r.id}.length, reminders.scheduled.length);
      expect(c.leaveOf(_link)!.state, LeaveState.planned);
      final reopened = build();
      await at(reopened, '10:40', ['08:00']);
      expect(alarms().last, '15:00 sair');
    });

    test('antes do almoço: nenhum aviso de almoço, e a próxima batida é a do fim do dia', () async {
      final c = build();
      await at(c, '10:20', ['08:00']);
      expect(await c.leaveEarly(link(c), at: _civil('11:30')), isTrue);
      expect(alarms(), ['11:30 sair']);
      final next = c.nextPunch(_link)!;
      expect([next.role, next.planned], [PunchRole.end, '11:30']);
      // Bateu 5 min antes da hora avisada: acabou, sem confundir com almoço.
      await at(c, '11:26', ['08:00', '11:25']);
      expect([alarms(), c.leaveOf(_link)!.state], [isEmpty, LeaveState.done]);
      expect(c.rolesToday(link(c)).values.last, PunchRole.end);
    });

    test('sai às 15:00: no almoço de verdade a volta ainda é avisada', () async {
      final c = build();
      await at(c, '10:20', ['08:00']);
      await c.leaveEarly(link(c), at: _civil('15:00'));
      await at(c, '12:05', ['08:00', '12:01']);
      // A volta conta da saída real (12:01), e não do horário da escala.
      expect(alarms(), ['12:56 breakIn', '13:01 breakIn', '13:11 breakIn', '15:00 sair']);
      expect(c.rolesToday(link(c)).values.last, PunchRole.lunchOut);
      expect(c.canStayOut(link(c)), isTrue, reason: 'ainda pode decidir não voltar');
      await at(c, '14:51', ['08:00', '12:01', '13:00', '14:50']);
      expect(alarms(), isEmpty);
    });

    test('passou da hora sem bater: a mensagem cobra a saída e o "Vai ficar?" não aparece', () async {
      final c = build();
      await at(c, '10:20', ['08:00']);
      await c.leaveEarly(link(c), at: _civil('15:00'));
      await at(c, '18:10', ['08:00', '12:00', '13:00']);
      expect([c.leaveOf(_link)!.state, c.openExits, alarms()], [LeaveState.due, isEmpty, isEmpty]);
    });

    test('horário que já passou não é aceito; Android que recusa não deixa aviso pela metade', () async {
      final c = build();
      await at(c, '10:20', ['08:00']);
      expect(await c.leaveEarly(link(c), at: _civil('10:00')), isFalse);
      reminders.failSchedule = true;
      expect(await c.leaveEarly(link(c), at: _civil('15:00')), isFalse);
      expect([c.leaveOf(_link), prefs.values], [isNull, isEmpty]);
    });
  });

  group('Não volto mais hoje', () {
    test('bateu a saída às 11:00 (o app acha que é almoço): cala o resto do dia', () async {
      final c = build();
      await at(c, '11:01', ['08:00', '11:00']);
      expect(alarms(), hasLength(7));
      expect(c.canStayOut(link(c)), isTrue);
      expect(await c.leaveEarly(link(c)), isTrue);
      expect([alarms(), c.canStayOut(link(c)), c.leaveOf(_link)!.state], [isEmpty, false, LeaveState.done]);
      expect(alarms(_d2), hasLength(13), reason: 'amanhã segue normal');
    });

    test('saiu às 9:00: o app já sabe que é o fim do dia, mas a volta do almoço ainda tocaria', () async {
      final c = build();
      await at(c, '09:01', ['08:00', '09:00']);
      expect(alarms(), ['12:55 breakIn', '13:00 breakIn', '13:10 breakIn']);
      expect(c.canStayOut(link(c)), isTrue);
      await c.leaveEarly(link(c));
      expect(alarms(), isEmpty);
    });

    test('desfazer e voltar a trabalhar trazem os avisos de volta', () async {
      final c = build();
      await at(c, '11:01', ['08:00', '11:00']);
      await c.leaveEarly(link(c));
      expect(await c.undoLeave(_link), isTrue);
      expect(alarms(), hasLength(7));
      await c.leaveEarly(link(c));
      await at(c, '13:31', ['08:00', '11:00', '13:30']);
      expect(alarms(), ['17:55 exit', '18:00 exit', '18:05 exit', '18:10 exit']);
      expect(prefs.values.containsKey(LeavePlan.storageKey), isFalse);
    });

    test('no alarme da volta, com o app fechado: cala o dia antes de a jornada carregar', () async {
      final c = build();
      await at(c, '11:01', ['08:00', '11:00']);
      final a = await backAlarm(c);
      expect([a.asksIfBack, a.asksToStay], [true, false]);
      now = _utc('13:00');
      final cold = build();
      await cold.alarmLeave(a);
      expect([alarms(), alarms(_d2).length, reminders.leaves, reminders.unlocks], [isEmpty, 13, 1, 0]);
      await at(cold, '13:01', ['08:00', '11:00']);
      expect([alarms(), cold.leaveOf(_link)!.state], [isEmpty, LeaveState.done]);
    });

    test('só na volta do intervalo o alarme oferece o botão', () async {
      final c = build();
      await at(c, '07:00', const []);
      final offers = {for (final r in reminders.scheduled.where((r) => r.date == _d1)) if (AlarmScreenData.fromReminder(r).asksIfBack) r.mark};
      expect(offers, {PunchMark.breakIn});
    });
  });

  group('com o app fechado', () {
    setUp(() => prefs.write(AlarmKey.storageKey, AlarmKey(accountId: 'ana', tenantId: 't', key: 'chave', issuedAt: DateTime.utc(2026, 11)).encode()));
    Future<void> save(LeavePlan p) => prefs.write(LeavePlan.storageKey, LeavePlan.encodeAll([p]));

    test('a conferência de hora em hora respeita o aviso', () async {
      await save(LeavePlan(linkId: _link, workDate: _d1, at: _civil('11:01'), remind: false));
      server.next = _att('12:00', ['08:00', '11:00']);
      await refreshAlarmsInBackground(gateway: server, prefs: prefs, reminders: reminders);
      expect([alarms(), alarms(_d2).length], [isEmpty, 13]);
    });

    test('na hora de tocar: cala o que vem depois; se a pessoa voltou, toca', () async {
      final c = build();
      await at(c, '11:01', ['08:00', '11:00']);
      final exit = AlarmScreenData.fromReminder(reminders.scheduled.firstWhere((r) => r.mark == PunchMark.exit && r.stage == ReminderStage.onTime));
      await save(LeavePlan(linkId: _link, workDate: _d1, at: _civil('11:01'), remind: false));
      Future<bool> silent(AlarmScreenData a) => silenceIfPunched(a, gateway: server, prefs: prefs, reminders: reminders);
      server.next = _att('18:00', ['08:00', '11:00']);
      expect(await silent(exit), isTrue);
      server.next = _att('18:00', ['08:00', '11:00', '13:30']);
      expect(await silent(exit), isFalse);
    });

    test('o lembrete da hora escolhida: não toca para quem já saiu pelo tablet', () async {
      final c = build();
      await at(c, '13:05', ['08:00', '12:00', '13:00']);
      await c.leaveEarly(link(c), at: _civil('15:00'));
      final r = reminders.scheduled.firstWhere((r) => r.leave != null);
      final a = AlarmScreenData.fromPayload(AlarmScreenData.fromReminder(r).toPayload())!;
      expect([a.isLeave, a.isStay, a.asksToStay, a.canSnooze, a.subtitle], [true, false, false, false, 'Você avisou que sairia às 15:00']);
      server.next = _att('15:00', ['08:00', '12:00', '13:00']);
      expect(await silenceIfPunched(a, gateway: server, prefs: prefs, reminders: reminders), isFalse);
      server.next = _att('15:00', ['08:00', '12:00', '13:00', '14:40']);
      expect(await silenceIfPunched(a, gateway: server, prefs: prefs, reminders: reminders), isTrue);
      expect(reminders.cancelled, [a.id, a.followUpId]);
    });
  });

  test('turno da noite: avisou às 23:00 que sai às 02:00; vale depois da meia-noite', () async {
    final c = build();
    final days = [_night(_d1), _night(_d2)];
    await at(c, '23:00', ['22:00'], days: days);
    expect(await c.leaveEarly(link(c), at: _civil('${_d2}T02:00:00')), isTrue);
    List<String> before22(String d) => alarms(d).where((x) => x.compareTo('21') < 0).toList();
    expect(before22(_d2), ['02:00 sair']);
    await at(c, '${_d2}T00:30:00', const [], days: [_night(_d2)], today: _d2);
    expect(before22(_d2), ['02:00 sair']);
    expect(NightShift.decodeAll(prefs.values['cdf.nightShifts']), isNotEmpty);
    await at(c, '${_d2}T02:01:00', ['${_d2}T02:00:00'], days: [_night(_d2)], today: _d2);
    expect(before22(_d2), isEmpty);
  });

  test('ficar e sair não convivem: vale a última resposta', () async {
    final c = build();
    await at(c, '10:20', ['08:00']);
    await c.leaveEarly(link(c), at: _civil('15:00'));
    final ask = AlarmScreenData(id: 1014, baseId: 1012, title: '', subtitle: '', canSnooze: false, exit: ExitInfo(linkId: _link, workDate: _d1, at: _civil('18:00'), timeZone: 'America/Sao_Paulo'));
    expect(await c.stayUntil(ask, until: _civil('19:00'), reason: StayReason.closing), isTrue);
    expect(c.leaveOf(_link), isNull);
    await c.leaveEarly(link(c), at: _civil('15:00'));
    expect(prefs.values.containsKey(StayPlan.storageKey), isFalse);
  });

  test('no dia seguinte, ou saindo da conta, não sobra nada; estragado vale como nada', () async {
    final c = build();
    await at(c, '11:01', ['08:00', '11:00']);
    await c.leaveEarly(link(c));
    await at(c, '${_d2}T07:00:00', const [], days: [_day(_d2)], today: _d2);
    expect([alarms(_d2).length, prefs.values], [13, isEmpty]);
    await at(c, '11:01', ['08:00', '11:00']);
    await c.leaveEarly(link(c));
    await c.reset();
    expect(prefs.values, isEmpty);
    prefs.values[LeavePlan.storageKey] = '[{"linkId":1}]';
    await at(c, '11:01', ['08:00', '11:00']);
    expect(alarms(), hasLength(7));
  });
}
