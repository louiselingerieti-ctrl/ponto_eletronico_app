import 'package:flutter/material.dart';

import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'streak_models.dart';

/// "Como a nota é calculada": a regra do score de assiduidade por extenso e a
/// conta da própria pessoa no mês. Sobe de baixo; com movimento reduzido só
/// aparece. Mesma regra do servidor e do portal (com regra por
/// pontos da companhia, o valor de cada coisa; senão, pesos 40/40/20, tolerância de
/// 5 min, só dias de trabalho da escala até ontem).
Future<void> showScoreRules(BuildContext context, MonthScore month) {
  final reduce = MediaQuery.disableAnimationsOf(context);
  return showModalBottomSheet<void>(
    context: context,
    // Por cima do app todo (inclusive do menu inferior), como no protótipo.
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    backgroundColor: context.cdf.paper,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    sheetAnimationStyle: reduce ? AnimationStyle.noAnimation : const AnimationStyle(duration: Duration(milliseconds: 220), reverseDuration: Duration(milliseconds: 180)),
    builder: (_) => _ScoreRules(month: month),
  );
}

class _ScoreRules extends StatelessWidget {
  const _ScoreRules({required this.month});
  final MonthScore month;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final m = month;
    final parts = m.parts;
    final byPoints = m.rule.points != null;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .88),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
          child: Row(children: [
            const Expanded(child: H2('Como a nota é calculada', size: 18)),
            IconButton(
              key: const ValueKey('score-rules-close'),
              tooltip: 'Fechar',
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(Lucide.x, size: 22, color: c.sub),
              constraints: const BoxConstraints(minWidth: CdfSize.minTouch, minHeight: CdfSize.minTouch),
            ),
          ]),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (byPoints) ...[
                Text('Você começa cada mês com 100 pontos e cada coisa abaixo desconta o valor dela. Contam só os dias de trabalho da sua escala, do dia 1º até ontem.',
                    style: cdfText(14, color: c.sub, height: 1.5)),
                const SizedBox(height: 12),
                for (final e in m.rule.ranked) _Cost(_costLabel(e.key), e.value),
              ] else ...[
              Text('A nota vai de 0 a 100 e soma três partes. Contam só os dias de trabalho da sua escala, do dia 1º até ontem.',
                  style: cdfText(14, color: c.sub, height: 1.5)),
              const SizedBox(height: 12),
              const _Criterion(points: 40, title: 'No horário', text: 'Entrada até 5 minutos depois do horário da escala (CLT art. 58).'),
              const _Criterion(points: 40, title: 'Sem falta', text: 'Dias com ponto batido, entre os dias de trabalho da escala.'),
              const _Criterion(
                  points: 20, title: 'Ponto completo', text:
                      'Dias sem batida esquecida ou errada: saída ou intervalo não batido, ou batida incluída ou corrigida depois por ajuste. Esquecimento justificado pelo RH vale meio dia. Pedido recusado não conta.'),
              if (m.score != null && parts != null)
                _Box(title: 'A sua nota deste mês', children: [
                  _CalcRow('No horário: ${m.onTimeDays} de ${m.presentDays} dias com ponto × 40', scorePart(parts.onTime)),
                  _CalcRow('Sem falta: ${m.presentDays} de ${m.scheduledDays} dias de trabalho × 40', scorePart(parts.presence)),
                  _CalcRow(
                      'Ponto completo: ${m.completeDays}${m.justifiedDays > 0 ? ' + ${m.justifiedDays} justificado${m.justifiedDays == 1 ? '' : 's'} × ½' : ''} de ${m.presentDays} dias com ponto × 20',
                      scorePart(parts.complete)),
                  if (m.manualLoss > 0) _CalcRow('Perdas lançadas pelo RH', '−${pointsText(m.manualLoss)}'),
                  Container(height: 1, color: c.line, margin: const EdgeInsets.symmetric(vertical: 6)),
                  _CalcRow('Nota (arredondada)', '${m.score}', strong: true),
                ]),
              ],
              const _Box(title: 'Não contam (não tiram nem dão pontos)', children: [
                _Bullet('Folga, feriado e dia sem escala'),
                _Bullet('Férias, atestado, licenças e outros afastamentos'),
                _Bullet('Hora extra e banco de horas'),
              ]),
              _Box(title: 'As faixas', children: [
                for (final (tier, range) in [(ScoreTier.great, '90 ou mais'), (ScoreTier.good, 'de 75 a 89'), (ScoreTier.attention, 'abaixo de 75')])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(children: [
                      StatusBadge(tier.label,
                          small: true,
                          tone: tier == ScoreTier.attention ? BadgeTone.pending : BadgeTone.ok,
                          icon: tier == ScoreTier.attention ? Lucide.circleAlert : Lucide.check),
                      const SizedBox(width: 8),
                      Text(range, style: cdfText(13, color: c.sub)),
                    ]),
                  ),
              ]),
              _Box(title: 'Teve um motivo?', children: [
                Text(
                    'Se o atraso ou a batida esquecida ou errada teve motivo (consulta, tablet fora do ar, falha do sistema), o RH pode justificar o dia. O atraso justificado deixa de tirar pontos; a batida esquecida justificada ${byPoints ? 'desconta só metade' : 'vale meio dia'}. '
                    'Horário errado no registro? Peça um ajuste em Solicitações: o ponto precisa estar certo.',
                    style: cdfText(13, color: c.sub, height: 1.5)),
              ]),
              _Box(title: 'Perdas lançadas pelo RH', children: [
                Text(
                    'O RH também pode lançar uma perda de pontos, sempre com o dia, o motivo e uma explicação que você lê em "O que tirou pontos". Elas tiram no máximo ${pointsText(m.rule.manualMax)} pontos por mês.',
                    style: cdfText(13, color: c.sub, height: 1.5)),
              ]),
              const Note('Só você e o RH veem a sua nota. Não há ranking entre colegas.'),
            ]),
          ),
        ),
        Container(height: 1, color: c.line),
        Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.paddingOf(context).bottom),
          child: PrimaryButton('Entendi', top: 12, onPressed: () => Navigator.of(context).pop()),
        ),
      ]),
    );
  }
}

