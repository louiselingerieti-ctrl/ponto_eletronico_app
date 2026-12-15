import 'package:flutter/material.dart';

import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';

enum DecisionTone { approve, reject, rejectQuiet, plain }

/// Botão de decisão da Gestão (aprovar, recusar, voltar), feito para ficar
/// lado a lado com outro.
class DecisionButton extends StatelessWidget {
  const DecisionButton(this.label, {super.key, required this.tone, required this.onPressed});
  final String label;
  final DecisionTone tone;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final (bg, fg, line) = switch (tone) {
      DecisionTone.approve => (c.orange, c.onOrange, false),
      DecisionTone.reject => (c.danger, c.paper, false),
      DecisionTone.rejectQuiet => (c.paper, c.danger, true),
      DecisionTone.plain => (c.paper, c.ink, true),
    };
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        disabledBackgroundColor: bg.withValues(alpha: .5),
        disabledForegroundColor: fg.withValues(alpha: .5),
        side: line ? BorderSide(color: c.line) : null,
        minimumSize: const Size.fromHeight(CdfSize.minTouch),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CdfSize.radiusButton)),
        textStyle: cdfText(14, weight: 650),
      ),
      child: Text(label, textAlign: TextAlign.center),
    );
  }
}

/// Aviso de problema, lido em voz alta pelo leitor de tela.
class ProblemNotice extends StatelessWidget {
  const ProblemNotice(this.message, {super.key, this.top = 8});
  final String message;
  final double top;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: top),
    child: Semantics(
      liveRegion: true,
      child: StatusBadge(message, tone: BadgeTone.pending, icon: Lucide.circleAlert),
    ),
  );
}

class ManagementLoading extends StatelessWidget {
  const ManagementLoading(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(
      children: [
        SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5, color: context.cdf.orange)),
        Muted(text, top: 12),
      ],
    ),
  );
}

class ManagementProblem extends StatelessWidget {
  const ManagementProblem({super.key, required this.message, required this.onRetry});
  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ProblemNotice(message, top: 0),
      SecondaryButton('Tentar de novo', onPressed: onRetry),
    ],
  );
}

/// "Nada para decidir".
class NothingToDecide extends StatelessWidget {
  const NothingToDecide(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Surface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Lucide.circleCheck, color: context.cdf.success),
        const SizedBox(height: 8),
        const H2('Nada para decidir'),
        Muted(text, top: 4),
      ],
    ),
  );
}

/// Moldura das folhas que sobem de baixo (recusar, aprovar uma parte).
class DecisionSheet extends StatelessWidget {
  const DecisionSheet({super.key, required this.title, required this.subtitle, required this.children});
  final String title;
  final String subtitle;
  final List<Widget> children;

  static Future<T?> show<T>(BuildContext context, Widget sheet) => showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.cdf.paper,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    builder: (_) => sheet,
  );

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: context.cdf.line, borderRadius: BorderRadius.circular(4)),
            ),
          ),
          const SizedBox(height: 12),
          H2(title, size: 18),
          Muted(subtitle, top: 4),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    ),
  );
}

/// "Sex · 11/12"
String weekdayDate(String workDate) => '${_weekday(workDate).substring(0, 3)} · ${_dayMonth(workDate)}';

/// "Sexta, 11/12"
String longDate(String workDate) => '${_weekday(workDate)}, ${_dayMonth(workDate)}';

String _dayMonth(String d) => '${d.substring(8, 10)}/${d.substring(5, 7)}';
String _weekday(String d) =>
    const ['Segunda', 'Terça', 'Quarta', 'Quinta', 'Sexta', 'Sábado', 'Domingo'][DateTime.parse('${d}T12:00:00Z').weekday - 1];
