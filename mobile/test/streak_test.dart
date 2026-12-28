import 'package:casa_futuro_colaborador/app/local_preferences.dart';
import 'package:casa_futuro_colaborador/features/records/records_models.dart';
import 'package:casa_futuro_colaborador/features/streak/streak_models.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_records_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:casa_futuro_colaborador/shared/widgets/cdf_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_records_server.dart';
import 'fakes/real_app.dart';
import 'support.dart';

/// Ofensiva e assiduidade do próprio colaborador (GET /v1/me/attendance-score).
/// A conta é do servidor; o app mostra o sol no Início, a tela "Minha
/// ofensiva" e a chave no Perfil. Da justificativa do RH só aparece
/// "Justificado pelo RH". Dados 100% fictícios.
void main() {
  setUpAll(loadAppFonts);

  const tenant = FakeRecordsServer.tenant;
  const link = FakeRecordsServer.link;
  const accountKey = 'cdf.streak.hidden.00000000-0000-4000-8000-0000000000c1';

  Map<String, Object?> scoreBody({int current = 23, String status = 'active', List<String>? states}) => {
        'today': '2026-11-11',
        'streak': {
          'current': current,
          'best': 41,
          'status': status,
          'recent': [
            for (final (i, s) in (states ?? ['lit', 'lit', 'rest', 'rest', 'lit', 'lit', 'lit']).indexed) {'date': '2026-11-${(5 + i).toString().padLeft(2, '0')}', 'state': s},
          ],
        },
        'month': {
          'from': '2026-11-01',
          'to': '2026-11-10',
          'score': 94,
          'tier': 'great',
          'parts': {'onTime': 34.3, 'presence': 40, 'complete': 20},
          'scheduledDays': 7,
          'presentDays': 7,
          'absences': 0,
          'onTimeDays': 6,
          'completeDays': 6,
          'justifiedDays': 1,
          'achievements': ['Mês sem falta', 'Ponto em dia'],
          'occurrences': [
            {'date': '2026-11-03', 'kind': 'late', 'lateMin': 12, 'excused': false},
            {'date': '2026-11-04', 'kind': 'missing_exit', 'lateMin': null, 'excused': true},
            {'date': '2026-11-05', 'kind': 'algo_novo', 'lateMin': null, 'excused': false},
          ],
        },
      };

  group('gateway', () {
    late FakeRecordsServer server;
    late BackendRecordsGateway gw;
    setUp(() {
      server = FakeRecordsServer();
      gw = BackendRecordsGateway(baseUrl: Uri.parse('https://api.exemplo.test'), store: MemorySessionStore()..value = server.cookie, client: server.client);
    });

    test('GET com o vínculo e X-Tenant-Id; lê a ofensiva, o mês e ignora ocorrência de tipo desconhecido', () async {
      server.score = scoreBody();
      final s = (await gw.myAttendanceScore(tenant, link))!;
      final req = server.requests.single;
      expect(req.url.path, '/v1/me/attendance-score');
      expect(req.url.queryParameters, {'employmentLinkId': link});
      expect(req.headers['x-tenant-id'], tenant);
      expect(s.current, 23);
      expect(s.best, 41);
      expect(s.status, StreakStatus.active);
      expect(s.recent.map((d) => d.state).toList(), [for (final x in ['lit', 'lit', 'rest', 'rest', 'lit', 'lit', 'lit']) StreakDayState.parse(x)]);
      expect(s.month.score, 94);
      expect(s.month.tier, ScoreTier.great);
      expect(s.month.parts!.onTime, 34.3);
      expect(s.month.occurrences.map((o) => o.label).toList(), ['Atraso de 12 min na entrada', 'Saída não batida']);
      expect(s.month.occurrences[1].excused, isTrue);
      // batida esquecida justificada: fora dos completos, conta à parte (vale meio dia)
      expect(s.month.completeDays, 6);
      expect(s.month.justifiedDays, 1);
    });

    test('servidor sem a rota (404 genérico) → null; vínculo de outra pessoa → falha', () async {
      expect(await gw.myAttendanceScore(tenant, link), isNull);
      server.score = scoreBody();
      await expectLater(gw.myAttendanceScore(tenant, FakeRecordsServer.id(999)),
          throwsA(isA<RecordsException>().having((e) => e.failure, 'failure', RecordsFailure.noLink)));
    });

    test('chegada na área a tempo: o dia e a hora; servidor antigo não manda', () async {
      server.score = scoreBody()..['month'] = {...(scoreBody()['month']! as Map<String, Object?>), 'arrivals': [{'date': '2026-11-10', 'locatedAt': '2026-11-10T11:04:00.000Z'}]};
      final a = (await gw.myAttendanceScore(tenant, link))!.month.arrivals.single;
      expect([a.date, a.locatedAt], ['2026-11-10', DateTime.utc(2026, 11, 10, 11, 4)]);
      server.score = scoreBody();
      expect((await gw.myAttendanceScore(tenant, link))!.month.arrivals, isEmpty);
    });

    test('mês sem dias contados: score e partes nulos', () async {
      // servidor antigo: sem justifiedDays
      server.score = scoreBody()..['month'] = ({...(scoreBody()['month']! as Map<String, Object?>), 'score': null, 'tier': null, 'parts': null}..remove('justifiedDays'));
      final s = (await gw.myAttendanceScore(tenant, link))!;
      expect(s.month.score, isNull);
      expect(s.month.parts, isNull);
      expect(s.month.justifiedDays, 0); // servidor antigo, sem o campo
    });
  });

  group('modelo', () {
    test('títulos por situação e números por extenso', () {
      AttendanceScore of(int n, StreakStatus st) => AttendanceScore(
          today: '2026-11-11',
          current: n,
          best: 41,
          status: st,
          recent: const [],
          month: const MonthScore(
              from: '2026-11-01', to: '2026-11-10', score: null, tier: null, parts: null, scheduledDays: 0, presentDays: 0, absences: 0, onTimeDays: 0, completeDays: 0, achievements: [], occurrences: []));
      expect(of(23, StreakStatus.active).title, '23 dias de ofensiva');
      expect(of(1, StreakStatus.pending).title, '1 dia de ofensiva');
      expect(of(23, StreakStatus.paused).title, 'Ofensiva pausada: 23 dias');
      expect(of(0, StreakStatus.lost).title, 'Comece uma nova ofensiva');
      expect(scorePart(34.3), '34,3');
      expect(scorePart(40), '40');
      expect(monthName('2026-12-01'), 'dezembro');
      expect(const StreakDay('2026-11-11', StreakDayState.lit).weekdayLetter, 'Q');
    });
  });

  group('regra por pontos e perdas lançadas pelo RH', () {
    Map<String, Object?> custom() {
      final body = scoreBody();
      return body
        ..['month'] = {
          ...(body['month']! as Map<String, Object?>),
          'score': 91,
          'rule': {
            'points': {'absence': 12, 'late': 4.5, 'missing_exit': 0.9, 'break_missing': 0, 'included': 1, 'algo_novo': 7},
            'manualMax': 15,
          },
          'manualLoss': 3,
          'occurrences': [
            {'date': '2026-11-03', 'kind': 'late', 'lateMin': 12, 'excused': false, 'points': 4.5},
            {'date': '2026-11-04', 'kind': 'missing_exit', 'lateMin': null, 'excused': true, 'points': 0.45},
          ],
          'deductions': [
            {'date': '2026-11-06', 'name': 'Uniforme incompleto', 'points': 3, 'note': 'Sem o avental no turno.'},
          ],
        };
    }

    test('lê a regra e as perdas; servidor antigo, sem os campos: regra padrão', () async {
      final server = FakeRecordsServer();
      final gw = BackendRecordsGateway(baseUrl: Uri.parse('https://api.exemplo.test'), store: MemorySessionStore()..value = server.cookie, client: server.client);
      server.score = custom();
      final m = (await gw.myAttendanceScore(tenant, link))!.month;
      expect(m.rule.ranked.map((e) => e.key).toList(), [OccurrenceKind.absence, OccurrenceKind.lateEntry, OccurrenceKind.included, OccurrenceKind.missingExit]);
      expect(m.rule.manualMax, 15);
      expect(m.manualLoss, 3);
      expect(m.deductions.single.note, 'Sem o avental no turno.');
      server.score = scoreBody();
      final old = (await gw.myAttendanceScore(tenant, link))!.month;
      expect(old.rule.points, isNull);
      expect(old.deductions, isEmpty);
      expect([pointsText(12), pointsText(1.8), pointsText(0.45), pointsText(20)], ['12', '1,8', '0,45', '20']);
    });

    testWidgets('a tela mostra o valor de cada coisa e o texto do RH, sem "de 40"; o "?" explica a regra da companhia', (t) async {
      await pumpRealApp(t, setup: (_, _, records) => records.score = custom());
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('sun-chip')));
      await t.pumpAndSettle();
      expect(find.textContaining('de 40'), findsNothing);
      expect(find.text('−4,5'), findsOneWidget);
      expect(find.text('−0,45'), findsOneWidget);
      expect(find.text('Uniforme incompleto'), findsOneWidget);
      expect(find.text('“Sem o avental no turno.” · lançado pelo RH'), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('score-help')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('score-help')));
      await t.pumpAndSettle();
      expect(find.text('Falta sem justificativa'), findsOneWidget);
      expect(find.text('Intervalo não batido'), findsNothing);
      expect(find.textContaining('× 40'), findsNothing);
      expect(find.textContaining('no máximo 15 pontos por mês'), findsOneWidget);
    });
  });

  group('tela', () {
    testWidgets('o sol fica no cabeçalho ao lado da foto, em todas as áreas, e não sobre a própria ofensiva', (t) async {
      await pumpRealApp(t, setup: (_, _, records) => records.score = scoreBody());
      await t.pumpAndSettle();
      final sun = find.byKey(const ValueKey('sun-chip'));
      final avatar = find.byKey(const ValueKey('avatar-header'));
      expect(sun, findsOneWidget);
      // Na mesma linha da foto e logo à esquerda dela; acima da saudação.
      final sunBox = t.getRect(sun);
      final avatarBox = t.getRect(avatar);
      expect(sunBox.right, lessThanOrEqualTo(avatarBox.left));
      expect((sunBox.center.dy - avatarBox.center.dy).abs(), lessThan(4));
      expect(sunBox.bottom, lessThanOrEqualTo(t.getRect(find.byType(PageIntro).first).top));
      for (final area in ['Histórico', 'Solicitações', 'Mais', 'Início']) {
        await tapNav(t, area);
        expect(sun, findsOneWidget, reason: area);
      }
      // De outra área, o toque leva para a Minha ofensiva (no Início).
      await tapNav(t, 'Histórico');
      await t.tap(sun);
      await t.pumpAndSettle();
      expect(find.text('Minha ofensiva'), findsOneWidget);
      expect(sun, findsNothing);
    });

    testWidgets('o sol aparece no Início com a ofensiva; o toque abre a assiduidade sem o motivo da justificativa', (t) async {
      await pumpRealApp(t, setup: (_, _, records) => records.score = scoreBody());
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('sun-chip')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Ofensiva: 23 dias')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('sun-chip')));
      await t.pumpAndSettle();
      expect(find.text('Minha ofensiva'), findsOneWidget);
      expect(find.text('23 dias de ofensiva'), findsOneWidget);
      expect(find.text('Minha assiduidade · novembro'), findsOneWidget);
      expect(find.text('94'), findsOneWidget);
      expect(find.text('Excelente'), findsOneWidget);
      expect(find.text('34,3 de 40'), findsOneWidget);
      expect(find.text('Atraso de 12 min na entrada'), findsOneWidget);
      expect(find.text('Justificado pelo RH'), findsOneWidget);
      expect(find.text('Mês sem falta'), findsOneWidget);
    });

    testWidgets('ofensiva perdida: sol apagado com 0 e o recado de recomeçar', (t) async {
      await pumpRealApp(t, setup: (_, _, records) => records.score = scoreBody(current: 0, status: 'lost', states: ['lit', 'lit', 'rest', 'rest', 'lit', 'missed', 'pending']));
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('Ofensiva: 0 dias')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('sun-chip')));
      await t.pumpAndSettle();
      expect(find.text('Comece uma nova ofensiva'), findsOneWidget);
    });

    testWidgets('servidor sem a rota: nada de sol no Início e nenhum erro', (t) async {
      await pumpRealApp(t);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('sun-chip')), findsNothing);
      expect(find.text(RecordsFailure.server.message), findsNothing);
    });

    testWidgets('desligar em Configurações some com o sol e guarda a escolha da conta; religar traz de volta', (t) async {
      final prefs = MemoryPreferences();
      final app = await pumpRealApp(t, preferences: prefs, setup: (_, _, records) => records.score = scoreBody());
      await t.pumpAndSettle();
      await openSettings(t);
      expect(find.text('Ofensiva e assiduidade'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('streak-switch')));
      await t.pumpAndSettle();
      expect(prefs.values, {accountKey: '1'});
      expect(app.services.attendanceScore, isNull);
      await tapNav(t, 'Início');
      expect(find.byKey(const ValueKey('sun-chip')), findsNothing);
      await openSettings(t);
      await t.tap(find.byKey(const ValueKey('streak-switch')));
      await t.pumpAndSettle();
      expect(prefs.values, isEmpty);
      await tapNav(t, 'Início');
      expect(find.byKey(const ValueKey('sun-chip')), findsOneWidget);
    });

    testWidgets('escolha já guardada como desligada: não busca a ofensiva', (t) async {
      final prefs = MemoryPreferences()..values[accountKey] = '1';
      final app = await pumpRealApp(t, preferences: prefs, setup: (_, _, records) => records.score = scoreBody());
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('sun-chip')), findsNothing);
      expect(app.records.scoreGets, 0);
    });

    testWidgets('sair esquece a ofensiva', (t) async {
      final app = await pumpRealApp(t, setup: (_, _, records) => records.score = scoreBody());
      await t.pumpAndSettle();
      expect(app.services.attendanceScore, isNotNull);
      await app.services.signOut();
      await t.pumpAndSettle();
      expect(app.services.attendanceScore, isNull);
    });
  });

  group('como a nota é calculada', () {
    const helpKey = 'cdf.scoreHelp.seen.00000000-0000-4000-8000-0000000000c1';

    Future<void> openStreak(WidgetTester t) async {
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('sun-chip')));
      await t.pumpAndSettle();
    }

    testWidgets('o "?" ao lado da nota abre a regra e a conta da pessoa; "Entendi" fecha e guarda que já viu', (t) async {
      final prefs = MemoryPreferences();
      final app = await pumpRealApp(t, preferences: prefs, setup: (_, _, records) => records.score = scoreBody());
      await openStreak(t);
      expect(app.services.scoreHelpSeen, isFalse);
      final help = find.byKey(const ValueKey('score-help'));
      expect(help, findsOneWidget);
      // Na mesma linha da nota, à direita dela.
      expect((t.getCenter(help).dy - t.getCenter(find.text('94')).dy).abs(), lessThan(4));
      expect(t.getCenter(help).dx, greaterThan(t.getCenter(find.text('94')).dx));
      expect(find.byTooltip('Como a nota é calculada'), findsOneWidget);
      await t.ensureVisible(help);
      await t.tap(help);
      await t.pumpAndSettle();
      expect(find.text('Como a nota é calculada'), findsOneWidget);
      expect(find.text('No horário: 6 de 7 dias com ponto × 40'), findsOneWidget);
      expect(find.text('34,3'), findsOneWidget);
      expect(find.text('Sem falta: 7 de 7 dias de trabalho × 40'), findsOneWidget);
      expect(find.text('Nota (arredondada)'), findsOneWidget);
      expect(find.text('Entrada até 5 minutos depois do horário da escala (CLT art. 58).'), findsOneWidget);
      expect(find.textContaining('Hora extra e banco de horas'), findsOneWidget);
      await t.tap(find.text('Entendi'));
      await t.pumpAndSettle();
      expect(find.text('Como a nota é calculada'), findsNothing);
      expect(app.services.scoreHelpSeen, isTrue);
      expect(prefs.values[helpKey], '1');
    });

    testWidgets('já viu antes: não pisca; o ✕ também fecha', (t) async {
      final prefs = MemoryPreferences()..values[helpKey] = '1';
      final app = await pumpRealApp(t, preferences: prefs, setup: (_, _, records) => records.score = scoreBody());
      await openStreak(t);
      expect(app.services.scoreHelpSeen, isTrue);
      expect(t.hasRunningAnimations, isFalse);
      await t.ensureVisible(find.byKey(const ValueKey('score-help')));
      // Dois toques seguidos abrem uma folha só.
      await t.tap(find.byKey(const ValueKey('score-help')));
      await t.tap(find.byKey(const ValueKey('score-help')), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(find.text('Como a nota é calculada'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('score-rules-close')));
      await t.pumpAndSettle();
      expect(find.text('Como a nota é calculada'), findsNothing);
    });

    testWidgets('mês sem nota ainda: o "?" fica ao lado do título e explica sem a conta do mês', (t) async {
      await pumpRealApp(t,
          setup: (_, _, records) =>
              records.score = scoreBody()..['month'] = {...(scoreBody()['month']! as Map<String, Object?>), 'score': null, 'tier': null, 'parts': null});
      await openStreak(t);
      final help = find.byKey(const ValueKey('score-help'));
      expect((t.getCenter(help).dy - t.getCenter(find.text('Minha assiduidade · novembro')).dy).abs(), lessThan(14));
      await t.ensureVisible(help);
      await t.tap(help);
      await t.pumpAndSettle();
      expect(find.text('Como a nota é calculada'), findsOneWidget);
      expect(find.text('A sua nota deste mês'), findsNothing);
    });
  });
}
