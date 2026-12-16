import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/real_app.dart';
import 'support.dart';

/// Folga do banco de horas no Início (protótipo aprovado em 15/12/2026).
/// Dados 100% fictícios.
void main() {
  setUpAll(loadAppFonts);

  const card = ValueKey('bank-day-off');
  const paused = ValueKey('streak-paused');
  const full = {'kind': 'full', 'at': null, 'usesMinutes': 480};

  Map<String, Object?> score(int current, String status) => {
        'today': '2026-11-11',
        'streak': {'current': current, 'best': 12, 'status': status, 'recent': <Object>[]},
        'month': {
          'from': '2026-11-01', 'to': '2026-11-10', 'score': null, 'tier': null, 'parts': null, //
          'scheduledDays': 0, 'presentDays': 0, 'absences': 0, 'onTimeDays': 0, 'completeDays': 0, 'achievements': <Object>[], 'occurrences': <Object>[],
        },
      };

  testWidgets('dia inteiro: no lugar do ponto de hoje, o cartão da folga e a ofensiva pausada; o + Registrar continua', (t) async {
    await pumpRealApp(t, setup: (_, p, r) {
      p.banksOff = {'2026-11-11': full};
      r.score = score(12, 'paused');
    });
    expect(find.byKey(card), findsOneWidget);
    expect(find.text('Folga do banco de horas'), findsOneWidget);
    expect(find.text('Usa 8h00 do seu banco. O alarme não toca hoje.'), findsOneWidget);
    expect(find.text('Vai trabalhar mesmo assim?'), findsOneWidget);
    expect(find.text('Seus 12 dias ficam guardados.'), findsOneWidget);
    expect(find.text('Seu ponto hoje'), findsNothing);
    await capture(t, '22-folga-do-banco');
    await tapNav(t, 'Registrar');
    expect(find.text('Agora, tire sua foto').hitTestable(), findsOneWidget);
  });

  testWidgets('sem ofensiva para guardar, o cartão dela não aparece', (t) async {
    await pumpRealApp(t, setup: (_, p, r) {
      p.banksOff = {'2026-11-11': full};
      r.score = score(0, 'paused');
    });
    expect(find.byKey(card), findsOneWidget);
    expect(find.byKey(paused), findsNothing);
  });

  testWidgets('bateu o ponto na folga: volta o "Seu ponto hoje", com as batidas', (t) async {
    await pumpRealApp(t, setup: (_, p, r) {
      p.banksOff = {'2026-11-11': full};
      p.punches.add({
        'id': 'p0', 'kind': 'entry', 'recordedAt': DateTime.utc(2026, 11, 11, 11).toIso8601String(), 'status': 'confirmed', //
        'locationStatus': 'inside', 'areaName': 'Loja Centro', 'distanceM': 10, 'mockLocation': false, 'faceDeadline': null,
      });
    });
    expect(find.byKey(card), findsNothing);
    expect(find.text('Seu ponto hoje'), findsOneWidget);
    expect(find.text('Escala de hoje: Folga do banco de horas'), findsOneWidget);
  });

  testWidgets('entrar mais tarde: o ponto de hoje mostra o horário combinado', (t) async {
    await pumpRealApp(t, setup: (_, p, r) => p.banksOff = {
          '2026-11-11': {'kind': 'late_entry', 'at': '10:00', 'usesMinutes': 120},
        });
    expect(find.byKey(card), findsNothing);
    expect(find.text('Escala de hoje: 10:00 às 17:00'), findsOneWidget);
    expect(find.text('Hoje você entra às 10:00. Usa 2h00 do seu banco de horas.'), findsOneWidget);
    expect(find.text('Previsto 10:00 pela sua escala'), findsOneWidget);
    await capture(t, '23-entrar-mais-tarde');
  });

  testWidgets('tela pequena, letra grande e tema escuro: cabe sem cortar', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpRealApp(t, size: const Size(320, 1600), dark: true, setup: (_, p, r) {
      p.banksOff = {'2026-11-11': full};
      r.score = score(120, 'paused');
    });
    expect(find.byKey(paused), findsOneWidget);
    await capture(t, '24-folga-escuro');
  });
}
