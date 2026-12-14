import 'package:flutter/material.dart';

import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../records/history_model.dart' show clockSp;
import 'presence_consent_page.dart';
import 'presence_controller.dart';

/// Perfil → Chegada ao local: o botão de ligar/desligar, se está funcionando
/// e as entradas e saídas de hoje.
class PresenceCard extends StatefulWidget {
  const PresenceCard({super.key, required this.controller, required this.areaNames});
  final PresenceController controller;
  final List<String> areaNames;

  @override
  State<PresenceCard> createState() => _PresenceCardState();
}

class _PresenceCardState extends State<PresenceCard> {
  /// Voltou das configurações do celular (ou ao app): confere de novo.
  late final AppLifecycleListener _lifecycle;

  PresenceController get controller => widget.controller;
  List<String> get areaNames => widget.areaNames;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => widget.controller.refresh());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _toggle(BuildContext context, bool on) async {
    if (on) {
      await Navigator.of(context).push(MaterialPageRoute<bool>(builder: (_) => PresenceConsentPage(controller: controller, areaNames: areaNames)));
      return;
    }
    final ok = await confirmDialog(
      context,
      title: 'Desligar a chegada ao local?',
      message: 'O celular para de anotar quando você chega e sai. O que já foi anotado continua visível para você e o RH até completar 6 meses.',
      confirm: 'Desligar',
      cancel: 'Cancelar',
    );
    if (!ok) return;
    final done = await controller.disable();
    if (!done && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Não foi possível desligar agora. Confira a internet e tente de novo.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = context.cdf;
        final state = controller.state;
        final on = state == PresenceState.on || state == PresenceState.paused;
        final pause = controller.pause;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MergeSemantics(
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 17),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Lucide.locateFixed, size: CdfSize.icon, color: c.ink),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Chegada ao local', style: cdfText(14, weight: 650, color: c.ink)),
                    const SizedBox(height: 3),
                    Text(
                      on
                          ? 'Anota a hora em que você entra e sai. Ajuda o RH a conferir quando você esquece de bater o ponto.'
                          : 'Desligada. Ligue para o celular anotar quando você chega e sai do trabalho.',
                      style: cdfText(12, color: c.sub, height: 1.4),
                    ),
                  ]),
                ),
                const SizedBox(width: 12),
                Switch(
                  key: const ValueKey('presence-switch'),
                  value: on,
                  onChanged: controller.busy || state == PresenceState.unknown ? null : (v) => _toggle(context, v),
                ),
              ]),
            ),
          ),
          if (state == PresenceState.paused && pause != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Surface(
                margin: EdgeInsets.zero,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  StatusBadge('Pausado', tone: BadgeTone.pending, icon: Lucide.pause),
                  BodyText(pause.message, top: 8),
                  if (pause != PresencePause.noArea)
                    SecondaryButton('Reativar', top: 10, onPressed: () async {
                      await controller.device.openSettings();
                    }),
                ]),
              ),
            ),
          if (state == PresenceState.on)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Surface(
                margin: EdgeInsets.zero,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(child: H2('Hoje')),
                    const StatusBadge('Funcionando', tone: BadgeTone.ok, icon: Lucide.circleCheck, small: true),
                  ]),
                  if (controller.today.isEmpty)
                    const Muted('Nenhuma entrada ou saída anotada hoje. O aviso do celular pode chegar alguns minutos depois.', top: 8)
                  else
                    for (final e in controller.today)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(children: [
                          Expanded(child: Text('${e.transition.label} · ${e.areaName}', style: cdfText(13, color: c.sub))),
                          Text(clockSp(e.observedAt), style: cdfText(13, weight: 700, color: c.ink)),
                        ]),
                      ),
                ]),
              ),
            ),
        ]);
      },
    );
  }
}
