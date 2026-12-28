import 'dart:convert';

import 'package:casa_futuro_colaborador/app/local_preferences.dart';
import 'package:casa_futuro_colaborador/features/attempts/attempt_models.dart' show UnfinishedAttempt;
import 'package:casa_futuro_colaborador/features/presence/presence_models.dart';
import 'package:casa_futuro_colaborador/features/punch/lunch_return.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'attempt_trail_test.dart' show FakeAttemptGateway;
import 'fakes/fake_records_server.dart';
import 'fakes/real_app.dart';
import 'presence_controller_test.dart' show FakeDevice, FakeGateway;
import 'support.dart';
import 'unfinished_punch_test.dart' show attempt;

/// A volta do almoço esquecida. Dados fictícios; escala 08:00 às 17:00 com
/// almoço das 12:00 às 13:00. As horas dos testes são as de São Paulo.
const _link = FakeRecordsServer.link;
const _d = '2026-11-11';
const _day = DayPlan(date: _d, kind: DayKind.work, startsAt: '08:00', endsAt: '17:00', breaks: [BreakPlan(startsAt: '12:00', endsAt: '13:00')]);

DateTime _utc(String hm, [String date = _d]) => DateTime.parse('${date}T$hm:00Z').add(const Duration(hours: 3));
DateTime _civil(String hm) => DateTime.parse('${_d}T$hm:00Z');

List<PunchRecord> _punches(List<String> hms) => [
      for (final (i, h) in hms.indexed)
        PunchRecord(id: 'p${i + 1}', kind: i.isEven ? PunchKind.entry : PunchKind.exit, recordedAt: _utc(h), status: PunchStatus.confirmed, verdict: LocationVerdict.inside),
    ];

Attendance _att(List<String> hms, {String now = '12:05', DayPlan day = _day}) => Attendance(
      serverTime: _utc(now),
      today: _d,
      timeZone: 'America/Sao_Paulo',
      faceWindowSeconds: 300,
      links: [
        LinkAttendance(
            employmentLinkId: _link,
            companyName: 'Empresa',
            canPunch: true,
            nextKind: hms.length.isEven ? PunchKind.entry : PunchKind.exit,
            days: [day],
            punchesToday: _punches(hms),
            areas: const []),
      ],
    );

List<String> _alarms(Attendance a, String now) =>
    [for (final r in buildReminders(a, nowDate: _d, nowTime: now)) '${r.time} ${r.mark.name}'];

Map<String, Object?> _serverPunch(int i, String hm) => {
      'id': 'p${i + 1}',
      'kind': i.isEven ? 'entry' : 'exit',
      'recordedAt': _utc(hm).toIso8601String(),
      'status': 'confirmed',
      'locationStatus': 'inside',
      'areaName': 'Loja Centro',
      'distanceM': 10,
      'mockLocation': false,
      'faceDeadline': null,
    };

final card = find.byKey(const ValueKey('lunch-return'));
final late = find.byKey(const ValueKey('late-return'));
final past = find.byKey(const ValueKey('past-return'));
final question = find.byKey(const ValueKey('return-before-exit'));
final overdue = find.byKey(const ValueKey('return-overdue'));