String _costLabel(OccurrenceKind k) => switch (k) {
      OccurrenceKind.absence => 'Falta sem justificativa',
      OccurrenceKind.lateEntry => 'Atraso na entrada',
      OccurrenceKind.missingExit => 'Saída não batida',
      OccurrenceKind.breakMissing => 'Intervalo não batido',
      OccurrenceKind.included => 'Batida incluída ou corrigida por ajuste',
    };

/// Uma linha da regra por pontos: o que é e quanto desconta.
class _Cost extends StatelessWidget {
  const _Cost(this.label, this.points);
  final String label;
  final double points;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
        child: Row(children: [
          Expanded(child: Text(label, style: cdfText(15, weight: 700, color: c.ink))),
          const SizedBox(width: 10),
          Text('−${pointsText(points)}', style: cdfText(15, weight: 800, color: c.ink)),
        ]),
      ),
    );
  }
}

class _Criterion extends StatelessWidget {
  const _Criterion({required this.points, required this.title, required this.text});
  final int points;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 52,
            padding: const EdgeInsets.fromLTRB(0, 9, 0, 7),
            decoration: BoxDecoration(color: c.orangeSoft, borderRadius: BorderRadius.circular(12)),
            child: Column(children: [
              Text('$points', style: cdfText(18, weight: 800, color: c.orangeStrong, height: 1)),
              const SizedBox(height: 3),
              Text('pontos', style: cdfText(10, weight: 700, color: c.orangeStrong)),
            ]),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: cdfText(15, weight: 700, color: c.ink)),
              const SizedBox(height: 2),
              Text(text, style: cdfText(13, color: c.sub, height: 1.45)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: cdfText(13, weight: 800, color: c.ink)),
        const SizedBox(height: 6),
        ...children,
      ]),
    );
  }
}

class _CalcRow extends StatelessWidget {
  const _CalcRow(this.label, this.value, {this.strong = false});
  final String label;
  final String value;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(label, style: cdfText(13, weight: strong ? 800 : 400, color: strong ? c.ink : c.sub, height: 1.4))),
          const SizedBox(width: 10),
          Text(value, style: cdfText(13, weight: strong ? 800 : 700, color: c.ink, height: 1.4)),
        ]),
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Text('•  $text', style: cdfText(13, color: context.cdf.sub, height: 1.45)),
      );
}
