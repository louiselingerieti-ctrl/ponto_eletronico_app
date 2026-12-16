import 'package:flutter/material.dart';

import '../../shared/icons/lucide.dart';
import '../../shared/layout/cdf_layout.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'history_model.dart' show shortDay;
import 'hour_bank_model.dart';

/// Visão "Banco de horas" do Meu histórico (mesmos textos do portal): o saldo
/// até ontem, o que aguarda aprovação, o que vence logo, as faltas (fora do
/// banco), as horas pagas e os dias que mexeram no banco, do mais novo ao mais antigo.
/// [link] null ou sem banco configurado: a empresa trata tudo na folha.
class HourBankView extends StatelessWidget {
  const HourBankView({super.key, required this.link});
  final HourBankLink? link;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final l = link;
    if (l == null || !l.configured) {
      return Surface(
        key: const ValueKey('bank-off'),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Lucide.piggyBank, size: 20, color: c.sub),
          const SizedBox(width: 10),
          Expanded(
            child: Text('A empresa não usa banco de horas para você. As horas a mais e a menos são tratadas na folha.',
                style: cdfText(14, color: c.sub, height: 1.5)),
          ),
        ]),
      );
    }
    final pad = CdfLayout.of(context).surfacePadding;
    final days = l.daysNewestFirst;
    final absences = l.absences;
    final payments = l.paymentsNewestFirst;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Surface(
        margin: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Saldo até ontem (${yesterdayLabel(l.asOf)})', style: cdfText(13, weight: 600, color: c.sub)),
          const SizedBox(height: 2),
          Text(formatDelta(l.balanceMinutes),
              key: const ValueKey('bank-balance'),
              style: cdfText(34, weight: 800, color: l.balanceMinutes < 0 ? c.danger : c.ink, height: 1.15, spacing: -.8)),
          const SizedBox(height: 2),
          Text('Só com a hora a mais aprovada.', style: cdfText(13, color: c.sub, height: 1.4)),
          if (l.pendingMinutes > 0) ...[
            const SizedBox(height: 14),
            _Box(
              key: const ValueKey('bank-pending'),
              color: c.warnSoft,
              icon: Lucide.hourglass,
              iconColor: c.warn,
              title: 'Aguardando aprovação',
              titleColor: c.warn,
              children: [
                Text(formatMinutes(l.pendingMinutes), style: cdfText(20, weight: 800, color: c.ink, height: 1.3)),
                Text('Entra no saldo quando o RH aprovar.', style: cdfText(13, color: c.sub, height: 1.4)),
              ],
            ),
          ],
          if (l.expiringTotal > 0) ...[
            const SizedBox(height: 10),
            _Box(
              key: const ValueKey('bank-expiring'),
              color: c.bg,
              icon: Lucide.clock,
              iconColor: c.ink,
              title: 'Vence nos próximos 30 dias',
              titleColor: c.ink,
              children: [
                for (final e in l.expiring)
                  if (e.minutes > 0)
                    Text.rich(
                      TextSpan(children: [
                        TextSpan(text: formatMinutes(e.minutes), style: cdfText(14, weight: 800, color: c.ink)),
                        TextSpan(text: ' em ${dayMonth(e.expiresOn)}'),
                      ]),
                      style: cdfText(14, color: c.ink, height: 1.5),
                    ),
                Text('Use antes, combinando a folga com o RH.', style: cdfText(13, color: c.sub, height: 1.4)),
              ],
            ),
          ],
        ]),
      ),
      if (absences.isNotEmpty)
        Container(
          key: const ValueKey('bank-absences'),
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(14)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 1), child: Icon(Lucide.circleAlert, size: 18, color: c.danger)),
            const SizedBox(width: 10),
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: '${absences.length} falta${absences.length > 1 ? 's' : ''} (${formatMinutes(l.absenceTotal)})',
                      style: cdfText(14, weight: 800, color: c.danger)),
                  const TextSpan(text: ' para desconto em folha. Falta não sai do banco.'),
                ]),
                style: cdfText(14, color: c.danger, height: 1.45),
              ),
            ),
          ]),
        ),
      if (payments.isNotEmpty) ...[
        const SectionTitle('Horas pagas', after: SectionAfter.surface),
        Material(
          key: const ValueKey('bank-payments'),
          color: c.paper,
          borderRadius: BorderRadius.circular(CdfSize.radiusSurface),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (final (i, p) in payments.indexed) ...[
              if (i > 0) Container(height: 1, color: c.line),
              Padding(padding: EdgeInsets.symmetric(horizontal: pad, vertical: 14), child: _PaymentRow(payment: p)),
            ],
          ]),
        ),
        const SizedBox(height: 12),
      ],
      const SectionTitle('Dias que mexeram no banco', after: SectionAfter.surface),
      if (days.isEmpty)
        const Note('Nenhum dia neste mês e no anterior.')
      else
        Material(
          color: c.paper,
          borderRadius: BorderRadius.circular(CdfSize.radiusSurface),
          clipBehavior: Clip.antiAlias,
          child: Column(children: [
            for (final (i, d) in days.indexed) ...[
              if (i > 0) Container(height: 1, color: c.line),
              Padding(padding: EdgeInsets.symmetric(horizontal: pad, vertical: 14), child: _DayRow(day: d)),
            ],
          ]),
        ),
    ]);
  }
}

