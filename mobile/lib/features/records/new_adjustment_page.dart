import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../presence/presence_models.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'adjustment_model.dart';
import 'history_model.dart';
import 'records_models.dart';

/// O próprio colaborador pede a correção de um dia (como o "Pedir correção do
/// ponto" do portal): marca as batidas a desconsiderar e inclui as que
/// esqueceu, com o motivo. Quem decide é o RH ou a gestão; os registros
/// originais nunca mudam. Devolve true ao enviar.
class NewAdjustmentPage extends StatefulWidget {
  const NewAdjustmentPage({super.key, required this.employmentLinkId, this.workDate, this.hint, this.time});
  final String employmentLinkId;

  /// Dia já escolhido (vindo do aviso de batida esquecida no histórico).
  final String? workDate;

  /// O que faltou nesse dia, para a dica (só enquanto o dia é [workDate]).
  final String? hint;

  /// Hora (HH:MM) em que a pessoa começou um ponto e não terminou: já entra
  /// como batida a incluir. O RH vê a tentativa ao decidir.
  final String? time;

  @override
  State<NewAdjustmentPage> createState() => _NewAdjustmentPageState();
}

class _IncludeField {
  _IncludeField(this.key);
  final int key;
  final controller = TextEditingController();
  bool nextDay = false;
}

class _NewAdjustmentPageState extends State<NewAdjustmentPage> {
  String? _today;
  String? _workDate;
  List<OwnPunch>? _dayPunches;
  Set<String> _alreadyDisregarded = const {};
  RecordsFailure? _dayError;

  /// Primeira chegada ao local anotada pelo celular no dia (null = nenhuma).
  PresenceEvent? _arrival;
  final _disregard = <String>{};
  final _include = <_IncludeField>[];
  int _nextKey = 0;
  final _reason = TextEditingController();
  String? _timesError;
  String? _reasonError;
  String? _problem;
  bool _saving = false;

