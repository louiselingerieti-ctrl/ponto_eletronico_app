import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_services.dart';
import '../../app/shell.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../../shared/widgets/person_avatar.dart';
import '../delivery/delivery_widgets.dart';
import '../delivery/sync_page.dart';
import '../permissions/permissions_page.dart';
import '../presence/presence_card.dart';
import 'alarm_settings.dart';
import 'email_alerts_page.dart';

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  Future<void> _signOut(BuildContext context) async {
    final services = AppScope.of(context);
    // Na demonstração, os dados fictícios são descartados e nada passa para
    // a próxima pessoa. No modo real não há fila local de envio.
    final pending = services.realMode ? 0 : services.backend.pendingCount;
    final pendingPart = pending > 0
        ? 'Há ${pendingText(pending)} salvo${pending == 1 ? '' : 's'} no aparelho sem confirmação do servidor. '
        : '';
    final ok = await confirmDialog(
      context,
      title: 'Sair da conta?',
      message: services.realMode
          ? 'A sessão será encerrada neste aparelho e no servidor. Sem conexão, '
              'ela deixa de valer no servidor quando expirar (em até 12 horas).'
          : '${pendingPart}Nesta demonstração, sair apaga os dados fictícios deste aparelho.',
      confirm: 'Sair',
      cancel: 'Cancelar',
    );
    if (ok) await services.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return s.realMode ? _real(context, s) : _demo(context, s);
  }

  /// Modo real: só o que o servidor informou. Senha e verificação em duas
  /// etapas são trocadas no portal (o app não altera a conta).
  Widget _real(BuildContext context, AppServices s) {
    final link = s.link;
    final establishment = link?.establishmentName;
    final portal = s.portalUrl;
    String? at(String path) => portal?.replace(path: path).toString();
    final photo = s.photo;
    return PageBody(onRefresh: s.refresh, children: [
      PageIntro('Meu perfil', s.fullName),
      Surface(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            PersonAvatar(key: const ValueKey('avatar-profile'), initials: s.initials, photo: photo?.bytes, size: 72),
          ]),
          if (photo != null)
            const Muted('Esta é a foto da sua ficha, usada para o reconhecimento facial. Para trocar, fale com o RH.', top: 8),
          const SizedBox(height: 12),
          H2(link?.companyName ?? s.companyName),
          if (establishment != null && establishment.isNotEmpty) Muted(establishment, top: 3),
          Muted(s.email ?? '', top: 3),
        ]),
      ),
      SettingRow(
        icon: Lucide.mapPin,
        title: 'Áreas autorizadas',
        subtitle: 'Onde você pode registrar o ponto',
        action: TextAction('Consultar áreas', onPressed: () => AppShell.of(context).openAreas()),
      ),
      if (s.presence case final p?) PresenceCard(controller: p, areaNames: link?.areas.map((a) => a.name).toList() ?? const []),
      _StreakSwitchRow(on: s.streakEnabled, onChanged: s.setStreakEnabled),
      if (s.punch case final p?) AlarmSettingsCard(controller: p),
      SettingRow(
        icon: Lucide.inbox,
        title: 'Alertas por e-mail',
        subtitle: 'O que chega no seu e-mail.',
        action: TextAction('Escolher alertas',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const EmailAlertsPage()))),
      ),
      _PortalRow(icon: Lucide.lockKeyhole, title: 'Alterar senha', subtitle: 'No portal, em Minha conta.', url: at('/conta')),
      _PortalRow(
          icon: Lucide.lockKeyhole,
          title: 'Esqueci minha senha',
          subtitle: 'Na entrada do portal, em “Esqueci minha senha”. O link chega no seu e-mail.',
          url: at('/recuperar-acesso')),
      _PortalRow(
          icon: Lucide.shieldCheck,
          title: 'Verificação em duas etapas',
          subtitle: 'No portal, em Minha conta: ligue ou desligue o código do app autenticador.',
          url: at('/conta')),
      SecondaryButton('Sair da conta', onPressed: () => _signOut(context)),
    ]);
  }

  Widget _demo(BuildContext context, AppServices s) {
    final b = s.backend;
    final pending = b.pendingCount;
    void push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    return PageBody(onRefresh: s.refresh, children: [
      PageIntro('Meu perfil', s.fullName),
      Surface(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          H2(s.companyName),
          Muted('Vínculo ativo • ${b.profile.establishment}', top: 3),
        ]),
      ),
      SettingRow(
        icon: Lucide.mapPin,
        title: 'Áreas autorizadas',
        subtitle: 'Locais de detecção do seu vínculo',
        action: TextAction('Consultar áreas', onPressed: () => AppShell.of(context).openAreas()),
      ),
      SettingRow(
        icon: Lucide.shieldCheck,
        title: 'Permissões e privacidade',
        subtitle: 'Localização para detecção de área e foto só ao registrar',
        action: TextAction('Consultar', onPressed: () => push(const PermissionsPage())),
      ),
      SettingRow(
        icon: Lucide.cloudUpload,
        title: 'Sincronização',
        subtitle: pending > 0 ? '${pendingText(pending)} salvo${pending == 1 ? '' : 's'} no aparelho' : 'Nenhum evento pendente',
        action: TextAction('Ver detalhes', onPressed: () => push(const SyncPage())),
      ),
      SecondaryButton('Sair da conta', onPressed: () => _signOut(context)),
      const Note('App do colaborador • demonstração visual'),
    ]);
  }
}

/// Ofensiva e assiduidade: liga ou desliga o sol do Início e a tela. Só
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

/// O que se faz pelo portal. Com PORTAL_URL no build, mostra o endereço e
/// copia (o app não abre navegador).
class _PortalRow extends StatelessWidget {
  const _PortalRow({required this.icon, required this.title, required this.subtitle, required this.url});
  final IconData icon;
  final String title;
  final String subtitle;
  final String? url;

  @override
  Widget build(BuildContext context) {
    final u = url;
    return SettingRow(
      icon: icon,
      title: title,
      subtitle: subtitle,
      action: u == null
          ? null
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(top: 6), child: SelectableText(u, style: cdfText(12, weight: 600, color: context.cdf.ink))),
              TextAction('Copiar link', onPressed: () async {
                await Clipboard.setData(ClipboardData(text: u));
                if (context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Link copiado.')));
              }),
            ]),
    );
  }
}
