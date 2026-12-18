import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../records/history_calendar.dart' show addMonths, monthOf, monthTitle, monthWeeks;
import '../records/hour_bank_model.dart' show formatMinutes;
import '../records/link_picker.dart';
import '../records/records_models.dart';
import 'month_schedule_models.dart';
import 'next_days_card.dart' show dayName;

/// Até onde o servidor responde, para cada lado do mês atual.
const _monthsAround = 12;

/// Minha escala: o mês da própria pessoa em calendário, o horário completo do
/// dia tocado e os totais. Só leitura: quem muda a escala é o RH, no portal.
class MonthSchedulePage extends StatefulWidget {
  const MonthSchedulePage({super.key});

  @override
  State<MonthSchedulePage> createState() => _MonthSchedulePageState();
}

class _MonthSchedulePageState extends State<MonthSchedulePage> {
  String? _linkId;
  Object? _attendance;

  /// Primeiro dia do mês na tela (AAAA-MM-01).
  String? _month;
  String? _selected;
  MonthSchedule? _schedule;
  RecordsFailure? _error;
  bool _missing = false;
  int _gen = 0;

  AppServices get _s => AppScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final link = _s.link;
    final attendance = _s.punch?.attendance;
    if (link == null || attendance == null) return;
    if (link.employmentLinkId == _linkId && identical(attendance, _attendance)) return;
    // Outro vínculo, ou a pessoa atualizou: a escala pode ter mudado.
    if (link.employmentLinkId != _linkId) _schedule = null;
    _linkId = link.employmentLinkId;
    _attendance = attendance;
    _selected ??= attendance.today;
    _month ??= monthOf(attendance.today);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final linkId = _linkId, month = _month;
    if (linkId == null || month == null || !mounted) return;
    final gen = ++_gen;
    setState(() => _error = null);
    try {
      final r = await _s.callRecords((g, t) => g.mySchedule(t, linkId, month: month.substring(0, 7)));
      if (!mounted || gen != _gen) return;
      setState(() {
        _schedule = r;
        _missing = r == null;
      });
    } on RecordsException catch (e) {
      if (mounted && gen == _gen) setState(() => _error = e.failure);
    }
  }

  void _go(String month, String today) {
    setState(() {
      _month = month;
      _schedule = null;
      _selected = month == monthOf(today) ? today : null;
    });
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final attendance = s.punch?.attendance;
    return Scaffold(
      body: PageBody(onRefresh: s.refresh, children: [
        const PageIntro('Minha escala', 'Seus horários e suas folgas, dia por dia'),
        const LinkPicker(),
        if (attendance == null)
          Note(s.punch?.error?.message ?? 'Buscando os seus dados.')
        else if (s.link == null)
          Note(RecordsFailure.noLink.message)
        else
          ..._body(attendance.today),
        TextAction('Voltar', onPressed: () => Navigator.of(context).maybePop()),
      ]),
    );
  }

  List<Widget> _body(String today) {
    if (_missing) return const [Note('A escala do mês ainda não está disponível. Tente mais tarde.')];
    final month = _month ?? monthOf(today);
    final current = monthOf(today);
    final schedule = _schedule;
    final days = {for (final d in schedule?.days ?? const <MonthDay>[]) d.date: d};
    final error = _error;
    final sel = days[_selected];
    return [
      _Calendar(
        month: month,
        today: today,
        days: days,
        selected: _selected,
        onSelect: (d) => setState(() => _selected = d),
        onPrev: month.compareTo(addMonths(current, -_monthsAround)) <= 0 ? null : () => _go(addMonths(month, -1), today),
        onNext: month.compareTo(addMonths(current, _monthsAround)) >= 0 ? null : () => _go(addMonths(month, 1), today),
      ),
      const SizedBox(height: 12),
      if (error != null) ...[
        StatusBadge(error.message, tone: BadgeTone.pending, icon: Lucide.circleAlert),
        SecondaryButton('Tentar de novo', onPressed: _load),
      ],
      if (schedule == null) ...[
        if (error == null) const Note('Buscando a sua escala.'),
      ] else ...[
        if (sel != null) _Detail(day: sel, today: today) else const Note('Toque num dia para ver o horário completo.'),
        const SizedBox(height: 12),
        _Totals(schedule: schedule),
        if (schedule.undefinedWeeks > 0)
          Note(schedule.undefinedWeeks == 1
              ? 'Falta o RH definir a folga de 1 semana. O total do mês ainda vai mudar.'
              : 'Falta o RH definir a folga de ${schedule.undefinedWeeks} semanas. O total do mês ainda vai mudar.'),
        const Note('O RH pode mudar os próximos dias. Aqui aparece sempre a escala mais nova.'),
      ],
    ];
  }
}

class _Calendar extends StatelessWidget {
  const _Calendar({required this.month, required this.today, required this.days, required this.selected, required this.onSelect, required this.onPrev, required this.onNext});
  final String month;
  final String today;
  final Map<String, MonthDay> days;
  final String? selected;
  final ValueChanged<String> onSelect;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;

