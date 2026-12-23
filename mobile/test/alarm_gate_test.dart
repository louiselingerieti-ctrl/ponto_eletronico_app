import 'dart:io';

import 'package:casa_futuro_colaborador/app/local_preferences.dart';
import 'package:casa_futuro_colaborador/features/punch/alarm_refresh.dart';
import 'package:casa_futuro_colaborador/features/punch/night_shift.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:casa_futuro_colaborador/features/punch/stay_later.dart';
import 'package:flutter_test/flutter_test.dart';

import 'punch_flow_test.dart' show FakeReminders;

/// O alarme pergunta ao servidor antes de tocar: ponto batido no tablet cala o
/// alarme do celular; na dúvida, toca. Dados sintéticos.
const _link = '00000000-0000-4000-8000-0000000000b1';
const _d1 = '2026-11-11', _d2 = '2026-11-12';
const _lunch = [BreakPlan(startsAt: '12:00', endsAt: '13:00')];

DateTime _at(String s) => DateTime.parse('${s}Z').add(const Duration(hours: 3));

DayPlan _day(String date) => DayPlan(date: date, kind: DayKind.work, startsAt: '08:00', endsAt: '17:00', breaks: _lunch);
DayPlan _night(String date) => DayPlan(date: date, kind: DayKind.work, startsAt: '22:00', endsAt: '06:00', overnight: true);

/// [clock] e [punches] na hora civil da operação.
Attendance _att(String clock, {required List<DayPlan> days, List<String> punches = const [], PunchStatus status = PunchStatus.confirmed, String link = _link}) => Attendance(
      serverTime: _at(clock),
      today: clock.substring(0, 10),
      timeZone: 'America/Sao_Paulo',
      faceWindowSeconds: 300,
      links: [
        LinkAttendance(
          employmentLinkId: link,
          companyName: 'Empresa Exemplo',
          canPunch: true,
          nextKind: PunchKind.entry,
          areas: const [],
          days: days,
          punchesToday: [
            for (final (i, p) in punches.indexed)
              PunchRecord(id: '$i', kind: i.isEven ? PunchKind.entry : PunchKind.exit, recordedAt: _at(p), status: status, verdict: LocationVerdict.inside),
          ],
        ),
      ],
    );

