import 'dart:async';
import 'dart:convert';

import 'package:casa_futuro_colaborador/app/local_preferences.dart';
import 'package:casa_futuro_colaborador/features/punch/alarm_refresh.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_controller.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:casa_futuro_colaborador/features/punch/stay_later.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_punch_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:casa_futuro_colaborador/integration/device/local_punch_reminders.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:timezone/timezone.dart' as tz;

import 'punch_flow_test.dart' show FakeCamera, FakeLocation, FakeReminders;

/// Alarme em dia com o app fechado: chave que só lê a escala. Dados sintéticos.
const _link = '00000000-0000-4000-8000-0000000000b1';
const _d1 = '2026-11-11', _d2 = '2026-11-12';

DayPlan _day(String date, String from, String to) => DayPlan(date: date, kind: DayKind.work, startsAt: from, endsAt: to);

Attendance _att(List<DayPlan> days, {String clock = '${_d1}T07:00:00', List<String> punches = const []}) {
  DateTime at(String s) => DateTime.parse('${s}Z').add(const Duration(hours: 3));
  return Attendance(serverTime: at(clock), today: clock.substring(0, 10), timeZone: 'America/Sao_Paulo', faceWindowSeconds: 300, links: [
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
  ]);
}

class _Server implements PunchGateway, AlarmScheduleGateway {
  late Attendance next;
  final valid = <String>{};
  final revoked = <String>[];
  int issued = 0, reads = 0;
  Object? failIssue, failRead;

  /// Segura a resposta da escala, para outra coisa acontecer no meio.
  Completer<void>? hold;

  @override
  Future<Attendance> attendance(String tenantId) async => next;
  @override
  Future<String> issueKey(String tenantId) async {
    if (failIssue case final e?) throw e;
    final k = 'chave-${++issued}';
    valid.add(k);
    return k;
  }

  @override
  Future<Attendance> schedule(String key) async {
    reads++;
    final a = next;
    await hold?.future;
    if (failRead case final e?) throw e;
    if (!valid.contains(key)) throw const AlarmKeyInvalid();
    return a;
  }

