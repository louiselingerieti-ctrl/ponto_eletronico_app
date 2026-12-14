import 'package:flutter/material.dart';

import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'presence_controller.dart';

/// Pedido de consentimento da chegada ao local. Explica o que é anotado e o
/// que nunca é feito; "Permitir" pede a localização (e "o tempo todo") e
/// registra o aceite. Devolve true se ficou ligada.
class PresenceConsentPage extends StatefulWidget {
  const PresenceConsentPage({super.key, required this.controller, required this.areaNames});
  final PresenceController controller;

  /// Nomes das áreas do vínculo (para o texto).
  final List<String> areaNames;

  @override
  State<PresenceConsentPage> createState() => _PresenceConsentPageState();
}

class _PresenceConsentPageState extends State<PresenceConsentPage> {
  String? _problem;
  bool _offerSettings = false;

  Future<void> _allow() async {
    setState(() {
      _problem = null;
      _offerSettings = false;
    });
    final outcome = await widget.controller.enable();
    if (!mounted) return;
    switch (outcome) {
      case EnableOutcome.enabled:
        Navigator.of(context).pop(true);
      case EnableOutcome.deniedFine:
        setState(() {
          _problem = 'A localização do app foi negada. Libere nas configurações do celular para ligar.';
          _offerSettings = true;
        });
      case EnableOutcome.deniedBackground:
        setState(() {
          _problem = 'Falta escolher "Permitir o tempo todo" na localização do app. Sem isso o celular só anota com o app aberto.';
          _offerSettings = true;
        });
      case EnableOutcome.failed:
        setState(() => _problem = 'Não foi possível ligar agora. Confira a internet e tente de novo.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final busy = widget.controller.busy;
    final where = widget.areaNames.isEmpty ? 'da área de trabalho' : 'da ${widget.areaNames.join(', ')}';
    Widget item(IconData icon, Color color, Color bg, String text) => Padding(
          padding: const EdgeInsets.only(top: 9),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(7)),
              child: Icon(icon, size: 14, color: color),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: cdfText(14, color: c.ink, height: 1.45))),
          ]),
        );
    Widget group(String text) => Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 2),
          child: Text(text.toUpperCase(), style: cdfText(12, weight: 800, color: c.sub, spacing: .5)),
        );
    final problem = _problem;
    return Scaffold(
      body: PageBody(children: [
        Container(
          width: 49,
          height: 49,
          decoration: BoxDecoration(color: c.orangeSoft, borderRadius: BorderRadius.circular(15)),
          child: Icon(Lucide.locateFixed, size: 24, color: c.orangeStrong),
        ),
        const SizedBox(height: 13),
        const PageIntro('Anotar quando você chega e sai do trabalho?',
            'Se você esquecer de bater o ponto, o RH consegue conferir o horário certo e aprovar o seu pedido mais rápido.'),
        group('O que é anotado'),
        item(Lucide.check, c.success, c.successBg, 'Só a hora em que o celular entra e sai $where.'),
        item(Lucide.check, c.success, c.successBg, 'Você e o RH veem. Fica guardado por 6 meses.'),
        group('O que nunca é feito'),
        item(Lucide.x, c.danger, c.dangerSoft, 'Não guarda onde você está nem por onde passou.'),
        item(Lucide.x, c.danger, c.dangerSoft, 'Não bate ponto sozinho e não muda as suas horas.'),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Semantics(liveRegion: true, child: StatusBadge(problem, tone: BadgeTone.pending, icon: Lucide.circleAlert)),
          ),
        PrimaryButton(busy ? 'Ligando…' : 'Permitir', top: 24, onPressed: busy ? null : _allow),
        if (_offerSettings) SecondaryButton('Abrir configurações do celular', top: 8, onPressed: () => widget.controller.device.openSettings()),
        SecondaryButton('Agora não', top: 8, onPressed: busy ? null : () => Navigator.of(context).pop(false)),
        const Muted('O Android vai pedir "Permitir o tempo todo". Você pode desligar quando quiser em Mais > Configurações.', top: 12),
      ]),
    );
  }
}
