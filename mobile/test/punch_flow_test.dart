import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:casa_futuro_colaborador/app/app.dart';
import 'package:casa_futuro_colaborador/app/app_services.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_controller.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_auth_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_punch_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:casa_futuro_colaborador/shared/format/dates_pt.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'backend_auth_gateway_test.dart' show FakeBackend;
import 'support.dart';

const _tenant = '00000000-0000-4000-8000-0000000000a1';
const _link = '00000000-0000-4000-8000-0000000000b1';

/// Servidor FALSO do ponto, com as respostas do backend (módulo punches).
class FakePunchServer {
  final requests = <http.Request>[];
  final punches = <Map<String, Object?>>[];

  /// Confirmadas com foto pela própria pessoa; null = servidor antigo.
  List<Map<String, Object?>>? selfConfirmed;
  DateTime now = DateTime.utc(2026, 11, 11, 11, 0); // 08:00 em São Paulo
  bool hasArea = true;
  bool canPunch = true;
  List<Map<String, Object?>> links = [{}];
  String locationStatus = 'inside';
  int? distanceM = 40;
  String? registerError;

  /// A hora da localização que o servidor devolve (servidor antigo: o campo nem vem).
  DateTime? locatedAt;
  String? faceError;
  int attendanceStatus = 200;
  String attendanceErrorCode = 'internal_error';

  /// Quantas vezes o envio da foto cai por falta de rede (antes de chegar).
  int faceDrops = 0;

  /// Força o tipo que o servidor decide na próxima batida (ex.: alguém bateu
  /// no terminal entre a leitura da jornada e a confirmação).
  String? decideKind;

  /// Intervalos previstos nos dias trabalhados (como o servidor manda).
  List<Map<String, String>> breaks = [];

  /// Servidor antigo: só os campos de UM intervalo, sem a lista.
  bool legacyBreakFields = false;

  /// O que a escala prevê para HOJE ('work', 'off' ou 'unassigned').
  String todayKind = 'work';

  /// Afastamento e feriado por data, como o servidor manda (o dia continua 'work').
  Map<String, String> leaves = {};

  /// Folga do banco de horas por data (servidor antigo: o campo nem vem).
  Map<String, Map<String, Object?>> banksOff = {};
  Map<String, String> holidays = {};

  /// Hoje no servidor (as capturas usam outra data).
  String today = '2026-11-11';
  String _plus(int n) => DateTime.parse(today).add(Duration(days: n)).toIso8601String().substring(0, 10);

  Map<String, Object?> _day(String date, String kind) => {
        'date': date,
        'kind': kind,
        'startsAt': kind == 'work' ? '08:00' : null,
        'endsAt': kind == 'work' ? '17:00' : null,
        'breakMinutes': kind == 'work' ? 60 : 0,
        if (!legacyBreakFields) 'breaks': kind == 'work' ? breaks : <Object>[],
        'breakStartsAt': kind == 'work' ? (breaks.firstOrNull?['startsAt']) : null,
        'breakEndsAt': kind == 'work' ? (breaks.firstOrNull?['endsAt']) : null,
        'overnight': false,
        'scheduleName': kind == 'work' ? 'Comercial 40h' : null,
        'leave': leaves[date] == null ? null : {'kind': leaves[date]},
        'holiday': holidays[date] == null ? null : {'name': holidays[date]},
        'bankOff': ?banksOff[date],
      };

  String get nextKind => punches.where((p) => p['status'] == 'confirmed').lastOrNull?['kind'] == 'entry' ? 'exit' : 'entry';

  Map<String, Object?> get attendance => {
        'serverTime': now.toIso8601String(),
        'today': today,
        'timeZone': 'America/Sao_Paulo',
        'faceWindowSeconds': 300,
        'links': [
          for (final _ in links)
            {
              'employmentLinkId': _link,
              'companyId': '00000000-0000-4000-8000-0000000000c9',
              'companyName': 'Casa do Futuro',
              'establishmentName': 'Loja Centro',
              'canPunch': canPunch,
              'nextKind': nextKind,
              'days': [for (var i = 0; i < 7; i++) _day(_plus(i), i == 0 ? todayKind : (i == 3 || i == 4 ? 'off' : 'work'))],
              'areas': hasArea
                  ? [
                      {'id': 'a1', 'name': 'Loja Centro', 'latitude': -23.5, 'longitude': -46.6, 'radiusM': 150}
                    ]
                  : <Object>[],
              'punchesToday': punches,
              'selfConfirmedToday': ?selfConfirmed,
            }
        ],
      };

  http.Response _error(int status, String code) => http.Response(jsonEncode({'error': {'code': code, 'message': 'x'}}), status);

  MockClient get client => MockClient((r) async {
        requests.add(r);
        if (r.headers['cookie'] != '__Secure-ponto.session_token=tok.sig') return _error(401, 'unauthenticated');
        if (r.headers['x-tenant-id'] != _tenant) return _error(400, 'tenant_required');
        if (r.method == 'POST' && r.headers['origin'] != 'https://api.exemplo.test') return _error(403, 'origin_not_allowed');
        final path = r.url.path;
        if (r.method == 'GET' && path == '/v1/me/attendance') {
          if (attendanceStatus != 200) return _error(attendanceStatus, attendanceErrorCode);
          return http.Response(jsonEncode(attendance), 200, headers: {'content-type': 'application/json; charset=utf-8'});
        }
        if (r.method == 'POST' && path == '/v1/me/punches') {
          if (registerError != null) return _error(registerError == 'punch_too_soon' ? 409 : 422, registerError!);
          final b = jsonDecode(r.body) as Map;
          final located = b['location'] != null;
          final p = <String, Object?>{
            'id': 'p${punches.length + 1}',
            // O SERVIDOR decide o tipo, como no terminal; o pedido não leva tipo.
            'kind': decideKind ?? nextKind,
            'recordedAt': now.toIso8601String(),
            'locatedAt': ?locatedAt?.toIso8601String(),
            'status': 'pending_face',
            'locationStatus': located ? (hasArea ? locationStatus : 'no_area') : 'unavailable',
            'areaName': located && hasArea ? 'Loja Centro' : null,
            'distanceM': located && hasArea ? distanceM : null,
            'mockLocation': located && (b['location'] as Map)['mock'] == true,
            'faceDeadline': now.add(const Duration(minutes: 5)).toIso8601String(),
          };
          punches.add(p);
          return http.Response(jsonEncode(p), 201, headers: {'content-type': 'application/json; charset=utf-8'});
        }
        final face = RegExp(r'^/v1/me/punches/(p\d+)/face$').firstMatch(path);
        if (r.method == 'POST' && face != null && faceDrops > 0) {
          faceDrops--;
          throw http.ClientException('sem rede');
        }
        if (r.method == 'POST' && face != null) {
          if (faceError != null) return _error(faceError == 'punch_already_confirmed' ? 409 : 422, faceError!);
          final p = punches.firstWhere((x) => x['id'] == face.group(1));
          p['status'] = 'confirmed';
          p['faceDeadline'] = null;
          return http.Response(jsonEncode(p), 200, headers: {'content-type': 'application/json; charset=utf-8'});
        }
        return http.Response('not found', 404);
      });
}

class FakeLocation implements LocationSource {
  LocationResult result = const LocationResult.ok(DeviceLocation(latitude: -23.4996, longitude: -46.6, accuracyM: 12));
  int reads = 0;
  @override
  Future<LocationResult> current() async {
    reads++;
    return result;
  }
}

/// PNG 1×1 válido: a prévia da foto consegue mostrar.
final tinyPng = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

class FakeCamera implements SelfieCamera {
  SelfieResult result = SelfieResult.ok(tinyPng);
  int shots = 0;
  int settings = 0;
  @override
  Future<SelfieResult> capture() async {
    shots++;
    return result;
  }

  @override
  Future<void> openSettings() async => settings++;
}

class FakeReminders implements PunchReminders {
  bool on = false;
  bool grant = true;
  bool exact = false;
  bool grantExact = true;
  int requests = 0;
  int exactRequests = 0;
  List<PunchReminder> scheduled = [];
  String? timeZone;
  int clears = 0;
  void Function()? _onTap;
  @override
  Future<bool> enabled() async => on;
  @override
  Future<bool> request() async {
    requests++;
    return on = grant;
  }

  @override
  Future<bool> exactEnabled() async => exact;
  @override
  Future<bool> requestExact() async {
    exactRequests++;
    return exact = grantExact;
  }

  @override
  void onTap(void Function() handler) => _onTap = handler;

  /// A pessoa toca no aviso, na barra de notificações.
  void tap() => _onTap?.call();

  /// Aviso de 5 min antes desligado no Android; a pessoa liga nos ajustes.
  bool silenced = false;
  @override
  Future<bool> beforeSilenced() async => silenced;
  @override
  Future<bool> openBeforeSettings() async => silenced = false;

  bool fullScreen = false;
  bool grantFullScreen = true;
  int fullScreenRequests = 0;
  int tests = 0;
  final stopped = <int>[];
  final snoozed = <int>[];
  int unlocks = 0;
  bool unlockResult = true;
  int leaves = 0;
  void Function(AlarmScreenData)? _onAlarm;

  @override
  void onAlarm(void Function(AlarmScreenData) handler) {
    _onAlarm = handler;
    final a = _alarmPending;
    if (a != null) {
      _alarmPending = null;
      handler(a);
    }
  }

