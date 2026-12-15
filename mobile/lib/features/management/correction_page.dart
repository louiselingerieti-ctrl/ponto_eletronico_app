import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/layout/cdf_layout.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../profile/profile_page.dart' show openPortalPage;
import '../records/history_model.dart' show clockSp;
import 'correction_model.dart';
import 'management_models.dart';
import 'management_widgets.dart';

/// Recusar e corrigir: o pedido é recusado e o horário certo passa a valer,
/// numa operação só. Mostra o dia como vai ficar. Devolve true ao aplicar.
class CorrectionPage extends StatefulWidget {
  const CorrectionPage({super.key, required this.adjustment, this.arrival});
  final ManagedAdjustment adjustment;

  /// Primeira chegada ao local pelo celular no dia, se houver.
  final ManagedPresenceEvent? arrival;

  @override
  State<CorrectionPage> createState() => _CorrectionPageState();
}

class _CorrectionPageState extends State<CorrectionPage> {
  CorrectionDraft? _draft;
  ManagementFailure? _loadError;
  bool _started = false;
  final _note = TextEditingController();
  String? _timesError;
  String? _noteError;
  String? _problem;
  bool _saving = false;

  ManagedAdjustment get a => widget.adjustment;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _loadError = null;
    try {
      final d = await AppScope.of(context).management!.correction(a);
      if (mounted) setState(() => _draft = d);
    } on ManagementException catch (e) {
      if (mounted) setState(() => _loadError = e.failure);
    }
  }

  void _change(VoidCallback f) => setState(() {
    f();
    _timesError = null;
  });

  Future<String?> _pick(String? current) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: current == null
          ? const TimeOfDay(hour: 12, minute: 0)
          : TimeOfDay(hour: int.parse(current.substring(0, 2)), minute: int.parse(current.substring(3, 5))),
      helpText: 'Horário da batida',
      cancelText: 'Cancelar',
      confirmText: 'OK',
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (picked == null) return null;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(picked.hour)}:${two(picked.minute)}';
  }

  Future<void> _edit(CorrectionRow r) async {
    final t = await _pick(r.time);
    if (t != null && mounted) _change(() => r.time = t);
  }

  Future<void> _add() async {
    final t = await _pick(null);
    if (t != null && mounted) _change(() => _draft!.rows.add(CorrectionRow(time: t)));
  }

  Future<void> _submit() async {
    final d = _draft;
    if (_saving || d == null) return;
    final s = AppScope.of(context);
    final note = _note.text.trim();
    setState(() {
      _problem = null;
      _timesError = d.problem(s.punch?.nowUtc() ?? DateTime.now().toUtc());
      _noteError = note.length < 5 ? 'Explique em pelo menos 5 caracteres.' : null;
    });
    if (_timesError != null || _noteError != null) return;
    setState(() => _saving = true);
    try {
      await s.management!.rejectAndCorrect(a, note: note, items: d.items);
      if (mounted) Navigator.of(context).pop(true);
    } on ManagementException catch (e) {
      if (mounted) setState(() => _problem = e.failure.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final d = _draft;
    return Scaffold(
      backgroundColor: c.bg,
      body: Column(
        children: [
          Expanded(
            child: PageBody(
              children: [
                PageIntro('Corrigir o horário', '${a.personName} · ${longDate(a.workDate)}'),
                _asked(),
                const H2('Como o dia vai ficar'),
                const Muted('Toque num horário para mudar. As batidas originais continuam guardadas.', top: 4),
                const SizedBox(height: 10),
                if (_loadError case final e?)
                  ManagementProblem(message: e.message, onRetry: _load)
                else if (d == null)
                  const ManagementLoading('Buscando as batidas do dia.')
                else
                  ..._form(d),
              ],
            ),
          ),
          _footer(ready: d != null),
        ],
      ),
    );
  }

  Widget _asked() {
    final c = context.cdf;
    final arrival = widget.arrival;
    return Surface(
      margin: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('O que foi pedido', style: cdfText(12, color: c.sub)),
          const SizedBox(height: 2),
          for (final line in a.describe) Text(line, style: cdfText(14, weight: 700, color: c.ink, height: 1.45)),
          const SizedBox(height: 4),
          Text('“${a.reason}”', style: cdfText(13, color: c.sub, height: 1.45)),
          if (arrival != null) ...[
            const SizedBox(height: 8),
            Text('O celular chegou à ${arrival.areaName} às ${clockSp(arrival.at)}', style: cdfText(13, weight: 700, color: c.warn, height: 1.4)),
          ],
        ],
      ),
    );
  }

  List<Widget> _form(CorrectionDraft d) {
    final c = context.cdf;
    return [
      Surface(
        margin: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (d.rows.isEmpty) Text('Nenhuma batida neste dia.', style: cdfText(13, color: c.sub)),
            for (final (i, (r, label)) in d.ordered.indexed) ...[if (i > 0) Divider(height: 1, color: c.line), _row(i, r, label)],
          ],
        ),
      ),
      SecondaryButton('Incluir outra batida', top: 12, onPressed: _saving ? null : _add),
      if (_timesError case final e?)
        ProblemNotice(e)
      else if (d.unpaired)
        const Muted('Falta uma batida para fechar o dia: sem o par, ele fica sem saldo.', top: 8),
      FieldLabel('Motivo (${a.personName.split(' ').first} vai ver)'),
      TextField(
        key: const ValueKey('correction-note'),
        controller: _note,
        minLines: 2,
        maxLines: 5,
        maxLength: 1000,
        enabled: !_saving,
        style: cdfText(16, color: c.ink),
        decoration: cdfInput(context, hint: 'Por que o horário pedido não está certo').copyWith(errorText: _noteError),
        onChanged: (_) {
          if (_noteError != null) setState(() => _noteError = null);
        },
      ),
      if (_problem case final p?) ProblemNotice(p),
      // Batida nova depois da meia-noite (jornada noturna) é só no portal.
      TextAction('Faltou uma batida depois da meia-noite? Corrija no portal', onPressed: _saving ? null : () => openPortalPage(context, '/solicitacoes?pedido=${a.id}')),
    ];
  }

  Widget _footer({required bool ready}) => Container(
    color: context.cdf.paper,
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: ContentWidth(
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: DecisionButton('Voltar', tone: DecisionTone.plain, onPressed: _saving ? null : () => Navigator.of(context).maybePop()),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: DecisionButton(
                  _saving ? 'Enviando…' : 'Recusar e corrigir',
                  key: const ValueKey('correction-submit'),
                  tone: DecisionTone.approve,
                  onPressed: _saving || !ready ? null : _submit,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  static String _detail(CorrectionRow r) {
    String day(bool next) => next ? ' (dia seguinte)' : '';
    if (r.removed) return 'Não vai contar';
    if (r.isNew) return 'Batida incluída${day(r.nextDay)}';
    if (r.changed) return 'Antes: ${r.original}${day(r.originalNextDay)}';
    return r.nextDay ? 'Dia seguinte' : '';
  }

  Widget _row(int index, CorrectionRow r, String? label) {
    final c = context.cdf;
    final detail = _detail(r);
    final highlight = r.isNew || r.changed;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label ?? 'Desconsiderada', style: cdfText(14, weight: 600, color: r.removed ? c.sub : c.ink)),
                if (detail.isNotEmpty) Text(detail, style: cdfText(12, color: c.sub, height: 1.35)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (r.removed)
            Text(r.time, style: cdfText(15, color: c.sub, decoration: TextDecoration.lineThrough))
          else
            Semantics(
              button: true,
              label: '${label ?? 'Batida'} às ${r.time}. Mudar o horário',
              excludeSemantics: true,
              child: InkWell(
                key: ValueKey('correction-time-$index'),
                borderRadius: BorderRadius.circular(CdfSize.radiusField),
                onTap: _saving ? null : () => _edit(r),
                child: Container(
                  width: 76,
                  height: CdfSize.minTouch,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(CdfSize.radiusField),
                    border: Border.all(color: highlight ? c.orange : c.line, width: highlight ? 2 : 1),
                  ),
                  child: Text(r.time, style: cdfText(15, weight: 700, color: c.ink)),
                ),
              ),
            ),
          const SizedBox(width: 4),
          TextButton(
            key: ValueKey('correction-toggle-$index'),
            onPressed: _saving
                ? null
                : () => _change(() {
                    if (r.isNew) {
                      _draft!.rows.remove(r);
                    } else {
                      r.removed = !r.removed;
                    }
                  }),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(CdfSize.minTouch, CdfSize.minTouch),
            ),
            child: Text(r.removed ? 'Manter' : 'Tirar', style: cdfText(13, weight: 600, color: r.removed ? c.ink : c.danger)),
          ),
        ],
      ),
    );
  }
}
