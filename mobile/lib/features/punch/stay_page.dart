import 'package:flutter/material.dart';

import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'punch_controller.dart';
import 'punch_models.dart';
import 'stay_later.dart';

/// "Vou ficar até mais tarde": até que horas e por quê; depois, a confirmação.
/// Funciona só com o que veio no alarme (a conta pode ainda estar carregando).
class StayPage extends StatefulWidget {
  const StayPage({super.key, required this.controller, required this.alarm});
  final PunchController controller;
  final AlarmScreenData alarm;

  @override
  State<StayPage> createState() => _StayPageState();
}

class _StayPageState extends State<StayPage> {
  late List<DateTime> _options = stayOptions(widget.controller.civilNow());
  final _note = TextEditingController();
  DateTime? _until;
  StayReason? _reason;
  bool _saving = false;
  bool _done = false;
  String? _error;

  ExitInfo get _exit => widget.alarm.exit!;

  @override
  void initState() {
    super.initState();
    _note.addListener(() => setState(() {}));
    _prefill();
  }

  /// Quem já tinha respondido não escolhe o motivo de novo.
  Future<void> _prefill() async {
    final p = await widget.controller.stayFor(_exit);
    if (p == null || !mounted || _reason != null) return;
    setState(() => _reason = p.reason);
    _note.text = p.note;
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  bool get _ready => _until != null && _reason != null && (_reason != StayReason.other || _note.text.trim().isNotEmpty);

  Future<void> _pickOther() async {
    final now = widget.controller.civilNow();
    final start = _until ?? _options.first;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: start.hour, minute: start.minute),
      helpText: 'Vai ficar até que horas?',
      cancelText: 'Cancelar',
      confirmText: 'OK',
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (picked == null || !mounted) return;
    final at = stayAt(now, hour: picked.hour, minute: picked.minute);
    setState(() {
      _error = at == null ? 'Esse horário já passou. Escolha um depois de agora.' : null;
      if (at != null) _until = at;
    });
  }