  /// Alarme tocando agora na barra de notificações (o som).
  AlarmScreenData? ringing;
  AlarmScreenData? _alarmPending;

  /// O alarme dispara e abre a tela cheia (ou a pessoa toca nele). Como no
  /// aparelho, o som segue tocando até alguém mexer ou o tempo acabar.
  void ring(AlarmScreenData a, {bool opensScreen = true}) {
    ringing = a;
    if (!opensScreen) return;
    final h = _onAlarm;
    if (h == null) {
      _alarmPending = a;
    } else {
      h(a);
    }
  }

  @override
  Future<AlarmScreenData?> ringingAlarm() async => ringing;
  @override
  Future<bool> isRinging(AlarmScreenData a) async => ringing?.id == a.id;

  @override
  Future<bool> fullScreenEnabled() async => fullScreen;
  @override
  Future<bool> requestFullScreen() async {
    fullScreenRequests++;
    return fullScreen = grantFullScreen;
  }

  bool overApps = false;
  bool grantOverApps = true;
  int overAppsRequests = 0;
  @override
  Future<bool> overAppsEnabled() async => overApps;
  @override
  Future<bool> requestOverApps() async {
    overAppsRequests++;
    return overApps = grantOverApps;
  }

  @override
  Future<void> testAlarm() async => tests++;
  @override
  Future<void> stopAlarm(AlarmScreenData a) async {
    stopped.add(a.id);
    ringing = null;
  }
  final cancelled = <int>[];
  @override
  Future<void> cancelMark(AlarmScreenData a) async => cancelled.addAll(a.markIds);
  final dayCancelled = <int>[];
  @override
  Future<void> cancelDay(AlarmScreenData a) async {
    dayCancelled.add(a.id);
    ringing = null;
    final ids = a.dayIds!;
    scheduled = [for (final r in scheduled) if (r.id < ids.from || r.id > ids.to) r];
  }

  @override
  Future<void> snoozeAlarm(AlarmScreenData a) async {
    snoozed.add(a.id);
    ringing = null;
  }
  @override
  Future<bool> unlock() async {
    unlocks++;
    return unlockResult;
  }

  @override
  Future<void> leaveLockScreen() async => leaves++;

  bool failSchedule = false;

  /// Segura a gravação dos alarmes, como o Android, que demora.
  Completer<void>? slow;

  @override
  Future<void> schedule(List<PunchReminder> reminders, {required String timeZone}) async {
    await slow?.future;
    if (failSchedule) throw StateError('sem alarmes');
    scheduled = reminders;
    this.timeZone = timeZone;
  }

  void Function()? openHome;
  @override
  void onOpenHome(void Function() handler) => openHome = handler;

  void Function(AlarmScreenData)? onStayHandler;
  @override
  void onStay(void Function(AlarmScreenData) handler) => onStayHandler = handler;

  /// Lembrete pedido em "Vou ficar até mais tarde" e os avisos que ele apagou.
  PunchReminder? stay;
  List<int> replaced = const [];
  bool failStay = false;
  @override
  Future<void> scheduleStay(PunchReminder reminder, {required List<int> replaces, required String timeZone}) async {
    if (failStay) throw Exception('sem agenda');
    stay = reminder;
    replaced = replaces;
    scheduled = [...scheduled.where((r) => !replaces.contains(r.id)), reminder];
  }

  @override
  Future<void> clear() async {
    clears++;
    scheduled = [];
  }
}

