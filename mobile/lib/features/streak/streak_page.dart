import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'score_rules_sheet.dart';
import 'streak_models.dart';

/// O sol do Início: a ofensiva em número. Toque abre "Minha ofensiva".
class SunChip extends StatelessWidget {
  const SunChip({super.key, required this.score, required this.onTap});
  final AttendanceScore score;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final lit = score.lit;
    final days = score.current == 1 ? '1 dia' : '${score.current} dias';
    return Semantics(
      button: true,
      label: 'Ofensiva: $days. Abrir minha ofensiva e minha assiduidade',
      excludeSemantics: true,
      child: Material(
        color: lit ? c.orangeSoft : c.paper,
        shape: StadiumBorder(side: lit ? BorderSide.none : BorderSide(color: c.line)),
        child: InkWell(
          key: const ValueKey('sun-chip'),
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: CdfSize.minTouch, minWidth: CdfSize.minTouch),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(lit ? Lucide.sun : Lucide.sunDim, size: 22, color: lit ? c.orange : c.sub),
                const SizedBox(width: 6),
                Text('${score.current}', style: cdfText(17, weight: 800, color: lit ? c.orangeStrong : c.sub)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Minha ofensiva: o sol, a semana, o recorde, como funciona e a
/// assiduidade do mês. Só a própria pessoa vê; os números vêm do servidor.
class StreakPage extends StatelessWidget {
  const StreakPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final score = s.attendanceScore;
    return Scaffold(
      body: PageBody(onRefresh: s.refresh, children: [
        const PageIntro('Minha ofensiva', 'Só você vê esta tela.'),
        if (score == null)
          const Note('Buscando a sua ofensiva.')
        else ...[
          _Hero(score: score),
          const _HowItWorks(),
          _Month(month: score.month),
          _Occurrences(month: score.month),
          const Note('O RH vê a sua assiduidade no portal. Não há ranking entre colegas.'),
        ],
        TextAction('Voltar', onPressed: () => Navigator.of(context).maybePop()),
      ]),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.score});
  final AttendanceScore score;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final lit = score.lit;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final sun = Icon(lit ? Lucide.sun : Lucide.sunDim, size: 52, color: lit ? c.orange : c.sub);
    return Surface(
      child: Column(children: [
        Semantics(
          label: score.current == 1 ? '1 dia de ofensiva' : '${score.current} dias de ofensiva',
          excludeSemantics: true,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            // Entrada única e curta do sol (sem repetição); nada com movimento reduzido.
            if (reduce)
              sun
            else
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                builder: (_, t, child) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 4 * (1 - t)), child: child)),
                child: sun,
              ),
            const SizedBox(width: 10),
            Text('${score.current}', style: cdfText(56, weight: 800, color: c.ink, height: 1)),
          ]),
        ),
        const SizedBox(height: 12),
        Text(score.title, textAlign: TextAlign.center, style: cdfText(18, weight: 700, color: c.ink)),
        const SizedBox(height: 4),
        Text(score.message, textAlign: TextAlign.center, style: cdfText(13, color: c.sub, height: 1.45)),
        const SizedBox(height: 16),
        Row(children: [for (final d in score.recent) Expanded(child: _DayDot(day: d, today: d.date == score.today))]),
        const SizedBox(height: 12),
        Wrap(spacing: 14, runSpacing: 6, alignment: WrapAlignment.center, children: [
          _Legend(icon: Lucide.sun, text: 'trabalhou', color: c.orange),
          _Legend(icon: Lucide.moon, text: 'folga ou feriado', color: c.sub),
          _Legend(icon: Lucide.pause, text: 'afastado (pausa)', color: c.sub),
        ]),
        const SizedBox(height: 14),
        Text.rich(
          TextSpan(text: 'Seu recorde: ', style: cdfText(13, color: c.sub), children: [
            TextSpan(text: score.best == 1 ? '1 dia' : '${score.best} dias', style: cdfText(13, weight: 700, color: c.ink)),
          ]),
        ),
      ]),
    );
  }
}

class _DayDot extends StatelessWidget {
  const _DayDot({required this.day, required this.today});
  final StreakDay day;
  final bool today;

