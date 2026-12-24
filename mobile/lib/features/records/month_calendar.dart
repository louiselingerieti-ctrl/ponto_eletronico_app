import 'package:flutter/material.dart';

import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import 'history_calendar.dart';
import 'history_model.dart';

/// As duas visões do Meu histórico (iguais ao portal).
enum HistoryView { history, bank }

/// "Histórico | Banco de horas" no topo do histórico.
class HistoryViewToggle extends StatelessWidget {
  const HistoryViewToggle({super.key, required this.view, required this.onChanged});
  final HistoryView view;
  final ValueChanged<HistoryView> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    Widget seg(String label, IconData icon, HistoryView value) {
      final on = view == value;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          label: 'Ver $label',
          excludeSemantics: true,
          child: Material(
            color: on ? c.orangeSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
            child: InkWell(
              key: ValueKey('history-view-${value.name}'),
              borderRadius: BorderRadius.circular(11),
              onTap: on ? null : () => onChanged(value),
              child: SizedBox(
                height: 40,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(icon, size: 16, color: on ? c.orangeStrong : c.sub),
                  const SizedBox(width: 6),
                  Text(label, style: cdfText(14, weight: on ? 800 : 700, color: on ? c.orangeStrong : c.sub)),
                ]),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: c.paper, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(14)),
      child: Row(children: [seg('Histórico', Lucide.calendar, HistoryView.history), seg('Banco de horas', Lucide.piggyBank, HistoryView.bank)]),
    );
  }
}

/// O mês em grade, com um ponto por dia (ver [DayMark]). Tocar num dia que já
/// chegou escolhe o dia; as setas trocam o mês ([onNext] null = já é o atual).
class MonthCalendar extends StatelessWidget {
  const MonthCalendar({
    super.key,
    required this.month,
    required this.today,
    required this.days,
    required this.selected,
    required this.onSelect,
    required this.onPrev,
    required this.onNext,
    this.bankDaysOff = const {},
  });

  final String month;
  final String today;
  final Map<String, HistoryDay> days;
  final String? selected;
  final ValueChanged<String> onSelect;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;

  /// Dias inteiros de folga do banco de horas.
  final Set<String> bankDaysOff;

  static const _week = ['dom', 'seg', 'ter', 'qua', 'qui', 'sex', 'sáb'];

  Color _dot(CdfColors c, DayMark m) => switch (m) {
        DayMark.complete => c.success,
        DayMark.forgot => c.warn,
        DayMark.corrected => c.orange,
        DayMark.empty || DayMark.future => Colors.transparent,
      };

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    Widget arrow(VoidCallback? onTap, bool back, String label) => Semantics(
          button: true,
          enabled: onTap != null,
          label: label,
          excludeSemantics: true,
          child: Opacity(
            opacity: onTap == null ? 0.35 : 1,
            child: Material(
              color: Colors.transparent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: c.line)),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: onTap,
                child: SizedBox(
                  width: 36,
                  height: 36,
                  child: RotatedBox(quarterTurns: back ? 2 : 0, child: Icon(Lucide.chevronRight, size: 18, color: c.sub)),
                ),
              ),
            ),
          ),
        );

    Widget cell(String? date) {
      if (date == null) return const Expanded(child: SizedBox(height: 44));
      final mark = dayMark(date, days[date], today: today);
      final isToday = date == today;
      final isSel = date == selected;
      final future = mark == DayMark.future;
      final dot = _dot(c, mark);
      final bg = isSel ? (mark == DayMark.forgot ? c.warn : c.ink) : Colors.transparent;
      final fg = isSel
          ? c.paper
          : future
              ? c.sub.withValues(alpha: 0.5)
              : mark == DayMark.forgot
                  ? c.warn
                  : mark == DayMark.empty
                      ? c.sub
                      : c.ink;
      final n = int.parse(date.substring(8, 10));
      return Expanded(
        child: Semantics(
          button: !future,
          selected: isSel,
          label: '${shortDay(date)}${isToday ? ', hoje' : ''}: ${mark == DayMark.empty && bankDaysOff.contains(date) ? 'folga do banco' : mark.spoken}',
          excludeSemantics: true,
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Material(
              key: ValueKey('cal-$date'),
              color: bg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: isToday && !isSel ? BorderSide(color: c.orange, width: 2) : BorderSide.none,
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: future ? null : () => onSelect(date),
                child: SizedBox(
                  height: 40,
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text('$n', style: cdfText(14, weight: mark == DayMark.empty || future ? 600 : 750, color: fg)),
                    const SizedBox(height: 3),
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isSel && dot != Colors.transparent ? c.paper : dot,
                        border: mark == DayMark.empty && !isSel ? Border.all(color: c.line, width: 1.5) : null,
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
    }

    Widget legend(Color color, String label, {bool hollow = false}) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(shape: BoxShape.circle, color: hollow ? null : color, border: hollow ? Border.all(color: c.line, width: 1.5) : null),
          ),
          const SizedBox(width: 5),
          Text(label, style: cdfText(12, weight: 600, color: c.sub)),
        ]);

    return Container(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
      decoration: BoxDecoration(color: c.paper, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(20)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          arrow(onPrev, true, 'Mês anterior'),
          Expanded(child: Text(monthTitle(month), textAlign: TextAlign.center, style: cdfText(16, weight: 800, color: c.ink))),
          arrow(onNext, false, 'Próximo mês'),
        ]),
        const SizedBox(height: 8),
        ExcludeSemantics(
          child: Row(children: [
            for (final w in _week) Expanded(child: Text(w.toUpperCase(), textAlign: TextAlign.center, style: cdfText(11, weight: 800, color: c.sub))),
          ]),
        ),
        const SizedBox(height: 4),
        for (final week in monthWeeks(month)) Row(children: [for (final d in week) cell(d)]),
        Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.only(top: 8),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
          child: Wrap(spacing: 12, runSpacing: 4, children: [
            legend(c.success, 'Completo'),
            legend(c.warn, 'Esquecido'),
            legend(c.orange, 'Corrigido'),
            legend(c.line, 'Folga', hollow: true),
          ]),
        ),
      ]),
    );
  }
}
