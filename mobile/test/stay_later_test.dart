import 'package:casa_futuro_colaborador/app/local_preferences.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_controller.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:casa_futuro_colaborador/features/punch/stay_later.dart';
import 'package:flutter_test/flutter_test.dart';

import 'punch_flow_test.dart' show FakeCamera, FakeLocation, FakeReminders;

/// "Vou ficar até mais tarde": regras do lembrete. Dados sintéticos.
/// Escala 08:00–18:00 (São Paulo, UTC−3).
const _link = '00000000-0000-4000-8000-0000000000b1';

PunchRecord _p(String id, DateTime at, [PunchKind k = PunchKind.entry]) =>
    PunchRecord(id: id, kind: k, recordedAt: at, status: PunchStatus.confirmed, verdict: LocationVerdict.inside);

Attendance _att(DateTime now, {String today = '2026-11-11', List<PunchRecord>? punches, bool canPunch = true, List<DayPlan>? days}) => Attendance(
      serverTime: now,
      today: today,
      timeZone: 'America/Sao_Paulo',
      faceWindowSeconds: 300,
      links: [
        LinkAttendance(
          employmentLinkId: _link,
          companyName: 'Empresa Exemplo',
          canPunch: canPunch,
          nextKind: PunchKind.exit,
          areas: const [],
          punchesToday: punches ?? [_p('a', DateTime.utc(2026, 11, 11, 11))],
          days: days ??
              const [
                DayPlan(date: '2026-11-11', kind: DayKind.work, startsAt: '08:00', endsAt: '18:00'),
                DayPlan(date: '2026-11-12', kind: DayKind.work, startsAt: '08:00', endsAt: '18:00'),
              ],
        ),
      ],
    );