  static String _say(StreakDayState s) => switch (s) {
        StreakDayState.lit => 'trabalhou',
        StreakDayState.missed => 'falta',
        StreakDayState.pending => 'hoje, ainda sem ponto',
        StreakDayState.paused => 'afastado',
        StreakDayState.rest => 'folga ou feriado',
      };

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final (IconData? icon, Color border, Color fill, Color fg) = switch (day.state) {
      StreakDayState.lit => (Lucide.sun, c.orange, c.orangeSoft, c.orange),
      StreakDayState.missed => (null, c.sub, c.bg, c.sub),
      StreakDayState.pending => (Lucide.sunDim, c.orange, c.bg, c.sub),
      StreakDayState.paused => (Lucide.pause, c.line, c.bg, c.sub),
      StreakDayState.rest => (Lucide.moon, c.line, c.bg, c.sub),
    };
    final date = '${day.date.substring(8, 10)}/${day.date.substring(5, 7)}';
    return Semantics(
      label: '${today ? 'Hoje' : date}: ${_say(day.state)}',
      excludeSemantics: true,
      child: Column(children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(color: fill, shape: BoxShape.circle, border: Border.all(color: border, width: 1.5)),
          child: icon == null ? null : Icon(icon, size: 17, color: fg),
        ),
        const SizedBox(height: 4),
        Text(day.weekdayLetter, style: cdfText(11, weight: 700, color: today ? c.ink : c.sub)),
      ]),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.icon, required this.text, required this.color});
  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 5),
        Text(text, style: cdfText(12, color: context.cdf.sub)),
      ]);
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Surface(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const H2('Como funciona'),
        const SizedBox(height: 6),
        Text.rich(
          TextSpan(style: cdfText(13, color: c.sub, height: 1.5), children: [
            const TextSpan(text: 'Cada dia de trabalho com ponto batido acende um sol. '),
            TextSpan(text: 'Só a falta apaga a ofensiva.', style: cdfText(13, weight: 700, color: c.ink, height: 1.5)),
            const TextSpan(
                text: ' Folga, feriado, férias, atestado e licenças pausam: a ofensiva fica guardada. Atraso não apaga, mas aparece na sua assiduidade.'),
          ]),
        ),
      ]),
    );
  }
}

class _Month extends StatelessWidget {
  const _Month({required this.month});
  final MonthScore month;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final score = month.score;
    final parts = month.parts;
    final tier = month.tier;
    return Surface(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (score == null || parts == null) ...[
          // Sem nota ainda: o "?" fica ao lado do título.
          Row(children: [
            Expanded(child: H2('Minha assiduidade · ${monthName(month.from)}')),
            _ScoreHelpButton(month: month),
          ]),
          const Muted('Ainda não há dias de trabalho contados neste mês. A conta vai até ontem.', top: 4),
        ] else ...[
          H2('Minha assiduidade · ${monthName(month.from)}'),
          Muted('Até ontem · ${month.scheduledDays == 1 ? '1 dia de trabalho' : '${month.scheduledDays} dias de trabalho'}', top: 4),
          const SizedBox(height: 12),
          Row(children: [
            Text('$score', style: cdfText(40, weight: 800, color: c.ink, height: 1)),
            const SizedBox(width: 12),
            if (tier != null)
              Flexible(
                child: StatusBadge(tier.label,
                    tone: tier == ScoreTier.attention ? BadgeTone.pending : BadgeTone.ok, icon: tier == ScoreTier.attention ? Lucide.circleAlert : Lucide.check),
              ),
            const Spacer(),
            _ScoreHelpButton(month: month),
          ]),
          const SizedBox(height: 8),
          if (month.rule.points != null)
            const Muted('Você começa cada mês com 100 pontos. Cada item de "O que tirou pontos" desconta o valor dele.', top: 4)
          else ...[
          _Part(label: 'No horário', value: parts.onTime, max: 40, hint: '${month.onTimeDays} de ${month.presentDays} entradas dentro da tolerância de 5 min'),
          _Part(label: 'Sem falta', value: parts.presence, max: 40, hint: month.absences == 0 ? 'Nenhuma falta' : (month.absences == 1 ? '1 falta' : '${month.absences} faltas')),
          _Part(
              label: 'Ponto completo',
              value: parts.complete,
              max: 20,
              hint: month.completeDays == month.presentDays ? 'Todas as batidas no dia' : '${month.presentDays - month.completeDays} com batida esquecida ou corrigida'),
          ],
          if (month.manualLoss > 0) _ManualLoss(month.manualLoss),
          if (month.achievements.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final a in month.achievements) StatusBadge(a, tone: BadgeTone.ok, small: true, icon: Lucide.award),
            ]),
          ],
        ],
      ]),
    );
  }
}

