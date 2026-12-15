import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_services.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'management_models.dart';
import 'management_widgets.dart';
import 'overtime_models.dart';

/// Hora a mais esperando decisão (aba de Pedidos). Aprovar leva tudo o que
/// está pendente no dia; dá para aprovar só uma parte e para desfazer.
class OvertimeQueueView extends StatefulWidget {
  const OvertimeQueueView({super.key});

  @override
  State<OvertimeQueueView> createState() => _OvertimeQueueViewState();
}

class _OvertimeQueueViewState extends State<OvertimeQueueView> {
  static const _step = 30;
  int _shown = _step;

  @override
  Widget build(BuildContext context) {
    final m = AppScope.of(context).management!;
    final items = m.overtime;
    final error = m.overtimeError ?? m.error;
    if (!m.overtimeLoaded) {
      return error != null ? ManagementProblem(message: error.message, onRetry: m.load) : const ManagementLoading('Buscando a hora a mais.');
    }
    if (items.isEmpty) return const NothingToDecide('Quando alguém trabalhar além do previsto, o dia aparece aqui depois de encerrado.');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (items.any((i) => !i.viewerCanDecide))
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Muted('Você pode ver a lista, mas só o RH e a administração aprovam ou recusam hora a mais.'),
          ),
        for (final i in items.take(_shown)) OvertimeCard(key: ValueKey('overtime-${i.key}'), item: i),
        if (items.length > _shown)
          SecondaryButton('Mostrar mais (${items.length - _shown})', top: 0, onPressed: () => setState(() => _shown += _step)),
      ],
    );
  }
}

class OvertimeCard extends StatefulWidget {
  const OvertimeCard({super.key, required this.item});
  final OvertimeItem item;

  @override
  State<OvertimeCard> createState() => _OvertimeCardState();
}

class _OvertimeCardState extends State<OvertimeCard> {
  bool _busy = false;
  String? _problem;

  OvertimeItem get o => widget.item;

  Future<void> _decide({required bool approve, int? minutes, String? reason}) async {
    if (_busy) return;
    final m = AppScope.of(context).management!;
    // O cartão sai da lista ao decidir: o aviso usa o mensageiro guardado.
    final messenger = ScaffoldMessenger.of(context);
    void say(String text, [SnackBarAction? action]) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), action: action, persist: false));
    final item = o;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await m.decideOvertime(item, approve: approve, minutes: minutes, reason: reason);
      final total = minutes ?? item.pendingMin;
      say(
        approve ? 'Hora a mais de ${item.personName} aprovada: ${minutesText(total)}.' : 'Hora a mais de ${item.personName} recusada.',
        // Desfazer apaga a decisão do dia inteiro: só quando esta é a única.
        item.decidedBefore
            ? null
            : SnackBarAction(
                label: 'Desfazer',
                onPressed: () async {
                  try {
                    await m.undoOvertime(item);
                    say('Decisão desfeita: o dia voltou à lista.');
                  } on ManagementException catch (e) {
                    say(e.failure.message);
                  }
                },
              ),
      );
    } on ManagementException catch (e) {
      // Se a fila foi atualizada e o cartão saiu, o motivo não some com ele.
      if (mounted) {
        setState(() => _problem = e.failure.message);
      } else {
        say(e.failure.message);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reject() async {
    final reason = await DecisionSheet.show<String>(context, RejectOvertimeSheet(item: o));
    if (reason != null && mounted) await _decide(approve: false, reason: reason);
  }

  Future<void> _approvePart() async {
    final minutes = await DecisionSheet.show<int>(context, ApprovePartSheet(item: o));
    // O total vai sem minutos: o servidor usa o saldo apurado na hora.
    if (minutes != null && mounted) await _decide(approve: true, minutes: minutes == o.pendingMin ? null : minutes);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Surface(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(o.personName, style: cdfText(15, weight: 700, color: c.ink)),
              ),
              const SizedBox(width: 12),
              Text('+${minutesText(o.pendingMin)}', style: cdfText(17, weight: 750, color: c.ink)),
            ],
          ),
          const SizedBox(height: 2),
          Text(longDate(o.date), style: cdfText(12, color: c.sub)),
          const SizedBox(height: 8),
          Text(o.explain, style: cdfText(13, color: c.ink, height: 1.45)),
          if (o.earlier case final t?) Muted(t, top: 4),
          if (o.expiryNotice case final t?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(t, style: cdfText(12, weight: 600, color: c.warn, height: 1.4)),
            ),
          if (_problem case final p?) ProblemNotice(p),
          if (o.canDecide) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: DecisionButton('Recusar', key: ValueKey('reject-${o.key}'), tone: DecisionTone.rejectQuiet, onPressed: _busy ? null : _reject),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DecisionButton(
                    _busy ? 'Enviando…' : 'Aprovar',
                    key: ValueKey('approve-${o.key}'),
                    tone: DecisionTone.approve,
                    onPressed: _busy ? null : () => _decide(approve: true),
                  ),
                ),
              ],
            ),
            if (o.pendingMin > 1) TextAction('Aprovar só uma parte', onPressed: _busy ? null : _approvePart),
          ] else if (o.viewerCanDecide)
            const Muted('É a sua própria hora: outra pessoa do RH decide.', top: 8),
        ],
      ),
    );
  }
}