  static const _week = ['dom', 'seg', 'ter', 'qua', 'qui', 'sex', 'sáb'];

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
      decoration: BoxDecoration(color: c.paper, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(20)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          _arrow(c, onPrev, back: true),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(monthTitle(month), textAlign: TextAlign.center, style: cdfText(16, weight: 800, color: c.ink)),
            ),
          ),
          _arrow(c, onNext, back: false),
        ]),
        const SizedBox(height: 6),
        ExcludeSemantics(
          child: Row(children: [
            for (final w in _week) Expanded(child: Text(w.toUpperCase(), textAlign: TextAlign.center, style: cdfText(11, weight: 800, color: c.sub))),
          ]),
        ),
        const SizedBox(height: 4),
        for (final week in monthWeeks(month))
          Row(children: [for (final d in week) Expanded(child: d == null ? const SizedBox(height: 56) : _cell(context, d))]),
        const SizedBox(height: 8),
        Text('Embaixo de cada dia, a hora de entrada.', textAlign: TextAlign.center, style: cdfText(12, color: c.sub)),
      ]),
    );
  }

  Widget _arrow(CdfColors c, VoidCallback? onTap, {required bool back}) => Semantics(
        button: true,
        enabled: onTap != null,
        label: back ? 'Mês anterior' : 'Próximo mês',
        excludeSemantics: true,
        child: InkWell(
          key: ValueKey(back ? 'schedule-prev' : 'schedule-next'),
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Opacity(
            opacity: onTap == null ? .35 : 1,
            child: SizedBox(
              width: CdfSize.minTouch,
              height: CdfSize.minTouch,
              child: Center(
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(10)),
                  child: RotatedBox(quarterTurns: back ? 2 : 0, child: Icon(Lucide.chevronRight, size: 18, color: c.sub)),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _cell(BuildContext context, String date) {
    final c = context.cdf;
    final day = days[date];
    final sel = day != null && date == selected, isToday = date == today, past = date.compareTo(today) < 0;
    final free = day?.free ?? false;
    final fg = sel ? c.paper : past ? c.sub : c.ink;
    return Semantics(
      button: day != null,
      selected: sel,
      label: '${dayName(date)}${isToday ? ', hoje' : ''}${day == null ? '' : ': ${day.title}'}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Material(
          key: ValueKey('schedule-$date'),
          color: sel
              ? c.ink
              : free
                  ? c.successBg.withValues(alpha: past ? .5 : 1)
                  : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: isToday && !sel ? BorderSide(color: c.orange, width: 2) : BorderSide.none,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: day == null ? null : () => onSelect(date),
            child: SizedBox(
              height: 52,
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text('${int.parse(date.substring(8, 10))}', style: cdfText(15, weight: past ? 600 : 800, color: fg)),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(day?.short ?? ' ', style: cdfText(11, weight: past ? 600 : 700, color: free && !sel ? c.success : fg)),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// O dia tocado: horário, intervalo, horas e o que tem de diferente.
class _Detail extends StatelessWidget {
  const _Detail({required this.day, required this.today});
  final MonthDay day;
  final String today;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final d = day;
    final free = d.freeText;
    final agreed = d.works && d.bankOff != null;
    Widget line(IconData icon, String text) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 18, color: c.sub)),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: cdfText(15, color: c.ink, height: 1.35))),
          ]),
        );
    Widget box(Color bg, Color fg, String text) => Container(
          margin: const EdgeInsets.only(top: 14),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
          child: Text(text, style: cdfText(13, weight: 600, color: fg, height: 1.4)),
        );
    return Surface(
      key: const ValueKey('schedule-day'),
      margin: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${d.date == today ? 'Hoje · ' : ''}${dayName(d.date)}', style: cdfText(13, weight: 700, color: c.sub)),
        const SizedBox(height: 4),
        Text(d.title, style: cdfText(26, weight: 800, color: d.free ? c.success : c.ink, spacing: -.5)),
        if (d.works) ...[
          if (d.endsNextDay) line(Lucide.moon, 'A saída é no dia seguinte'),
          // Com entrada ou saída combinada, o intervalo da escala pode não valer.
          if (!agreed)
            if (d.breaks.isNotEmpty)
              for (final b in d.breaks) line(Lucide.utensils, 'Intervalo das ${b.startsAt} às ${b.endsAt}')
            else if (d.breakMinutes > 0)
              line(Lucide.utensils, '${formatMinutes(d.breakMinutes)} de intervalo'),
          line(Lucide.clock, '${formatMinutes(d.workMinutes)} de trabalho'),
        ] else if (free != null)
          line(Lucide.sun, free),
        if (agreed)
          box(c.orangeSoft, c.orangeStrong, 'Combinado com o RH. Usa ${formatMinutes(d.bankOff!.usesMinutes)} do seu banco de horas.')
        else if (d.works && d.floatingPending)
          box(c.warnSoft, c.warn, 'O RH ainda vai escolher a folga desta semana. Pode ser neste dia.')
        else if (d.works && d.usual != null)
          box(c.orangeSoft, c.orangeStrong, d.usual!.text),
      ]),
    );
  }
}

class _Totals extends StatelessWidget {
  const _Totals({required this.schedule});
  final MonthSchedule schedule;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    Widget figure(String value, String label) => Expanded(
          child: MergeSemantics(
            child: Column(children: [
              Text(value, style: cdfText(20, weight: 800, color: c.ink)),
              Text(label, textAlign: TextAlign.center, style: cdfText(12, weight: 600, color: c.sub)),
            ]),
          ),
        );
    final s = schedule;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
      decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(CdfSize.radiusSurface)),
      child: Row(children: [
        figure(s.minutes == 0 ? '0h' : formatMinutes(s.minutes), 'no mês'),
        figure('${s.workDays}', s.workDays == 1 ? 'dia de trabalho' : 'dias de trabalho'),
        figure('${s.daysOff}', s.daysOff == 1 ? 'folga' : 'folgas'),
      ]),
    );
  }
}
