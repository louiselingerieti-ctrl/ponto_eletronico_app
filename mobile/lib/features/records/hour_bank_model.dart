import 'package:flutter/foundation.dart' show immutable;

import 'history_model.dart' show addDays;

/// Banco de horas da PRÓPRIA pessoa (GET /v1/me/hour-bank), igual à aba
/// "Banco de horas" do Meu histórico no portal: o saldo até ontem (só com a
/// hora a mais aprovada), o que aguarda aprovação, os créditos que vencem logo,
/// as horas pagas em folha e os dias que mexeram no banco. Falta fica FORA do banco (desconto em folha).

/// Situação da hora a mais de um dia (débito e zero = [none]).
enum OvertimeStatus {
  none,
  pending,
  approved,
  rejected;

  /// Valor desconhecido (servidor mais novo) vira [none].
  static OvertimeStatus parse(Object? v) => switch (v) {
        'pending' => pending,
        'approved' => approved,
        'rejected' => rejected,
        _ => none,
      };
}

/// Folga do banco combinada com o RH, no dia.
enum BankOff {
  full('Combinada com o RH. Não conta como falta.'),
  lateEntry('Entrada mais tarde combinada com o RH.'),
  earlyExit('Saída mais cedo combinada com o RH.');

  const BankOff(this.hint);
  final String hint;

  static BankOff? parse(Object? v) => switch (v) {
        'full' => full,
        'late_entry' => lateEntry,
        'early_exit' => earlyExit,
        _ => null,
      };
}

@immutable
class BankDay {
  const BankDay({
    required this.date,
    required this.balanceMin,
    this.pendingMin = 0,
    this.approvedMin = 0,
    this.rejectedMin = 0,
    this.status = OvertimeStatus.none,
    this.reason,
    this.absenceMin = 0,
    this.bankOff,
  });

  final String date;
  final int balanceMin, pendingMin, approvedMin, rejectedMin;
  final OvertimeStatus status;

  /// Motivo do RH (na recusa).
  final String? reason;

  /// Falta: as horas previstas do dia, para desconto em folha (fora do banco).
  final int absenceMin;

  /// null = sem folga (ou servidor que ainda não manda).
  final BankOff? bankOff;
}

@immutable
class BankExpiring {
  const BankExpiring({required this.expiresOn, required this.minutes});
  final String expiresOn;
  final int minutes;
}

/// Horas do banco pagas em folha (já fora do saldo). O valor em reais não passa pelo app.
@immutable
class BankPayment {
  const BankPayment({required this.paidOn, required this.minutes, required this.expiredMin, required this.bankMin});
  final String paidOn;
  final int minutes;

  /// De onde saiu: crédito que já tinha vencido e crédito ainda no banco.
  final int expiredMin, bankMin;

  /// "3h20 que venceram e 1h40 do banco" (igual ao portal).
  String get origin => [
        if (expiredMin > 0) '${formatPaid(expiredMin)} que venceram',
        if (bankMin > 0) '${formatPaid(bankMin)} do banco',
      ].join(' e ');
}

/// O banco de UM vínculo.
@immutable
class HourBankLink {
  const HourBankLink({
    required this.employmentLinkId,
    required this.companyName,
    required this.configured,
    required this.asOf,
    required this.balanceMinutes,
    required this.pendingMinutes,
    this.days = const [],
    this.expiring = const [],
    this.payments = const [],
  });

  final String employmentLinkId;
  final String companyName;

  /// false = a empresa não usa banco de horas para a pessoa.
  final bool configured;

  /// Hoje (AAAA-MM-DD): o saldo vai até ontem.
  final String asOf;
  final int balanceMinutes;
  final int pendingMinutes;
  final List<BankDay> days;
  final List<BankExpiring> expiring;
  final List<BankPayment> payments;