/// "?" ao lado da nota: abre "Como a nota é calculada". Até a pessoa abrir uma
/// vez, pisca de leve duas vezes ao entrar na tela (nada com movimento reduzido).
class _ScoreHelpButton extends StatefulWidget {
  const _ScoreHelpButton({required this.month});
  final MonthScore month;

  @override
  State<_ScoreHelpButton> createState() => _ScoreHelpButtonState();
}

class _ScoreHelpButtonState extends State<_ScoreHelpButton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 600));
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (AppScope.of(context).scoreHelpSeen || MediaQuery.disableAnimationsOf(context)) return;
    // Duas idas e voltas e para (sem repetição infinita).
    _pulse.repeat(reverse: true, count: 2);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  /// Toque duplo não abre a folha duas vezes.
  bool _opening = false;

  Future<void> _open() async {
    if (_opening) return;
    _opening = true;
    _pulse.stop();
    _pulse.value = 0;
    final s = AppScope.of(context);
    try {
      await showScoreRules(context, widget.month);
    } finally {
      _opening = false;
    }
    await s.markScoreHelpSeen();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (_, _) {
        final t = Curves.easeInOut.transform(_pulse.value);
        return IconButton(
          key: const ValueKey('score-help'),
          tooltip: 'Como a nota é calculada',
          onPressed: _open,
          style: IconButton.styleFrom(backgroundColor: Color.lerp(Colors.transparent, c.orangeSoft, t)),
          constraints: const BoxConstraints(minWidth: CdfSize.minTouch, minHeight: CdfSize.minTouch),
          icon: Icon(Lucide.circleHelp, size: 22, color: Color.lerp(c.sub, c.orangeStrong, t)),
        );
      },
    );
  }
}

class _Part extends StatelessWidget {
  const _Part({required this.label, required this.value, required this.max, required this.hint});
  final String label;
  final double value;
  final int max;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(label, style: cdfText(14, weight: 700, color: c.ink))),
            Text('${scorePart(value)} de $max', style: cdfText(14, weight: 800, color: c.ink)),
          ]),
          const SizedBox(height: 2),
          Text(hint, style: cdfText(12, color: c.sub, height: 1.4)),
        ]),
      ),
    );
  }
}

/// Total tirado pelas perdas lançadas pelo RH.
class _ManualLoss extends StatelessWidget {
  const _ManualLoss(this.points);
  final double points;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return MergeSemantics(
      child: Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
        child: Row(children: [
          Expanded(child: Text('Perdas lançadas pelo RH', style: cdfText(14, weight: 700, color: c.ink))),
          Text('−${pointsText(points)}', style: cdfText(14, weight: 800, color: c.ink)),
        ]),
      ),
    );
  }
}

class _Occurrences extends StatelessWidget {
  const _Occurrences({required this.month});
  final MonthScore month;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final items = month.occurrences;
    return Surface(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const H2('O que tirou pontos'),
        if (items.isEmpty && month.deductions.isEmpty)
          const Muted('Nada tirou pontos neste mês.', top: 4)
        else ...[
          for (final o in items)
            MergeSemantics(
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
                child: Row(children: [
                  SizedBox(width: 50, child: Text(o.shortDate, style: cdfText(14, weight: 800, color: c.ink))),
                  Expanded(
                    child: Text(o.label,
                        style: cdfText(14,
                            color: o.excused ? c.sub : c.ink, decoration: o.excused ? TextDecoration.lineThrough : null)),
                  ),
                  if (o.excused) const StatusBadge('Justificado pelo RH', tone: BadgeTone.ok, small: true, alignment: Alignment.centerRight),
                  if ((o.points ?? 0) > 0) ...[
                    const SizedBox(width: 8),
                    Text('−${pointsText(o.points!)}', style: cdfText(14, weight: 800, color: c.ink)),
                  ],
                ]),
              ),
            ),
          for (final d in month.deductions)
            MergeSemantics(
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 50, child: Text(d.shortDate, style: cdfText(14, weight: 800, color: c.ink))),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(d.name, style: cdfText(14, color: c.ink)),
                      const SizedBox(height: 2),
                      Text('“${d.note}” · lançado pelo RH', style: cdfText(12, color: c.sub, height: 1.4)),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  Text('−${pointsText(d.points)}', style: cdfText(14, weight: 800, color: c.ink)),
                ]),
              ),
            ),
        ],
        const Muted('Algo errado? Peça um ajuste em Solicitações. Afastamentos (atestado, férias) não contam e não aparecem aqui.', top: 10),
      ]),
    );
  }
}