  @override
  Future<void> revokeKey(String key) async {
    valid.remove(key);
    revoked.add(key);
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

class _Background implements BackgroundRefresh {
  bool on = false;
  late Future<void> Function() handler;
  @override
  Future<void> start() async => on = true;
  @override
  Future<void> stop() async => on = false;
  @override
  void onRefresh(Future<void> Function() h) => handler = h;
}

/// O que o Android guarda, na ordem em que o app mexe.
class _Plugin implements FlutterLocalNotificationsPlugin {
  final pending = <int, String?>{};
  final log = <String>[];
  @override
  Future<bool?> initialize({required InitializationSettings settings, onDidReceiveNotificationResponse, onDidReceiveBackgroundNotificationResponse}) async => true;
  @override
  Future<List<PendingNotificationRequest>> pendingNotificationRequests() async => [for (final e in pending.entries) PendingNotificationRequest(e.key, null, null, e.value)];
  @override
  Future<void> cancel({required int id, String? tag}) async {
    log.add('apaga $id');
    pending.remove(id);
  }

  @override
  Future<void> zonedSchedule({required int id, required tz.TZDateTime scheduledDate, required NotificationDetails notificationDetails, required AndroidScheduleMode androidScheduleMode, String? title, String? body, String? payload, DateTimeComponents? matchDateTimeComponents}) async {
    log.add('grava $id');
    pending[id] = payload;
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

void main() {
  late _Server server;
  late _Background background;
  late FakeReminders reminders;
  late MemoryPreferences prefs;
  late DateTime now;

  setUp(() {
    server = _Server()..next = _att([_day(_d1, '08:00', '17:00'), _day(_d2, '08:00', '17:00')]);
    background = _Background();
    reminders = FakeReminders()..on = true;
    prefs = MemoryPreferences();
    now = DateTime.utc(2026, 11, 11, 10);
  });

  PunchController app() {
    final c = PunchController(
      PunchDeps(gateway: server, location: FakeLocation(), camera: FakeCamera(), reminders: reminders, alarms: server, background: background, now: () => now),
      preferences: prefs,
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<void> settle(PunchController c) async {
    await pumpEventQueue();
    await c.remindersSettled;
  }

  Future<PunchController> open({String account = 'ana', String tenant = 't'}) async {
    final c = app();
    await c.load(tenant, accountId: account);
    await settle(c);
    return c;
  }

  Future<void> closedApp() => refreshAlarmsInBackground(gateway: server, prefs: prefs, reminders: reminders);
  AlarmKey? key() => AlarmKey.decode(prefs.values[AlarmKey.storageKey]);
  List<String> alarms() => [for (final r in reminders.scheduled) if (r.stage == ReminderStage.onTime) '${r.mark.name} ${r.date} ${r.time}'];

  group('app fechado', () {
    test('o RH muda o dia: o alarme passa para o horário novo sem abrir o app', () async {
      await open();
      expect(alarms(), ['entry $_d1 08:00', 'exit $_d1 17:00', 'entry $_d2 08:00', 'exit $_d2 17:00']);
      server.next = _att([_day(_d1, '08:00', '17:00'), _day(_d2, '13:00', '22:00')], clock: '${_d1}T09:00:00', punches: ['${_d1}T08:00:00']);
      await closedApp();
      expect(alarms(), ['exit $_d1 17:00', 'entry $_d2 13:00', 'exit $_d2 22:00']);
    });

    test('mantém o lembrete de quem disse que fica até mais tarde', () async {
      final exit = ExitInfo(linkId: _link, workDate: _d1, at: DateTime.utc(2026, 11, 11, 17), timeZone: 'America/Sao_Paulo');
      await open();
      prefs.values[StayPlan.storageKey] = StayPlan.encodeAll([StayPlan(exit: exit, until: DateTime.utc(2026, 11, 11, 19), reason: StayReason.values.first, createdAt: DateTime.utc(2026, 11, 11, 20))]);
      server.next = _att([_day(_d1, '08:00', '17:00')], clock: '${_d1}T17:01:00', punches: ['${_d1}T08:00:00']);
      await closedApp();
      expect([for (final r in reminders.scheduled) '${r.date} ${r.time}'], ['$_d1 19:00']);
    });

    test('turno da noite: depois da meia-noite a saída de ontem continua', () async {
      const night = DayPlan(date: _d1, kind: DayKind.work, startsAt: '22:00', endsAt: '06:00', overnight: true);
      server.next = _att([night], clock: '${_d1}T22:05:00', punches: ['${_d1}T22:00:00']);
      await open();
      server.next = _att(const [DayPlan(date: _d2, kind: DayKind.off)], clock: '${_d2}T01:00:00');
      await closedApp();
      expect(alarms(), ['exit $_d2 06:00']);
    });

    test('sem chave ou com os avisos desligados não consulta o servidor', () async {
      await closedApp();
      await open();
      reminders.on = false;
      await closedApp();
      expect(server.reads, 0);
    });

    test('sem rede, os alarmes ficam como estavam; chave recusada é esquecida', () async {
      await open();
      final before = alarms();
      server.failRead = const PunchException(PunchFailure.network);
      await closedApp();
      expect([alarms(), key() != null], [before, true]);
      server.failRead = const AlarmKeyInvalid();
      await closedApp();
      expect([alarms(), key()], [before, null]);
    });

    test('saiu do app enquanto o servidor respondia: nada é agendado', () async {
      final c = await open();
      server.hold = Completer();
      final running = closedApp();
      await pumpEventQueue();
      await c.reset();
      reminders.scheduled = [];
      server.hold!.complete();
      await running;
      expect(reminders.scheduled, isEmpty);
    });
  });

  group('app vivo', () {
    test('a conferência usa a chave e reagenda; as telas seguem com a jornada completa', () async {
      final c = await open();
      final shown = c.attendance;
      server.next = _att([_day(_d1, '10:00', '19:00')]);
      now = now.add(const Duration(hours: 1));
      await background.handler();
      expect(server.reads, 1);
      expect(alarms(), ['entry $_d1 10:00', 'exit $_d1 19:00']);
      expect(identical(c.attendance, shown), isTrue);
      // Um reagendamento seguinte não volta para a escala antiga.
      await c.enableReminders();
      expect(alarms(), ['entry $_d1 10:00', 'exit $_d1 19:00']);
    });

    test('jornada recém-lida: não consulta de novo', () async {
      await open();
      await background.handler();
      expect(server.reads, 0);
    });

    test('o app leu a jornada durante a conferência: vale a do app', () async {
      final c = await open();
      now = now.add(const Duration(hours: 1));
      server
        ..next = _att([_day(_d1, '10:00', '19:00')])
        ..hold = Completer();
      final running = background.handler();
      await pumpEventQueue();
      server.next = _att([_day(_d1, '11:00', '20:00')]);
      now = now.add(const Duration(seconds: 5));
      await c.load('t');
      await settle(c);
      server.hold!.complete();
      await running;
      expect(alarms(), ['entry $_d1 11:00', 'exit $_d1 20:00']);
    });
  });

  group('a chave deste celular', () {
    test('nasce uma vez, liga a conferência e é trocada depois de 30 dias', () async {
      final c = await open();
      expect([server.issued, background.on, key()!.key], [1, true, 'chave-1']);
      await c.load('t');
      await settle(c);
      expect(server.issued, 1);
      now = now.add(const Duration(days: 31));
      await c.load('t');
      await settle(c);
      expect([key()!.key, server.revoked], ['chave-2', ['chave-1']]);
    });

    test('sair apaga e cancela a chave e desliga a conferência', () async {
      final c = await open();
      await c.reset();
      await pumpEventQueue();
      expect([key(), server.revoked, background.on], [null, ['chave-1'], false]);
    });

    test('outra pessoa no mesmo celular não herda a chave, nem se a jornada dela não carregar', () async {
      await open();
      server.failIssue = const PunchException(PunchFailure.server);
      await open(account: 'bia');
      expect([key(), server.revoked, background.on], [null, ['chave-1'], false]);
      server.failIssue = null;
      await open(account: 'bia');
      expect(key()!.accountId, 'bia');
    });

    test('servidor antigo, sem a rota: o app segue como antes e não insiste a cada leitura', () async {
      server.failIssue = const PunchException(PunchFailure.server);
      final c = await open();
      expect([c.error, key(), background.on, alarms().length], [null, null, false, 4]);
      server.failIssue = null;
      await c.load('t');
      await settle(c);
      expect(server.issued, 0);
      now = now.add(const Duration(hours: 2));
      await c.load('t');
      await settle(c);
      expect(server.issued, 1);
    });

    test('conteúdo estragado vale como nenhuma chave', () {
      expect([AlarmKey.decode(null), AlarmKey.decode('x'), AlarmKey.decode('{}')], [null, null, null]);
    });
  });

  group('servidor', () {
    test('a escala é pedida só com a chave: sem login e sem organização', () async {
      final seen = <http.Request>[];
      final gw = BackendPunchGateway(
        baseUrl: Uri.parse('https://api.exemplo.test'),
        store: MemorySessionStore()..value = 'sessao=1',
        client: MockClient((r) async {
          seen.add(r);
          if (r.url.path == '/v1/me/alarm-key') return http.Response(jsonEncode({'key': 'k1', 'expiresAt': '2027-02-09T10:00:00.000Z'}), 201);
          return http.Response(
              jsonEncode({
                'serverTime': '2026-11-11T10:00:00.000Z',
                'today': _d1,
                'timeZone': 'America/Sao_Paulo',
                'links': [
                  {
                    'employmentLinkId': _link,
                    'companyName': 'Empresa Exemplo',
                    'canPunch': true,
                    'nextKind': 'exit',
                    'days': [
                      {'date': _d1, 'kind': 'work', 'startsAt': '08:00', 'endsAt': '17:00', 'breaks': <Object?>[], 'overnight': false, 'leave': null, 'holiday': null},
                      {'date': _d2, 'kind': 'work', 'startsAt': '08:00', 'endsAt': '17:00', 'breaks': <Object?>[], 'overnight': false, 'leave': {'kind': 'undisclosed'}, 'holiday': null},
                    ],
                    'punchesToday': [
                      {'id': '1', 'kind': 'entry', 'recordedAt': '2026-11-11T11:00:00.000Z', 'status': 'confirmed'},
                    ],
                  },
                ],
              }),
              200);
        }),
      );
      expect(await gw.issueKey('t'), 'k1');
      expect(seen.single.headers, containsPair('x-tenant-id', 't'));
      final a = await gw.schedule('k1');
      expect(seen.last.headers['authorization'], 'Bearer k1');
      expect(seen.last.headers.keys, isNot(contains('cookie')));
      expect(seen.last.headers.keys, isNot(contains('x-tenant-id')));
      expect([a.links.single.areas, a.links.single.punchesToday.single.confirmed, a.links.single.days.last.notExpected], [isEmpty, true, true]);
    });

    test('401 = chave recusada; as outras falhas são passageiras', () async {
      BackendPunchGateway gw(int status) =>
          BackendPunchGateway(baseUrl: Uri.parse('https://api.exemplo.test'), store: MemorySessionStore(), client: MockClient((_) async => http.Response('{}', status)));
      await expectLater(gw(401).schedule('k'), throwsA(isA<AlarmKeyInvalid>()));
      for (final s in [403, 429, 500]) {
        await expectLater(gw(s).schedule('k'), throwsA(isA<PunchException>()));
      }
    });
  });

  test('no Android, os alarmes novos são gravados antes de apagar os que saíram', () async {
    final plugin = _Plugin()..pending[987654] = null;
    final day = DateTime.now().toUtc().add(const Duration(days: 2)).toIso8601String().substring(0, 10);
    final a = _att([_day(day, '08:00', '17:00')], clock: '${DateTime.now().toUtc().toIso8601String().substring(0, 10)}T07:00:00');
    final list = buildReminders(a, nowDate: a.today, nowTime: '07:00');
    final device = LocalPunchReminders(plugin: plugin);
    await device.schedule(list, timeZone: 'America/Sao_Paulo');
    expect(plugin.log.last, 'apaga 987654');
    expect(plugin.log.where((l) => l.startsWith('apaga')), hasLength(1));
    final first = {...plugin.pending.keys};
    // A mesma escala de novo: substitui no lugar, sem apagar nada.
    plugin.log.clear();
    await device.schedule(list, timeZone: 'America/Sao_Paulo');
    expect([plugin.pending.keys.toSet(), plugin.log.where((l) => l.startsWith('apaga'))], [first, isEmpty]);
    // Escala vazia: tudo sai.
    await device.schedule(const [], timeZone: 'America/Sao_Paulo');
    expect(plugin.pending, isEmpty);
  });
}
