import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../app/shell.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../presence/presence_models.dart';
import '../records/history_model.dart' show clockSp, shortDay;
import '../registration/registration_controller.dart';
import 'lunch_return.dart';
import 'lunch_return_controller.dart';
import 'punch_controller.dart';
import 'punch_models.dart';
import 'stay_later.dart' show stayClock;

/// No início: a volta do almoço que falta bater, a que faltou quando a pessoa já
/// saiu, ou a de um dos últimos dias. Some quando a volta é batida em qualquer
/// lugar ou quando há um pedido ao RH.
class LunchReturnCard extends StatefulWidget {
  const LunchReturnCard({super.key, required this.controller});
  final LunchReturnController controller;

  @override
  State<LunchReturnCard> createState() => _LunchReturnCardState();
}

class _LunchReturnCardState extends State<LunchReturnCard> with WidgetsBindingObserver {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Com o app aberto, o aviso aparece sozinho quando chega a hora.
    _tick = Timer.periodic(const Duration(seconds: 20), (_) => setState(() {}));
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) setState(() {});
  }

  @override
  void dispose() {
    _tick?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final punch = c.punch;
    final unfinished = AppScope.of(context).unfinished;
    return ListenableBuilder(
      listenable: Listenable.merge([c, punch, unfinished]),
      builder: (context, _) {
        final links = punch.attendance?.links ?? const <LinkAttendance>[];
        if (!c.ready) return const SizedBox.shrink();
        final several = links.length > 1;
        final cards = [
          for (final link in links)
            if (punch.lateReturn(link) case final late?)
              _late(context, late, today: true, company: several ? link.companyName : null)
            else if (punch.returnToAsk(link) case final r?)
              // Quem começou a bater a volta e parou já tem o aviso do ponto não finalizado.
              if (!(unfinished?.latestOf(link.employmentLinkId).any((a) => a.workDate == r.workDate && civilOf(a.lastAt).isAfter(r.leftAt)) ?? false))
                _open(context, r, several ? link.companyName : null),
          if (c.past case final late?) _late(context, late, today: false),
        ];
        return Column(children: cards);
      },
    );
  }

  Widget _open(BuildContext context, OpenReturn r, String? company) {
    final now = r.canPunchNow(widget.controller.punch.civilNow());
    return _HotCard(
      key: const ValueKey('lunch-return'),
      title: r.lunch ? 'Você já voltou do almoço?' : 'Você já voltou do intervalo?',
      text: 'Saiu às ${stayClock(r.leftAt)}. A volta era às ${stayClock(r.backAt)}.${now ? '' : ' Se já voltou, diga a hora: o RH é avisado e confere.'}${company == null ? '' : ' $company.'}',
      children: [
        if (now) ...[
          PrimaryButton('Bater a volta agora', onPressed: () => AppShell.of(context).goTab(AppTab.register)),
          SecondaryButton('Já voltei e esqueci de bater', top: 10, onPressed: () => _ask(context, r)),
        ] else
          PrimaryButton('Já voltei e esqueci de bater', onPressed: () => _ask(context, r)),
        TextAction(r.lunch ? 'Ainda estou no almoço' : 'Ainda estou no intervalo', onPressed: () => unawaited(widget.controller.stillOut(r))),
      ],
    );
  }

  Widget _late(BuildContext context, LateReturn l, {required bool today, String? company}) {
    final r = l.open;
    final at = stayClock(l.at);
    final said = widget.controller.punch.returnNoteOf(r.linkId, r.workDate)?.leftWith == l.punchId;
    return _HotCard(
      key: ValueKey(today ? 'late-return' : 'past-return'),
      title: 'Faltou a volta do ${r.what}${today ? '' : ' de ${shortDay(r.workDate)}'}',
      text: 'Você saiu às ${stayClock(r.leftAt)} e só bateu de novo às $at. '
          '${said ? 'Diga a que horas voltou para o RH fechar o seu dia.' : 'Se essa foi a sua saída, diga a que horas voltou.'}${company == null ? '' : ' $company.'}',
      children: [
        PrimaryButton('Dizer a hora em que voltei', onPressed: () => _ask(context, r, before: l.at)),
        if (!said) TextAction('A batida das $at foi a volta', onPressed: () => unawaited(widget.controller.wasReturn(r, l.punchId))),
      ],
    );
  }

  Future<void> _ask(BuildContext context, OpenReturn r, {DateTime? before}) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final sent = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => LunchReturnPage(controller: widget.controller, open: r, before: before)));
    if (sent ?? false) messenger?.showSnackBar(SnackBar(content: Text('Pedido enviado. A volta do ${r.what} aguarda o RH.')));
  }
}

