import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:casa_futuro_colaborador/features/schedule/month_schedule_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_records_server.dart';
import 'fakes/real_app.dart';
import 'support.dart';

/// Minha escala (GET /v1/me/schedule) e os próximos dias no Início. Dados fictícios.
void main() {
  setUpAll(loadAppFonts);

  Finder inDay(String text) => find.descendant(of: find.byKey(const ValueKey('schedule-day')), matching: find.text(text));

  Future<void> pick(WidgetTester t, String date) async {
    final f = find.byKey(ValueKey('schedule-$date'));
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<RealApp> open(WidgetTester t, Map<String, Object?> Function(String)? schedule, {Size size = const Size(400, 1400), double scale = 1}) async {
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final app = await pumpRealApp(t, size: size, setup: (_, _, r) => r.schedule = schedule);
    await tapNav(t, 'Mais');
    final row = find.byKey(const ValueKey('more-schedule'));
    await t.ensureVisible(row);
    await t.pumpAndSettle();
    await t.tap(row);
    await settleSimulated(t);
    return app;
  }

  Iterable<String?> asked(RealApp app) => app.records.requests.where((r) => r.url.path == '/v1/me/schedule').map((r) => r.url.queryParameters['month']);

  group('o dia em palavras', () {
    const work = MonthDay(date: '2026-11-11', kind: DayKind.work, startsAt: '08:00', endsAt: '17:00', minutes: 480);

    test('trabalho, folga, feriado, férias, afastamento e sem escala', () {
      String show(MonthDay d) => '${d.title}|${d.short}|${d.free}|${d.freeText}';
      MonthDay covered({String? leave, String? holiday, BankDayOff? bank}) =>
          MonthDay(date: 'x', kind: DayKind.work, startsAt: '08:00', endsAt: '17:00', minutes: 480, leaveKind: leave, holiday: holiday, bankOff: bank);
      expect(show(work), '08:00 às 17:00|08:00|false|null');
      expect(show(const MonthDay(date: 'x', kind: DayKind.off)), 'Folga|Folga|true|Você não trabalha neste dia.');
      expect(show(covered(holiday: 'Natal')), 'Feriado|Feriado|true|Natal');
      expect(show(covered(leave: 'vacation', holiday: 'Natal')), 'Férias|Férias|true|Você está afastado do trabalho neste dia.');
      expect(show(covered(leave: 'sick')), 'Afastamento|Afast.|true|Você está afastado do trabalho neste dia.', reason: 'sem o motivo');
      expect(show(covered(bank: const BankDayOff(kind: BankDayOffKind.full, usesMinutes: 480))), 'Folga do banco|Folga|true|Você não trabalha neste dia. Usa horas do seu banco.');
      expect(show(const MonthDay(date: 'x', kind: DayKind.unassigned)), 'Sem escala definida|–|false|null');
    });

    test('entrada ou saída combinada muda o horário e as horas', () {
      const late = MonthDay(date: 'x', kind: DayKind.work, startsAt: '08:00', endsAt: '17:00', minutes: 480, bankOff: BankDayOff(kind: BankDayOffKind.lateEntry, at: '10:00', usesMinutes: 120));
      expect([late.title, late.short, late.workMinutes], ['10:00 às 17:00', '10:00', 360]);
      const night = MonthDay(date: 'x', kind: DayKind.work, startsAt: '22:00', endsAt: '06:00', minutes: 420);
      expect([night.endsNextDay, work.endsNextDay], [true, false]);
    });
  });

  testWidgets('o mês inteiro, o dia de hoje escolhido, os totais e o dia tocado', (t) async {
    final app = await open(
        t,
        (m) => FakeRecordsServer.month(m, undefinedWeeks: 1, changes: {
              '2026-11-13': {
                'startsAt': '13:00',
                'endsAt': '22:00',
                'usual': {'works': true, 'startsAt': '08:00', 'endsAt': '17:00'}
              },
              '2026-11-14': {
                'kind': 'work',
                'startsAt': '09:00',
                'endsAt': '13:00',
                'breaks': <Object>[],
                'breakMinutes': 0,
                'minutes': 240,
                'usual': {'works': false, 'startsAt': null, 'endsAt': null}
              },
              '2026-11-16': {
                'floating': {'state': 'pending'}
              },
              '2026-11-20': {
                'holiday': {'name': 'Consciência Negra'}
              },
            }));
    expect(asked(app), ['2026-11']);
    expect(find.text('Novembro de 2026'), findsOneWidget);
    expect(inDay('Hoje · Quarta-feira, 11 de novembro'), findsOneWidget);
    expect(inDay('08:00 às 17:00'), findsOneWidget);
    expect(inDay('Intervalo das 12:00 às 13:00'), findsOneWidget);
    expect(inDay('8h de trabalho'), findsOneWidget);
    expect(find.text('172h'), findsOneWidget);
    expect(find.text('22'), findsWidgets);
    expect(find.text('dias de trabalho'), findsOneWidget);
    expect(find.text('Falta o RH definir a folga de 1 semana. O total do mês ainda vai mudar.'), findsOneWidget);

    await pick(t, '2026-11-13');
    expect(inDay('13:00 às 22:00'), findsOneWidget);
    expect(inDay('Diferente do seu horário de sempre, que é 08:00 às 17:00.'), findsOneWidget);
    await pick(t, '2026-11-14');
    expect(inDay('Diferente de sempre: normalmente é folga neste dia.'), findsOneWidget);
    expect(inDay('4h de trabalho'), findsOneWidget);
    await pick(t, '2026-11-15');
    expect(inDay('Folga'), findsOneWidget);
    await pick(t, '2026-11-16');
    expect(inDay('O RH ainda vai escolher a folga desta semana. Pode ser neste dia.'), findsOneWidget);
    await pick(t, '2026-11-20');
    expect(inDay('Feriado'), findsOneWidget);
    expect(inDay('Consciência Negra'), findsOneWidget);
    expect(find.bySemanticsLabel('Sexta-feira, 20 de novembro: Feriado'), findsOneWidget);
  });

  testWidgets('muda de mês; só vai até um ano para cada lado', (t) async {
    final app = await open(t, FakeRecordsServer.month);
    await t.tap(find.byKey(const ValueKey('schedule-next')));
    await settleSimulated(t);
    expect(find.text('Dezembro de 2026'), findsOneWidget);
    expect(find.text('Toque num dia para ver o horário completo.'), findsOneWidget);
    expect(asked(app), ['2026-11', '2026-12']);
    for (var i = 0; i < 14; i++) {
      await t.tap(find.byKey(const ValueKey('schedule-next')), warnIfMissed: false);
      await t.pumpAndSettle();
    }
    expect(find.text('Novembro de 2027'), findsOneWidget);
    expect(asked(app).last, '2027-11');
  });

  testWidgets('erro mostra a mensagem e deixa tentar de novo', (t) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => r.schedule = FakeRecordsServer.month);
    await tapNav(t, 'Mais');
    app.records.failWith = (503, 'unavailable');
    await t.tap(find.byKey(const ValueKey('more-schedule')));
    await settleSimulated(t);
    expect(find.text('Tentar de novo'), findsOneWidget);
    expect(find.byKey(const ValueKey('schedule-day')), findsNothing);
    app.records.failWith = null;
    await tapText(t, 'Tentar de novo');
    expect(find.text('Tentar de novo'), findsNothing);
    expect(inDay('08:00 às 17:00'), findsOneWidget);
  });

  testWidgets('servidor antigo, sem a rota: avisa e deixa voltar', (t) async {
    await open(t, null);
    expect(find.text('A escala do mês ainda não está disponível. Tente mais tarde.'), findsOneWidget);
    await tapText(t, 'Voltar');
    expect(find.byKey(const ValueKey('more-schedule')).hitTestable(), findsOneWidget);
  });

  testWidgets('Início: próximos três dias e o caminho para o mês', (t) async {
    await pumpRealApp(t, setup: (_, p, r) {
      p.leaves = {'2026-11-13': 'vacation'};
      r.schedule = FakeRecordsServer.month;
    });
    final card = find.byKey(const ValueKey('next-days'));
    Finder inCard(String s) => find.descendant(of: card, matching: find.text(s));
    expect(inCard('Amanhã'), findsOneWidget);
    expect(inCard('08:00 às 17:00'), findsOneWidget);
    expect(inCard('Sexta, 13'), findsOneWidget);
    expect(inCard('Férias'), findsOneWidget);
    expect(inCard('Sábado, 14'), findsOneWidget);
    expect(inCard('Folga'), findsOneWidget);
    await tapText(t, 'Ver minha escala do mês');
    expect(find.text('Minha escala').hitTestable(), findsOneWidget);
    expect(find.text('Novembro de 2026'), findsOneWidget);
  });

  for (final (size, scale) in [(const Size(320, 560), 1.3), (const Size(360, 740), 1.0), (const Size(768, 1000), 1.3)]) {
    testWidgets('cabe em ${size.width.toInt()} de largura, fonte ×$scale', (t) async {
      await open(t, FakeRecordsServer.month, size: size, scale: scale);
      expect(t.takeException(), isNull);
      await pick(t, '2026-11-15');
      expect(t.takeException(), isNull);
    });
  }
}