void main() {
  setUpAll(loadAppFonts);

  Future<RealApp> open(WidgetTester t, String now, List<String> hms,
          {bool dark = false, LocalPreferences? prefs, FakeAttemptGateway? attempts, FakeGateway? presence, void Function(FakeRecordsServer)? records}) =>
      pumpRealApp(t, dark: dark, preferences: prefs, attempts: attempts, presence: presence == null ? null : (device: FakeDevice(), gateway: presence), setup: (_, p, r) {
        p.now = _utc(now);
        p.breaks = [
          {'startsAt': '12:00', 'endsAt': '13:00'}
        ];
        p.punches.addAll([for (final (i, h) in hms.indexed) _serverPunch(i, h)]);
        records?.call(r);
      });

  /// Escolhe a hora no relógio (modo de digitar).
  Future<void> pickTime(WidgetTester t, String hm) async {
    await t.ensureVisible(find.byKey(const ValueKey('return-time')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('return-time')));
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.keyboard_outlined));
    await t.pumpAndSettle();
    final fields = find.descendant(of: find.byType(TimePickerDialog), matching: find.byType(TextFormField));
    await t.enterText(fields.first, hm.substring(0, 2));
    await t.enterText(fields.last, hm.substring(3, 5));
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
  }

  Future<void> toConfirm(WidgetTester t) async {
    await tapNav(t, 'Registrar');
    await tapText(t, 'Tirar foto');
    // Só falta mais uma tela quando a volta do almoço não foi batida.
    if (find.text('Continuar').evaluate().isNotEmpty) await tapText(t, 'Continuar');
  }

  group('alarme da volta pela saída real', () {
    test('saiu 12:20: lembra 13:15, toca 13:20 e 13:30; o resto do dia não muda', () {
      expect(_alarms(_att(['08:00', '12:20']), '12:25').take(4), ['13:15 breakIn', '13:20 breakIn', '13:30 breakIn', '16:55 exit']);
      final r = buildReminders(_att(['08:00', '12:20']), nowDate: _d, nowTime: '12:25')[1];
      expect(AlarmScreenData.fromReminder(r).subtitle, 'Empresa · você saiu às 12:20');
    });
    test('saiu mais cedo, volta mais cedo', () => expect(_alarms(_att(['08:00', '11:40']), '11:45').take(3), ['12:35 breakIn', '12:40 breakIn', '12:50 breakIn']));
    test('ainda não saiu: vale a escala', () => expect(_alarms(_att(['08:00']), '11:00')[3], '12:55 breakIn'));
    test('saída de fim de expediente não cria alarme de volta', () => expect(_alarms(_att(['08:00', '16:30']), '16:31'), isEmpty));
    test('turno da noite, com o intervalo antes da meia-noite, também conta da saída real', () {
      const night = DayPlan(date: _d, kind: DayKind.work, startsAt: '18:00', endsAt: '03:00', overnight: true, breaks: [BreakPlan(startsAt: '22:00', endsAt: '23:00')]);
      expect(_alarms(_att(['18:00', '22:10'], day: night), '22:11').take(3), ['23:05 breakIn', '23:10 breakIn', '23:20 breakIn']);
    });
  });

  group('regra', () {
    test('a última hora do expediente parece saída; antes disso, é volta', () {
      final r = openReturnOf(_link, _day, _punches(['08:00', '12:02']))!;
      expect([r.leftAt, r.backAt, r.likelyExit], [_civil('12:02'), _civil('13:02'), _civil('16:00')]);
      expect(lateReturnOf(_link, _day, _punches(['08:00', '12:02', '15:59'])), isNull);
      expect(lateReturnOf(_link, _day, _punches(['08:00', '12:02', '16:00']))?.punchId, 'p3');
    });
    test('não pergunta: sem almoço na escala, turno da noite, férias, dia completo ou saída fora da janela do almoço', () {
      const noBreak = DayPlan(date: _d, kind: DayKind.work, startsAt: '08:00', endsAt: '17:00');
      const night = DayPlan(date: _d, kind: DayKind.work, startsAt: '18:00', endsAt: '03:00', overnight: true, breaks: [BreakPlan(startsAt: '22:00', endsAt: '23:00')]);
      const free = DayPlan(date: _d, kind: DayKind.work, startsAt: '08:00', endsAt: '17:00', notExpected: true, breaks: [BreakPlan(startsAt: '12:00', endsAt: '13:00')]);
      expect(openReturnOf(_link, noBreak, _punches(['08:00', '12:02'])), isNull);
      expect(openReturnOf(_link, night, _punches(['18:00', '22:10'])), isNull);
      expect(openReturnOf(_link, free, _punches(['08:00', '12:02'])), isNull);
      expect(openReturnOf(_link, _day, _punches(['08:00', '12:02', '13:00', '17:00'])), isNull);
      expect(openReturnOf(_link, _day, _punches(['08:00', '16:30'])), isNull);
      expect(openReturnOf(_link, _day, _punches(['08:00'])), isNull);
    });
    test('hora escolhida: vazia, antes da saída, depois da batida seguinte e no futuro', () {
      final r = openReturnOf(_link, _day, _punches(['08:00', '12:02']))!;
      String? p(String? t, {DateTime? before}) => returnProblem(r, t, now: _civil('13:20'), before: before);
      expect(p(null), 'Escolha a hora em que você voltou.');
      expect(p('12:02'), 'A volta precisa ser depois das 12:02.');
      expect(p('13:21'), 'A volta não pode ser depois de agora.');
      expect(p('13:10', before: _civil('13:10')), 'A volta precisa ser antes das 13:10.');
      expect(p('13:20'), isNull);
    });
    test('com a volta contada, a saída já batida cala os alarmes; sem ela, não', () {
      final raw = _att(['08:00', '12:02', '17:01'], now: '17:02');
      expect(_alarms(raw, '17:02'), isNotEmpty);
      final merged = withReturns(raw, const [ReturnNote(linkId: _link, workDate: _d, time: '13:04')]);
      expect(_alarms(merged, '17:02'), isEmpty);
      expect([for (final p in merged.links.single.punchesToday) p.kind.name], ['entry', 'exit', 'entry', 'exit']);
      expect(merged.links.single.nextKind, PunchKind.entry);
      expect(raw.links.single.punchesToday, hasLength(3), reason: 'o que veio do servidor não muda');
    });
    test('nota de outro dia, que não cabe ou estragada não mexe em nada', () {
      final a = _att(['08:00', '12:02']);
      expect(identical(withReturns(a, const [ReturnNote(linkId: _link, workDate: '2026-11-10', time: '13:04')]), a), isTrue);
      expect(identical(withReturns(a, const [ReturnNote(linkId: _link, workDate: _d, time: '09:00')]), a), isTrue);
      expect(ReturnNote.decodeAll('[{"x":1}]'), isEmpty);
      expect(ReturnNote.decodeAll('lixo'), isEmpty);
    });
  });

  group('aviso no início', () {
    testWidgets('só 10 minutos depois da volta prevista', (t) async {
      await open(t, '13:11', ['08:00', '12:02']);
      expect(card, findsNothing);
      await open(t, '13:12', ['08:00', '12:02']);
      expect(card, findsOneWidget);
      expect(find.text('Você já voltou do almoço?'), findsOneWidget);
      expect(find.text('Saiu às 12:02. A volta era às 13:02.'), findsOneWidget);
      expect(find.text('Previsto 13:02, contado da sua saída'), findsOneWidget);
      await capture(t, 'v2-60-volta-almoco-claro');
    });

    testWidgets('some quando a volta é batida em outro lugar', (t) async {
      final app = await open(t, '13:20', ['08:00', '12:02']);
      expect(card, findsOneWidget);
      app.punch.punches.add(_serverPunch(2, '13:21'));
      app.punch.now = _utc('13:22');
      await app.services.refresh();
      await t.pumpAndSettle();
      expect(card, findsNothing);
      expect(late, findsNothing);
    });

    testWidgets('"Ainda estou no almoço" cala por 15 minutos, mesmo reabrindo', (t) async {
      final prefs = MemoryPreferences();
      final app = await open(t, '13:20', ['08:00', '12:02'], prefs: prefs);
      await tapText(t, 'Ainda estou no almoço');
      expect(card, findsNothing);
      app.punch.now = _utc('13:34');
      await app.services.refresh();
      await t.pumpAndSettle();
      expect(card, findsNothing);
      app.punch.now = _utc('13:35');
      await app.services.refresh();
      await t.pumpAndSettle();
      expect(card, findsOneWidget);
      expect(prefs.values[ReturnNote.storageKey], isNotNull);
    });

    testWidgets('"Bater a volta agora" abre o registro normal, sem pergunta', (t) async {
      final app = await open(t, '13:20', ['08:00', '12:02']);
      await tapText(t, 'Bater a volta agora');
      await tapText(t, 'Tirar foto');
      expect(question, findsNothing);
      expect(find.textContaining('Volta do almoço, '), findsOneWidget);
      await tapText(t, 'Registrar ponto');
      expect(find.text('Volta do almoço registrada às ${_local('13:20')}'), findsOneWidget);
      expect(app.records.created, isEmpty);
    });

    testWidgets('30 minutos depois da volta prevista deixa de oferecer bater agora', (t) async {
      await open(t, '13:32', ['08:00', '12:02']);
      expect(find.text('Bater a volta agora'), findsOneWidget);
      await open(t, '13:33', ['08:00', '12:02']);
      expect(card, findsOneWidget);
      expect(find.text('Bater a volta agora'), findsNothing);
      expect(find.text('Já voltei e esqueci de bater'), findsOneWidget);
      expect(find.textContaining('o RH é avisado e confere'), findsOneWidget);
      await capture(t, 'v2-66-volta-passou-30-claro');
    });

    testWidgets('"Já voltei e esqueci": hora vazia, valida, envia ao RH e o dia mostra "aguardando"', (t) async {
      final app = await open(t, '13:20', ['08:00', '12:02'], dark: true);
      await tapText(t, 'Já voltei e esqueci de bater');
      expect(find.text('A que horas você voltou?'), findsOneWidget);
      expect(find.text('Escolher horário'), findsOneWidget, reason: 'nunca vem com a hora da escala');
      expect(find.text(returnReason), findsOneWidget);
      await tapText(t, 'Enviar para o RH');
      expect(find.text('Escolha a hora em que você voltou.'), findsOneWidget);
      await pickTime(t, '13:21');
      await tapText(t, 'Enviar para o RH');
      expect(find.text('A volta não pode ser depois de agora.'), findsOneWidget);
      expect(app.records.created, isEmpty);
      await capture(t, 'v2-61-hora-da-volta-escuro');
      await pickTime(t, '13:04');
      await tapText(t, 'Enviar para o RH');
      expect(app.records.created.single, {
        'employmentLinkId': _link,
        'workDate': _d,
        'reason': returnReason,
        'items': [
          {'kind': 'include', 'time': '13:04', 'nextDay': false}
        ],
      });
      expect(card, findsNothing);
      expect(find.text('Volta do almoço às ${_local('13:04')}'), findsOneWidget);
      expect(find.text('Aguardando o RH'), findsOneWidget);
      expect(find.text('Próxima batida: Saída do expediente'), findsOneWidget);
      expect(app.punch.punches, hasLength(2), reason: 'o pedido não é batida');
    });

    testWidgets('sem internet: avisa, mantém o que foi escolhido e deixa tentar de novo', (t) async {
      final app = await open(t, '13:20', ['08:00', '12:02']);
      await tapText(t, 'Já voltei e esqueci de bater');
      await pickTime(t, '13:04');
      app.records.createError = (409, 'adjustment_pending_conflict');
      await tapText(t, 'Enviar para o RH');
      expect(find.text('A que horas você voltou?'), findsOneWidget);
      app.records.createError = null;
      await tapText(t, 'Enviar para o RH');
      expect(app.records.created, hasLength(1));
    });

    testWidgets('pedido já feito no portal: não pergunta; recusado, volta a perguntar', (t) async {
      final app = await open(t, '13:20', ['08:00', '12:02'], records: (r) => r.adjustments.add(_asked('13:05')));
      expect(card, findsNothing);
      expect(find.text('Volta do almoço às ${_local('13:05')}'), findsOneWidget);
      app.records.adjustments.single['status'] = 'rejected';
      await app.services.refresh();
      await t.pumpAndSettle();
      expect(card, findsOneWidget);
    });

    testWidgets('pedido aprovado: a volta aparece como incluída', (t) async {
      await open(t, '13:40', ['08:00', '12:02'],
          records: (r) => r.effects = {
                'included': [
                  {'itemId': FakeRecordsServer.id(1), 'adjustmentId': FakeRecordsServer.id(2), 'workDate': _d, 'at': _utc('13:05').toIso8601String(), 'reason': 'x', 'decidedByName': 'RH'}
                ],
                'disregarded': <Object>[],
              });
      expect(card, findsNothing);
      expect(find.text('Incluída por correção aprovada'), findsOneWidget);
    });

    testWidgets('a chegada do celular depois da saída vira sugestão; a da manhã, não', (t) async {
      PresenceEvent e(String hm) => PresenceEvent(areaName: 'Loja Centro', transition: PresenceTransition.enter, observedAt: _utc(hm), workDate: _d);
      await open(t, '13:20', ['08:00', '12:02'], presence: FakeGateway()
        ..on = true
        ..stored = [e('07:55'), e('13:04')]);
      await tapText(t, 'Já voltei e esqueci de bater');
      expect(find.text('Seu celular chegou à Loja Centro às 13:04.'), findsOneWidget);
      expect(find.text('Escolher horário'), findsOneWidget, reason: 'só entra se a pessoa tocar');
      await capture(t, 'v2-62-hora-da-volta-chegada-claro');
      expect(find.text('13:04'), findsNothing);
      await tapText(t, 'Usar 13:04');
      expect(find.text('13:04'), findsOneWidget);
    });

    testWidgets('quem começou a bater a volta e parou vê só o aviso do ponto não finalizado', (t) async {
      await open(t, '13:20', ['08:00', '12:02'], attempts: FakeAttemptGateway()..unfinished = [attempt('a', minute: 2)]);
      expect(card, findsOneWidget, reason: 'tentativa da manhã, antes da saída, não é a volta');
      final now = UnfinishedAttempt(id: 'b', employmentLinkId: _link, workDate: _d, stage: 'located', problem: null, openedAt: _utc('13:17'), lastAt: _utc('13:18'));
      await open(t, '13:20', ['08:00', '12:02'], attempts: FakeAttemptGateway()..unfinished = [now]);
      expect(find.byKey(const ValueKey('unfinished-punch')), findsOneWidget);
      expect(card, findsNothing);
    });
  });

  group('no registro, volta esquecida há mais de 30 minutos', () {
    testWidgets('a hora vai ao RH e nada é batido no horário de agora', (t) async {
      final app = await open(t, '15:12', ['08:00', '12:02'], records: (r) => r.createError = (500, 'internal_error'));
      await toConfirm(t);
      expect(question, findsNothing);
      expect(overdue, findsOneWidget);
      expect(find.text('Registrar ponto'), findsNothing);
      await capture(t, 'v2-67-volta-esquecida-registro-claro');
      await pickTime(t, '13:04');
      await tapText(t, 'Enviar a hora para o RH');
      expect(overdue, findsOneWidget, reason: 'falhou: continua na pergunta');
      app.records.createError = null;
      await tapText(t, 'Enviar a hora para o RH');
      expect((app.records.created.single['items'] as List).single, {'kind': 'include', 'time': '13:04', 'nextDay': false});
      expect(app.punch.punches, hasLength(2), reason: 'nenhuma batida no horário atual');
      expect(find.text('Aguardando o RH'), findsOneWidget);
      expect(find.text('Próxima batida: Saída do expediente'), findsOneWidget);
    });

    testWidgets('a foto não registra, e a tela não anuncia o horário de agora', (t) async {
      final app = await open(t, '15:12', ['08:00', '12:02']);
      await tapNav(t, 'Registrar');
      await tapText(t, 'Tirar foto');
      expect(find.text('Confira sua foto'), findsOneWidget);
      expect(find.text('Registrar ponto'), findsNothing);
      expect(find.text('Você vai registrar'), findsNothing);
      await capture(t, 'v2-68-foto-volta-esquecida-claro');
      await tapText(t, 'Continuar');
      expect(overdue, findsOneWidget);
      expect(app.punch.punches, hasLength(2));
    });

    testWidgets('os 30 minutos passam com a foto aberta: o toque em registrar pergunta antes', (t) async {
      final app = await open(t, '13:32', ['08:00', '12:02']);
      await tapNav(t, 'Registrar');
      await tapText(t, 'Tirar foto');
      expect(find.text('Registrar ponto'), findsOneWidget);
      app.punch.now = _utc('13:33');
      await tapText(t, 'Registrar ponto');
      expect(overdue, findsOneWidget);
      expect(app.punch.punches, hasLength(2));
    });

    testWidgets('volta atrasada de verdade: "Estou voltando agora" bate; até 30 minutos não pergunta', (t) async {
      await open(t, '13:32', ['08:00', '12:02']);
      await toConfirm(t);
      expect(overdue, findsNothing);
      final app = await open(t, '13:33', ['08:00', '12:02']);
      await toConfirm(t);
      await tapText(t, 'Estou voltando agora');
      expect(find.text('Volta do almoço registrada às ${_local('13:33')}'), findsOneWidget);
      expect(app.punch.punches, hasLength(3));
      expect(app.records.created, isEmpty);
    });
  });

  group('na hora de bater a saída', () {
    testWidgets('pergunta, bate a saída e envia a volta', (t) async {
      final app = await open(t, '17:01', ['08:00', '12:02']);
      await toConfirm(t);
      expect(question, findsOneWidget);
      expect(find.text('Faltou a volta do almoço'), findsOneWidget);
      await capture(t, 'v2-63-pergunta-na-saida-claro');
      await tapText(t, 'Bater a saída e enviar ao RH');
      expect(find.text('Escolha a hora em que você voltou.'), findsOneWidget);
      expect(app.punch.punches, hasLength(2));
      await pickTime(t, '13:04');
      await tapText(t, 'Bater a saída e enviar ao RH');
      expect(app.punch.punches, hasLength(3));
      expect(find.text('Saída do expediente registrada às ${_local('17:01')}'), findsOneWidget);
      expect(find.text('A volta das 13:04 foi para o RH aprovar.'), findsOneWidget);
      expect((app.records.created.single['items'] as List).single, {'kind': 'include', 'time': '13:04', 'nextDay': false});
      await capture(t, 'v2-64-saida-com-volta-claro');
      await tapNav(t, 'Início');
      expect(late, findsNothing);
      expect(find.textContaining('Vai ficar até mais tarde'), findsNothing);
      expect(find.text('Saída do expediente às ${_local('17:01')}'), findsOneWidget);
    });

    testWidgets('sem responder: a saída vale na hora e o início ainda pergunta', (t) async {
      final app = await open(t, '17:06', ['08:00', '12:02']);
      await toConfirm(t);
      await tapText(t, 'Bater a saída sem responder');
      expect(app.punch.punches, hasLength(3));
      expect(app.records.created, isEmpty);
      expect(find.text('Saída do expediente registrada às ${_local('17:06')}'), findsOneWidget);
      await tapNav(t, 'Início');
      expect(late, findsOneWidget);
      expect(find.textContaining('foi a volta'), findsNothing, reason: 'a pessoa já disse que era a saída');
      expect(find.textContaining('Vai ficar até mais tarde'), findsNothing);
      await capture(t, 'v2-65-falta-a-volta-claro');
      await tapText(t, 'Dizer a hora em que voltei');
      await pickTime(t, '17:06');
      await tapText(t, 'Enviar para o RH');
      expect(find.text('A volta precisa ser antes das 17:06.'), findsOneWidget);
      await pickTime(t, '13:04');
      await tapText(t, 'Enviar para o RH');
      expect(app.records.created, hasLength(1));
      expect(late, findsNothing);
    });

    testWidgets('o pedido falha: a saída continua registrada e dá para enviar de novo', (t) async {
      final app = await open(t, '17:01', ['08:00', '12:02'], records: (r) => r.createError = (500, 'internal_error'));
      await toConfirm(t);
      await pickTime(t, '13:04');
      await tapText(t, 'Bater a saída e enviar ao RH');
      expect(app.punch.punches, hasLength(3));
      expect(find.textContaining('A sua saída está registrada, mas a volta das 13:04 não foi enviada.'), findsOneWidget);
      app.records.createError = null;
      await tapText(t, 'Enviar a volta de novo');
      expect(find.text('A volta das 13:04 foi para o RH aprovar.'), findsOneWidget);
      expect(app.punch.punches, hasLength(3), reason: 'reenviar o pedido não bate outro ponto');
    });

    testWidgets('a batida falha: nada é enviado ao RH e a pergunta continua', (t) async {
      final app = await open(t, '17:01', ['08:00', '12:02']);
      await toConfirm(t);
      await pickTime(t, '13:04');
      app.punch.faceDrops = 1;
      await tapText(t, 'Bater a saída e enviar ao RH');
      expect(question, findsOneWidget);
      expect(app.records.created, isEmpty);
      await tapText(t, 'Bater a saída e enviar ao RH');
      expect(app.punch.punches, hasLength(3));
      expect(app.records.created, hasLength(1));
    });

    testWidgets('"estou voltando agora": registra a volta e não pergunta depois', (t) async {
      final app = await open(t, '16:10', ['08:00', '12:02']);
      await toConfirm(t);
      await tapText(t, 'Não é a saída: estou voltando agora');
      expect(find.text('Volta do almoço registrada às ${_local('16:10')}'), findsOneWidget);
      expect(app.records.created, isEmpty);
      await tapNav(t, 'Início');
      expect(late, findsNothing);
    });

    testWidgets('dia normal: nenhuma pergunta', (t) async {
      await open(t, '17:01', ['08:00', '12:02', '13:00']);
      await toConfirm(t);
      expect(question, findsNothing);
      expect(find.textContaining('Saída do expediente, '), findsOneWidget);
    });
  });

  group('saiu pelo tablet', () {
    testWidgets('no mesmo dia: pergunta; "foi a volta" encerra', (t) async {
      await open(t, '17:30', ['08:00', '12:02', '17:05']);
      expect(late, findsOneWidget);
      expect(find.text('Você saiu às 12:02 e só bateu de novo às 17:05. Se essa foi a sua saída, diga a que horas voltou.'), findsOneWidget);
      await tapText(t, 'A batida das 17:05 foi a volta');
      expect(late, findsNothing);
    });

    void yesterday(FakeRecordsServer r) {
      const y = '2026-11-10';
      r.punches.addAll([for (final (i, h) in ['08:00', '12:02', '17:05'].indexed) FakeRecordsServer.punch(i + 1, _utc(h, y).toIso8601String(), workDate: y)]);
      r.schedule = (m) => FakeRecordsServer.month(m);
    }

    testWidgets('no dia seguinte: pergunta de ontem e envia para o dia certo', (t) async {
      final app = await open(t, '08:05', ['08:00'], records: yesterday);
      expect(past, findsOneWidget);
      expect(find.text('Faltou a volta do almoço de ter, 10/11'), findsOneWidget);
      await tapText(t, 'Dizer a hora em que voltei');
      await pickTime(t, '13:04');
      await tapText(t, 'Enviar para o RH');
      expect(app.records.created.single['workDate'], '2026-11-10');
      expect(past, findsNothing);
    });

    testWidgets('ontem já com pedido, ou servidor sem a escala: não pergunta', (t) async {
      await open(t, '08:05', ['08:00'], records: (r) {
        yesterday(r);
        r.adjustments.add(FakeRecordsServer.adjustment(9));
      });
      expect(past, findsNothing);
      await open(t, '08:05', ['08:00'], records: (r) {
        yesterday(r);
        r.schedule = null;
      });
      expect(past, findsNothing);
      expect(t.takeException(), isNull);
    });
  });

  testWidgets('dia completo não faz pergunta nem consulta a mais ao servidor', (t) async {
    final app = await open(t, '17:30', ['08:00', '12:02', '13:00', '17:05']);
    expect(card, findsNothing);
    expect(late, findsNothing);
    expect(app.records.requests.where((r) => r.url.path == '/v1/me/attendance-adjustments'), isEmpty);
  });

  testWidgets('sair da conta apaga o que ficou guardado', (t) async {
    final prefs = MemoryPreferences();
    final app = await open(t, '13:20', ['08:00', '12:02'], prefs: prefs);
    await tapText(t, 'Ainda estou no almoço');
    expect(jsonDecode(prefs.values[ReturnNote.storageKey]!), hasLength(1));
    await app.services.signOut();
    await t.pumpAndSettle();
    expect(prefs.values[ReturnNote.storageKey], isNull);
  });
}

/// As telas mostram a hora no fuso do aparelho (o do teste pode ser outro).
String _local(String hm) {
  final t = _utc(hm).toLocal();
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

Map<String, Object?> _asked(String hm) => FakeRecordsServer.adjustment(1, workDate: _d, items: [
      {'id': FakeRecordsServer.id(501), 'kind': 'include', 'at': _utc(hm).toIso8601String(), 'punchId': null}
    ]);