void main() {
  setUpAll(loadAppFonts);
  final base = Uri.parse('https://api.exemplo.test');

  group('servidor (BackendPunchGateway)', () {
    late FakePunchServer server;
    late MemorySessionStore store;
    late BackendPunchGateway gw;
    setUp(() {
      server = FakePunchServer();
      store = MemorySessionStore()..value = '__Secure-ponto.session_token=tok.sig';
      gw = BackendPunchGateway(baseUrl: base, store: store, client: server.client);
    });
    Future<PunchFailure> failureOf(Future<Object?> f) async {
      try {
        await f;
      } on PunchException catch (e) {
        return e.failure;
      }
      fail('esperava PunchException');
    }

    test('lê a jornada: escala, área e próximo ponto', () async {
      final a = await gw.attendance(_tenant);
      expect(a.today, '2026-11-11');
      expect(a.faceWindowSeconds, 300);
      final l = a.links.single;
      expect([l.companyName, l.establishmentName, l.canPunch, l.nextKind, l.hasArea], ['Casa do Futuro', 'Loja Centro', true, PunchKind.entry, true]);
      expect([l.areas.single.name, l.areas.single.latitude, l.areas.single.radiusM], ['Loja Centro', -23.5, 150]);
      expect(l.today!.summary, '08:00 às 17:00');
      expect(l.days[3].summary, 'Folga');
      expect(server.requests.single.headers.containsKey('origin'), isFalse, reason: 'leitura não precisa de Origin');
    });

    test('folga do banco: o dia inteiro não é esperado; a de parte do dia muda o horário; férias valem no lugar', () async {
      server.banksOff = {
        '2026-11-11': {'kind': 'late_entry', 'at': '10:00', 'usesMinutes': 120},
        '2026-11-12': {'kind': 'full', 'at': null, 'usesMinutes': 480},
      };
      var days = (await gw.attendance(_tenant)).links.single.days;
      expect([days[0].summary, days[0].notExpected, days[0].bankOff!.usesMinutes], ['10:00 às 17:00', false, 120]);
      expect([days[1].summary, days[1].notExpected], ['Folga do banco de horas', true]);
      server.leaves = {'2026-11-12': 'vacation'};
      days = (await gw.attendance(_tenant)).links.single.days;
      expect([days[1].bankOff, days[1].notExpected], [null, true]);
    });

    test('lê os intervalos da escala (lista nova e, de servidor antigo, o par de campos)', () async {
      expect((await gw.attendance(_tenant)).links.single.today!.breaks, isEmpty);
      server.breaks = [
        {'startsAt': '10:00', 'endsAt': '10:15'},
        {'startsAt': '12:00', 'endsAt': '13:00'},
      ];
      expect([for (final b in (await gw.attendance(_tenant)).links.single.today!.breaks) '${b.startsAt}-${b.endsAt}'], ['10:00-10:15', '12:00-13:00']);
      server.legacyBreakFields = true;
      expect([for (final b in (await gw.attendance(_tenant)).links.single.today!.breaks) '${b.startsAt}-${b.endsAt}'], ['10:00-10:15']);
    });

    test('etapa 1 envia a localização com Origin da API e tenant; etapa 2 envia a selfie em base64', () async {
      final p = await gw.register(_tenant,
          employmentLinkId: _link, clientEventId: 'evt-1', location: const DeviceLocation(latitude: -23.4996, longitude: -46.6, accuracyM: 12, mock: true));
      expect([p.status, p.verdict, p.distanceM, p.mockLocation], [PunchStatus.pendingFace, LocationVerdict.inside, 40, true]);
      expect(p.faceDeadline!.difference(p.recordedAt), const Duration(minutes: 5));
      final sent = server.requests.last;
      expect(sent.headers['origin'], 'https://api.exemplo.test');
      expect(sent.headers['x-tenant-id'], _tenant);
      final body = jsonDecode(sent.body) as Map;
      expect(body['clientEventId'], 'evt-1');
      expect(body.containsKey('kind'), isFalse, reason: 'quem decide Entrada/Saída é o servidor');
      expect(body['location'], {'latitude': -23.4996, 'longitude': -46.6, 'accuracyM': 12, 'mock': true});

      final done = await gw.confirm(_tenant, p.id, Uint8List.fromList([0xff, 0xd8, 0xff]));
      expect(done.confirmed, isTrue);
      expect((jsonDecode(server.requests.last.body) as Map)['dataBase64'], base64Encode([0xff, 0xd8, 0xff]));
    });

    test('a idade da localização vai em segundos; sem localização ou sem ela, o campo não vai', () async {
      Map<dynamic, dynamic> sent() => jsonDecode(server.requests.last.body) as Map;
      const loc = DeviceLocation(latitude: -23.4996, longitude: -46.6, accuracyM: 12);
      await gw.register(_tenant, employmentLinkId: _link, clientEventId: 'a1', location: loc, locationAge: const Duration(seconds: 95, milliseconds: 400));
      expect(sent()['locationAgeSeconds'], 95);
      await gw.register(_tenant, employmentLinkId: _link, clientEventId: 'a2', location: null, locationAge: const Duration(seconds: 95));
      expect(sent().containsKey('locationAgeSeconds'), isFalse);
      await gw.register(_tenant, employmentLinkId: _link, clientEventId: 'a3', location: loc);
      expect(sent().containsKey('locationAgeSeconds'), isFalse);
    });

    test('sem localização o corpo leva null e o ponto volta sinalizado', () async {
      final p = await gw.register(_tenant, employmentLinkId: _link, clientEventId: 'evt-2', location: null);
      expect((jsonDecode(server.requests.last.body) as Map).containsKey('location'), isTrue);
      expect((jsonDecode(server.requests.last.body) as Map)['location'], isNull);
      expect([p.verdict, p.flagged], [LocationVerdict.unavailable, true]);
    });

    test('cada recusa do servidor vira a falha certa', () async {
      Future<PunchFailure> reg() => failureOf(gw.register(_tenant, employmentLinkId: _link, clientEventId: 'e', location: null));
      server.registerError = 'punch_too_soon';
      expect(await reg(), PunchFailure.tooSoon);
      server.registerError = 'employment_link_not_found';
      expect(await reg(), PunchFailure.noLink);
      server.registerError = 'company_inactive';
      expect(await reg(), PunchFailure.companyInactive);
      server.registerError = null;
      final p = await gw.register(_tenant, employmentLinkId: _link, clientEventId: 'e', location: null);
      for (final (code, failure) in [
        ('punch_face_window_expired', PunchFailure.windowExpired),
        ('punch_already_confirmed', PunchFailure.alreadyConfirmed),
        ('invalid_selfie', PunchFailure.invalidSelfie),
        ('selfie_too_large', PunchFailure.invalidSelfie),
      ]) {
        server.faceError = code;
        expect(await failureOf(gw.confirm(_tenant, p.id, Uint8List(3))), failure, reason: code);
      }
    });

    test('sem sessão guardada, sessão recusada e sem rede', () async {
      store.value = null;
      expect(await failureOf(gw.attendance(_tenant)), PunchFailure.sessionExpired);
      expect(server.requests, isEmpty);
      store.value = '__Secure-ponto.session_token=outra';
      expect(await failureOf(gw.attendance(_tenant)), PunchFailure.sessionExpired);
      final offline = BackendPunchGateway(baseUrl: base, store: MemorySessionStore()..value = 'c=1', client: MockClient((_) async => throw http.ClientException('sem rede')));
      expect(await failureOf(offline.attendance(_tenant)), PunchFailure.network);
    });
  });

  group('+ Registrar pela tela', () {
    Future<(AppServices, FakePunchServer, FakeLocation, FakeCamera, FakeReminders)> pumpReal(WidgetTester t, {void Function(FakePunchServer, FakeLocation, FakeCamera, FakeReminders)? setup, bool dark = false, Future<void> Function(FakeReminders)? beforeLogin}) async {
      t.view.physicalSize = const Size(400, 1500);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final auth = FakeBackend();
      final server = FakePunchServer();
      final location = FakeLocation();
      final camera = FakeCamera();
      final reminders = FakeReminders();
      setup?.call(server, location, camera, reminders);
      final store = MemorySessionStore();
      var ids = 0;
      final s = AppServices(
        now: () => demoNow,
        auth: BackendAuthGateway(baseUrl: base, store: store, client: auth.client),
        punch: PunchDeps(
          gateway: BackendPunchGateway(baseUrl: base, store: store, client: server.client),
          location: location,
          camera: camera,
          reminders: reminders,
          now: () => server.now,
          newId: () => 'evt-${++ids}',
        ),
      );
      addTearDown(s.dispose);
      await t.pumpWidget(RepaintBoundary(key: rootKey, child: CasaFuturoApp(services: s, themeMode: dark ? ThemeMode.dark : ThemeMode.light)));
      await s.init();
      await t.pumpAndSettle();
      await beforeLogin?.call(reminders);
      await t.enterText(find.byType(TextFormField).first, 'ana@casadofuturo.com.br');
      await t.enterText(find.byType(TextFormField).last, 'senha-correta-12');
      await tapText(t, 'Entrar');
      return (s, server, location, camera, reminders);
    }

    Iterable<http.Request> writes(FakePunchServer s) => s.requests.where((r) => r.method == 'POST');

    /// Botão cujo texto também é o título da tela: toca o último (o botão).
    Future<void> press(WidgetTester t, String label) async {
      final f = find.text(label).last;
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await settleSimulated(t);
    }

    Future<void> toConfirm(WidgetTester t) async {
      await tapNav(t, 'Registrar');
      await tapText(t, 'Tirar foto');
    }

    /// "Entrada registrada às 08:00", no relógio do aparelho de teste.
    String registered(String label, DateTime at) => '$label registrada às ${DatesPt.hm(at.toLocal())}';

    testWidgets('início mostra a escala de hoje, a área real e o atalho para registrar', (t) async {
      await pumpReal(t);
      expect(find.text('Seu ponto hoje'), findsOneWidget);
      expect(find.text('Escala de hoje: 08:00 às 17:00'), findsOneWidget);
      expect(find.text('Nenhum ponto registrado hoje.'), findsOneWidget);
      expect(find.text('Minha área'), findsOneWidget);
      expect(find.text('Cadastrada pela empresa'), findsOneWidget);
      expect(find.text('Ativar avisos'), findsOneWidget);
      await tapText(t, 'Registrar ponto');
      expect(find.text('Agora, tire sua foto').hitTestable(), findsOneWidget);
    });

    testWidgets('batida no tablet: o início diz que veio do terminal, sem "Sem localização" nem sinal para o RH', (t) async {
      final (_, server, _, _, _) = await pumpReal(t, setup: (s, _, _, _) {
        Map<String, Object?> terminal(String id, String kind, int hoursAgo, String method) => {
              'id': id,
              'kind': kind,
              'source': 'terminal',
              'identificationMethod': method,
              'recordedAt': s.now.subtract(Duration(hours: hoursAgo)).toIso8601String(),
              'status': 'confirmed',
              'locationStatus': null,
              'areaName': null,
              'distanceM': null,
              'mockLocation': false,
              'faceDeadline': null,
            };
        s.punches.addAll([terminal('p0', 'entry', 4, 'face'), terminal('p1', 'exit', 1, 'code')]);
      });
      expect(find.textContaining('Entrada às'), findsOneWidget);
      expect(find.textContaining(RegExp(r'^Saída[^·]* às ')), findsOneWidget);
      expect(t.getTopLeft(find.textContaining(RegExp(r'^Saída[^·]* às '))).dy < t.getTopLeft(find.textContaining('Entrada às')).dy, isTrue,
          reason: 'a batida mais recente aparece primeiro');
      expect(find.textContaining(' · tablet'), findsNWidgets(2));
      expect(find.text('No tablet da empresa · reconhecimento facial'), findsOneWidget);
      expect(find.text('No tablet da empresa · código + foto'), findsOneWidget);
      expect(find.text('Sem localização do aparelho'), findsNothing);
      expect(server.punches, hasLength(2));
    });

    testWidgets('ordem obrigatória: localização → foto → confirmar; sem escolha de tipo; só a confirmação grava', (t) async {
      final (_, server, location, camera, _) = await pumpReal(t);
      await tapNav(t, 'Registrar');
      expect(find.text('Agora, tire sua foto'), findsOneWidget);
      expect(find.text('Loja Centro · consulta deste registro'), findsOneWidget);
      expect(location.reads, 1);
      expect(camera.shots, 0, reason: 'a câmera só abre com o toque');

      await tapText(t, 'Tirar foto');
      expect(find.text('Confira sua foto'), findsOneWidget);
      expect(find.textContaining('Seu ponto ainda não foi registrado'), findsOneWidget);
      // A foto já registra: não há mais a tela "Confirmar registro".
      expect(find.text('Usar esta foto'), findsNothing);
      expect(find.text('Confirmar registro'), findsNothing);
      // Como no terminal: a pessoa não escolhe Entrada ou Saída.
      expect(find.text('Qual registro deseja fazer?'), findsNothing);
      // O nome mostrado vem da sequência (o servidor confirma), não de uma escolha.
      expect(find.text('Você vai registrar'), findsOneWidget);
      expect(find.textContaining('Entrada, '), findsOneWidget);
      expect(find.text('Saída'), findsNothing);
      expect(find.text('Alterar tipo de registro'), findsNothing);
      expect(find.textContaining('O sistema confirma se é entrada ou saída pela sequência'), findsOneWidget);
      expect(writes(server), isEmpty, reason: 'nada é gravado antes de confirmar');

      await press(t, 'Registrar ponto');
      expect(find.text(registered('Entrada', server.now)), findsOneWidget);
      expect(find.text('Recebido pelo servidor'), findsWidgets);
      expect(server.punches.single['status'], 'confirmed');
      expect(server.punches.single['kind'], 'entry');
      expect(writes(server).map((r) => r.url.path), ['/v1/me/punches', '/v1/me/punches/p1/face']);
      final body = jsonDecode(writes(server).first.body) as Map;
      expect(body.containsKey('kind'), isFalse, reason: 'o pedido não leva tipo');
      expect(body['location'], {'latitude': -23.4996, 'longitude': -46.6, 'accuracyM': 12, 'mock': false});

      await tapText(t, 'Voltar ao início');
      expect(find.textContaining('Entrada às'), findsOneWidget);
      // O histórico vem de /v1/me/punches: ver real_history_test.dart.
    });

    testWidgets('com uma entrada já confirmada, o servidor decide Saída e a tela mostra Saída', (t) async {
      final (_, server, _, _, _) = await pumpReal(t, setup: (s, _, _, _) {
        s.punches.add({
          'id': 'p0',
          'kind': 'entry',
          'recordedAt': s.now.subtract(const Duration(hours: 4)).toIso8601String(),
          'status': 'confirmed',
          'locationStatus': 'inside',
          'areaName': 'Loja Centro',
          'distanceM': 40,
          'mockLocation': false,
          'faceDeadline': null,
        });
      });
      await toConfirm(t);
      await press(t, 'Registrar ponto');
      expect(find.text(registered('Saída do expediente', server.now)), findsOneWidget);
      expect(server.punches.last['kind'], 'exit');
    });

    testWidgets('na hora do almoço: o início, a confirmação e o resultado dizem "Saída para o almoço"', (t) async {
      final (_, server, _, _, _) = await pumpReal(t, setup: (s, _, _, _) {
        s.breaks = [
          {'startsAt': '12:00', 'endsAt': '13:00'},
        ];
        s.now = DateTime.utc(2026, 11, 11, 15, 2); // 12:02 em São Paulo
        s.punches.add({
          'id': 'p0',
          'kind': 'entry',
          'recordedAt': DateTime.utc(2026, 11, 11, 11).toIso8601String(),
          'status': 'confirmed',
          'locationStatus': 'inside',
          'areaName': 'Loja Centro',
          'distanceM': 40,
          'mockLocation': false,
          'faceDeadline': null,
        });
      });
      expect(find.text('Próxima batida: Saída para o almoço'), findsOneWidget);
      expect(find.text('Previsto 12:00 pela sua escala'), findsOneWidget);
      await toConfirm(t);
      expect(find.text('Você vai registrar'), findsOneWidget);
      expect(find.textContaining('Saída para o almoço, '), findsOneWidget);
      await press(t, 'Registrar ponto');
      expect(find.text(registered('Saída para o almoço', server.now)), findsOneWidget);
      expect(find.text('Bom almoço! Volta prevista às 13:02.'), findsOneWidget, reason: 'uma hora depois da saída real');
      expect(server.punches.last['kind'], 'exit', reason: 'para o servidor continua sendo uma saída');
    });

    testWidgets('a tela mostra o que o SERVIDOR decidiu, não o que o app supôs pela jornada', (t) async {
      // A jornada lida diz "próximo: entrada", mas outra batida (ex.: no
      // terminal) chegou antes e o servidor decide Saída.
      final (_, server, _, _, _) = await pumpReal(t, setup: (s, _, _, _) => s.decideKind = 'exit');
      await toConfirm(t);
      await press(t, 'Registrar ponto');
      expect(find.text(registered('Saída do expediente', server.now)), findsOneWidget);
      expect(find.textContaining('Entrada registrada'), findsNothing);
    });

    testWidgets('fora da área: bloqueia câmera e registro; tentar de novo valida outra vez', (t) async {
      final (_, server, location, camera, _) = await pumpReal(t, setup: (_, l, _, _) {
        l.result = const LocationResult.ok(DeviceLocation(latitude: -23.49, longitude: -46.6, accuracyM: 30));
      });
      await tapNav(t, 'Registrar');
      expect(find.text('Não foi possível continuar'), findsOneWidget);
      expect(find.text('Você está fora da área'), findsOneWidget);
      expect(find.textContaining('Você está a 1,1 km de Loja Centro.'), findsOneWidget);
      expect(find.text('Tirar foto'), findsNothing);
      expect(find.text('Relatar um problema'), findsOneWidget);
      expect(camera.shots, 0);
      expect(writes(server), isEmpty);

      location.result = const LocationResult.ok(DeviceLocation(latitude: -23.4996, longitude: -46.6, accuracyM: 12));
      await tapText(t, 'Tentar novamente');
      expect(find.text('Agora, tire sua foto'), findsOneWidget);
      expect(location.reads, 2);
    });

    for (final (name, result, title) in [
      ('negada', const LocationResult.failed(LocationProblem.denied), 'Permita a localização'),
      ('bloqueada', const LocationResult.failed(LocationProblem.deniedForever), 'Permita a localização'),
      ('desligada', const LocationResult.failed(LocationProblem.serviceOff), 'Ligue a localização'),
      ('sem sinal', const LocationResult.failed(LocationProblem.timeout), 'Localização indisponível'),
      ('imprecisa', const LocationResult.ok(DeviceLocation(latitude: -23.4996, longitude: -46.6, accuracyM: 400)), 'Localização imprecisa'),
      ('sem precisão informada', const LocationResult.ok(DeviceLocation(latitude: -23.4996, longitude: -46.6)), 'Localização imprecisa'),
    ]) {
      testWidgets('localização $name: não avança para a foto e nada é enviado', (t) async {
        final (_, server, _, camera, _) = await pumpReal(t, setup: (_, l, _, _) => l.result = result);
        await tapNav(t, 'Registrar');
        expect(find.text(title), findsOneWidget);
        expect(find.text('Tirar foto'), findsNothing);
        expect(camera.shots, 0);
        expect(writes(server), isEmpty);
      });
    }

    testWidgets('sem área cadastrada: bloqueia sem nem ler o GPS', (t) async {
      final (_, server, location, _, _) = await pumpReal(t, setup: (s, _, _, _) => s.hasArea = false);
      expect(find.textContaining('ainda não cadastrou a área de trabalho'), findsWidgets);
      await tapNav(t, 'Registrar');
      expect(find.text('Área de trabalho não cadastrada'), findsOneWidget);
      expect(location.reads, 0);
      expect(writes(server), isEmpty);
    });

    testWidgets('relatar um problema abre a nova solicitação', (t) async {
      await pumpReal(t, setup: (_, l, _, _) => l.result = const LocationResult.failed(LocationProblem.denied));
      await tapNav(t, 'Registrar');
      await tapText(t, 'Relatar um problema');
      // No modo real abre o pedido de correção do ponto (o mesmo do portal).
      expect(find.text('Pedir correção do ponto').hitTestable(), findsOneWidget);
    });

    testWidgets('foto sem rosto avisa; sair da câmera sem foto também; câmera indisponível bloqueia', (t) async {
      final (_, server, _, camera, _) = await pumpReal(t, setup: (_, _, c, _) => c.result = const SelfieResult.failed(SelfieProblem.noFace));
      await tapNav(t, 'Registrar');
      await tapText(t, 'Tirar foto');
      expect(find.textContaining('Não encontrei um rosto na foto'), findsOneWidget);
      expect(find.text('Confira sua foto'), findsNothing);

      camera.result = const SelfieResult.failed(SelfieProblem.cancelled);
      await tapText(t, 'Tirar foto');
      expect(find.textContaining('Não encontrei um rosto'), findsNothing);
      expect(find.textContaining('A foto não foi tirada, seu ponto ainda não foi registrado.'), findsOneWidget);

      camera.result = const SelfieResult.failed(SelfieProblem.unavailable);
      await tapText(t, 'Tirar foto');
      expect(find.text('Câmera indisponível'), findsOneWidget);
      camera.result = SelfieResult.ok(tinyPng);
      await tapText(t, 'Tentar novamente');
      expect(find.text('Confira sua foto'), findsOneWidget);
      expect(writes(server), isEmpty);
    });

    testWidgets('câmera negada: explica, deixa tentar de novo e abre as configurações do app', (t) async {
      final (_, server, _, camera, _) = await pumpReal(t, setup: (_, _, c, _) => c.result = const SelfieResult.failed(SelfieProblem.cameraDenied, detail: 'picker:camera_access_denied'));
      await tapNav(t, 'Registrar');
      await tapText(t, 'Tirar foto');
      expect(find.text('Permita a câmera'), findsOneWidget);
      expect(find.textContaining('(código: picker:camera_access_denied)'), findsOneWidget);
      await tapText(t, 'Abrir configurações do app');
      expect(camera.settings, 1);
      camera.result = SelfieResult.ok(tinyPng);
      await tapText(t, 'Tentar novamente');
      expect(find.text('Confira sua foto'), findsOneWidget);
      expect(writes(server), isEmpty);
    });

    testWidgets('falha na checagem da foto não é confundida com câmera negada', (t) async {
      await pumpReal(t, setup: (_, _, c, _) => c.result = const SelfieResult.failed(SelfieProblem.checkFailed, detail: 'face:MlKitException'));
      await tapNav(t, 'Registrar');
      await tapText(t, 'Tirar foto');
      expect(find.text('Permita a câmera'), findsNothing);
      expect(find.textContaining('Não foi possível conferir a foto agora.'), findsOneWidget);
      expect(find.textContaining('(código: face:MlKitException)'), findsOneWidget);
    });

    testWidgets('localização bloqueada oferece abrir as configurações do app', (t) async {
      final (_, _, _, camera, _) = await pumpReal(t, setup: (_, l, _, _) => l.result = const LocationResult.failed(LocationProblem.deniedForever));
      await tapNav(t, 'Registrar');
      await tapText(t, 'Abrir configurações do app');
      expect(camera.settings, 1);
    });

    testWidgets('tirar outra foto abre a câmera de novo', (t) async {
      final (_, _, _, camera, _) = await pumpReal(t);
      await tapNav(t, 'Registrar');
      await tapText(t, 'Tirar foto');
      await tapText(t, 'Tirar outra foto');
      expect(camera.shots, 2);
      expect(find.text('Confira sua foto'), findsOneWidget);
    });

    testWidgets('validade: localização antiga volta à primeira etapa, sem abrir a câmera', (t) async {
      final (_, server, location, camera, _) = await pumpReal(t);
      await tapNav(t, 'Registrar');
      server.now = server.now.add(const Duration(minutes: 6));
      await tapText(t, 'Tirar foto');
      expect(find.text('A validação expirou'), findsOneWidget);
      expect(camera.shots, 0);
      await tapText(t, 'Tentar novamente');
      expect(find.text('Agora, tire sua foto'), findsOneWidget);
      expect(location.reads, 2);
    });

    testWidgets('validade também na confirmação: nada é gravado com evidência vencida', (t) async {
      final (_, server, _, _, _) = await pumpReal(t);
      await toConfirm(t);
      server.now = server.now.add(const Duration(minutes: 6));
      await press(t, 'Registrar ponto');
      expect(find.text('A validação expirou'), findsOneWidget);
      expect(writes(server), isEmpty);
    });

    testWidgets('queda de rede ao enviar a foto: tentar de novo usa o MESMO ponto, sem duplicar', (t) async {
      final (_, server, _, _, _) = await pumpReal(t, setup: (s, _, _, _) => s.faceDrops = 1);
      await toConfirm(t);
      await press(t, 'Registrar ponto');
      expect(find.textContaining('O ponto ainda não foi registrado.'), findsOneWidget);
      expect(find.textContaining('registrada às'), findsNothing);
      await tapText(t, 'Tentar de novo: registrar ponto');
      expect(find.text(registered('Entrada', server.now)), findsOneWidget);
      expect(server.punches, hasLength(1));
      expect(writes(server).where((r) => r.url.path == '/v1/me/punches'), hasLength(1));
    });

    testWidgets('servidor recusa (ponto repetido em menos de um minuto): avisa e não registra', (t) async {
      final (_, server, _, _, _) = await pumpReal(t, setup: (s, _, _, _) => s.registerError = 'punch_too_soon');
      await toConfirm(t);
      await press(t, 'Registrar ponto');
      expect(find.textContaining('Você acabou de registrar um ponto'), findsOneWidget);
      expect(server.punches, isEmpty);
    });

    testWidgets('servidor recusa a foto: volta para tirar outra', (t) async {
      await pumpReal(t, setup: (s, _, _, _) => s.faceError = 'invalid_selfie');
      await toConfirm(t);
      await press(t, 'Registrar ponto');
      expect(find.text('Agora, tire sua foto'), findsOneWidget);
      expect(find.text('O servidor não aceitou a foto. Tire outra selfie.'), findsOneWidget);
    });

    testWidgets('sair de + Registrar descarta a sessão; voltar recomeça pela localização; cancelar volta ao início', (t) async {
      final (_, server, location, _, _) = await pumpReal(t);
      await tapNav(t, 'Registrar');
      await tapText(t, 'Tirar foto');
      await tapNav(t, 'Histórico');
      await tapNav(t, 'Registrar');
      expect(find.text('Agora, tire sua foto'), findsOneWidget, reason: 'a foto anterior não vale');
      expect(location.reads, 2);
      await tapText(t, 'Cancelar registro');
      expect(find.text('Bom dia, Ana.').hitTestable(), findsOneWidget);
      expect(writes(server), isEmpty);
    });

    testWidgets('avisos: só agenda depois de a pessoa ativar; sair apaga os avisos do aparelho', (t) async {
      final (s, _, _, _, reminders) = await pumpReal(t);
      expect(reminders.scheduled, isEmpty);
      await tapText(t, 'Ativar avisos');
      expect(find.textContaining('Avisos do ponto: ativados'), findsOneWidget);
      // 08:00 no servidor: o "antes" e o "na hora" da entrada já passaram; fica o "10 min depois".
      final first = reminders.scheduled.first;
      expect([first.mark, first.stage, first.time], [PunchMark.entry, ReminderStage.late, '08:10']);
      expect(reminders.scheduled.map((r) => r.date).toSet(), containsAll(['2026-11-11', '2026-11-12', '2026-11-13', '2026-11-16', '2026-11-17']));
      expect(reminders.timeZone, 'America/Sao_Paulo');
      await s.signOut();
      await t.pumpAndSettle();
      expect(reminders.clears, 1);
      expect(reminders.scheduled, isEmpty);
    });

    testWidgets('avisos: férias e feriado informados pelo servidor não tocam', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (server, _, _, _) {
        server.leaves = {'2026-11-12': 'vacation'};
        server.holidays = {'2026-11-13': 'Feriado municipal'};
      });
      await tapText(t, 'Ativar avisos');
      expect(reminders.scheduled.map((r) => r.date).toSet(), {'2026-11-11', '2026-11-16', '2026-11-17'});
    });

    testWidgets('aceite: o cartão explica os avisos; pede a notificação e, em seguida, o alarme na hora certa', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t);
      expect(find.textContaining('O celular lembra 5 minutos antes e toca um alarme na hora e 10 minutos depois se você esquecer'), findsOneWidget);
      expect(find.textContaining('para o aviso chegar na hora certa'), findsOneWidget);
      expect([reminders.requests, reminders.exactRequests], [0, 0], reason: 'nada é pedido antes do toque');
      await tapText(t, 'Ativar avisos');
      expect([reminders.requests, reminders.exactRequests], [1, 1]);
      expect(find.textContaining('Avisos do ponto: ativados'), findsOneWidget);
      expect(find.text('Permitir alarmes na hora certa'), findsNothing);
    });

    testWidgets('aceite: alarme na hora certa recusado — os avisos seguem (aproximados) e dá para permitir depois', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r.grantExact = false);
      await tapText(t, 'Ativar avisos');
      expect(find.textContaining('Avisos do ponto: ativados'), findsOneWidget);
      expect(reminders.scheduled, isNotEmpty);
      expect(find.textContaining('pode atrasar alguns minutos'), findsOneWidget);
      reminders.grantExact = true;
      await tapText(t, 'Permitir alarmes na hora certa');
      expect(reminders.exactRequests, 2);
      expect(find.text('Permitir alarmes na hora certa'), findsNothing);
    });

    testWidgets('permissão de avisos negada: não pede o alarme e continua oferecendo ativar', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r.grant = false);
      await tapText(t, 'Ativar avisos');
      expect(find.text('Ativar avisos'), findsOneWidget);
      expect(reminders.exactRequests, 0);
      expect(reminders.scheduled, isEmpty);
    });

    testWidgets('depois de bater o ponto, os avisos daquela marcação somem (inclusive o "você ainda não bateu")', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r.on = true);
      bool entryToday() => reminders.scheduled.any((r) => r.date == '2026-11-11' && r.mark == PunchMark.entry);
      expect(entryToday(), isTrue);
      await toConfirm(t);
      await press(t, 'Registrar ponto');
      expect(entryToday(), isFalse);
      expect(reminders.scheduled.first.mark, PunchMark.exit);
    });

    testWidgets('a tela não espera o Android gravar os alarmes; sair espera e apaga tudo', (t) async {
      final (s, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) {
        r.on = true;
        r.slow = Completer<void>();
      });
      expect(s.punch!.attendance, isNotNull);
      expect(s.punch!.loading, isFalse);
      expect(reminders.scheduled, isEmpty, reason: 'o Android ainda está gravando');
      final out = s.signOut();
      await t.pump();
      expect(reminders.clears, 0, reason: 'apagar no meio da gravação deixaria avisos para trás');
      reminders.slow!.complete();
      await out;
      await t.pumpAndSettle();
      expect(reminders.clears, 1);
      expect(reminders.scheduled, isEmpty);
    });

    testWidgets('intervalo na escala: a saída para o intervalo e a volta também avisam', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (s, _, _, r) {
        r.on = true;
        s.breaks = [
          {'startsAt': '12:00', 'endsAt': '13:00'},
        ];
      });
      final today = reminders.scheduled.where((r) => r.date == '2026-11-11' && r.stage == ReminderStage.onTime);
      expect([for (final r in today) '${r.mark.name} ${r.time}'], ['breakOut 12:00', 'breakIn 13:00', 'exit 17:00']);
    });

    testWidgets('tocar no aviso abre direto o + Registrar', (t) async {
      final (_, _, location, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r.on = true);
      expect(find.text('Agora, tire sua foto').hitTestable(), findsNothing);
      reminders.tap();
      await settleSimulated(t);
      expect(find.text('Agora, tire sua foto').hitTestable(), findsOneWidget);
      expect(location.reads, 1);
    });

    AlarmScreenData alarmOf(FakeReminders r, ReminderStage stage) =>
        AlarmScreenData.fromReminder(r.scheduled.firstWhere((x) => x.mark == PunchMark.exit && x.stage == stage));

    testWidgets('alarme na hora: tela cheia com Registrar, Adiar e Dispensar; Adiar silencia e toca de novo depois', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r.on = true);
      final a = alarmOf(reminders, ReminderStage.onTime);
      reminders.ring(a);
      await t.pumpAndSettle();
      expect(find.text('Hora de bater a saída').hitTestable(), findsOneWidget);
      expect(find.text('Casa do Futuro · escala das 17:00'), findsOneWidget);
      expect(find.byKey(const ValueKey('alarm-register')), findsOneWidget);
      await t.tap(find.text('Adiar 5 min'));
      await t.pumpAndSettle();
      expect(reminders.snoozed, [a.id]);
      expect(reminders.stopped, isEmpty);
      expect(reminders.leaves, 1, reason: 'volta para a tela bloqueada');
      expect(find.text('Hora de bater a saída'), findsNothing);
    });

    testWidgets('Dispensar no alarme: para de tocar e fecha a tela', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r.on = true);
      final a = alarmOf(reminders, ReminderStage.onTime);
      reminders.ring(a);
      await t.pumpAndSettle();
      await t.tap(find.text('Dispensar'));
      await t.pumpAndSettle();
      expect([reminders.stopped, reminders.snoozed, reminders.leaves], [[a.id], <int>[], 1]);
      expect(find.text('Hora de bater a saída'), findsNothing);
    });

    testWidgets('Registrar ponto no alarme: para, pede para desbloquear e abre o + Registrar', (t) async {
      final (_, _, location, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r.on = true);
      final a = alarmOf(reminders, ReminderStage.onTime);
      reminders.ring(a);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('alarm-register')));
      await settleSimulated(t);
      expect([reminders.stopped, reminders.unlocks], [[a.id], 1]);
      expect(find.text('Hora de bater a saída'), findsNothing);
      expect(find.text('Agora, tire sua foto').hitTestable(), findsOneWidget);
      expect(location.reads, 1);
    });

    testWidgets('Registrar ponto sem desbloquear o celular: para de tocar e não abre nada por cima da tela bloqueada', (t) async {
      final (_, _, location, _, reminders) = await pumpReal(t, setup: (_, _, _, r) {
        r.on = true;
        r.unlockResult = false;
      });
      reminders.ring(alarmOf(reminders, ReminderStage.onTime));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('alarm-register')));
      await settleSimulated(t);
      expect([reminders.stopped.length, reminders.leaves, location.reads], [1, 1, 0]);
    });

    testWidgets('10 min depois: último alarme da marcação, sem Adiar', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r.on = true);
      reminders.ring(alarmOf(reminders, ReminderStage.late));
      await t.pumpAndSettle();
      expect(find.text('Vai ficar até mais tarde?'), findsOneWidget);
      expect(find.text('Sua saída era às 17:00 e ainda não foi batida'), findsOneWidget);
      expect(find.text('Adiar 5 min'), findsNothing);
      expect(find.text('Dispensar'), findsOneWidget);
    });

    /// 17:05, com a entrada batida às 08:00 e a saída (17:00) pendente.
    void fiveAfter(FakePunchServer s, FakeLocation _, FakeCamera _, FakeReminders r) {
      r.on = true;
      s.now = DateTime.utc(2026, 11, 11, 20, 4);
      s.punches.add({'id': 'p1', 'kind': 'entry', 'recordedAt': '2026-11-11T11:00:00Z', 'status': 'confirmed', 'locationStatus': 'inside', 'areaName': 'Loja Centro', 'distanceM': 1, 'mockLocation': false, 'faceDeadline': null});
    }

    Future<void> answer(WidgetTester t, {String time = '18:00', String reason = 'Fechamento'}) async {
      await t.tap(find.byKey(const ValueKey('alarm-stay')));
      await t.pumpAndSettle();
      await t.tap(find.text(time));
      await t.tap(find.text(reason));
      await t.pumpAndSettle();
    }

    testWidgets('Vou ficar até mais tarde: escolhe a hora e o motivo, confirma e o lembrete troca os avisos da saída', (t) async {
      final (_, server, _, _, reminders) = await pumpReal(t, setup: fiveAfter);
      final ask = alarmOf(reminders, ReminderStage.ask);
      reminders.ring(ask);
      await t.pumpAndSettle();
      await capture(t, 'ficar-1-pergunta');
      await t.tap(find.byKey(const ValueKey('alarm-stay')));
      await t.pumpAndSettle();
      expect([reminders.stopped, reminders.unlocks], [[ask.id], 1]);
      expect(find.text('Vai ficar até que horas?'), findsOneWidget);
      expect([for (final h in ['17:30', '18:00', '18:30', '19:00']) find.text(h).evaluate().length], [1, 1, 1, 1]);
      expect(find.text('Escolha o horário'), findsOneWidget);
      await t.tap(find.text('18:00'));
      await t.pumpAndSettle();
      expect(find.text('Diga o motivo'), findsOneWidget);
      await t.tap(find.text('Fechamento'));
      await t.pumpAndSettle();
      await capture(t, 'ficar-2-escolha');
      await tapText(t, 'Me avise às 18:00');
      expect(find.text('Combinado! Avisamos às'), findsOneWidget);
      await capture(t, 'ficar-3-confirmacao');
      expect([reminders.stay!.date, reminders.stay!.time], ['2026-11-11', '18:00']);
      expect(reminders.replaced, containsAll([ask.baseId + 1, ask.baseId + 2, ask.baseId + 3, ask.baseId + 4]));
      expect(reminders.scheduled.where((r) => r.date == '2026-11-11'), [reminders.stay]);
      expect(writes(server).where((r) => r.url.path.contains('punches')), isEmpty, reason: 'só lembrete: nada vai ao servidor');
      await tapText(t, 'Entendi');
      expect(find.text('Combinado! Avisamos às'), findsNothing);

      // 18:00: o lembrete volta com o horário e o motivo, e pergunta de novo.
      server.now = DateTime.utc(2026, 11, 11, 21);
      reminders.ring(AlarmScreenData.fromReminder(reminders.stay!));
      await t.pumpAndSettle();
      expect(find.text('Hora de bater a saída'), findsOneWidget);
      expect(find.text('Você disse que ficaria até as 18:00'), findsOneWidget);
      expect(find.text('Motivo: Fechamento'), findsOneWidget);
      await capture(t, 'ficar-4-lembrete');
      await t.tap(find.byKey(const ValueKey('alarm-stay')));
      await t.pumpAndSettle();
      await t.tap(find.text('18:30'));
      await t.pumpAndSettle();
      expect(find.text('Me avise às 18:30'), findsOneWidget, reason: 'o motivo já vem escolhido');
      await tapText(t, 'Me avise às 18:30');
      expect(reminders.stay!.time, '18:30');
    });

    testWidgets('Vou ficar: "Outro motivo" pede o texto, e ele aparece no lembrete', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: fiveAfter);
      reminders.ring(alarmOf(reminders, ReminderStage.ask));
      await t.pumpAndSettle();
      await answer(t, reason: 'Outro motivo');
      expect(find.text('Diga o motivo'), findsOneWidget);
      await t.enterText(find.byType(TextField).last, '  Inventário ');
      await t.pumpAndSettle();
      await tapText(t, 'Me avise às 18:00');
      expect(AlarmScreenData.fromReminder(reminders.stay!).reason, 'Inventário');
    });

    testWidgets('mensagem do início: o alarme não apareceu e os avisos estão desligados, e a pergunta espera no app', (t) async {
      final (s, server, _, _, reminders) = await pumpReal(t, setup: (s, l, c, r) {
        fiveAfter(s, l, c, r);
        r.on = false;
        s.now = DateTime.utc(2026, 11, 11, 20, 6);
      });
      expect(reminders.scheduled, isEmpty);
      expect(find.text('Vai ficar até mais tarde?').hitTestable(), findsOneWidget);
      expect(find.text('Sua saída era às 17:00 e ainda não foi batida.'), findsOneWidget);
      await capture(t, 'inicio-ficar-1-pergunta');
      await tapText(t, 'Vou ficar até mais tarde');
      expect(find.text('Vai ficar até que horas?'), findsOneWidget);
      await t.tap(find.text('18:00'));
      await t.tap(find.text('Fechamento'));
      await t.pumpAndSettle();
      await tapText(t, 'Me avise às 18:00');
      expect(find.textContaining('Os avisos estão desativados neste celular'), findsOneWidget);
      await tapText(t, 'Entendi');
      // A página ficou mais comprida (próximos dias): volta ao topo, onde fica a mensagem.
      await t.ensureVisible(find.text('Você fica até as 18:00'));
      await t.pumpAndSettle();
      expect(find.text('Você fica até as 18:00').hitTestable(), findsOneWidget);
      expect(find.text('Vai ficar até mais tarde?'), findsNothing);
      await capture(t, 'inicio-ficar-2-combinado');
      server.now = DateTime.utc(2026, 11, 11, 21, 1);
      await s.punch!.refresh();
      await t.pumpAndSettle();
      expect(find.text('Hora de bater a saída').hitTestable(), findsOneWidget);
      await capture(t, 'inicio-ficar-3-hora');
      await tapText(t, 'Bater a saída agora');
      expect(find.text('Hora de bater a saída').hitTestable(), findsNothing);
    });

    testWidgets('mensagem do início: celular estreito com letra grande não estoura', (t) async {
      t.view.physicalSize = const Size(320, 640) * t.view.devicePixelRatio;
      t.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpReal(t, setup: (s, l, c, r) {
        fiveAfter(s, l, c, r);
        s.now = DateTime.utc(2026, 11, 11, 20, 6);
      });
      expect(find.text('Vai ficar até mais tarde?'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('aviso parado da saída: o toque abre o início, com a pergunta', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (s, l, c, r) {
        fiveAfter(s, l, c, r);
        s.now = DateTime.utc(2026, 11, 11, 20, 6);
      });
      await t.tap(find.text('Mais').last);
      await t.pumpAndSettle();
      expect(find.text('Vai ficar até mais tarde?').hitTestable(), findsNothing);
      reminders.openHome!();
      await t.pumpAndSettle();
      expect(find.text('Vai ficar até mais tarde?').hitTestable(), findsOneWidget);
    });

    testWidgets('Vou ficar sem desbloquear: nada abre por cima da tela bloqueada', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (s, l, c, r) {
        fiveAfter(s, l, c, r);
        r.unlockResult = false;
      });
      reminders.ring(alarmOf(reminders, ReminderStage.ask));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('alarm-stay')));
      await t.pumpAndSettle();
      expect(find.text('Vai ficar até que horas?'), findsNothing);
      expect([reminders.leaves, reminders.stay], [1, null]);
    });

    testWidgets('Vou ficar: falha ao agendar avisa e mantém os avisos normais', (t) async {
      final (s, _, _, _, reminders) = await pumpReal(t, setup: (s, l, c, r) {
        fiveAfter(s, l, c, r);
        r.failStay = true;
      });
      final late = alarmOf(reminders, ReminderStage.late);
      reminders.ring(alarmOf(reminders, ReminderStage.ask));
      await t.pumpAndSettle();
      await answer(t);
      await tapText(t, 'Me avise às 18:00');
      expect(find.text('Não deu para criar o lembrete. Tente de novo.'), findsOneWidget);
      await s.punch!.refresh();
      expect(reminders.scheduled.map((r) => r.id), contains(late.id));
    });

    testWidgets('bater o ponto antes da hora escolhida cancela o lembrete, mesmo sem rede logo depois', (t) async {
      for (final offline in [false, true]) {
        final (_, server, _, _, reminders) = await pumpReal(t, setup: fiveAfter);
        reminders.ring(alarmOf(reminders, ReminderStage.ask));
        await t.pumpAndSettle();
        await answer(t);
        await tapText(t, 'Me avise às 18:00');
        await tapText(t, 'Entendi');
        expect(reminders.scheduled.any((r) => r.stay != null), isTrue);
        server.now = DateTime.utc(2026, 11, 11, 20, 20);
        await toConfirm(t);
        if (offline) server.attendanceStatus = 500;
        await press(t, 'Registrar ponto');
        expect(server.punches.last['status'], 'confirmed');
        expect(reminders.scheduled.any((r) => r.stay != null), isFalse, reason: 'sem rede: $offline');
        await t.pumpWidget(const SizedBox());
      }
    });

    /// Escala com almoço, já com a entrada das 8h; [hour]:[minute] em São Paulo.
    void Function(FakePunchServer, FakeLocation, FakeCamera, FakeReminders) workingAt(int hour, int minute, {int? out}) => (s, _, _, r) {
          r.on = true;
          s.breaks = [
            {'startsAt': '12:00', 'endsAt': '13:00'},
          ];
          s.now = DateTime.utc(2026, 11, 11, hour + 3, minute);
          for (final (i, h) in [8, ?out].indexed) {
            s.punches.add({
              'id': 'h$i',
              'kind': i.isEven ? 'entry' : 'exit',
              'recordedAt': DateTime.utc(2026, 11, 11, h + 3).toIso8601String(),
              'status': 'confirmed',
              'locationStatus': 'inside',
              'areaName': 'Loja Centro',
              'distanceM': 40,
              'mockLocation': false,
              'faceDeadline': null,
            });
          }
        };
    List<String> today(FakeReminders r) => [for (final x in r.scheduled.where((x) => x.date == '2026-11-11')) x.time];

    testWidgets('Vou sair mais cedo: escolhe a hora, confirma, muda e desfaz; nada vai ao servidor', (t) async {
      final (_, server, _, _, reminders) = await pumpReal(t, setup: workingAt(10, 20));
      final before = today(reminders);
      await capture(t, 'sair-1-inicio');
      await tapText(t, 'Vou sair mais cedo');
      expect(find.text('Sua saída hoje é às 17:00. Os alarmes depois do horário que você escolher não tocam.'), findsOneWidget);
      expect(find.text('Escolha o horário'), findsOneWidget);
      await tapText(t, '11:30');
      await capture(t, 'sair-2-escolha');
      await tapText(t, 'Vou sair às 11:30');
      expect(find.text('Combinado! Você sai às'), findsOneWidget);
      await capture(t, 'sair-3-confirmacao');
      await tapText(t, 'Entendi');
      expect(today(reminders), ['11:30']);
      expect(find.text('Você sai às 11:30'), findsOneWidget);
      expect(find.text('Próxima batida: Saída do expediente'), findsOneWidget);
      expect(find.text('Você avisou que sai às 11:30'), findsOneWidget);
      expect(find.text('Vou sair mais cedo'), findsNothing);
      await capture(t, 'sair-4-inicio-avisado');

      await tapText(t, 'Mudar horário');
      await tapText(t, '11:00');
      await tapText(t, 'Vou sair às 11:00');
      await tapText(t, 'Entendi');
      expect(today(reminders), ['11:00']);

      await tapText(t, 'Desfazer');
      expect(today(reminders), before);
      expect(find.text('Vou sair mais cedo'), findsOneWidget);
      expect(writes(server).where((r) => r.url.path.contains('punches')), isEmpty);
    });

    testWidgets('Vou sair mais cedo, agora: leva ao + Registrar, e o recibo já diz que o dia acabou', (t) async {
      final (_, server, _, _, reminders) = await pumpReal(t, setup: workingAt(11, 0));
      await tapText(t, 'Vou sair mais cedo');
      await tapText(t, 'Agora');
      await press(t, 'Bater a saída agora');
      expect(find.text('Agora, tire sua foto').hitTestable(), findsOneWidget);
      await tapText(t, 'Tirar foto');
      server.now = server.now.add(const Duration(minutes: 1));
      await press(t, 'Registrar ponto');
      expect(find.text(registered('Saída do expediente', server.now)), findsOneWidget);
      expect(find.text('Nenhum alarme toca mais hoje. Bom descanso!'), findsOneWidget);
      expect(find.text('Não volto mais hoje'), findsNothing);
      expect(today(reminders), isEmpty);
    });

    testWidgets('Vou sair mais cedo: o Android recusou os alarmes; avisa e nada muda', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: workingAt(10, 20));
      await tapText(t, 'Vou sair mais cedo');
      await tapText(t, '11:00');
      reminders.failSchedule = true;
      await tapText(t, 'Vou sair às 11:00');
      expect(find.text('Não deu para mudar os alarmes. Tente de novo.'), findsOneWidget);
      expect(find.text('Combinado! Você sai às'), findsNothing);
    });

    testWidgets('Não volto mais hoje, no recibo da saída', (t) async {
      final (_, server, _, _, reminders) = await pumpReal(t, setup: workingAt(11, 0));
      await toConfirm(t);
      await press(t, 'Registrar ponto');
      expect(find.text(registered('Saída para o almoço', server.now)), findsOneWidget);
      expect(today(reminders), isNotEmpty);
      await capture(t, 'sair-5-recibo');
      await tapText(t, 'Não volto mais hoje');
      expect(find.text(registered('Saída do expediente', server.now)), findsOneWidget);
      expect(find.textContaining('Bom almoço'), findsNothing);
      expect(today(reminders), isEmpty);
      await tapText(t, 'Voltar ao início');
      expect(find.text('Você encerrou por hoje'), findsOneWidget);
      expect(find.textContaining('Próxima batida'), findsNothing);
      await capture(t, 'sair-6-inicio-encerrado');
    });

    testWidgets('Não volto mais hoje, no início: quem bateu a saída no tablet', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: workingAt(11, 5, out: 11), dark: true);
      expect(find.text('Vou sair mais cedo'), findsNothing);
      await tapText(t, 'Não volto mais hoje');
      expect(find.text('Você encerrou por hoje'), findsOneWidget);
      expect(today(reminders), isEmpty);
      await capture(t, 'sair-7-inicio-encerrado-escuro');
    });

    testWidgets('Não volto mais hoje, no alarme da volta: cala o dia sem desbloquear o celular', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: workingAt(12, 58, out: 12));
      reminders.ring(AlarmScreenData.fromReminder(reminders.scheduled.firstWhere((r) => r.mark == PunchMark.breakIn && r.stage == ReminderStage.onTime)));
      await t.pumpAndSettle();
      await capture(t, 'sair-8-alarme');
      await t.tap(find.byKey(const ValueKey('alarm-leave')));
      await t.pumpAndSettle();
      expect([today(reminders), reminders.unlocks, reminders.leaves], [isEmpty, 0, 1]);
      expect(find.text('Você encerrou por hoje'), findsOneWidget);
    });

    testWidgets('Vou sair mais cedo e o alarme da volta cabem em celular pequeno com letra grande', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: workingAt(10, 20));
      t.view.physicalSize = const Size(320, 568);
      t.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await t.pumpAndSettle();
      await tapText(t, 'Vou sair mais cedo');
      await tapText(t, '11:30');
      await tapText(t, 'Vou sair às 11:30');
      await tapText(t, 'Entendi');
      expect(find.text('Você sai às 11:30'), findsOneWidget);
      await tapText(t, 'Desfazer');
      reminders.ring(AlarmScreenData.fromReminder(reminders.scheduled.firstWhere((r) => r.mark == PunchMark.breakIn && r.stage == ReminderStage.onTime)));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const ValueKey('alarm-leave')));
      expect(t.takeException(), isNull);
    });

    testWidgets('tela do alarme e da escolha cabem em celular pequeno com letra grande', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: fiveAfter);
      t.view.physicalSize = const Size(320, 568);
      t.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      reminders.ring(alarmOf(reminders, ReminderStage.ask));
      await t.pumpAndSettle();
      final stay = find.byKey(const ValueKey('alarm-stay'));
      await t.ensureVisible(stay);
      await t.pumpAndSettle();
      await t.tap(stay);
      await t.pumpAndSettle();
      expect(find.text('Vai ficar até que horas?'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('o som parou sozinho: a tela do alarme fecha junto', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r.on = true);
      reminders.ring(alarmOf(reminders, ReminderStage.onTime));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 10));
      expect(find.text('Hora de bater a saída').hitTestable(), findsOneWidget, reason: 'ainda tocando');
      reminders.ringing = null; // o Android tirou o alarme (tempo acabou)
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      expect(find.text('Hora de bater a saída'), findsNothing);
      expect([reminders.stopped, reminders.leaves], [<int>[], 1]);
    });

    testWidgets('o mesmo alarme chega duas vezes (aviso e tela): dispensar não abre de novo', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r.on = true);
      final a = alarmOf(reminders, ReminderStage.onTime);
      reminders.ring(a);
      await t.pumpAndSettle();
      reminders.ring(a);
      await t.pumpAndSettle();
      await t.tap(find.text('Dispensar').hitTestable());
      await t.pumpAndSettle();
      reminders.tap(); // qualquer novidade do ponto não traz a tela de volta
      await t.pumpAndSettle();
      expect(find.text('Hora de bater a saída').hitTestable(), findsNothing);
    });

    testWidgets('a tela do alarme nunca fica além do tempo do som, mesmo sem notícia do Android', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r.on = true);
      reminders.ring(alarmOf(reminders, ReminderStage.onTime));
      await t.pumpAndSettle();
      await t.pump(alarmRingFor + const Duration(seconds: 15));
      await t.pumpAndSettle();
      expect(find.text('Hora de bater a saída'), findsNothing);
    });

    testWidgets('alarme com o app fechado: a tela abre na hora, antes de a conta terminar de carregar', (t) async {
      late FakeReminders r;
      await pumpReal(t, setup: (_, _, _, x) => x.on = true, beforeLogin: (x) async {
        r = x;
        x.ring(AlarmScreenData(id: 1, baseId: 1, title: 'Hora de bater a entrada', subtitle: 'Casa do Futuro · escala das 08:00', canSnooze: true));
        await t.pumpAndSettle();
        expect(find.text('Hora de bater a entrada').hitTestable(), findsOneWidget, reason: 'por cima do login, sem esperar a conta');
        await t.tap(find.text('Dispensar'));
        await t.pumpAndSettle();
      });
      expect(r.stopped, [1]);
    });

    testWidgets('abrir o app com o alarme tocando mostra a tela do alarme', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r.on = true);
      reminders.ring(alarmOf(reminders, ReminderStage.onTime), opensScreen: false);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('Hora de bater a saída').hitTestable(), findsOneWidget);
    });

    testWidgets('alarme tocando com o app na frente: a tela aparece sozinha', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r.on = true);
      reminders.ring(alarmOf(reminders, ReminderStage.onTime), opensScreen: false);
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(find.text('Hora de bater a saída').hitTestable(), findsOneWidget);
      expect(find.text('Hora de bater a saída'), findsOneWidget, reason: 'uma tela só, não empilha');
    });

    testWidgets('Configurações: alarme do ponto com a tela cheia para liberar e o teste do som', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) {
        r.on = true;
        r.exact = true;
        r.overApps = true;
      });
      await openSettings(t);
      expect(find.text('Alarme do ponto'), findsOneWidget);
      expect(find.text('Alarme em tela cheia'), findsOneWidget);
      expect(find.text('Liberado'), findsNWidgets(3), reason: 'notificações, alarmes e por cima de outros apps já liberados');
      await tapText(t, 'Permitir');
      expect(reminders.fullScreenRequests, 1);
      expect(find.text('Liberado'), findsNWidgets(4));
      await tapText(t, 'Testar');
      expect(reminders.tests, 1);
    });

    testWidgets('aviso de 5 min antes desligado no Android: o início diz e o botão leva aos ajustes', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) => r
        ..on = true
        ..silenced = true);
      expect(find.textContaining('O aviso de 5 minutos antes está desligado'), findsOneWidget);
      expect(reminders.scheduled, isNotEmpty, reason: 'os alarmes seguem agendados');
      await tapText(t, 'Ligar o aviso de 5 minutos');
      expect(find.textContaining('O aviso de 5 minutos antes está desligado'), findsNothing);
    });

    testWidgets('Configurações: aviso de 5 min antes desligado aparece só quando está', (t) async {
      await pumpReal(t, setup: (_, _, _, r) => r
        ..on = true
        ..silenced = true);
      await openSettings(t);
      expect(find.text('Aviso de 5 minutos antes'), findsOneWidget);
      await tapText(t, 'Ligar');
      expect(find.text('Aviso de 5 minutos antes'), findsNothing);
    });

    testWidgets('Configurações: alarme por cima de outros apps; voltar sem liberar explica a configuração restrita', (t) async {
      final (_, _, _, _, reminders) = await pumpReal(t, setup: (_, _, _, r) {
        r.on = true;
        r.exact = true;
        r.fullScreen = true;
        r.grantOverApps = false;
      });
      await openSettings(t);
      expect(find.text('Alarme por cima de outros apps'), findsOneWidget);
      expect(find.textContaining('Configuração restrita'), findsNothing);
      await tapText(t, 'Permitir');
      expect(reminders.overAppsRequests, 1);
      expect(find.textContaining('Configuração restrita'), findsOneWidget);
      reminders.grantOverApps = true;
      await tapText(t, 'Permitir');
      expect(find.textContaining('Configuração restrita'), findsNothing);
      expect(find.text('Liberado'), findsNWidgets(4));
    });

    const semEscalaAntes = 'Você está sem escala definida hoje. O ponto pode ser registrado normalmente; procure o RH para cadastrar sua escala.';
    const semEscalaDepois = 'Seu ponto foi registrado. Você está sem escala definida — procure o RH para cadastrar sua escala.';

    testWidgets('sem escala hoje: avisa antes e depois, mas NÃO bloqueia a batida (Portaria 671, art. 74)', (t) async {
      final (_, server, _, _, _) = await pumpReal(t, setup: (s, _, _, _) => s.todayKind = 'unassigned');
      expect(find.text('Escala de hoje: Sem escala definida'), findsOneWidget);
      expect(find.text(semEscalaAntes), findsOneWidget, reason: 'aviso na tela inicial');
      await toConfirm(t);
      expect(find.text('Confira sua foto'), findsOneWidget);
      expect(find.text(semEscalaAntes), findsOneWidget, reason: 'aviso antes de bater');
      await press(t, 'Registrar ponto');
      expect(find.text(registered('Entrada', server.now)), findsOneWidget);
      expect(server.punches.single['status'], 'confirmed', reason: 'a batida não é bloqueada');
      expect(find.text(semEscalaDepois), findsOneWidget, reason: 'aviso no resultado');
    });

    for (final (kind, name) in [('off', 'folga'), ('work', 'dia com escala')]) {
      testWidgets('$name: sem aviso de escala, antes nem depois', (t) async {
        final (_, server, _, _, _) = await pumpReal(t, setup: (s, _, _, _) => s.todayKind = kind);
        expect(find.text(semEscalaAntes), findsNothing);
        await toConfirm(t);
        expect(find.text('Confira sua foto'), findsOneWidget);
        expect(find.text(semEscalaAntes), findsNothing);
        await press(t, 'Registrar ponto');
        expect(server.punches.single['status'], 'confirmed');
        expect(find.text(semEscalaDepois), findsNothing);
      });
    }

    testWidgets('conta sem vínculo: o início explica e o + Registrar bloqueia', (t) async {
      await pumpReal(t, setup: (s, _, _, _) => s.links = []);
      expect(find.textContaining('ainda não está ligada a um vínculo ativo'), findsOneWidget);
      await tapNav(t, 'Registrar');
      expect(find.text('Sem vínculo ativo'), findsOneWidget);
    });

    testWidgets('empresa desativada: sem atalho no início e o + Registrar bloqueia', (t) async {
      await pumpReal(t, setup: (s, _, _, _) => s.canPunch = false);
      expect(find.textContaining('A empresa está desativada no sistema'), findsOneWidget);
      await tapNav(t, 'Registrar');
      expect(find.text('Empresa desativada'), findsOneWidget);
    });

    testWidgets('falha ao carregar a jornada: o registro não valida; "Tentar de novo" recarrega', (t) async {
      final (_, server, _, _, _) = await pumpReal(t, setup: (s, _, _, _) => s.attendanceStatus = 500);
      expect(find.textContaining('O servidor não respondeu como esperado'), findsOneWidget);
      await tapNav(t, 'Registrar');
      expect(find.text('Sem conexão com o servidor'), findsOneWidget);
      server.attendanceStatus = 200;
      await tapNav(t, 'Início');
      await tapText(t, 'Tentar de novo');
      expect(find.text('Minha área'), findsOneWidget);
    });

    testWidgets('áreas reais: nome e raio, sem coordenadas', (t) async {
      await pumpReal(t);
      await tapText(t, 'Ver todas');
      expect(find.text('Minhas áreas'), findsOneWidget);
      expect(find.textContaining('a até 150 m do centro desta área'), findsOneWidget);
      expect(find.textContaining('-23.5'), findsNothing);
    });

    for (final dark in [false, true]) {
      testWidgets('capturas: início e etapas (${dark ? 'escuro' : 'claro'})', (t) async {
        final suffix = dark ? 'escuro' : 'claro';
        await pumpReal(t, dark: dark);
        await capture(t, 'ponto-1-inicio-$suffix');
        await tapNav(t, 'Registrar');
        await capture(t, 'ponto-2-foto-$suffix');
        await tapText(t, 'Tirar foto');
        await capture(t, 'ponto-3-conferir-$suffix');
        await press(t, 'Registrar ponto');
        await capture(t, 'ponto-5-registrado-$suffix');
      });
    }
  });
}
