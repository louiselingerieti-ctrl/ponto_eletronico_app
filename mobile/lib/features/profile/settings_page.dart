import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../delivery/delivery_widgets.dart';
import '../delivery/sync_page.dart';
import '../more/menu_widgets.dart';
import '../permissions/permissions_page.dart';
import '../presence/presence_card.dart';
import '../session/device_login.dart';
import '../session/device_login_widgets.dart';
import '../session/forgot_password_page.dart';
import '../session/two_factor_setup_page.dart';
import 'alarm_settings.dart';
import 'email_alerts_page.dart';
import 'profile_page.dart';

/// Configurações: como o app funciona para a pessoa (senha, avisos,
/// ofensiva, chegada ao local). Quem a pessoa é fica no Meu perfil.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return s.realMode ? _real(context, s) : _demo(context, s);
  }

  /// A senha é trocada no portal (o app abre a página no navegador); a
  /// verificação em duas etapas liga aqui e desliga no portal; "Esqueci minha senha" manda o link por e-mail
  /// pelo próprio app.
  Widget _real(BuildContext context, AppServices s) {
    void push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    return PageBody(onRefresh: s.refresh, children: [
      const PageIntro('Configurações', 'Como o app funciona para você'),
      const MenuLabel('Conta e segurança'),
      MenuGroup(children: [
        if (s.deviceLogin case final d? when d.status != BiometricStatus.unsupported || d.enabledFor(s.user))
          const DeviceLoginRow(),
        MenuRow(
          key: const ValueKey('profile-change-password'),
          icon: Lucide.lockKeyhole,
          title: 'Alterar senha',
          subtitle: 'Abre o portal em Minha conta, no navegador do celular',
          external: true,
          onTap: () => openPortalPage(context, '/conta'),
        ),
        MenuRow(
          key: const ValueKey('profile-forgot-password'),
          icon: Lucide.mail,
          title: 'Esqueci minha senha',
          subtitle: 'Enviamos um link para o seu e-mail para você criar uma senha nova',
          onTap: () => push(ForgotPasswordPage(email: s.email ?? '', backLabel: 'Voltar às configurações')),
        ),
        MenuRow(
          key: const ValueKey('profile-two-factor'),
          icon: Lucide.shieldCheck,
          title: 'Verificação em duas etapas',
          subtitle: s.twoFactorOn
              ? 'Ligada. Para desligar, abre o portal em Minha conta'
              : 'Desligada. Ligue aqui o código do app autenticador',
          external: s.twoFactorOn,
          onTap: () => s.twoFactorOn ? openPortalPage(context, '/conta') : TwoFactorSetupPage.open(context),
        ),
      ]),
      const MenuLabel('Avisos'),
      MenuGroup(children: [
        MenuRow(
          key: const ValueKey('settings-email-alerts'),
          icon: Lucide.inbox,
          title: 'Alertas por e-mail',
          subtitle: 'O que chega no seu e-mail',
          onTap: () => push(const EmailAlertsPage()),
        ),
      ]),
      // O que é de quem bate ponto. Quem só gere (dono, administrador) não vê.
      if (s.hasPonto) ...[
        if (s.punch case final p?) AlarmSettingsCard(controller: p),
        const MenuLabel('App'),
        _StreakSwitchRow(on: s.streakEnabled, onChanged: s.setStreakEnabled),
        if (s.presence case final p?)
          PresenceCard(controller: p, areaNames: s.link?.areas.map((a) => a.name).toList() ?? const []),
      ],
    ]);
  }

  Widget _demo(BuildContext context, AppServices s) {
    final pending = s.backend.pendingCount;
    void push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    return PageBody(onRefresh: s.refresh, children: [
      const PageIntro('Configurações', 'Como o app funciona para você'),
      MenuGroup(children: [
        MenuRow(
          icon: Lucide.shieldCheck,
          title: 'Permissões e privacidade',
          subtitle: 'Localização para detecção de área e foto só ao registrar',
          onTap: () => push(const PermissionsPage()),
        ),
        MenuRow(
          icon: Lucide.cloudUpload,
          title: 'Sincronização',
          subtitle: pending > 0 ? '${pendingText(pending)} salvo${pending == 1 ? '' : 's'} no aparelho' : 'Nenhum evento pendente',
          onTap: () => push(const SyncPage()),
        ),
      ]),
      const Note('App do colaborador • demonstração visual'),
    ]);
  }
}

/// Ofensiva e assiduidade: liga ou desliga o sol do topo e a tela. Só
/// neste aparelho; a apuração para o RH continua igual.
class _StreakSwitchRow extends StatelessWidget {
  const _StreakSwitchRow({required this.on, required this.onChanged});
  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return MergeSemantics(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 17),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Lucide.sun, size: CdfSize.icon, color: c.ink),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Ofensiva e assiduidade', style: cdfText(14, weight: 650, color: c.ink)),
              const SizedBox(height: 3),
              Text(
                on
                    ? 'Mostra o sol no topo das telas e a sua assiduidade do mês.'
                    : 'Desligada: o sol some do topo. A sua assiduidade continua sendo apurada para o RH.',
                style: cdfText(12, color: c.sub, height: 1.4),
              ),
            ]),
          ),
          const SizedBox(width: 12),
          Switch(key: const ValueKey('streak-switch'), value: on, onChanged: onChanged),
        ]),
      ),
    );
  }
}