  Future<void> _save() async {
    final until = _until!;
    if (!until.isAfter(widget.controller.civilNow())) {
      // A tela ficou aberta até passar do horário escolhido.
      setState(() {
        _until = null;
        _options = stayOptions(widget.controller.civilNow());
        _error = 'Esse horário já passou. Escolha um depois de agora.';
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final ok = await widget.controller.stayUntil(widget.alarm, until: until, reason: _reason!, note: _note.text);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _done = ok;
      _error = ok ? null : 'Não deu para criar o lembrete. Tente de novo.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(child: _done ? _confirmation(c) : _form(c)),
    );
  }

  Widget _form(CdfColors c) {
    final until = _until;
    return Column(children: [
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 16), children: [
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              tooltip: 'Fechar',
              constraints: const BoxConstraints(minWidth: CdfSize.minTouch, minHeight: CdfSize.minTouch),
              onPressed: () => Navigator.of(context).pop(),
              icon: Icon(Lucide.x, size: 22, color: c.ink),
            ),
          ),
          const SizedBox(height: 8),
          Semantics(header: true, child: Text('Vai ficar até que horas?', style: cdfText(24, weight: 800, color: c.ink, spacing: -.5))),
          const SizedBox(height: 4),
          Text('Sua saída era às ${stayClock(_exit.at)}. Avisamos você na hora que escolher.', style: cdfText(14, color: c.sub, height: 1.5)),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final o in _options)
              TimeChoice(stayClock(o), selected: o == until, onTap: () => setState(() {
                    _until = o;
                    _error = null;
                  })),
            TimeChoice(
              until == null || _options.contains(until) ? 'Outro horário' : stayClock(until),
              selected: until != null && !_options.contains(until),
              onTap: _pickOther,
            ),
          ]),
          const SizedBox(height: 28),
          Semantics(header: true, child: Text('Por quê?', style: cdfText(18, weight: 700, color: c.ink))),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final r in StayReason.values) TimeChoice(r.label, selected: r == _reason, onTap: () => setState(() => _reason = r)),
          ]),
          const SizedBox(height: 14),
          TextField(
            controller: _note,
            maxLength: 80,
            textCapitalization: TextCapitalization.sentences,
            style: cdfText(16, color: c.ink),
            decoration: cdfInput(context, hint: _reason == StayReason.other ? 'Qual motivo? Aparece no lembrete' : 'Quer detalhar? (opcional)'),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(children: [
          if (_error case final e?) Semantics(liveRegion: true, child: Text(e, textAlign: TextAlign.center, style: cdfText(13, weight: 600, color: c.danger))),
          PrimaryButton(
            _saving
                ? 'Criando o lembrete…'
                : until == null
                    ? 'Escolha o horário'
                    : _ready
                        ? 'Me avise às ${stayClock(until)}'
                        : 'Diga o motivo',
            top: 8,
            onPressed: _ready && !_saving ? _save : null,
          ),
          const SizedBox(height: 10),
          Text('Isto é só um lembrete. Não bate o ponto nem aprova hora a mais.', textAlign: TextAlign.center, style: cdfText(12, color: c.sub, height: 1.4)),
        ]),
      ),
    ]);
  }

  Widget _confirmation(CdfColors c) {
    final clock = stayClock(_until!);
    final reason = _reason == StayReason.other ? _note.text.trim() : _reason!.label;
    return Column(children: [
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 40, 20, 16), children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: c.successBg, borderRadius: BorderRadius.circular(18)),
              child: Icon(Lucide.check, size: 28, color: c.success),
            ),
          ),
          const SizedBox(height: 18),
          Semantics(
            liveRegion: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Combinado! Avisamos às', style: cdfText(22, weight: 800, color: c.ink, spacing: -.4)),
              Text(clock, style: cdfText(60, weight: 800, color: c.success, height: 1.15)),
            ]),
          ),
          const SizedBox(height: 18),
          Surface(
            child: Column(children: [
              _Fact(Lucide.clock, 'Saída da escala', stayClock(_exit.at)),
              const Divider1(vertical: 12),
              _Fact(Lucide.hourglass, 'Vai ficar até', clock),
              const Divider1(vertical: 12),
              _Fact(Lucide.messageSquare, 'Motivo', reason),
            ]),
          ),
          if (widget.controller.remindersKnownOff)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: StatusBadge('Os avisos estão desativados neste celular: o lembrete aparece só dentro do app, no início.', tone: BadgeTone.pending, icon: Lucide.circleAlert),
            ),
          Text('Até lá, este alarme não toca. Se sair antes, é só bater o ponto normalmente e o lembrete é cancelado.', style: cdfText(14, color: c.sub, height: 1.5)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(children: [
          PrimaryButton('Entendi', top: 8, onPressed: () => Navigator.of(context).pop()),
          SecondaryButton('Mudar horário ou motivo', top: 10, onPressed: () => setState(() => _done = false)),
        ]),
      ),
    ]);
  }
}

/// Opção de toque (horário ou motivo), com a escolhida em destaque.
class TimeChoice extends StatelessWidget {
  const TimeChoice(this.label, {super.key, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final radius = BorderRadius.circular(CdfSize.radiusButton);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? c.orangeSoft : c.paper,
        shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: selected ? c.orange : c.line, width: selected ? 2 : 1)),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: CdfSize.minTouch),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Text(label, style: cdfText(14, weight: selected ? 700 : 600, color: selected ? c.orangeStrong : c.ink)),
            ),
          ),
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.icon, this.label, this.value);
  final IconData icon;
  final String label, value;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 18, color: c.sub),
      const SizedBox(width: 10),
      Text(label, style: cdfText(14, color: c.sub)),
      const SizedBox(width: 16),
      Expanded(child: Text(value, textAlign: TextAlign.right, style: cdfText(14, weight: 700, color: c.ink))),
    ]);
  }
}