class _Server implements AlarmScheduleGateway {
  late Attendance next;
  Object? fail;
  int reads = 0;
  @override
  Future<Attendance> schedule(String key) async {
    reads++;
    if (fail case final e?) throw e;
    return next;
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

void main() {
  late _Server server;
  late FakeReminders reminders;
  late MemoryPreferences prefs;

  setUp(() async {
    server = _Server();
    reminders = FakeReminders()..on = true;
    prefs = MemoryPreferences();
    await prefs.write(AlarmKey.storageKey, AlarmKey(accountId: 'ana', tenantId: 't', key: 'chave', issuedAt: DateTime.utc(2026, 11, 1)).encode());
  });

  /// O alarme como o Android o guarda: agendado com a leitura [a], ida e volta pelo payload.
  AlarmScreenData alarm(Attendance a, PunchMark mark, ReminderStage stage, {String date = _d1, List<NightShift> nights = const []}) {
    final r = buildReminders(a, nowDate: a.today, nowTime: localTimeOf(a.serverTime), nights: nights)
        .firstWhere((r) => r.mark == mark && r.stage == stage && r.target!.workDate == date);
    return AlarmScreenData.fromPayload(AlarmScreenData.fromReminder(r).toPayload())!;
  }

  Future<bool> silent(AlarmScreenData a) => silenceIfPunched(a, gateway: server, prefs: prefs, reminders: reminders);

  final morning = _att('${_d1}T07:00:00', days: [_day(_d1), _day(_d2)]);

  test('bateu no tablet: o alarme de 10 minutos não toca, e o aviso parado dele sai junto', () async {
    final late = alarm(morning, PunchMark.entry, ReminderStage.late);
    server.next = _att('${_d1}T08:10:00', days: [_day(_d1), _day(_d2)], punches: ['${_d1}T08:04:00']);
    expect(await silent(late), isTrue);
    expect(reminders.cancelled, containsAll([late.id, late.followUpId!]));
    // Só os avisos da entrada: os da saída para o intervalo continuam.
    expect(reminders.cancelled, isNot(contains(alarm(morning, PunchMark.breakOut, ReminderStage.before).baseId)));
  });

  test('bateu antes da hora: o alarme da hora também não toca', () async {
    server.next = _att('${_d1}T08:00:00', days: [_day(_d1)], punches: ['${_d1}T07:55:00']);
    expect(await silent(alarm(morning, PunchMark.entry, ReminderStage.onTime)), isTrue);
  });

  test('não bateu, ou o ponto ainda está sem foto: toca', () async {
    final late = alarm(morning, PunchMark.entry, ReminderStage.late);
    server.next = _att('${_d1}T08:10:00', days: [_day(_d1)]);
    expect(await silent(late), isFalse);
    server.next = _att('${_d1}T08:10:00', days: [_day(_d1)], punches: ['${_d1}T08:04:00'], status: PunchStatus.pendingFace);
    expect(await silent(late), isFalse);
    expect(reminders.cancelled, isEmpty);
  });

  test('cada marcação confere a sua: intervalo, volta e saída', () async {
    Future<List<bool>> after(List<String> punches) async {
      server.next = _att('${_d1}T17:10:00', days: [_day(_d1)], punches: punches);
      return [for (final m in PunchMark.values) await silent(alarm(morning, m, ReminderStage.late))];
    }

    expect(await after(['${_d1}T08:00:00']), [true, false, false, false]);
    expect(await after(['${_d1}T08:00:00', '${_d1}T12:00:00']), [true, true, false, false]);
    expect(await after(['${_d1}T08:00:00', '${_d1}T12:00:00', '${_d1}T13:00:00']), [true, true, true, false]);
    expect(await after(['${_d1}T08:00:00', '${_d1}T12:00:00', '${_d1}T13:00:00', '${_d1}T17:02:00']), [true, true, true, true]);
    expect(await silent(alarm(morning, PunchMark.exit, ReminderStage.ask)), isTrue);
  });

  test('alarme agendado na véspera: vale o dia dele, não a posição na lista', () async {
    final tomorrow = alarm(morning, PunchMark.entry, ReminderStage.late, date: _d2);
    server.next = _att('${_d2}T08:10:00', days: [_day(_d2)], punches: ['${_d2}T08:01:00']);
    expect(await silent(tomorrow), isTrue);
    server.next = _att('${_d2}T08:10:00', days: [_day(_d2)]);
    expect(await silent(tomorrow), isFalse);
  });

  test('na dúvida, toca: sem rede, chave recusada, sem chave, outro vínculo, alarme de versão antiga', () async {
    final late = alarm(morning, PunchMark.entry, ReminderStage.late);
    server.next = _att('${_d1}T08:10:00', days: [_day(_d1)], punches: ['${_d1}T08:04:00'], link: 'outro');
    expect(await silent(late), isFalse);
    server.next = _att('${_d1}T08:10:00', days: [_day(_d1)], punches: ['${_d1}T08:04:00']);
    expect(await silent(const AlarmScreenData(id: 1003, baseId: 1000, title: 't', subtitle: 's', canSnooze: false)), isFalse);
    server.fail = const PunchException(PunchFailure.server);
    expect(await silent(late), isFalse);
    server.fail = const AlarmKeyInvalid();
    expect(await silent(late), isFalse);
    await prefs.write(AlarmKey.storageKey, null);
    final reads = server.reads;
    expect(await silent(late), isFalse);
    expect([server.reads, reminders.cancelled], [reads, isEmpty]);
  });

  test('alarme adiado continua sabendo de qual marcação é', () async {
    final again = AlarmScreenData.fromPayload(alarm(morning, PunchMark.entry, ReminderStage.onTime).snoozedCopy().toPayload())!;
    server.next = _att('${_d1}T08:05:00', days: [_day(_d1)], punches: ['${_d1}T08:04:00']);
    expect(await silent(again), isTrue);
  });

  test('turno da noite: a saída batida de madrugada no tablet cala o alarme', () async {
    final evening = _att('${_d1}T22:30:00', days: [_night(_d1), _night(_d2)], punches: ['${_d1}T22:00:00']);
    await keepNightShifts(prefs, evening);
    final exit = alarm(evening, PunchMark.exit, ReminderStage.late);
    server.next = _att('${_d2}T06:10:00', days: [_night(_d2)], punches: ['${_d2}T06:03:00']);
    expect(await silent(exit), isTrue);
    server.next = _att('${_d2}T06:10:00', days: [_night(_d2)]);
    expect(await silent(exit), isFalse);
  });

  test('"Vou ficar até mais tarde": saiu antes pelo tablet, o lembrete não toca', () async {
    final ask = alarm(morning, PunchMark.exit, ReminderStage.ask);
    final plan = StayPlan(exit: ask.exit!, until: DateTime.utc(2026, 11, 11, 19), reason: StayReason.closing, createdAt: _at('${_d1}T17:05:00'));
    await prefs.write(StayPlan.storageKey, StayPlan.encodeAll([plan]));
    final stay = AlarmScreenData.fromPayload(AlarmScreenData.fromReminder(stayReminderFrom(ask, plan)).toPayload())!;
    const until = ['${_d1}T08:00:00', '${_d1}T12:00:00', '${_d1}T13:00:00'];
    server.next = _att('${_d1}T19:00:00', days: [_day(_d1)], punches: until);
    expect(await silent(stay), isFalse);
    server.next = _att('${_d1}T19:00:00', days: [_day(_d1)], punches: [...until, '${_d1}T18:40:00']);
    expect(await silent(stay), isTrue);
    expect(reminders.cancelled, [stay.id, stay.followUpId]);
  });

  test('os nomes que o Android usa para chamar a conferência existem no Dart', () {
    final kotlin = File('android/app/src/main/kotlin/br/com/ponto/ponto_colaborador/AlarmGate.kt').readAsStringSync();
    String value(String name) => RegExp('const val $name = "([^"]+)"').firstMatch(kotlin)!.group(1)!;
    final dart = File(value('LIBRARY').replaceFirst('package:casa_futuro_colaborador/', 'lib/')).readAsStringSync();
    expect(dart, contains("@pragma('vm:entry-point')\nFuture<void> ${value('ENTRYPOINT')}()"));
    expect(dart, contains("MethodChannel('${value('CHANNEL')}')"));
  });
}