class _HotCard extends StatelessWidget {
  const _HotCard({super.key, required this.title, required this.text, required this.children});
  final String title, text;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Material(
        color: c.paper,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CdfSize.radiusSurface), side: BorderSide(color: c.orange, width: 2)),
        child: Padding(
          padding: const EdgeInsets.all(CdfSize.surfacePadding),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              liveRegion: true,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(color: c.orangeSoft, borderRadius: BorderRadius.circular(16)),
                  child: Icon(Lucide.utensils, size: CdfSize.icon, color: c.orange),
                ),
                const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [H2(title, size: 21), BodyText(text, top: 4)])),
              ]),
            ),
            ...children,
          ]),
        ),
      ),
    );
  }
}

/// "A que horas você voltou?": vira um pedido de correção. Devolve true ao enviar.
class LunchReturnPage extends StatefulWidget {
  const LunchReturnPage({super.key, required this.controller, required this.open, this.before});
  final LunchReturnController controller;
  final OpenReturn open;

  /// A saída que já foi batida depois da volta esquecida.
  final DateTime? before;

  @override
  State<LunchReturnPage> createState() => _LunchReturnPageState();
}

class _LunchReturnPageState extends State<LunchReturnPage> {
  bool _saving = false;
  String? _problem;

  Future<void> _send(String time, String reason) async {
    setState(() {
      _saving = true;
      _problem = null;
    });
    final problem = await widget.controller.send(widget.open, time, reason);
    if (!mounted) return;
    if (problem == null) return Navigator.of(context).pop(true);
    setState(() {
      _saving = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.open;
    return Scaffold(
      body: PageBody(children: [
        PageIntro('A que horas você voltou?', 'Você saiu para o ${r.what} às ${stayClock(r.leftAt)}. O RH confere e aprova.'),
        ReturnTimeForm(
          punch: widget.controller.punch,
          open: r,
          before: widget.before,
          busy: _saving,
          problem: _problem,
          submit: _saving ? 'Enviando…' : 'Enviar para o RH',
          onSubmit: _send,
        ),
        SecondaryButton('Voltar', top: 10, onPressed: _saving ? null : () => Navigator.of(context).pop(false)),
      ]),
    );
  }
}

/// A hora da volta e o motivo. A hora começa VAZIA de propósito: horário igual
/// ao da escala todo dia perde valor como prova.
class ReturnTimeForm extends StatefulWidget {
  const ReturnTimeForm({super.key, required this.punch, required this.open, required this.submit, required this.onSubmit, this.before, this.busy = false, this.problem});
  final PunchController punch;
  final OpenReturn open;
  final DateTime? before;
  final bool busy;
  final String? problem;
  final String submit;
  final void Function(String time, String reason) onSubmit;

  @override
  State<ReturnTimeForm> createState() => _ReturnTimeFormState();
}

class _ReturnTimeFormState extends State<ReturnTimeForm> {
  late final _reason = TextEditingController(text: widget.open.reason);
  String? _time;
  String? _timeError;
  String? _reasonError;
  PresenceEvent? _arrival;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_loadArrival());
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _loadArrival() async {
    final s = AppScope.of(context);
    final p = s.presence;
    if (p == null || s.link?.employmentLinkId != widget.open.linkId) return;
    final events = await p.eventsOf(widget.open.workDate);
    if (!mounted) return;
    setState(() => _arrival = arrivalAfter(events, widget.open, before: widget.before ?? widget.punch.civilNow()));
  }

  void _use(String time) => setState(() {
        _time = time;
        _timeError = null;
      });

  Future<void> _pick() async {
    // O relógio abre na hora de agora (ou na já escolhida), nunca na da escala.
    final start = widget.before ?? widget.punch.civilNow();
    final cur = _time;
    final picked = await showTimePicker(
      context: context,
      initialTime: cur == null ? TimeOfDay(hour: start.hour, minute: start.minute) : TimeOfDay(hour: int.parse(cur.substring(0, 2)), minute: int.parse(cur.substring(3, 5))),
      helpText: 'Hora em que você voltou',
      cancelText: 'Cancelar',
      confirmText: 'OK',
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (picked == null || !mounted) return;
    String two(int v) => v.toString().padLeft(2, '0');
    _use('${two(picked.hour)}:${two(picked.minute)}');
  }

  void _submit() {
    final reason = _reason.text.trim();
    setState(() {
      _timeError = returnProblem(widget.open, _time, now: widget.punch.civilNow(), before: widget.before);
      _reasonError = reason.length < 5 ? 'Explique o motivo em pelo menos 5 caracteres.' : null;
    });
    if (_timeError == null && _reasonError == null) widget.onSubmit(_time!, reason);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final time = _time;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const FieldLabel('Voltei às'),
      Semantics(
        button: true,
        label: time == null ? 'Escolher a hora em que você voltou' : 'Voltei às $time. Trocar',
        excludeSemantics: true,
        child: InkWell(
          key: const ValueKey('return-time'),
          borderRadius: BorderRadius.circular(CdfSize.radiusField),
          onTap: widget.busy ? null : _pick,
          child: InputDecorator(
            isEmpty: time == null,
            decoration: cdfInput(context, hint: 'Escolher horário').copyWith(suffixIcon: Icon(Lucide.clock, size: 20, color: c.sub), enabled: !widget.busy),
            child: Text(time ?? '', style: cdfText(16, weight: 600, color: c.ink)),
          ),
        ),
      ),
      if (_timeError case final e?)
        Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(liveRegion: true, child: Text(e, style: cdfText(13, color: c.danger)))),
      if (_arrival case final a?) _arrivalBox(c, a),
      const FieldLabel('Motivo'),
      TextField(
        key: const ValueKey('return-reason'),
        controller: _reason,
        maxLength: 1000,
        minLines: 1,
        maxLines: 4,
        enabled: !widget.busy,
        style: cdfText(15, color: c.ink),
        decoration: cdfInput(context).copyWith(errorText: _reasonError, counterText: ''),
      ),
      if (widget.problem case final p?)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: StatusBadge(p, tone: BadgeTone.pending, icon: Lucide.circleAlert)),
        ),
      PrimaryButton(widget.submit, onPressed: widget.busy ? null : _submit),
    ]);
  }

  Widget _arrivalBox(CdfColors c, PresenceEvent a) {
    final at = clockSp(a.observedAt);
    return Container(
      key: const ValueKey('return-arrival'),
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(color: c.orangeSoft, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Seu celular chegou à ${a.areaName} às $at.', style: cdfText(14, color: c.ink, height: 1.4)),
        SecondaryButton('Usar $at', top: 10, onPressed: widget.busy || _time == at ? null : () => _use(at)),
      ]),
    );
  }
}