  AppServices get _s => AppScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_today != null) return;
    final today = _s.punch?.attendance?.today;
    if (today == null) return;
    _today = today;
    _workDate = widget.workDate ?? today;
    if (widget.time case final t?) _include.add(_IncludeField(_nextKey++)..controller.text = t);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDay());
  }

  @override
  void dispose() {
    _reason.dispose();
    for (final i in _include) {
      i.controller.dispose();
    }
    super.dispose();
  }

  /// As batidas do dia de trabalho (buscadas de D a D+1, por causa da
  /// jornada noturna), com o que já foi desconsiderado por pedido aprovado.
  Future<void> _loadDay() async {
    final day = _workDate;
    if (day == null) return;
    setState(() {
      _dayPunches = null;
      _dayError = null;
      _arrival = null;
    });
    unawaited(_loadArrival(day));
    try {
      final r = await _s.callRecords((g, t) => Future.wait<Object>([
            g.punches(t, widget.employmentLinkId, from: day, to: addDays(day, 1)),
            g.effects(t, widget.employmentLinkId, from: day, to: addDays(day, 1)),
          ]));
      if (!mounted || day != _workDate) return;
      final punches = r[0] as List<OwnPunch>;
      final effects = r[1] as AttendanceEffects;
      setState(() {
        _dayPunches = [for (final p in punches) if (p.workDate == day && p.confirmed) p]..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
        _alreadyDisregarded = {for (final d in effects.disregarded) d.punchId};
      });
    } on RecordsException catch (e) {
      if (mounted) setState(() => _dayError = e.failure);
    }
  }

  /// A primeira chegada ao local do dia (se a pessoa ligou a chegada ao
  /// local): sugere esse horário para a entrada esquecida.
  Future<void> _loadArrival(String day) async {
    final p = _s.presence;
    if (p == null) return;
    final arrival = firstArrival(await p.eventsOf(day), day);
    if (!mounted || day != _workDate) return;
    setState(() => _arrival = arrival);
  }

  void _useArrival(String time) {
    if (_include.any((i) => i.controller.text == time)) return;
    setState(() {
      _include.add(_IncludeField(_nextKey++)..controller.text = time);
      _timesError = null;
    });
  }

  Future<void> _pickDay() async {
    final today = _today;
    if (today == null) return;
    DateTime parse(String d) => DateTime(int.parse(d.substring(0, 4)), int.parse(d.substring(5, 7)), int.parse(d.substring(8, 10)));
    final last = parse(today);
    final picked = await showDatePicker(
      context: context,
      initialDate: parse(_workDate ?? today),
      firstDate: last.subtract(const Duration(days: 365)),
      lastDate: last,
      helpText: 'Dia a corrigir',
    );
    if (picked == null || !mounted) return;
    String two(int v) => v.toString().padLeft(2, '0');
    final day = '${picked.year}-${two(picked.month)}-${two(picked.day)}';
    if (day == _workDate) return;
    setState(() {
      _workDate = day;
      _disregard.clear();
      for (final i in _include) {
        i.controller.dispose();
      }
      _include.clear();
      _timesError = null;
    });
    await _loadDay();
  }

  AdjustmentDraft get _draft => AdjustmentDraft(
        disregard: {..._disregard},
        include: [for (final i in _include) DraftInclude(i.controller.text, nextDay: i.nextDay)],
      );

  Future<void> _submit() async {
    final day = _workDate;
    if (_saving || day == null) return;
    final reason = _reason.text.trim();
    final now = _s.punch?.nowUtc() ?? DateTime.now().toUtc();
    setState(() {
      _problem = null;
      _timesError = draftProblem(_draft, day, now);
      _reasonError = reason.length < 5 ? 'Explique o motivo em pelo menos 5 caracteres.' : null;
    });
    if (_timesError != null || _reasonError != null) return;
    setState(() => _saving = true);
    try {
      await _s.callRecords((g, t) => g.createAdjustment(t, employmentLinkId: widget.employmentLinkId, workDate: day, reason: reason, items: _draft.items));
      if (!mounted) return;
      _s.adjustmentSent();
      Navigator.of(context).pop(true);
    } on RecordsException catch (e) {
      if (mounted) setState(() => _problem = e.failure.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final day = _workDate;
    final punches = _dayPunches;
    final problem = _problem;
    return Scaffold(
      body: PageBody(children: [
        const PageIntro('Pedir correção do ponto', 'Marque o que está errado no dia. O RH ou a gestão analisa o pedido.'),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Semantics(liveRegion: true, child: StatusBadge(problem, tone: BadgeTone.pending, icon: Lucide.circleAlert)),
          ),
        const FieldLabel('Dia'),
        Row(children: [
          Expanded(child: Text(day == null ? '—' : '${shortDay(day)}${day == _today ? ' (hoje)' : ''}', style: cdfText(16, weight: 600, color: c.ink))),
          TextAction('Trocar o dia', onPressed: _saving ? null : _pickDay),
        ]),
        if (widget.hint != null && day != null && day == widget.workDate)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: StatusBadge('${widget.hint} Inclua o horário em que você realmente bateu.', tone: BadgeTone.pending, icon: Lucide.circleAlert),
          ),
        if (widget.time != null && day != null && day == widget.workDate)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: StatusBadge('Já incluímos ${widget.time}, a hora em que você começou o ponto. Confira e conte o que aconteceu.', tone: BadgeTone.pending, icon: Lucide.circleAlert),
          ),
        if (_arrival case final a?) _arrivalCard(a),
        const SizedBox(height: 8),
        const H2('Batidas do dia'),
        if (_dayError != null) ...[
          const SizedBox(height: 8),
          const StatusBadge('Não foi possível carregar as suas batidas do dia. Tente de novo.', tone: BadgeTone.pending, icon: Lucide.circleAlert),
          SecondaryButton('Tentar de novo', onPressed: _loadDay),
        ] else if (punches == null)
          const Note('Carregando as suas batidas do dia')
        else if (punches.isEmpty)
          const Note('Nenhuma batida válida neste dia. Use “Incluir batida” para a que ficou faltando.')
        else
          for (final p in punches) _punchRow(p),
        const SizedBox(height: 8),
        for (final (index, i) in _include.indexed) _includeRow(index, i),
        SecondaryButton('Incluir batida',
            top: 8,
            onPressed: _saving
                ? null
                : () => setState(() {
                      _include.add(_IncludeField(_nextKey++));
                      _timesError = null;
                    })),
        if (_timesError != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_timesError!, style: cdfText(13, color: c.danger))),
        const FieldLabel('Motivo'),
        TextFormField(
          key: const ValueKey('reason'),
          controller: _reason,
          minLines: 3,
          maxLines: 6,
          maxLength: 1000,
          enabled: !_saving,
          style: cdfText(15, color: c.ink),
          decoration: cdfInput(context, hint: 'Ex.: esqueci de bater a saída; saí às 18h.').copyWith(errorText: _reasonError),
        ),
        PrimaryButton(_saving ? 'Enviando…' : 'Enviar pedido', onPressed: _saving ? null : _submit),
        SecondaryButton('Cancelar', onPressed: _saving ? null : () => Navigator.of(context).pop(false)),
      ]),
    );
  }

  /// "Seu celular chegou à Loja Centro às 08:41": a pessoa decide se usa o
  /// horário. O RH vê o mesmo registro ao decidir.
  Widget _arrivalCard(PresenceEvent a) {
    final c = context.cdf;
    final time = clockSp(a.observedAt);
    final used = _include.any((i) => i.controller.text == time);
    return Container(
      key: const ValueKey('arrival-card'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(color: c.orangeSoft, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Seu celular chegou à ${a.areaName} às', style: cdfText(13, color: c.ink, height: 1.4)),
        Text(time, style: cdfText(30, weight: 800, color: c.orangeStrong, spacing: -1)),
        Text('Use este horário se foi quando você começou a trabalhar.', style: cdfText(13, color: c.ink, height: 1.4)),
        PrimaryButton(used ? 'Entrada às $time incluída' : 'Usar $time na entrada', top: 10, onPressed: _saving || used ? null : () => _useArrival(time)),
      ]),
    );
  }

  Widget _punchRow(OwnPunch p) {
    final c = context.cdf;
    final marked = _disregard.contains(p.id);
    final already = _alreadyDisregarded.contains(p.id);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${clockSp(p.recordedAt)} · ${p.kind.label}',
                style: cdfText(14, weight: 600, color: c.ink, decoration: marked || already ? TextDecoration.lineThrough : null)),
            Text(already ? 'Já desconsiderada por um pedido aprovado' : (marked ? 'Será desconsiderada' : originText(p)), style: cdfText(12, color: c.sub)),
          ]),
        ),
        if (!already)
          TextAction(marked ? 'Manter' : 'Desconsiderar',
              onPressed: _saving
                  ? null
                  : () => setState(() {
                        marked ? _disregard.remove(p.id) : _disregard.add(p.id);
                        _timesError = null;
                      })),
      ]),
    );
  }

  /// Seletor de horário do aparelho, sempre em 24 h, começando no horário já
  /// escolhido (ou 12:00).
  Future<void> _pickTime(_IncludeField i) async {
    final cur = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(i.controller.text);
    final picked = await showTimePicker(
      context: context,
      initialTime: cur == null ? const TimeOfDay(hour: 12, minute: 0) : TimeOfDay(hour: int.parse(cur.group(1)!), minute: int.parse(cur.group(2)!)),
      helpText: 'Horário da batida',
      cancelText: 'Cancelar',
      confirmText: 'OK',
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (picked == null || !mounted) return;
    String two(int v) => v.toString().padLeft(2, '0');
    setState(() {
      i.controller.text = '${two(picked.hour)}:${two(picked.minute)}';
      _timesError = null;
    });
  }

  Widget _includeRow(int index, _IncludeField i) {
    final c = context.cdf;
    return Surface(
      margin: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Batida a incluir', style: cdfText(14, weight: 600, color: c.ink))),
          TextAction('Remover',
              onPressed: _saving
                  ? null
                  : () => setState(() {
                        _include.remove(i);
                        i.controller.dispose();
                      })),
        ]),
        // Toque abre o seletor de horário (24 h); o texto HH:MM segue no controller.
        Semantics(
          button: true,
          label: i.controller.text.isEmpty ? 'Escolher o horário da batida' : 'Horário da batida: ${i.controller.text}. Trocar',
          excludeSemantics: true,
          child: InkWell(
            key: ValueKey('include-$index'),
            borderRadius: BorderRadius.circular(12),
            onTap: _saving ? null : () => _pickTime(i),
            child: InputDecorator(
              isEmpty: i.controller.text.isEmpty,
              decoration: cdfInput(context, hint: 'Escolher horário').copyWith(
                suffixIcon: Icon(Lucide.clock, size: 20, color: c.sub),
                enabled: !_saving,
              ),
              child: Text(i.controller.text, style: cdfText(16, weight: 600, color: c.ink)),
            ),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: i.nextDay,
          onChanged: _saving ? null : (v) => setState(() => i.nextDay = v),
          title: Text('Depois da meia-noite (jornada noturna)', style: cdfText(13, color: c.ink)),
        ),
      ]),
    );
  }
}
