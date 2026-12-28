import 'dart:convert';

import 'package:casa_futuro_colaborador/features/attempts/attempt_models.dart';
import 'package:casa_futuro_colaborador/features/profile/email_alerts.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_attempt_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'attempt_trail_test.dart' show FakeAttemptGateway;
import 'fakes/real_app.dart';
import 'support.dart';

UnfinishedAttempt attempt(String id, {String workDate = '2026-11-11', int minute = 2, String? link, AttemptProblem? problem, String stage = 'review'}) => UnfinishedAttempt(
    id: id,
    employmentLinkId: link,
    workDate: workDate,
    stage: stage,
    problem: problem,
    openedAt: DateTime.parse('${workDate}T10:${minute.toString().padLeft(2, '0')}:00Z'),
    lastAt: DateTime.parse('${workDate}T10:${minute.toString().padLeft(2, '0')}:40Z'));

final card = find.byKey(const ValueKey('unfinished-punch'));

void main() {
  setUpAll(loadAppFonts);

  group('aviso no início', () {
    testWidgets('sem nada pela metade (ou com o servidor sem resposta), o início é o de sempre', (t) async {
      final g = FakeAttemptGateway();
      await pumpRealApp(t, attempts: g);
      expect(card, findsNothing);
      g.failure = const AttemptException(retry: true);
      await pumpRealApp(t, attempts: g);
      expect(card, findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('conta da primeira tentativa, diz onde a última parou e por quê', (t) async {
      final g = FakeAttemptGateway()..unfinished = [attempt('b', minute: 9, problem: AttemptProblem.offline, stage: 'submitted'), attempt('a')];
      await pumpRealApp(t, attempts: g);
      expect(find.text('Seu ponto das 07:02 não foi finalizado'), findsOneWidget);
      expect(find.text('Você parou no envio. Ficou sem internet. Ele ainda não vale.'), findsOneWidget);
      await capture(t, 'v2-50-ponto-nao-finalizado-claro');
    });

    testWidgets('de outro dia: diz o dia e não oferece bater agora', (t) async {
      final g = FakeAttemptGateway()..unfinished = [attempt('a', workDate: '2026-11-10')];
      await pumpRealApp(t, attempts: g, dark: true);
      expect(find.text('Seu ponto de ter, 10/11 das 07:02 não foi finalizado'), findsOneWidget);
      expect(find.text('Bater o ponto agora'), findsNothing);
      await capture(t, 'v2-51-ponto-nao-finalizado-escuro');
    });

    testWidgets('de outro vínculo não aparece', (t) async {
      final g = FakeAttemptGateway()..unfinished = [attempt('a', link: '00000000-0000-4000-8000-00000000ffff')];
      await pumpRealApp(t, attempts: g);
      expect(card, findsNothing);
    });

    testWidgets('"Não era para bater" responde por todas as seguidas e some; sem internet, avisa e fica', (t) async {
      final g = FakeAttemptGateway()..unfinished = [attempt('a'), attempt('b', minute: 9)];
      await pumpRealApp(t, attempts: g);
      g.failure = const AttemptException(retry: true);
      await tapText(t, 'Não era para bater');
      expect(find.textContaining('Não foi possível guardar a sua resposta'), findsOneWidget);
      g
        ..failure = null
        ..unfinished = const [];
      await tapText(t, 'Não era para bater');
      expect(g.dismissed.toSet(), {'a', 'b'});
      expect(card, findsNothing);
    });

    testWidgets('"Pedir correção" abre o dia com a hora já incluída', (t) async {
      final g = FakeAttemptGateway()..unfinished = [attempt('a')];
      await pumpRealApp(t, attempts: g);
      await tapText(t, 'Pedir correção para 07:02');
      expect(find.text('Pedir correção do ponto'), findsOneWidget);
      expect(find.byKey(const ValueKey('include-0')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('include-0')), matching: find.text('07:02')), findsOneWidget);
      expect(find.textContaining('Já incluímos 07:02'), findsOneWidget);
      await capture(t, 'v2-52-correcao-preenchida-claro');
    });

    testWidgets('"Bater o ponto agora" começa pelo registro normal', (t) async {
      final g = FakeAttemptGateway()..unfinished = [attempt('a')];
      await pumpRealApp(t, attempts: g, setup: (_, p, _) => p.now = DateTime.parse('2026-11-11T10:32:00Z'));
      await tapText(t, 'Bater o ponto agora');
      expect(find.text('Agora, tire sua foto'), findsOneWidget);
    });

    testWidgets('30 minutos depois da última tentativa deixa de oferecer bater agora', (t) async {
      final g = FakeAttemptGateway()..unfinished = [attempt('a')];
      await pumpRealApp(t, attempts: g, setup: (_, p, _) => p.now = DateTime.parse('2026-11-11T10:33:00Z'));
      expect(card, findsOneWidget);
      expect(find.text('Bater o ponto agora'), findsNothing);
      expect(find.text('Pedir correção para 07:02'), findsOneWidget);
    });
  });

  testWidgets('parar no meio e voltar ao início: as etapas vão ao servidor e o aviso aparece', (t) async {
    final g = FakeAttemptGateway();
    final app = await pumpRealApp(t, attempts: g);
    await tapNav(t, 'Registrar');
    await tapText(t, 'Tirar foto');
    await tapText(t, 'Usar esta foto');
    g.unfinished = [attempt('a')];
    await tapNav(t, 'Início');
    final a = g.sent.last.attempts.single;
    expect(a.steps.keys, [AttemptStep.located, AttemptStep.photo, AttemptStep.review]);
    expect(a.employmentLinkId, app.services.link!.employmentLinkId);
    expect(app.punch.punches, isEmpty, reason: 'a tentativa nunca vira ponto');
    expect(card, findsOneWidget);
  });

  testWidgets('servidor das tentativas fora do ar: o ponto é registrado do mesmo jeito', (t) async {
    final g = FakeAttemptGateway()..failure = const AttemptException(retry: true);
    final app = await pumpRealApp(t, attempts: g);
    await tapNav(t, 'Registrar');
    await tapText(t, 'Tirar foto');
    await tapText(t, 'Usar esta foto');
    await tapText(t, 'Registrar ponto');
    expect(find.text('Recebido pelo servidor'), findsOneWidget);
    expect(app.punch.punches, hasLength(1));
  });

  testWidgets('sair da conta apaga o aviso da tela', (t) async {
    final g = FakeAttemptGateway()..unfinished = [attempt('a')];
    final app = await pumpRealApp(t, attempts: g);
    await app.services.signOut();
    await t.pumpAndSettle();
    expect(app.services.unfinished!.latestOf(null), isEmpty);
  });

  group('servidor', () {
    late List<http.Request> requests;
    late http.Response answer;
    BackendAttemptGateway gateway({String? cookie = 'sessao'}) {
      requests = [];
      final store = MemorySessionStore();
      if (cookie != null) store.write(cookie);
      return BackendAttemptGateway(
          baseUrl: Uri.parse('https://api.exemplo.test/x'),
          store: store,
          client: MockClient((r) async {
            requests.add(r);
            return answer;
          }));
    }

    test('envia o canal, a hora do aparelho e as etapas, na organização certa', () async {
      final g = gateway();
      answer = http.Response('{"accepted":1,"rejected":[]}', 200);
      final at = DateTime.utc(2026, 11, 11, 10, 2);
      await g.send('org', [AttemptDraft(clientAttemptId: 'x', employmentLinkId: null, openedAt: at)..problem = AttemptProblem.outsideArea], at);
      final r = requests.single;
      expect((r.method, r.url.path, r.headers['x-tenant-id'], r.headers['origin']), ('POST', '/v1/me/punch-attempts', 'org', 'https://api.exemplo.test'));
      expect(jsonDecode(r.body), {
        'channel': 'mobile',
        'sentAt': '2026-11-11T10:02:00.000Z',
        'attempts': [
          {'clientAttemptId': 'x', 'openedAt': '2026-11-11T10:02:00.000Z', 'lastAt': '2026-11-11T10:02:00.000Z', 'problem': 'outside_area'}
        ],
      });
    });

    test('servidor ainda sem o recurso: desiste; sessão vencida ou fora do ar: guarda para depois', () async {
      final g = gateway();
      for (final (status, retry) in [(404, false), (400, false), (401, true), (429, true), (503, true)]) {
        answer = http.Response('{}', status);
        await expectLater(g.send('org', const [], DateTime.utc(2026)), throwsA(isA<AttemptException>().having((e) => e.retry, 'retry $status', retry)));
      }
      await expectLater(gateway(cookie: null).own('org'), throwsA(isA<AttemptException>()));
      expect(requests, isEmpty);
    });

    test('lê as que ficaram pela metade; problema desconhecido não quebra', () async {
      final g = gateway();
      answer = http.Response(
          jsonEncode({
            'items': [
              {'id': 'a', 'employmentLinkId': null, 'workDate': '2026-11-11', 'stage': 'photo', 'problem': 'novidade', 'openedAt': '2026-11-11T10:02:00.000Z', 'lastAt': '2026-11-11T10:03:00.000Z'},
              {'id': 'sem hora'},
            ]
          }),
          200);
      final a = (await g.own('org')).single;
      expect((a.id, a.stoppedAt, a.problem), ('a', 'depois da foto', null));
      answer = http.Response('', 204);
      await g.dismiss('org', 'a');
      expect(requests.last.url.path, '/v1/me/punch-attempts/a/dismiss');
    });
  });

  test('o alerta por e-mail tem explicação', () => expect(emailAlertHint('punch.unfinished'), isNotNull));
}
