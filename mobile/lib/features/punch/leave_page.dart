import 'package:flutter/material.dart';

import '../../app/shell.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'leave_early.dart';
import 'punch_controller.dart';
import 'punch_models.dart';
import 'stay_later.dart';
import 'stay_page.dart';

/// Abre a escolha da hora de sair. "Agora" segue direto para o + Registrar.
Future<void> openLeavePage(BuildContext context, PunchController controller, LinkAttendance link, DateTime exit) async {
  final shell = AppShell.of(context);
  final now = await Navigator.of(context, rootNavigator: true)
      .push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => LeavePage(controller: controller, link: link, exit: exit)));
  if (now ?? false) shell.goTab(AppTab.register);
}

void _leaveError(ScaffoldMessengerState? m) => m?.showSnackBar(const SnackBar(content: Text(leaveFailed)));

/// No cartão "Seu ponto hoje": "Vou sair mais cedo" para quem está trabalhando,
/// "Não volto mais hoje" para quem já bateu uma saída.
class LeaveButton extends StatelessWidget {
  const LeaveButton({super.key, required this.controller, required this.link});
  final PunchController controller;
  final LinkAttendance link;

  @override
  Widget build(BuildContext context) {
    final told = controller.leaveOf(link.employmentLinkId) != null;
    if (controller.canLeaveEarly(link) case final exit?) {
      if (told) return const SizedBox.shrink();
      return SecondaryButton('Vou sair mais cedo', top: 10, onPressed: () => openLeavePage(context, controller, link, exit));
    }
    if (!controller.canStayOut(link)) return const SizedBox.shrink();
    return SecondaryButton(stayOutLabel, top: 10, onPressed: () async {
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (!await controller.leaveEarly(link)) _leaveError(messenger);
    });
  }
}

/// No início, o que a pessoa avisou: a hora escolhida, a saída que falta bater
/// ou o dia encerrado. Sempre dá para desfazer.
class LeaveCard extends StatelessWidget {
  const LeaveCard({super.key, required this.controller, required this.link, required this.plan, required this.state, this.company = ''});
  final PunchController controller;
  final LinkAttendance link;
  final LeavePlan plan;
  final LeaveState state;

  /// Com mais de um vínculo, de qual empresa é.
  final String company;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final at = stayClock(plan.at);
    final due = state == LeaveState.due;
    final exit = controller.canLeaveEarly(link);
    final (icon, title, body) = switch (state) {
      LeaveState.planned => (Lucide.logOut, 'Você sai às $at', 'Avisamos nessa hora para bater a saída. Depois disso, nenhum alarme toca hoje.'),
      LeaveState.due => (Lucide.clock, 'Falta bater a saída', 'Você avisou que sairia às $at. Os outros alarmes de hoje não tocam.'),
      LeaveState.done => (Lucide.check, 'Você encerrou por hoje', 'Nenhum alarme toca mais hoje. Se voltar, é só bater o ponto e os avisos voltam.'),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Material(
        color: c.paper,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CdfSize.radiusSurface),
          side: BorderSide(color: due ? c.orange : c.line, width: due ? 2 : 1),
        ),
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
                  child: Icon(icon, size: CdfSize.icon, color: c.orange),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [H2(title, size: 21), BodyText('$body$company', top: 4)]),
                ),
              ]),
            ),
            if (due) PrimaryButton('Bater a saída agora', onPressed: () => AppShell.of(context).goTab(AppTab.register)),
            if (state != LeaveState.done && exit != null)
              SecondaryButton('Mudar horário', top: due ? 10 : 16, onPressed: () => openLeavePage(context, controller, link, exit)),
            SecondaryButton('Desfazer', top: state == LeaveState.done ? 16 : 10, onPressed: () async {
              final messenger = ScaffoldMessenger.maybeOf(context);
              if (!await controller.undoLeave(plan.linkId)) _leaveError(messenger);
            }),
          ]),
        ),
      ),
    );
  }
}

/// "Vou sair mais cedo": que horas; depois, a confirmação. Devolve true quando
/// a pessoa escolhe sair agora.
class LeavePage extends StatefulWidget {
  const LeavePage({super.key, required this.controller, required this.link, required this.exit});
  final PunchController controller;
  final LinkAttendance link;

  /// A saída prevista na escala (hora civil).
  final DateTime exit;

  @override
  State<LeavePage> createState() => _LeavePageState();
}