/// Na confirmação do ponto, quando a batida de agora parece ser a saída e a
/// volta do almoço ainda falta. Nunca impede a batida.
class ReturnBeforeExit extends StatefulWidget {
  const ReturnBeforeExit({super.key, required this.controller, required this.registration, required this.open});
  final LunchReturnController controller;
  final RegistrationController registration;
  final OpenReturn open;

  @override
  State<ReturnBeforeExit> createState() => _ReturnBeforeExitState();
}

class _ReturnBeforeExitState extends State<ReturnBeforeExit> {
  @override
  Widget build(BuildContext context) {
    final r = widget.registration, open = widget.open, lunch = widget.controller;
    final busy = r.step == RegStep.committing;
    return Surface(
      key: const ValueKey('return-before-exit'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        H2('Faltou a volta do ${open.what}', size: 22),
        BodyText('Diga a que horas você voltou e já batemos a sua saída. Você saiu para o ${open.what} às ${stayClock(open.leftAt)}.', top: 4),
        ReturnTimeForm(
          punch: lunch.punch,
          open: open,
          busy: busy,
          problem: r.commitError,
          submit: busy ? 'Registrando…' : 'Bater a saída e enviar ao RH',
          onSubmit: (time, reason) => unawaited(lunch.punchExit(r, open, time: time, reason: reason)),
        ),
        SecondaryButton('Bater a saída sem responder', top: 10, onPressed: busy ? null : () => unawaited(lunch.punchExit(r, open))),
        TextAction('Não é a saída: estou voltando agora', onPressed: busy ? null : () => unawaited(lunch.punchReturn(r, open))),
      ]),
    );
  }
}