/// Recusar hora a mais: o motivo é opcional, como no portal. Devolve o texto
/// ('' = sem motivo) ou null se a pessoa voltou.
class RejectOvertimeSheet extends StatefulWidget {
  const RejectOvertimeSheet({super.key, required this.item});
  final OvertimeItem item;

  @override
  State<RejectOvertimeSheet> createState() => _RejectOvertimeSheetState();
}

class _RejectOvertimeSheetState extends State<RejectOvertimeSheet> {
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DecisionSheet(
    title: 'Recusar a hora a mais',
    subtitle: '${minutesText(widget.item.pendingMin)} de ${widget.item.personName} ficam fora do banco de horas, no histórico.',
    children: [
      TextField(
        key: const ValueKey('overtime-reason'),
        controller: _reason,
        minLines: 2,
        maxLines: 4,
        maxLength: 500,
        style: cdfText(16, color: context.cdf.ink),
        decoration: cdfInput(context, hint: 'Motivo (opcional)'),
      ),
      Row(
        children: [
          Expanded(
            child: DecisionButton('Voltar', tone: DecisionTone.plain, onPressed: () => Navigator.of(context).pop()),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: DecisionButton(
              'Recusar',
              key: const ValueKey('overtime-reject-confirm'),
              tone: DecisionTone.reject,
              onPressed: () => Navigator.of(context).pop(_reason.text.trim()),
            ),
          ),
        ],
      ),
    ],
  );
}

/// Quanto aprovar, em horas e minutos. O resto fica recusado.
class ApprovePartSheet extends StatefulWidget {
  const ApprovePartSheet({super.key, required this.item});
  final OvertimeItem item;

  @override
  State<ApprovePartSheet> createState() => _ApprovePartSheetState();
}

class _ApprovePartSheetState extends State<ApprovePartSheet> {
  final _hours = TextEditingController();
  final _minutes = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _hours.dispose();
    _minutes.dispose();
    super.dispose();
  }

  int get _total => (int.tryParse(_hours.text) ?? 0) * 60 + (int.tryParse(_minutes.text) ?? 0);

  void _submit() {
    final max = widget.item.pendingMin;
    final total = _total;
    if (total < 1 || total > max) {
      setState(() => _error = 'Informe um tempo entre 1 min e ${minutesText(max)}.');
      return;
    }
    Navigator.of(context).pop(total);
  }

  Widget _field(String key, TextEditingController controller, String label, int digits) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(child: Text(label, style: cdfText(13, color: context.cdf.ink))),
        const SizedBox(height: 6),
        Semantics(
          label: label,
          child: TextField(
            key: ValueKey(key),
            controller: controller,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(digits)],
            textAlign: TextAlign.center,
            style: cdfText(20, weight: 700, color: context.cdf.ink),
            decoration: cdfInput(context, hint: '0'),
            onChanged: (_) => setState(() => _error = null),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final max = widget.item.pendingMin;
    final rest = max - _total;
    return DecisionSheet(
      title: 'Aprovar só uma parte',
      subtitle: '${widget.item.personName} tem ${minutesText(max)} pendentes em ${longDate(widget.item.date).toLowerCase()}.',
      children: [
        Row(children: [_field('part-hours', _hours, 'Horas', 2), const SizedBox(width: 12), _field('part-minutes', _minutes, 'Minutos', 3)]),
        if (_error case final e?)
          ProblemNotice(e)
        else if (_total > 0 && rest > 0)
          Muted('Aprova ${minutesText(_total)}. Os outros ${minutesText(rest)} ficam recusados.', top: 10)
        else
          const Muted('O que não for aprovado fica recusado, no histórico.', top: 10),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: DecisionButton('Voltar', tone: DecisionTone.plain, onPressed: () => Navigator.of(context).pop()),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DecisionButton('Aprovar', key: const ValueKey('part-confirm'), tone: DecisionTone.approve, onPressed: _submit),
            ),
          ],
        ),
      ],
    );
  }
}