class _Box extends StatelessWidget {
  const _Box({super.key, required this.color, required this.icon, required this.iconColor, required this.title, required this.titleColor, required this.children});
  final Color color, iconColor, titleColor;
  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 16, color: iconColor),
            const SizedBox(width: 7),
            Expanded(child: Text(title, style: cdfText(13, weight: 700, color: titleColor))),
          ]),
          const SizedBox(height: 4),
          ...children,
        ]),
      );
}

class _DayRow extends StatelessWidget {
  const _DayRow({required this.day});
  final BankDay day;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final a = bankAmount(day);
    final badge = bankBadge(day);
    final color = switch (a.tone) {
      BankTone.success => c.success,
      BankTone.danger => c.danger,
      BankTone.muted || BankTone.struck => c.sub,
      BankTone.ink => c.ink,
    };
    final reason = day.reason;
    return Column(key: ValueKey('bank-day-${day.date}'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Expanded(child: Text(shortDay(day.date), style: cdfText(15, weight: 750, color: c.ink))),
        const SizedBox(width: 12),
        Text(a.text,
            style: cdfText(16, weight: 800, color: color, decoration: a.tone == BankTone.struck ? TextDecoration.lineThrough : null)),
      ]),
      if (badge != null || a.hint.isNotEmpty) ...[
        const SizedBox(height: 6),
        // A folga tem uma frase inteira: vai embaixo do selo.
        if (badge == BankBadge.dayOff) ...[
          Align(alignment: Alignment.centerLeft, child: _Pill.badge(badge!, c)),
          const SizedBox(height: 6),
          Text(a.hint, style: cdfText(13, color: c.sub, height: 1.4)),
        ] else
          Row(children: [
            if (badge != null) _Pill.badge(badge, c),
            const SizedBox(width: 12),
            Expanded(child: Text(a.hint, textAlign: TextAlign.right, style: cdfText(12, color: c.sub, height: 1.35))),
          ]),
      ],
      if (reason != null) ...[
        const SizedBox(height: 8),
        Text('Motivo do RH: $reason', style: cdfText(13, color: c.sub, height: 1.45)),
      ],
    ]);
  }
}

/// Um pagamento: dia, horas, o selo "Paga" e de onde as horas saíram.
class _PaymentRow extends StatelessWidget {
  const _PaymentRow({required this.payment});
  final BankPayment payment;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Expanded(child: Text(shortDay(payment.paidOn), style: cdfText(15, weight: 750, color: c.ink))),
        const SizedBox(width: 12),
        Text(formatPaid(payment.minutes), style: cdfText(16, weight: 800, color: c.ink)),
      ]),
      const SizedBox(height: 6),
      Align(alignment: Alignment.centerLeft, child: _Pill(label: 'Paga', bg: c.successBg, fg: c.success, dot: false)),
      const SizedBox(height: 6),
      Text('${payment.origin}. O valor em reais fica no seu holerite.', style: cdfText(13, color: c.sub, height: 1.45)),
    ]);
  }
}

/// Selo do dia, sempre com texto (não depende só de cor).
class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.bg, required this.fg, required this.dot});

  factory _Pill.badge(BankBadge badge, CdfColors c) {
    final (bg, fg, dot) = switch (badge) {
      BankBadge.pending => (c.warnSoft, c.warn, true),
      BankBadge.approved => (c.successBg, c.success, true),
      BankBadge.rejected => (c.dangerSoft, c.danger, true),
      BankBadge.absence => (c.dangerSoft, c.danger, false),
      BankBadge.late => (c.bg, c.sub, false),
      BankBadge.dayOff => (c.bg, c.ink, false),
    };
    return _Pill(label: badge.label, bg: bg, fg: fg, dot: dot);
  }

  final String label;
  final Color bg, fg;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (dot) ...[
          Container(width: 6, height: 6, decoration: BoxDecoration(shape: BoxShape.circle, color: fg)),
          const SizedBox(width: 6),
        ],
        Flexible(child: Text(label, style: cdfText(12, weight: 650, color: fg))),
      ]),
    );
  }
}