/// Na confirmação do ponto, no meio da tarde, quando a volta do almoço falta há
/// mais de 30 minutos. Quem já tinha voltado diz a hora e NADA é batido agora;
/// quem está voltando bate normalmente.
class ReturnOverdue extends StatefulWidget {
  const ReturnOverdue({super.key, required this.controller, required this.registration, required this.open, required this.onSent});
  final LunchReturnController controller;
  final RegistrationController registration;
  final OpenReturn open;

  /// O pedido foi enviado: sai do registro sem bater o ponto.
  final VoidCallback onSent;

  @override
  State<ReturnOverdue> createState() => _ReturnOverdueState();
}

class _ReturnOverdueState extends State<ReturnOverdue> {
  bool _sending = false;
  String? _problem;

  Future<void> _send(String time, String reason) async {
    setState(() {
      _sending = true;
      _problem = null;
    });
    final problem = await widget.controller.send(widget.open, time, reason);
    if (!mounted) return;
    if (problem == null) return widget.onSent();
    setState(() {
      _sending = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.registration, open = widget.open, punch = widget.controller.punch;
    final busy = _sending || r.step == RegStep.committing;
    return Surface(
      key: const ValueKey('return-overdue'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        H2('Você já tinha voltado do ${open.what}?', size: 22),
        BodyText('A volta era às ${stayClock(open.backAt)} e agora são ${stayClock(punch.civilNow())}. Se já tinha voltado, diga a hora: ela vai para o RH aprovar e nada é registrado no horário de agora.', top: 4),
        ReturnTimeForm(punch: punch, open: open, busy: busy, problem: _problem ?? r.commitError, submit: _sending ? 'Enviando…' : 'Enviar a hora para o RH', onSubmit: _send),
        SecondaryButton(r.step == RegStep.committing ? 'Registrando…' : 'Estou voltando agora', top: 10, onPressed: busy ? null : () => unawaited(widget.controller.punchReturn(r, open))),
      ]),
    );
  }
}

/// No recibo da saída: o que aconteceu com a volta que a pessoa contou.
class ExitAnswerNote extends StatelessWidget {
  const ExitAnswerNote({super.key, required this.controller, required this.answer});
  final LunchReturnController controller;
  final ExitAnswer answer;

  @override
  Widget build(BuildContext context) {
    final a = answer, what = a.open.what;
    final style = cdfText(14, weight: 600, color: context.cdf.ink, height: 1.5);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          liveRegion: true,
          child: Text(
            switch (a.state) {
              ReturnSending.skipped => 'Ainda falta a volta do $what. Você pode dizer a hora pelo início.',
              ReturnSending.sending => 'Enviando a volta das ${a.time} para o RH…',
              ReturnSending.sent => 'A volta das ${a.time} foi para o RH aprovar.',
              ReturnSending.failed => 'A sua saída está registrada, mas a volta das ${a.time} não foi enviada. ${a.error}',
            },
            textAlign: TextAlign.center,
            style: style,
          ),
        ),
        if (a.state == ReturnSending.failed) SecondaryButton('Enviar a volta de novo', top: 10, onPressed: () => unawaited(controller.sendExitAnswer())),
      ]),
    );
  }
}
