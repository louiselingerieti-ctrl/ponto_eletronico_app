import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/shell.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'leave_page.dart';
import 'punch_controller.dart';
import 'punch_models.dart';
import 'stay_later.dart';

/// Mensagem fixa no início enquanto a saída do expediente está pendente:
/// "Vai ficar até mais tarde?". É a segunda chance do alarme: aparece mesmo
/// que ele não tenha tocado ou que falte alguma permissão, e fica até a
/// pessoa responder ou bater a saída. Mostra também quem avisou que sai mais
/// cedo ([LeaveCard]).
class PendingExitCard extends StatefulWidget {
  const PendingExitCard({super.key, required this.controller});
  final PunchController controller;

  @override
  State<PendingExitCard> createState() => _PendingExitCardState();
}

class _PendingExitCardState extends State<PendingExitCard> with WidgetsBindingObserver {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Com o app aberto, a mensagem aparece sozinha quando chega a hora.
    _tick = Timer.periodic(const Duration(seconds: 20), (_) {
      setState(() {});
      // Parado na tela: os pontos batidos no tablet também precisam chegar.
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(widget.controller.recheckExits(olderThan: const Duration(minutes: 10)));
      }
    });
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    setState(() {});
    unawaited(widget.controller.recheckExits());
  }

  @override
  void dispose() {
    _tick?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) {
          final several = (widget.controller.attendance?.links.length ?? 0) > 1;
          return Column(children: [
            for (final link in widget.controller.attendance?.links ?? const <LinkAttendance>[])
              if (widget.controller.leaveOf(link.employmentLinkId) case final l?)
                LeaveCard(controller: widget.controller, link: link, plan: l.plan, state: l.state, company: several ? ' · ${link.companyName}' : ''),
            for (final e in widget.controller.openExits) _card(context, e, several ? ' · ${e.companyName}' : ''),
          ]);
        },
      );

  Widget _card(BuildContext context, PendingExit e, String company) {
    final c = context.cdf;
    final stay = e.stay;
    final (title, body) = switch (stay) {
      null => (e.alarm.title, '${e.alarm.subtitle}.'),
      final s when e.waiting => ('Você fica até as ${stayClock(s.until)}', 'Motivo: ${s.reasonText}. Se sair antes, é só bater a saída.'),
      final s => ('Hora de bater a saída', 'Você disse que ficaria até as ${stayClock(s.until)}. Motivo: ${s.reasonText}.'),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Material(
        color: c.paper,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CdfSize.radiusSurface),
          side: BorderSide(color: e.waiting ? c.line : c.orange, width: e.waiting ? 1 : 2),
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
                  child: Icon(e.waiting ? Lucide.hourglass : Lucide.clock, size: CdfSize.icon, color: c.orange),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    H2(title, size: 21),
                    BodyText('$body$company', top: 4),
                  ]),
                ),
              ]),
            ),
            if (e.waiting)
              SecondaryButton('Mudar horário ou motivo', onPressed: () => widget.controller.askStay(e))
            else ...[
              PrimaryButton('Bater a saída agora', onPressed: () => AppShell.of(context).goTab(AppTab.register)),
              SecondaryButton('Vou ficar até mais tarde', top: 10, onPressed: () => widget.controller.askStay(e)),
            ],
          ]),
        ),
      ),
    );
  }
}
