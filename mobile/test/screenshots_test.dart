import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_records_server.dart';
import 'fakes/real_app.dart';
import 'support.dart';

/// Gera as capturas Flutter equivalentes ao álbum (build/screenshots/).
/// Renderização do flutter_test (software), fontes reais empacotadas.
/// Serve para COMPARAÇÃO visual; não substitui conferir no aparelho.
void main() {
  setUpAll(loadAppFonts);
  const size = Size(400, 860);

  testWidgets('01-inicio', (t) async {
    await pumpApp(t, size: size);
    await capture(t, '01-inicio');
  });

  testWidgets('02-historico', (t) async {
    await pumpApp(t, size: size);
    await tapNav(t, 'Histórico');
    await capture(t, '02-historico');
  });

  testWidgets('03-solicitacoes', (t) async {
    await pumpApp(t, size: size);
    await tapNav(t, 'Solicitações');
    await capture(t, '03-solicitacoes');
  });

  testWidgets('04-nova-solicitacao', (t) async {
    await pumpApp(t, size: size);
    await tapNav(t, 'Solicitações');
    await tapText(t, 'Nova solicitação');
    await capture(t, '04-nova-solicitacao');
  });

  testWidgets('05-pedido-enviado', (t) async {
    await pumpApp(t, size: size);
    await tapNav(t, 'Solicitações');
    await tapText(t, 'Nova solicitação');
    await t.enterText(find.byType(TextFormField), 'Cheguei às 08:00 e a entrada não foi detectada no aparelho.');
    await tapText(t, 'Enviar solicitação de demonstração');
    await capture(t, '05-pedido-enviado');
  });

  testWidgets('06-pedido-respondido', (t) async {
    await pumpApp(t, size: size);
    await tapNav(t, 'Solicitações');
    await t.tap(find.text('Ver solicitação e resposta').last);
    await t.pumpAndSettle();
    await capture(t, '06-pedido-respondido');
  });

  testWidgets('07-areas', (t) async {
    await pumpApp(t, size: size);
    await tapText(t, 'Ver todas');
    await capture(t, '07-areas');
  });

  testWidgets('08-perfil', (t) async {
    await pumpApp(t, size: size);
    await openProfile(t);
    await capture(t, '08-perfil');
  });

  testWidgets('09-permissoes', (t) async {
    await pumpApp(t, size: size);
    await openSettings(t);
    await tapText(t, 'Permissões e privacidade');
    await capture(t, '09-permissoes');
  });

  testWidgets('10-permissao-pendente', (t) async {
    final s = await pumpApp(t, size: size);
    s.backend.setLocationGranted(false);
    await t.pumpAndSettle();
    await capture(t, '10-permissao-pendente');
  });

  testWidgets('11-sincronizacao', (t) async {
    await pumpApp(t, size: size);
    await tapText(t, 'Ver detalhes');
    await capture(t, '11-sincronizacao');
  });

  testWidgets('12-offline', (t) async {
    final s = await pumpApp(t, size: size);
    s.backend.setOffline(true);
    await t.pumpAndSettle();
    await tapText(t, 'Ver detalhes');
    await capture(t, '12-offline');
  });

  testWidgets('13-rascunho-offline', (t) async {
    final s = await pumpApp(t, size: size);
    s.backend.setOffline(true);
    await t.pumpAndSettle();
    await tapNav(t, 'Solicitações');
    await tapText(t, 'Nova solicitação');
    await t.enterText(find.byType(TextFormField), 'A detecção falhou durante o período sem conexão.');
    await tapText(t, 'Guardar rascunho de demonstração');
    await capture(t, '13-rascunho-offline');
  });

  testWidgets('14-login', (t) async {
    await pumpApp(t, size: size, signedIn: false);
    await capture(t, '14-login');
  });

  testWidgets('15-inicio-escuro', (t) async {
    final s = await pumpApp(t, size: size, dark: true);
    s.backend
      ..setLocationGranted(false)
      ..setOffline(true);
    await t.pumpAndSettle();
    await capture(t, '15-inicio-escuro');
  });

  // Contextos que o álbum não define (para revisão da adaptação).
  testWidgets('ctx-emulador-login', (t) async {
    await pumpApp(t, size: const Size(320, 533), signedIn: false);
    await capture(t, 'ctx-emulador-login');
  });

  testWidgets('ctx-emulador-inicio', (t) async {
    await pumpApp(t, size: const Size(320, 533));
    await capture(t, 'ctx-emulador-inicio');
  });

  testWidgets('ctx-paisagem-inicio', (t) async {
    await pumpApp(t, size: const Size(800, 360));
    await capture(t, 'ctx-paisagem-inicio');
  });

  testWidgets('ctx-tablet-solicitacoes', (t) async {
    await pumpApp(t, size: const Size(768, 1024));
    await tapNav(t, 'Solicitações');
    await capture(t, 'ctx-tablet-solicitacoes');
  });

  testWidgets('ctx-navegador-inicio', (t) async {
    await pumpApp(t, size: const Size(1280, 800), dark: true);
    await capture(t, 'ctx-navegador-inicio');
  });

  testWidgets('16-menu-compacto', (t) async {
    await pumpApp(t, size: const Size(320, 1180), dark: true);
    await tapNav(t, 'Solicitações');
    await capture(t, '16-menu-compacto');
  });

  // Meu histórico no modo REAL (servidor falso), com dados fictícios: hoje
  // segunda, 14/12/2026.
  Future<void> seedDecember(WidgetTester t, {required Size size}) async {
    await pumpRealApp(t, size: size, setup: (_, punch, r) {
      punch
        ..today = '2026-12-14'
        ..now = DateTime.utc(2026, 12, 14, 11, 0);
      var n = 1;
      void day(String date, String entry, String exit) {
        r.punches.add(FakeRecordsServer.punch(n++, '${date}T$entry:00.000Z', nsr: n));
        r.punches.add(FakeRecordsServer.punch(n++, '${date}T$exit:00.000Z', kind: 'exit', nsr: n));
      }
      for (final d in ['01', '02', '03', '04', '09']) {
        day('2026-12-$d', '11:00', '20:00');
      }
      day('2026-12-05', '12:00', '12:30');
      day('2026-12-10', '11:15', '20:00');
      day('2026-12-11', '11:00', '20:45');
      day('2026-12-12', '12:00', '13:30');
      r.punches.add(FakeRecordsServer.punch(n++, '2026-12-14T11:00:00.000Z', nsr: n));
      r.schedule = (m) => FakeRecordsServer.month(m, today: '2026-12-14', undefinedWeeks: m == '2026-12' ? 1 : 0, changes: {
            '2026-12-18': {'kind': 'off', 'startsAt': null, 'endsAt': null, 'minutes': 0},
            '2026-12-19': {
              'kind': 'work', 'startsAt': '09:00', 'endsAt': '13:00', 'breakMinutes': 0, 'breaks': <Object>[], 'minutes': 240, //
              'usual': {'works': false, 'startsAt': null, 'endsAt': null},
            },
            '2026-12-25': {'holiday': {'name': 'Natal'}},
          });
      r.score = {
        'today': '2026-12-14',
        'streak': {'current': 0, 'best': 0, 'status': 'none', 'recent': <Object>[]},
        'month': {
          'from': '2026-12-01', 'to': '2026-12-13', 'score': null, 'tier': null, 'parts': null, //
          'scheduledDays': 0, 'presentDays': 0, 'absences': 1, 'onTimeDays': 0, 'completeDays': 0, 'achievements': <Object>[],
          'occurrences': [
            {'date': '2026-12-08', 'kind': 'absence', 'lateMin': null, 'excused': false},
          ],
        },
      };
      Map<String, Object?> bank(String date, {int balance = 0, int pending = 0, int approved = 0, int rejected = 0, String status = 'none', String? reason, int absence = 0}) =>
          {'date': date, 'balanceMin': balance, 'pendingMin': pending, 'approvedMin': approved, 'rejectedMin': rejected, 'status': status, 'reason': reason, 'absenceMin': absence};
      r.hourBank = {
        'links': [
          {
            'employmentLinkId': FakeRecordsServer.link,
            'companyName': 'Casa do Futuro',
            'configured': true,
            'asOf': '2026-12-14',
            'balanceMinutes': 200,
            'pendingMinutes': 90,
            'days': [
              bank('2026-11-28', balance: 90, approved: 60, rejected: 30, status: 'approved'),
              bank('2026-12-05', balance: 30, rejected: 30, status: 'rejected', reason: 'Hora a mais não combinada com a gerência.'),
              bank('2026-12-08', absence: 480),
              bank('2026-12-10', balance: -15),
              bank('2026-12-11', balance: 45, approved: 45, status: 'approved'),
              bank('2026-12-12', balance: 90, pending: 90, status: 'pending'),
            ],
            'expiring': [
              {'expiresOn': '2026-12-28', 'minutes': 50}
            ],
            'payments': [
              {'paidOn': '2026-12-14', 'minutes': 300, 'expiredMin': 200, 'bankMin': 100}
            ],
          }
        ],
      };
    });
    await tapNav(t, 'Histórico');
  }

  testWidgets('17-historico-calendario', (t) async {
    await seedDecember(t, size: const Size(400, 940));
    await capture(t, '17-historico-calendario');
  });

  testWidgets('18-banco-de-horas', (t) async {
    await seedDecember(t, size: const Size(400, 1640));
    await t.tap(find.byKey(const ValueKey('history-view-bank')));
    await settleSimulated(t);
    await capture(t, '18-banco-de-horas');
  });

  // Mais, Meu perfil e Configurações no modo real.
  testWidgets('19-mais', (t) async {
    await seedDecember(t, size: const Size(400, 940));
    await tapNav(t, 'Mais');
    await capture(t, '19-mais');
  });

  testWidgets('22-minha-escala', (t) async {
    await seedDecember(t, size: const Size(400, 1180));
    await tapNav(t, 'Mais');
    await t.tap(find.byKey(const ValueKey('more-schedule')));
    await settleSimulated(t);
    await t.tap(find.byKey(const ValueKey('schedule-2026-12-19')));
    await settleSimulated(t);
    await capture(t, '22-minha-escala');
  });

  testWidgets('20-meu-perfil', (t) async {
    await seedDecember(t, size: const Size(400, 1100));
    await openProfile(t);
    await capture(t, '20-meu-perfil');
  });

  testWidgets('21-configuracoes', (t) async {
    await seedDecember(t, size: const Size(400, 1500));
    await openSettings(t);
    await capture(t, '21-configuracoes');
  });
}
