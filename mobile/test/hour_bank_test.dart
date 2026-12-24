import 'package:casa_futuro_colaborador/features/records/hour_bank_model.dart';
import 'package:casa_futuro_colaborador/shared/theme/tokens.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_records_server.dart';
import 'fakes/real_app.dart';
import 'support.dart';

/// Banco de horas no Meu histórico (GET /v1/me/hour-bank). Dados fictícios.
void main() {
  setUpAll(loadAppFonts);

  Map<String, Object?> day(String date, {int balance = 0, int pending = 0, int approved = 0, int rejected = 0, String status = 'none', String? reason, int? absence}) => {
        'date': date,
        'balanceMin': balance,
        'pendingMin': pending,
        'approvedMin': approved,
        'rejectedMin': rejected,
        'status': status,
        'reason': reason,
        'absenceMin': ?absence,
      };

  Map<String, Object?> link({bool configured = true, int balance = 200, int pending = 90, List<Map<String, Object?>>? days, List<Map<String, Object?>>? expiring, List<Map<String, Object?>>? payments, String id = FakeRecordsServer.link}) => {
        'employmentLinkId': id,
        'companyName': 'Empresa Exemplo',
        'configured': configured,
        'asOf': '2026-11-11',
        'balanceMinutes': balance,
        'pendingMinutes': pending,
        'days': days ?? <Object>[],
        'expiring': ?expiring,
        'payments': ?payments,
      };

  Future<RealApp> openBank(WidgetTester t, Map<String, Object?>? body, {(int, String)? fail}) async {
    final app = await pumpRealApp(t, setup: (_, _, r) => r.hourBank = body == null ? null : {'links': [body]});
    await tapNav(t, 'Histórico');
    if (fail != null) app.records.failWith = fail;
    final tab = find.byKey(const ValueKey('history-view-bank'));
    await t.ensureVisible(tab);
    await t.pumpAndSettle();
    await t.tap(tab);
    await settleSimulated(t);
    return app;
  }

  group('regras (iguais ao portal)', () {
    test('formatos de horas', () {
      expect(formatDelta(200), '+3h20');
      expect(formatDelta(-15), '-0h15');
      expect(formatDelta(0), '0h00');
      expect(formatMinutes(90), '1h30');
      expect(formatMinutes(45), '45min');
      expect(formatMinutes(480), '8h');
      expect(yesterdayLabel('2026-12-01'), '30/11');
    });

    test('o que cada dia levou ao banco', () {
      String show(BankDay d) {
        final a = bankAmount(d);
        return '${a.text}|${a.tone.name}|${a.hint}|${bankBadge(d)?.label}';
      }

      expect(show(const BankDay(date: 'x', balanceMin: 90, pendingMin: 90, status: OvertimeStatus.pending)),
          '+1h30|muted|Entra no banco quando o RH aprovar|Aguardando aprovação');
      expect(show(const BankDay(date: 'x', balanceMin: 45, approvedMin: 45, status: OvertimeStatus.approved)), '+0h45|success|Entrou no banco|Aprovada');
      expect(show(const BankDay(date: 'x', balanceMin: 90, approvedMin: 60, rejectedMin: 30, status: OvertimeStatus.approved)),
          '+1h00|success|Aprovada em parte (30min recusada)|Aprovada');
      expect(show(const BankDay(date: 'x', balanceMin: -15)), '-0h15|danger|Saiu do banco|Atraso ou saída mais cedo');
      expect(show(const BankDay(date: 'x', balanceMin: -480, bankOff: BankOff.full)), '-8h00|danger|Combinada com o RH. Não conta como falta.|Folga do banco');
      expect(show(const BankDay(date: 'x', balanceMin: -120, bankOff: BankOff.lateEntry)), '-2h00|danger|Entrada mais tarde combinada com o RH.|Folga do banco');
      // Trabalhou mais que o previsto na folga: vale a hora a mais.
      expect(show(const BankDay(date: 'x', balanceMin: 45, approvedMin: 45, status: OvertimeStatus.approved, bankOff: BankOff.full)), '+0h45|success|Entrou no banco|Aprovada');
      expect(BankOff.parse('outra'), isNull);
      expect(show(const BankDay(date: 'x', balanceMin: 0, absenceMin: 480)), '8h|danger|Falta: desconto em folha, fora do banco|Falta · desconto em folha');
      expect(show(const BankDay(date: 'x', balanceMin: 30, rejectedMin: 30, status: OvertimeStatus.rejected)), '+30min|struck|Não entrou no banco|Recusada');
      expect(OvertimeStatus.parse('outra'), OvertimeStatus.none);
    });
  });

  testWidgets('saldo até ontem, aguardando, vencendo, faltas e os dias do mais novo ao mais antigo', (t) async {
    final app = await openBank(
      t,
      link(
        days: [
          day('2026-10-28', balance: 90, approved: 60, rejected: 30, status: 'approved'),
          day('2026-11-05', balance: 30, rejected: 30, status: 'rejected', reason: 'Hora a mais não combinada.'),
          day('2026-11-06', absence: 480),
          day('2026-11-09', balance: -15),
          day('2026-11-10', balance: 90, pending: 90, status: 'pending'),
        ],
        expiring: [
          {'expiresOn': '2026-11-28', 'minutes': 50}
        ],
      ),
    );
    expect(app.records.requests.where((r) => r.url.path == '/v1/me/hour-bank'), hasLength(1));
    expect(find.text('Saldo até ontem (10/11)'), findsOneWidget);
    expect(find.text('+3h20'), findsOneWidget);
    expect(find.text('Só com a hora a mais aprovada.'), findsOneWidget);
    expect(find.text('Aguardando aprovação'), findsNWidgets(2), reason: 'o quadro e o selo do dia');
    expect(find.text('Entra no saldo quando o RH aprovar.'), findsOneWidget);
    expect(find.text('Vence nos próximos 30 dias'), findsOneWidget);
    expect(find.text('50min em 28/11', findRichText: true), findsOneWidget);
    expect(find.text('Use antes, combinando a folga com o RH.'), findsOneWidget);
    expect(find.text('1 falta (8h) para desconto em folha. Falta não sai do banco.', findRichText: true), findsOneWidget);
    expect(find.text('Dias que mexeram no banco'), findsOneWidget);
    expect(find.text('Motivo do RH: Hora a mais não combinada.'), findsOneWidget);
    expect(find.text('Aprovada em parte (30min recusada)'), findsOneWidget);
    expect(find.text('Falta · desconto em folha'), findsOneWidget);
    expect(find.text('Atraso ou saída mais cedo'), findsOneWidget);
    final struck = t.widget<Text>(find.text('+30min'));
    expect(struck.style?.decoration, TextDecoration.lineThrough);
    // Do mais novo ao mais antigo.
    final ys = [for (final d in ['2026-11-10', '2026-11-09', '2026-11-06', '2026-11-05', '2026-10-28']) t.getTopLeft(find.byKey(ValueKey('bank-day-$d'))).dy];
    expect([...ys]..sort(), ys);

    // Voltar ao Histórico: o calendário continua igual.
    await t.ensureVisible(find.byKey(const ValueKey('history-view-history')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('history-view-history')));
    await t.pumpAndSettle();
    expect(find.text('Novembro de 2026'), findsOneWidget);
  });

  testWidgets('saldo negativo em vermelho; sem pendente, sem vencendo e sem falta, os quadros não aparecem', (t) async {
    await openBank(t, link(balance: -75, pending: 0));
    expect(find.text('-1h15'), findsOneWidget);
    final ctx = t.element(find.text('-1h15'));
    expect(t.widget<Text>(find.text('-1h15')).style?.color, ctx.cdf.danger);
    expect(find.byKey(const ValueKey('bank-pending')), findsNothing);
    expect(find.byKey(const ValueKey('bank-expiring')), findsNothing, reason: 'servidor antigo, sem o campo: nada vencendo');
    expect(find.byKey(const ValueKey('bank-absences')), findsNothing);
    expect(find.text('Nenhum dia neste mês e no anterior.'), findsOneWidget);
  });

  testWidgets('horas pagas: da mais nova à mais antiga, com a origem; sem pagamento, a parte não aparece', (t) async {
    Map<String, Object?> paid(String on, int expired, int bank) => {'paidOn': on, 'minutes': expired + bank, 'expiredMin': expired, 'bankMin': bank};
    await openBank(t, link(payments: [paid('2026-10-05', 0, 45), paid('2026-11-10', 200, 100)]));
    expect(find.text('Horas pagas'), findsOneWidget);
    expect(find.text('5h00'), findsOneWidget);
    expect(find.text('Paga'), findsNWidgets(2));
    expect(find.text('3h20 que venceram e 1h40 do banco. O valor em reais fica no seu holerite.'), findsOneWidget);
    expect(find.text('0h45 do banco. O valor em reais fica no seu holerite.'), findsOneWidget);
    expect(t.getTopLeft(find.text('5h00')).dy, lessThan(t.getTopLeft(find.text('0h45')).dy));
    expect(t.getTopLeft(find.text('Horas pagas')).dy, lessThan(t.getTopLeft(find.text('Dias que mexeram no banco')).dy));
  });

  testWidgets('servidor sem o campo payments: sem a parte "Horas pagas"', (t) async {
    await openBank(t, link());
    expect(find.text('Horas pagas'), findsNothing);
  });

  testWidgets('servidor sem absenceMin: o dia não vira falta', (t) async {
    await openBank(t, link(days: [day('2026-11-10', balance: 45, approved: 45, status: 'approved')]));
    expect(find.text('Entrou no banco'), findsOneWidget);
    expect(find.byKey(const ValueKey('bank-absences')), findsNothing);
  });

  const off = 'A empresa não usa banco de horas para você. As horas a mais e a menos são tratadas na folha.';

  testWidgets('empresa sem banco para a pessoa', (t) async {
    await openBank(t, link(configured: false));
    expect(find.text(off), findsOneWidget);
    expect(find.textContaining('Saldo até ontem'), findsNothing);
  });

  testWidgets('vínculo escolhido fora da resposta: sem banco', (t) async {
    await openBank(t, link(id: FakeRecordsServer.id(999)));
    expect(find.text(off), findsOneWidget);
  });

  testWidgets('servidor sem a rota: sem banco', (t) async {
    await openBank(t, null);
    expect(find.text(off), findsOneWidget);
  });

  testWidgets('falha de rede: nota discreta e "Tentar de novo"', (t) async {
    final app = await openBank(t, link(), fail: (500, 'internal_error'));
    expect(find.text('O servidor não respondeu como esperado. Tente de novo em instantes.'), findsOneWidget);
    app.records.failWith = null;
    await tapText(t, 'Tentar de novo');
    expect(find.text('+3h20'), findsOneWidget);
  });

  group('o RH aprovou a correção com o app aberto', () {
    Map<String, Object?> late() => link(balance: -7, pending: 0, days: [day('2026-11-09', balance: -7)]);
    Map<String, Object?> fixed() => link(balance: 0, pending: 0);

    void expectFixed() {
      expect(find.text('-0h07'), findsNothing);
      expect(find.byKey(const ValueKey('bank-day-2026-11-09')), findsNothing);
      expect(find.text('0h00'), findsOneWidget);
    }

    testWidgets('sair da área e voltar ao banco mostra o saldo novo', (t) async {
      final app = await openBank(t, late());
      expect(find.byKey(const ValueKey('bank-day-2026-11-09')), findsOneWidget);
      await tapNav(t, 'Início');
      app.records.hourBank = {'links': [fixed()]};
      await tapNav(t, 'Histórico');
      expectFixed();
    });

    testWidgets('trocar para o calendário e voltar ao banco mostra o saldo novo', (t) async {
      final app = await openBank(t, late());
      await t.tap(find.byKey(const ValueKey('history-view-history')));
      await t.pumpAndSettle();
      app.records.hourBank = {'links': [fixed()]};
      await t.tap(find.byKey(const ValueKey('history-view-bank')));
      await t.pumpAndSettle();
      expectFixed();
    });

    testWidgets('voltar ao app com o banco na tela mostra o saldo novo', (t) async {
      final app = await openBank(t, late());
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      app.records.hourBank = {'links': [fixed()]};
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expectFixed();
    });

    testWidgets('o saldo na linha do Mais também acompanha', (t) async {
      final app = await openBank(t, late());
      await tapNav(t, 'Mais');
      expect(find.text('-0h07').hitTestable(), findsOneWidget);
      await tapNav(t, 'Início');
      app.records.hourBank = {'links': [fixed()]};
      await tapNav(t, 'Mais');
      expect(find.text('-0h07').hitTestable(), findsNothing);
      expect(find.text('0h00').hitTestable(), findsOneWidget);
    });

    testWidgets('fora do banco, trocar de área não busca o saldo à toa', (t) async {
      final app = await openBank(t, late());
      await t.tap(find.byKey(const ValueKey('history-view-history')));
      await t.pumpAndSettle();
      int calls() => app.records.requests.where((r) => r.url.path == '/v1/me/hour-bank').length;
      final before = calls();
      await tapNav(t, 'Início');
      await tapNav(t, 'Histórico');
      expect(calls(), before);
    });
  });
}