class _LeavePageState extends State<LeavePage> {
  late List<DateTime> _options = _next();
  DateTime? _at;
  bool _now = false;
  bool _saving = false;
  bool _done = false;
  String? _error;

  List<DateTime> _next() => [for (final o in stayOptions(widget.controller.civilNow())) if (o.isBefore(widget.exit)) o];

  String get _range => 'Escolha um horário depois de agora e antes das ${stayClock(widget.exit)}.';

  void _pick(DateTime? at) => setState(() {
        _at = at;
        _now = at == null;
        _error = null;
      });

  Future<void> _pickOther() async {
    final start = _at ?? _options.firstOrNull ?? widget.controller.civilNow();
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: start.hour, minute: start.minute),
      helpText: 'Vai sair que horas?',
      cancelText: 'Cancelar',
      confirmText: 'OK',
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (picked == null || !mounted) return;
    final at = stayAt(widget.controller.civilNow(), hour: picked.hour, minute: picked.minute);
    if (at != null && at.isBefore(widget.exit)) return _pick(at);
    setState(() => _error = _range);
  }

  Future<void> _save() async {
    final at = _at;
    if (at != null && !at.isAfter(widget.controller.civilNow())) {
      // A tela ficou aberta até passar do horário escolhido.
      setState(() {
        _at = null;
        _options = _next();
        _error = _range;
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final ok = await widget.controller.leaveEarly(widget.link, at: at);
    if (!mounted) return;
    if (ok && at == null) return Navigator.of(context).pop(true);
    setState(() {
      _saving = false;
      _done = ok;
      _error = ok ? null : leaveFailed;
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
    final at = _at;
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
          Semantics(header: true, child: Text('Vai sair que horas?', style: cdfText(24, weight: 800, color: c.ink, spacing: -.5))),
          const SizedBox(height: 4),
          Text('Sua saída hoje é às ${stayClock(widget.exit)}. Os alarmes depois do horário que você escolher não tocam.', style: cdfText(14, color: c.sub, height: 1.5)),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: [
            TimeChoice('Agora', selected: _now, onTap: () => _pick(null)),
            for (final o in _options) TimeChoice(stayClock(o), selected: o == at, onTap: () => _pick(o)),
            TimeChoice(at == null || _options.contains(at) ? 'Outro horário' : stayClock(at), selected: at != null && !_options.contains(at), onTap: _pickOther),
          ]),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(children: [
          if (_error case final e?) Semantics(liveRegion: true, child: Text(e, textAlign: TextAlign.center, style: cdfText(13, weight: 600, color: c.danger))),
          PrimaryButton(
            _saving
                ? 'Mudando os alarmes…'
                : _now
                    ? 'Bater a saída agora'
                    : at == null
                        ? 'Escolha o horário'
                        : 'Vou sair às ${stayClock(at)}',
            top: 8,
            onPressed: (_now || at != null) && !_saving ? _save : null,
          ),
          const SizedBox(height: 10),
          Text('Isto só cala os alarmes de hoje. Não bate o ponto, não avisa o RH e não abona as horas.', textAlign: TextAlign.center, style: cdfText(12, color: c.sub, height: 1.4)),
        ]),
      ),
    ]);
  }

  Widget _confirmation(CdfColors c) => Column(children: [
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
                Text('Combinado! Você sai às', style: cdfText(22, weight: 800, color: c.ink, spacing: -.4)),
                Text(stayClock(_at!), style: cdfText(60, weight: 800, color: c.success, height: 1.15)),
              ]),
            ),
            const SizedBox(height: 14),
            if (widget.controller.remindersKnownOff)
              const StatusBadge('Os avisos estão desativados neste celular: o lembrete aparece só dentro do app, no início.', tone: BadgeTone.pending, icon: Lucide.circleAlert)
            else
              Text('Nessa hora o celular lembra de bater a saída. Os alarmes que viriam depois não tocam hoje.', style: cdfText(14, color: c.sub, height: 1.5)),
            const SizedBox(height: 10),
            Text('Mudou de ideia? É só desfazer no início do app.', style: cdfText(14, color: c.sub, height: 1.5)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(children: [
            PrimaryButton('Entendi', top: 8, onPressed: () => Navigator.of(context).pop()),
            SecondaryButton('Mudar horário', top: 10, onPressed: () => setState(() => _done = false)),
          ]),
        ),
      ]);
}
