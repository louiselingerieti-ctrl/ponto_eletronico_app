import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/format/dates_pt.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../punch/punch_controller.dart';
import '../punch/punch_models.dart';
import 'month_schedule_page.dart';

/// "Sexta-feira, 18 de dezembro"
String dayName(String date) => DatesPt.longDay(DateTime.parse(date));

/// Cartão do Início: os próximos três dias do vínculo escolhido (já vêm com o
/// ponto de hoje) e o caminho para o mês. Sem escala nenhuma, não aparece.
class NextDaysCard extends StatelessWidget {
  const NextDaysCard({super.key, required this.controller});
  final PunchController controller;

  @override
  Widget build(BuildContext context) {
    final chosen = AppScope.of(context).link?.employmentLinkId;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final links = controller.attendance?.links ?? const <LinkAttendance>[];
        final link = links.where((l) => l.employmentLinkId == chosen).firstOrNull ?? links.firstOrNull;
        final days = link?.days.skip(1).take(3).toList() ?? const <DayPlan>[];
        if (days.every((d) => d.kind == DayKind.unassigned || d.kind == DayKind.outside)) return const SizedBox.shrink();
        final c = context.cdf;
        return Surface(
          key: const ValueKey('next-days'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const H2('Próximos dias', size: 21),
            if (links.length > 1) Muted(link!.companyName, top: 3),
            const SizedBox(height: 8),
            for (final (i, d) in days.indexed) _row(c, d, i),
            const SizedBox(height: 4),
            SecondaryButton('Ver minha escala do mês',
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MonthSchedulePage()))),
          ]),
        );
      },
    );
  }

  Widget _row(CdfColors c, DayPlan d, int i) {
    final free = d.notExpected || d.kind == DayKind.off;
    final date = DateTime.parse(d.date);
    final name = DatesPt.longDay(date).split(',').first.replaceAll('-feira', '');
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: i == 0 ? null : BoxDecoration(border: Border(top: BorderSide(color: c.line))),
      child: MergeSemantics(
        child: Row(children: [
          Expanded(child: Text(i == 0 ? 'Amanhã' : '$name, ${date.day}', style: cdfText(15, weight: 600, color: c.ink))),
          const SizedBox(width: 12),
          Flexible(
            child: Text(nextDayText(d), textAlign: TextAlign.end, style: cdfText(15, weight: 800, color: free ? c.success : c.ink)),
          ),
        ]),
      ),
    );
  }
}

/// Férias, feriado e folga do banco: a pessoa não é esperada.
String nextDayText(DayPlan d) {
  if (d.notExpected) return d.freeReason ?? 'Folga';
  return switch (d.kind) {
    DayKind.work => '${d.agreedStart} às ${d.agreedEnd}',
    DayKind.unassigned || DayKind.outside => 'Sem escala',
    _ => d.summary,
  };
}
