import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:casa_futuro_colaborador/integration/device/local_punch_reminders.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

/// Avisos do ponto: 5 min antes, na hora e 10 min depois (só se ainda não
/// bateu) de cada marcação prevista da escala. Dados sintéticos.
void main() {
  const link = '00000000-0000-4000-8000-0000000000b1';

  PunchRecord punch(PunchStatus s, [PunchKind kind = PunchKind.entry]) =>
      PunchRecord(id: 'x', kind: kind, recordedAt: kind == PunchKind.entry ? DateTime.utc(2026, 11, 11, 10, 58) : DateTime.utc(2026, 11, 11, 20), status: s, verdict: LocationVerdict.inside);

  Attendance att({List<PunchRecord> punches = const [], bool canPunch = true, List<DayPlan>? days}) => Attendance(
        serverTime: DateTime.utc(2026, 11, 11, 10),
        today: '2026-11-11',
        timeZone: 'America/Sao_Paulo',
        faceWindowSeconds: 300,
        links: [
          LinkAttendance(
            employmentLinkId: link,
            companyName: 'Empresa Exemplo',
            canPunch: canPunch,
            nextKind: PunchKind.entry,
            areas: const [],
            punchesToday: punches,
            days: days ??
                const [
                  DayPlan(date: '2026-11-11', kind: DayKind.work, startsAt: '08:00', endsAt: '17:00'),
                  DayPlan(date: '2026-11-12', kind: DayKind.off),
                  DayPlan(date: '2026-11-13', kind: DayKind.work, startsAt: '22:00', endsAt: '06:00', overnight: true),
                  DayPlan(date: '2026-11-14', kind: DayKind.unassigned),
                ],
          ),
        ],
      );

  List<String> slots(List<PunchReminder> r) => [for (final x in r) '${x.mark.name}/${x.stage.name} ${x.date} ${x.time}'];

  group('buildReminders', () {
    test('três avisos por marcação (5 min antes, na hora e 10 min depois); na saída, também a pergunta 5 min depois', () {
      final r = buildReminders(att(), nowDate: '2026-11-11', nowTime: '07:00');
      expect(slots(r), [
        'entry/before 2026-11-11 07:55',
        'entry/onTime 2026-11-11 08:00',
        'entry/late 2026-11-11 08:10',
        'exit/before 2026-11-11 16:55',
        'exit/onTime 2026-11-11 17:00',
        'exit/ask 2026-11-11 17:05',
        'exit/late 2026-11-11 17:10',
        'entry/before 2026-11-13 21:55',
        'entry/onTime 2026-11-13 22:00',
        'entry/late 2026-11-13 22:10',
        'exit/before 2026-11-14 05:55',
        'exit/onTime 2026-11-14 06:00',
        'exit/ask 2026-11-14 06:05',
        'exit/late 2026-11-14 06:10',
      ]);
      expect({for (final x in r) x.id}.length, r.length, reason: 'ids únicos');
    });

    test('textos de cada aviso', () {
      final r = buildReminders(att(), nowDate: '2026-11-11', nowTime: '07:00');
      expect([for (final x in r.take(7)) x.title], [
        'Faltam 5 min para bater a entrada',
        'Hora de bater a entrada',
        'Você ainda não bateu a entrada',
        'Faltam 5 min para bater a saída',
        'Hora de bater a saída',
        'Vai ficar até mais tarde?',
        'Vai ficar até mais tarde?',
      ]);
      expect(r.first.body, contains('Empresa Exemplo'));
      expect(r.first.body, contains('registrar'));
    });

    test('marcação (ou aviso) que já passou não é agendada', () {
      // 08:05: o "antes" e o "na hora" da entrada já passaram; fica o "10 min depois".
      expect(slots(buildReminders(att(), nowDate: '2026-11-11', nowTime: '08:05')).take(2), ['entry/late 2026-11-11 08:10', 'exit/before 2026-11-11 16:55']);
      // Exatamente no horário: o aviso daquele minuto não é reagendado.
      expect(slots(buildReminders(att(), nowDate: '2026-11-11', nowTime: '08:10')).first, 'exit/before 2026-11-11 16:55');
      expect(buildReminders(att(), nowDate: '2026-11-14', nowTime: '07:00'), isEmpty);
    });

    test('virada de noite: a saída do turno noturno cai no dia seguinte', () {
      expect(slots(buildReminders(att(), nowDate: '2026-11-13', nowTime: '23:00')), [
        'exit/before 2026-11-14 05:55',
        'exit/onTime 2026-11-14 06:00',
        'exit/ask 2026-11-14 06:05',
        'exit/late 2026-11-14 06:10',
      ]);
      // Entrada à meia-noite: o "5 min antes" é na véspera.
      final r = buildReminders(
        att(days: const [DayPlan(date: '2026-11-12', kind: DayKind.work, startsAt: '00:00', endsAt: '06:00')]),
        nowDate: '2026-11-11',
        nowTime: '20:00',
      );
      expect(slots(r).first, 'entry/before 2026-11-11 23:55');
    });

    test('já bateu: a contagem de pontos CONFIRMADOS de hoje tira as marcações feitas, inclusive o "10 min depois"', () {
      // Um ponto confirmado = a 1ª marcação (entrada) já foi feita, seja qual for o kind.
      final one = buildReminders(att(punches: [punch(PunchStatus.confirmed)]), nowDate: '2026-11-11', nowTime: '07:00');
      expect(slots(one).where((s) => s.contains('2026-11-11')), ['exit/before 2026-11-11 16:55', 'exit/onTime 2026-11-11 17:00', 'exit/ask 2026-11-11 17:05', 'exit/late 2026-11-11 17:10']);
      // Ponto ainda sem foto não conta.
      final pending = buildReminders(att(punches: [punch(PunchStatus.pendingFace)]), nowDate: '2026-11-11', nowTime: '08:05');
      expect(slots(pending).first, 'entry/late 2026-11-11 08:10');
      // Dois pontos: o dia de hoje acabou; os próximos dias continuam.
      final two = buildReminders(att(punches: [punch(PunchStatus.confirmed), punch(PunchStatus.confirmed, PunchKind.exit)]), nowDate: '2026-11-11', nowTime: '07:00');
      expect(slots(two).where((s) => s.contains('2026-11-11')), isEmpty);
      expect(slots(two).first, 'entry/before 2026-11-13 21:55');
    });

    test('intervalo da escala: saída para o intervalo e volta do intervalo entram na ordem', () {
      const day = DayPlan(
        date: '2026-11-11',
        kind: DayKind.work,
        startsAt: '08:00',
        endsAt: '17:00',
        breaks: [BreakPlan(startsAt: '12:00', endsAt: '13:00')],
      );
      final r = buildReminders(att(days: const [day]), nowDate: '2026-11-11', nowTime: '07:00');
      expect([for (final x in r.where((x) => x.stage == ReminderStage.onTime)) '${x.mark.name} ${x.time}'],
          ['entry 08:00', 'breakOut 12:00', 'breakIn 13:00', 'exit 17:00']);
      expect([for (final x in r.where((x) => x.stage == ReminderStage.before)) x.title], [
        'Faltam 5 min para bater a entrada',
        'Faltam 5 min para bater a saída para o intervalo',
        'Faltam 5 min para bater a volta do intervalo',
        'Faltam 5 min para bater a saída',
      ]);
      expect(r.where((x) => x.mark == PunchMark.breakIn && x.stage == ReminderStage.late).single.title, 'Você ainda não bateu a volta do intervalo');
      // Dois pontos confirmados: entrada e saída para o intervalo feitas; falta a volta.
      final after = buildReminders(att(days: const [day], punches: [punch(PunchStatus.confirmed), punch(PunchStatus.confirmed)]), nowDate: '2026-11-11', nowTime: '12:30');
      expect(slots(after).first, 'breakIn/before 2026-11-11 12:55');
    });

    test('intervalo de turno noturno depois da meia-noite cai no dia seguinte', () {
      const day = DayPlan(
        date: '2026-11-11',
        kind: DayKind.work,
        startsAt: '22:00',
        endsAt: '06:00',
        overnight: true,
        breaks: [BreakPlan(startsAt: '02:00', endsAt: '03:00')],
      );
      final r = buildReminders(att(days: const [day]), nowDate: '2026-11-11', nowTime: '07:00');
      expect([for (final x in r.where((x) => x.stage == ReminderStage.onTime)) '${x.mark.name} ${x.date} ${x.time}'],
          ['entry 2026-11-11 22:00', 'breakOut 2026-11-12 02:00', 'breakIn 2026-11-12 03:00', 'exit 2026-11-12 06:00']);
    });

    test('empresa desativada não avisa; folga e dia sem escala não avisam', () {
      expect(buildReminders(att(canPunch: false), nowDate: '2026-11-11', nowTime: '07:00'), isEmpty);
      expect(buildReminders(att(days: const [DayPlan(date: '2026-11-11', kind: DayKind.off)]), nowDate: '2026-11-11', nowTime: '07:00'), isEmpty);
    });

    group('férias, afastamento e feriado', () {
      const free = DayPlan(date: '2026-11-11', kind: DayKind.work, startsAt: '08:00', endsAt: '17:00', notExpected: true);
      const normal = DayPlan(date: '2026-11-12', kind: DayKind.work, startsAt: '08:00', endsAt: '17:00');

      test('o dia não avisa; o dia de trabalho seguinte avisa', () {
        final r = buildReminders(att(days: const [free, normal]), nowDate: '2026-11-11', nowTime: '07:00');
        expect(slots(r).first, 'entry/before 2026-11-12 07:55');
        expect(r, hasLength(7));
      });

      test('quem entrou para trabalhar mesmo assim é lembrado da saída', () {
        final r = buildReminders(att(days: const [free], punches: [punch(PunchStatus.confirmed)]), nowDate: '2026-11-11', nowTime: '09:00');
        expect(slots(r).first, 'exit/before 2026-11-11 16:55');
      });

      test('quem já saiu (atestado lançado no meio do dia) não é chamado de volta', () {
        const day = DayPlan(
          date: '2026-11-11',
          kind: DayKind.work,
          startsAt: '08:00',
          endsAt: '17:00',
          breaks: [BreakPlan(startsAt: '12:00', endsAt: '13:00')],
          notExpected: true,
        );
        final done = [punch(PunchStatus.confirmed), punch(PunchStatus.confirmed)];
        expect(buildReminders(att(days: const [day], punches: done), nowDate: '2026-11-11', nowTime: '12:10'), isEmpty);
      });
    });

    group('folga do banco de horas', () {
      const lunch = [BreakPlan(startsAt: '12:00', endsAt: '13:00')];
      DayPlan day(BankDayOffKind kind, String? at, {String starts = '08:00', String ends = '17:00', bool overnight = false, List<BreakPlan> breaks = lunch}) => DayPlan(
            date: '2026-11-11',
            kind: DayKind.work,
            startsAt: starts,
            endsAt: ends,
            breaks: breaks,
            overnight: overnight,
            bankOff: BankDayOff(kind: kind, at: at, usesMinutes: 120),
          );
      List<String> onTime(DayPlan d) =>
          [for (final s in slots(buildReminders(att(days: [d]), nowDate: '2026-11-11', nowTime: '05:00'))) if (s.contains('onTime')) s];

      test('entrar mais tarde: o alarme da entrada passa para o horário combinado; o resto fica', () {
        final d = day(BankDayOffKind.lateEntry, '10:00');
        expect(onTime(d), ['entry/onTime 2026-11-11 10:00', 'breakOut/onTime 2026-11-11 12:00', 'breakIn/onTime 2026-11-11 13:00', 'exit/onTime 2026-11-11 17:00']);
        expect(d.summary, '10:00 às 17:00');
        // Entrada depois do almoço: não lembra de um almoço que não existe.
        expect(onTime(day(BankDayOffKind.lateEntry, '13:00')), ['entry/onTime 2026-11-11 13:00', 'exit/onTime 2026-11-11 17:00']);
      });

      test('sair mais cedo: o alarme da saída passa para o horário combinado', () {
        expect(onTime(day(BankDayOffKind.earlyExit, '15:00')).last, 'exit/onTime 2026-11-11 15:00');
        expect(onTime(day(BankDayOffKind.earlyExit, '12:00')), ['entry/onTime 2026-11-11 08:00', 'exit/onTime 2026-11-11 12:00']);
      });

      test('turno da noite: o horário combinado cai no dia certo', () {
        const none = <BreakPlan>[];
        DayPlan night(BankDayOffKind k, String at) => day(k, at, starts: '22:00', ends: '06:00', overnight: true, breaks: none);
        expect(onTime(night(BankDayOffKind.lateEntry, '00:30')), ['entry/onTime 2026-11-12 00:30', 'exit/onTime 2026-11-12 06:00']);
        expect(onTime(night(BankDayOffKind.earlyExit, '23:30')), ['entry/onTime 2026-11-11 22:00', 'exit/onTime 2026-11-11 23:30']);
        expect(night(BankDayOffKind.earlyExit, '23:30').summary, '22:00 às 23:30');
        expect(night(BankDayOffKind.earlyExit, '04:00').summary, '22:00 às 04:00 (do dia seguinte)');
      });

      test('formato desconhecido vale a escala', () {
        expect(BankDayOff.parse(null), isNull);
        expect(BankDayOff.parse({'kind': 'outro', 'at': null, 'usesMinutes': 1}), isNull);
        expect(BankDayOff.parse({'kind': 'late_entry', 'at': null, 'usesMinutes': 60}), isNull);
        expect(BankDayOff.parse({'kind': 'full', 'at': null, 'usesMinutes': 480})!.full, isTrue);
      });
    });

    test('teto de avisos agendados: nunca passa de maxReminders, ficam os mais próximos', () {
      final days = [
        for (var i = 0; i < 7; i++)
          DayPlan(
            date: '2026-11-${(11 + i).toString().padLeft(2, '0')}',
            kind: DayKind.work,
            startsAt: '08:00',
            endsAt: '17:00',
            breaks: const [BreakPlan(startsAt: '10:00', endsAt: '10:15'), BreakPlan(startsAt: '12:00', endsAt: '13:00'), BreakPlan(startsAt: '15:00', endsAt: '15:15')],
          ),
      ];
      final a = att(days: days);
      final twoLinks = Attendance(serverTime: a.serverTime, today: a.today, timeZone: a.timeZone, faceWindowSeconds: 300, links: [a.links.single, a.links.single]);
      final r = buildReminders(twoLinks, nowDate: '2026-11-11', nowTime: '07:00');
      expect(r.length, maxReminders);
      expect(r.first.date, '2026-11-11');
      expect({for (final x in r) x.id}.length, r.length);
    });
  });

  group('alarme de verdade', () {
    List<PunchReminder> all() => buildReminders(att(), nowDate: '2026-11-11', nowTime: '07:00');

    test('na hora e 10 min depois tocam como alarme; 5 min antes é só lembrete', () {
      final entry = all().where((r) => r.mark == PunchMark.entry && r.date == '2026-11-11');
      expect([for (final r in entry) '${r.stage.name}:${r.ringsAlarm}'], ['before:false', 'onTime:true', 'late:true']);
    });

    test('só o alarme da hora tem Adiar; o de 10 min depois é o último', () {
      final entry = all().where((r) => r.mark == PunchMark.entry && r.date == '2026-11-11').toList();
      expect([for (final r in entry) r.canSnooze], [false, true, false]);
    });

    test('hora da marcação e texto da tela do alarme', () {
      final r = all().where((r) => r.mark == PunchMark.entry && r.date == '2026-11-11').toList();
      expect([for (final x in r) x.markTime], ['08:00', '08:00', '08:00']);
      expect(AlarmScreenData.fromReminder(r[1]).subtitle, 'Empresa Exemplo · escala das 08:00');
      expect(AlarmScreenData.fromReminder(r[2]).subtitle, 'Era às 08:00 · Empresa Exemplo');
    });

    test('aviso parado só depois do ÚLTIMO alarme (10 min depois), com id que não colide com nenhum aviso', () {
      final r = all();
      final ids = {for (final x in r) x.id};
      expect([for (final x in r.take(3)) x.followUpId == null], [true, true, false], reason: 'antes e na hora: sem aviso parado');
      final follow = {for (final x in r) ?x.followUpId};
      expect(follow.length, r.where((x) => x.stage == ReminderStage.late).length);
      expect(follow.intersection(ids), isEmpty);
      expect(alarmFollowUpAfter, const Duration(minutes: 1));
      expect(alarmRingFor, const Duration(minutes: 1));
      expect(snoozeFor, const Duration(minutes: 5));
    });

    test('o alarme vai e volta da notificação sem perder nada; o resto não é alarme', () {
      final a = AlarmScreenData.fromReminder(all()[1]);
      final back = AlarmScreenData.fromPayload(a.toPayload())!;
      expect([back.id, back.followUpId, back.baseId, back.title, back.subtitle, back.canSnooze, back.snoozed],
          [a.id, null, a.baseId, 'Hora de bater a entrada', a.subtitle, true, false]);
      final late = AlarmScreenData.fromReminder(all()[2]);
      expect(AlarmScreenData.fromPayload(late.toPayload())!.followUpId, late.followUpId);
      expect(late.followUpId, isNotNull);
      expect(AlarmScreenData.fromPayload(a.snoozedCopy().toPayload())!.snoozed, isTrue);
      expect(AlarmScreenData.fromPayload('registrar'), isNull);
      expect(AlarmScreenData.fromPayload(null), isNull);
      expect(AlarmScreenData.fromPayload('alarme:{quebrado'), isNull);
    });

    test('alarme adiado sobrevive ao reagendamento só enquanto a marcação não foi batida', () {
      final a = AlarmScreenData.fromReminder(all()[1]).snoozedCopy();
      // 08:03: a entrada ainda não foi batida (o 10 min depois continua na lista).
      expect(keepSnoozedAlarm(a, buildReminders(att(), nowDate: '2026-11-11', nowTime: '08:03')), isTrue);
      // Bateu a entrada: o adiado é apagado.
      final done = att(punches: [punch(PunchStatus.confirmed)]);
      expect(keepSnoozedAlarm(a, buildReminders(done, nowDate: '2026-11-11', nowTime: '08:03')), isFalse);
    });
  });

  group('modo do alarme', () {
    test('com a permissão de alarme exato: exato; sem ela: aproximado', () {
      expect(scheduleModeFor(exactAllowed: true), AndroidScheduleMode.exactAllowWhileIdle);
      expect(scheduleModeFor(exactAllowed: false), AndroidScheduleMode.inexactAllowWhileIdle);
    });
  });

  group('escala "Sem registro de ponto"', () {
    test('o dia vem como exempt: sem avisos de marcação; a batida continua liberada, só com aviso', () {
      final a = att(days: const [
        DayPlan(date: '2026-11-11', kind: DayKind.exempt, scheduleName: 'Sem registro de ponto'),
        DayPlan(date: '2026-11-12', kind: DayKind.exempt, scheduleName: 'Sem registro de ponto'),
      ]);
      expect(buildReminders(a, nowDate: '2026-11-11', nowTime: '07:00'), isEmpty);
      final l = a.links.single;
      expect(l.exemptToday, isTrue);
      expect(l.noScheduleToday, isFalse);
      expect(l.canPunch, isTrue);
      expect(l.today!.summary, 'Sem registro de ponto');
    });
  });
}
