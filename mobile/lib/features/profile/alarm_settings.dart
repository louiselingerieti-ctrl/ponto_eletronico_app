import 'package:flutter/material.dart';

import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../punch/punch_controller.dart';
import '../punch/punch_widgets.dart' show beforeSilencedText, overAppsHelp;

/// Perfil: alarme do ponto. Mostra o que o Android já liberou e oferece
/// "Permitir" no que falta, mais o teste do som. Cada pedido só sai de um toque.
class AlarmSettingsCard extends StatelessWidget {
  const AlarmSettingsCard({super.key, required this.controller});
  final PunchController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final on = controller.remindersOn;
          return Surface(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const H2('Alarme do ponto'),
              const Muted('Toca na hora de cada marcação da sua escala, mesmo no silencioso.', top: 4),
              _PermissionRow(title: 'Notificações', subtitle: 'Para o app poder avisar.', allowed: on, onAllow: controller.enableReminders),
              if (controller.beforeSilenced)
                _Row(
                  title: 'Aviso de 5 minutos antes',
                  subtitle: beforeSilencedText,
                  trailing: TextAction('Ligar', onPressed: controller.fixBefore),
                ),
              _PermissionRow(
                title: 'Alarmes e lembretes',
                subtitle: 'Para tocar na hora certa, sem atraso.',
                allowed: on && controller.remindersOnTime,
                onAllow: on ? controller.enableOnTime : null,
              ),
              _PermissionRow(
                title: 'Alarme em tela cheia',
                subtitle: 'Para acender a tela, mesmo bloqueada.',
                allowed: on && controller.alarmFullScreen,
                onAllow: on ? controller.enableFullScreen : null,
              ),
              _PermissionRow(
                title: 'Alarme por cima de outros apps',
                subtitle: controller.overAppsRefused ? overAppsHelp : 'Para abrir a tela do alarme com o celular em uso. Na lista do Android, toque em Ponto Casa do Futuro e ligue.',
                allowed: on && controller.alarmOverApps,
                onAllow: on ? controller.enableOverApps : null,
              ),
              if (on)
                _Row(
                  title: 'Testar o alarme',
                  subtitle: 'Toca agora por 5 segundos, para ouvir o som.',
                  trailing: TextAction('Testar', onPressed: controller.testAlarm),
                ),
            ]),
          );
        },
      );
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({required this.title, required this.subtitle, required this.allowed, required this.onAllow});
  final String title;
  final String subtitle;
  final bool allowed;
  final VoidCallback? onAllow;

  @override
  Widget build(BuildContext context) => _Row(
        title: title,
        subtitle: subtitle,
        trailing: allowed
            ? const StatusBadge('Liberado', tone: BadgeTone.ok, small: true, alignment: Alignment.centerRight)
            : onAllow == null
                ? null
                : TextAction('Permitir', onPressed: onAllow),
      );
}

class _Row extends StatelessWidget {
  const _Row({required this.title, required this.subtitle, required this.trailing});
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: cdfText(14, weight: 650, color: c.ink)),
            const SizedBox(height: 3),
            Text(subtitle, style: cdfText(12, color: c.sub, height: 1.4)),
          ]),
        ),
        if (trailing case final t?) ...[const SizedBox(width: 12), t],
      ]),
    );
  }
}
