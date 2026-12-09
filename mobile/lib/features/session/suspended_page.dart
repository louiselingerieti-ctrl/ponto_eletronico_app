import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../app/shell.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';

/// Organização suspensa pela plataforma (como o SuspendedPage do portal):
/// nada foi apagado, a pessoa só pode sair.
class SuspendedPage extends StatelessWidget {
  const SuspendedPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.cdf;
    final names = s.suspendedTenants;
    final who = names.isEmpty
        ? 'O acesso desta empresa ao ponto está suspenso.'
        : 'O acesso da ${names.join(', ')} ao ponto está suspenso.';
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          const BrandHeader(),
          Expanded(
            child: PageBody(children: [
              Surface(
                child: Column(children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(16)),
                    child: Icon(Lucide.lockKeyhole, size: 28, color: c.danger),
                  ),
                  const SizedBox(height: 16),
                  Text('Acesso suspenso', textAlign: TextAlign.center, style: cdfText(24, weight: 800, color: c.ink)),
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text('$who Nenhum dado foi apagado.',
                        textAlign: TextAlign.center, style: cdfText(15, color: c.sub, height: 1.5)),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(10)),
                    child: Text(
                        'Fale com o RH da sua empresa. Os pontos já registrados continuam guardados e o app volta a funcionar assim que o acesso for reativado.',
                        style: cdfText(13, color: c.sub, height: 1.5)),
                  ),
                  SecondaryButton('Sair', onPressed: s.signOut),
                ]),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