class _Gateway implements PunchGateway {
  late Attendance next;
  @override
  Future<Attendance> attendance(String tenantId) async => next;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

void main() {
  final at1805 = DateTime.utc(2026, 11, 11, 21, 5);

  group('horários', () {
    test('as quatro próximas meias horas, com folga de 10 min', () {
      List<String> at(int h, int m) => [for (final o in stayOptions(DateTime.utc(2026, 11, 11, h, m))) stayClock(o)];
      expect(at(18, 5), ['18:30', '19:00', '19:30', '20:00']);
      expect(at(18, 25), ['19:00', '19:30', '20:00', '20:30']);
      expect(at(18, 20), ['18:30', '19:00', '19:30', '20:00']);
      expect(at(23, 30), ['00:00', '00:30', '01:00', '01:30']);
    });

    test('outro horário: depois de agora; de madrugada é o dia seguinte; o que já passou não vale', () {
      final now = DateTime.utc(2026, 11, 11, 22, 10);
      expect(stayAt(now, hour: 22, minute: 45), DateTime.utc(2026, 11, 11, 22, 45));
      expect(stayAt(now, hour: 0, minute: 30), DateTime.utc(2026, 11, 12, 0, 30));
      expect(stayAt(now, hour: 18, minute: 0), isNull);
      expect(stayAt(now, hour: 22, minute: 10), isNull);
    });
  });

  group('lembrete', () {
    late _Gateway gateway;
    late FakeReminders reminders;
    late MemoryPreferences prefs;
    late DateTime now;
    PunchController build() => PunchController(
          PunchDeps(gateway: gateway, location: FakeLocation(), camera: FakeCamera(), reminders: reminders, now: () => now),
          preferences: prefs,
        );
    setUp(() {
      gateway = _Gateway()..next = _att(at1805.subtract(const Duration(minutes: 1)));
      reminders = FakeReminders()..on = true;
      prefs = MemoryPreferences();
      now = at1805.subtract(const Duration(minutes: 1));
    });
    AlarmScreenData ask() => AlarmScreenData.fromReminder(reminders.scheduled.firstWhere((r) => r.stage == ReminderStage.ask));
    List<String> today() => [for (final r in reminders.scheduled.where((r) => r.date == '2026-11-11')) '${r.stay == null ? r.stage.name : 'fica'} ${r.time}'];

    Future<(PunchController, AlarmScreenData)> staying({DateTime? until}) async {
      final c = build();
      await c.load('t');
      await c.remindersSettled;
      final a = ask();
      now = at1805;
      expect(await c.stayUntil(a, until: until ?? DateTime.utc(2026, 11, 11, 19), reason: StayReason.closing), isTrue);
      return (c, a);
    }

    test('troca os avisos da saída de hoje e continua depois de recarregar ou reabrir o app', () async {
      await staying();
      expect(today(), ['fica 19:00']);
      gateway.next = _att(now);
      final reopened = build();
      await reopened.load('t');
      await reopened.remindersSettled;
      expect(today(), ['fica 19:00']);
      expect(reminders.scheduled.where((r) => r.date == '2026-11-12').map((r) => r.stage.name), containsAll(['ask', 'late']), reason: 'amanhã segue normal');
      expect({for (final r in reminders.scheduled) r.id}.length, reminders.scheduled.length);
    });

    test('app fechado: responde só com o que veio no alarme, antes da jornada carregar', () async {
      final c0 = build();
      await c0.load('t');
      await c0.remindersSettled;
      final a = AlarmScreenData.fromPayload(ask().toPayload())!;
      now = at1805;
      gateway.next = _att(now);
      final cold = build();
      final loading = cold.load('t');
      expect(await cold.stayUntil(a, until: DateTime.utc(2026, 11, 11, 19), reason: StayReason.customer), isTrue);
      await loading;
      await cold.remindersSettled;
      expect(today(), ['fica 19:00']);
      expect(reminders.stay!.exit!.linkId, _link);
    });

    test('mudar a escolha troca o lembrete, sem deixar dois', () async {
      final (c, a) = await staying();
      expect(await c.stayUntil(a, until: DateTime.utc(2026, 11, 11, 20), reason: StayReason.manager), isTrue);
      await c.refresh();
      await c.remindersSettled;
      expect(today(), ['fica 20:00']);
      expect((await c.stayFor(a.exit!))!.reason, StayReason.manager);
    });

    test('horário que já passou não é aceito', () async {
      final c = build();
      await c.load('t');
      await c.remindersSettled;
      expect(await c.stayUntil(ask(), until: DateTime.utc(2026, 11, 11, 18), reason: StayReason.closing), isFalse);
      expect(prefs.values, isEmpty);
    });

    test('qualquer ponto batido depois (celular ou tablet) encerra o lembrete', () async {
      final (c, _) = await staying();
      now = at1805.add(const Duration(minutes: 20));
      gateway.next = _att(now, punches: [_p('a', DateTime.utc(2026, 11, 11, 11)), _p('b', DateTime.utc(2026, 11, 11, 21, 20), PunchKind.exit)]);
      await c.refresh();
      await c.remindersSettled;
      expect(today(), isEmpty);
      expect(prefs.values, isEmpty);
    });

    test('relógio do celular errado não atrapalha: vale o do servidor', () async {
      final c = build();
      now = now.add(const Duration(minutes: 40)); // celular 40 min adiantado
      await c.load('t');
      await c.remindersSettled;
      expect(stayClock(c.civilNow()), '18:04');
      expect(await c.stayUntil(ask(), until: DateTime.utc(2026, 11, 11, 18, 30), reason: StayReason.closing), isTrue);
      gateway.next = _att(at1805.add(const Duration(minutes: 10)), punches: [_p('a', DateTime.utc(2026, 11, 11, 11)), _p('b', DateTime.utc(2026, 11, 11, 21, 12), PunchKind.exit)]);
      await c.refresh();
      await c.remindersSettled;
      expect(today(), isEmpty);
    });

    test('passa da meia-noite: a escala de ontem já não vem, o lembrete continua até bater', () async {
      const late = [DayPlan(date: '2026-11-11', kind: DayKind.work, startsAt: '14:00', endsAt: '23:00')];
      now = DateTime.utc(2026, 11, 12, 2, 4); // 23:04
      gateway.next = _att(now, days: late);
      final c = build();
      await c.load('t');
      await c.remindersSettled;
      expect(await c.stayUntil(ask(), until: DateTime.utc(2026, 11, 12, 1), reason: StayReason.delivery), isTrue);
      now = DateTime.utc(2026, 11, 12, 3, 10); // 00:10
      gateway.next = _att(now, today: '2026-11-12', punches: const [], days: const [DayPlan(date: '2026-11-12', kind: DayKind.off)]);
      await c.refresh();
      await c.remindersSettled;
      expect([for (final r in reminders.scheduled) '${r.date} ${r.time}'], ['2026-11-12 01:00']);
      gateway.next = _att(now, today: '2026-11-12', punches: [_p('x', now, PunchKind.exit)], days: const [DayPlan(date: '2026-11-12', kind: DayKind.off)]);
      await c.refresh();
      await c.remindersSettled;
      expect(reminders.scheduled, isEmpty);
    });

    test('esquecido no aparelho: some 12 h depois, ou quando o vínculo sai', () async {
      final (c, a) = await staying();
      final plan = (await c.stayFor(a.exit!))!;
      final att = _att(now);
      expect(stayIsOver(plan, att, DateTime.utc(2026, 11, 12, 6)), isFalse);
      expect(stayIsOver(plan, att, DateTime.utc(2026, 11, 12, 7, 1)), isTrue);
      expect(stayIsOver(plan, _att(now, canPunch: false), DateTime.utc(2026, 11, 11, 18, 10)), isTrue);
    });

    test('sair da conta apaga o motivo e o lembrete do celular', () async {
      final (c, _) = await staying();
      await c.reset();
      expect([prefs.values.isEmpty, reminders.scheduled.isEmpty], [true, true]);
    });

    test('guardado estragado vale como nada', () async {
      prefs.values['cdf.stayLater'] = '[{"exit":1}]';
      final c = build();
      await c.load('t');
      await c.remindersSettled;
      expect(today(), ['ask 18:05', 'late 18:10']);
    });
  });

  test('Adiar na hora da saída só silencia (a pergunta já vem 5 min depois); nas outras marcações adia', () {
    final r = buildReminders(_att(DateTime.utc(2026, 11, 11, 10), punches: const []), nowDate: '2026-11-11', nowTime: '07:00');
    AlarmScreenData on(PunchMark m, ReminderStage s) => AlarmScreenData.fromReminder(r.firstWhere((x) => x.mark == m && x.stage == s));
    expect([on(PunchMark.exit, ReminderStage.onTime).snoozeOnlyStops, on(PunchMark.entry, ReminderStage.onTime).snoozeOnlyStops], [true, false]);
    expect([on(PunchMark.exit, ReminderStage.onTime).asksToStay, on(PunchMark.exit, ReminderStage.ask).asksToStay, on(PunchMark.entry, ReminderStage.late).asksToStay], [false, true, false]);
    expect(r.where((x) => x.stage == ReminderStage.ask && x.mark != PunchMark.exit), isEmpty);
  });
}