  /// Do mais novo ao mais antigo.
  List<BankDay> get daysNewestFirst => [...days]..sort((a, b) => b.date.compareTo(a.date));
  List<BankPayment> get paymentsNewestFirst => [...payments]..sort((a, b) => b.paidOn.compareTo(a.paidOn));
  List<BankDay> get absences => [for (final d in days) if (d.absenceMin > 0) d];
  int get absenceTotal => absences.fold(0, (n, d) => n + d.absenceMin);
  int get expiringTotal => expiring.fold(0, (n, e) => n + e.minutes);
}

String _two(int v) => v.toString().padLeft(2, '0');

/// "13/12"
String dayMonth(String date) => '${date.substring(8, 10)}/${date.substring(5, 7)}';

/// "13/12": o dia antes de [asOf] (o saldo vai até ontem).
String yesterdayLabel(String asOf) => dayMonth(addDays(asOf, -1));

/// 90 → "1h30"; 45 → "45min"; 480 → "8h" (igual ao portal).
String formatMinutes(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  if (h == 0) return '${m}min';
  return m == 0 ? '${h}h' : '${h}h${_two(m)}';
}

/// 200 → "+3h20"; -15 → "-0h15"; 0 → "0h00" (igual ao portal).
String formatDelta(int minutes) {
  final abs = minutes.abs();
  final text = '${abs ~/ 60}h${_two(abs % 60)}';
  return minutes > 0 ? '+$text' : minutes < 0 ? '-$text' : text;
}

/// 300 → "5h00"; 45 → "0h45": horas pagas, sem sinal (igual ao portal).
String formatPaid(int minutes) => '${minutes ~/ 60}h${_two(minutes % 60)}';

/// Como o valor do dia aparece.
enum BankTone { ink, success, danger, muted, struck }

/// Selo do dia.
enum BankBadge {
  pending('Aguardando aprovação'),
  approved('Aprovada'),
  rejected('Recusada'),
  late('Atraso ou saída mais cedo'),
  dayOff('Folga do banco'),
  absence('Falta · desconto em folha');

  const BankBadge(this.label);
  final String label;
}

/// O selo do dia: falta, débito ou a situação da hora a mais.
BankBadge? bankBadge(BankDay d) {
  if (d.absenceMin > 0) return BankBadge.absence;
  return switch (d.status) {
    OvertimeStatus.pending => BankBadge.pending,
    OvertimeStatus.approved => BankBadge.approved,
    OvertimeStatus.rejected => BankBadge.rejected,
    OvertimeStatus.none => d.balanceMin >= 0 ? null : d.bankOff != null ? BankBadge.dayOff : BankBadge.late,
  };
}

/// O que o dia levou ao banco: aprovada entra, aguardando e recusada não;
/// débito entra direto; falta fica fora (desconto em folha). Mesma regra do portal.
({String text, BankTone tone, String hint}) bankAmount(BankDay d) {
  if (d.absenceMin > 0) return (text: formatMinutes(d.absenceMin), tone: BankTone.danger, hint: 'Falta: desconto em folha, fora do banco');
  if (d.balanceMin < 0) return (text: formatDelta(d.balanceMin), tone: BankTone.danger, hint: d.bankOff?.hint ?? 'Saiu do banco');
  return switch (d.status) {
    OvertimeStatus.approved => (
        text: formatDelta(d.approvedMin),
        tone: BankTone.success,
        hint: d.rejectedMin > 0 ? 'Aprovada em parte (${formatMinutes(d.rejectedMin)} recusada)' : 'Entrou no banco',
      ),
    OvertimeStatus.pending => (text: '+${formatMinutes(d.pendingMin)}', tone: BankTone.muted, hint: 'Entra no banco quando o RH aprovar'),
    OvertimeStatus.rejected => (text: '+${formatMinutes(d.rejectedMin)}', tone: BankTone.struck, hint: 'Não entrou no banco'),
    OvertimeStatus.none => (text: formatDelta(d.balanceMin), tone: BankTone.ink, hint: ''),
  };
}
