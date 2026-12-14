import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_services.dart';
import '../../app/shell.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../../shared/widgets/person_avatar.dart';
import '../delivery/delivery_widgets.dart';
import '../more/menu_widgets.dart';
import '../punch/punch_models.dart';
import '../records/history_model.dart';
import 'settings_page.dart';

/// "Sair da conta" (Mais e o Perfil da Gestão): pede confirmação e sai.
Future<void> confirmSignOut(BuildContext context) async {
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

/// Abre uma página do portal no navegador do celular. Se não der, copia o
/// link e avisa.
Future<void> openPortalPage(BuildContext context, String path) async {
  final s = AppScope.of(context);
  if (await s.openPortal(path)) return;
  final url = s.portalPage(path).toString();
  await Clipboard.setData(ClipboardData(text: url));
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Não deu para abrir o navegador. Link copiado: $url')));
  }
}

/// Meu perfil: só quem a pessoa é (foto, empresa, e-mail, áreas e escala).
/// O que muda o funcionamento do app fica em Configurações.
///
/// [standalone]: o Perfil da Gestão, que não tem a tela Mais. Nele ficam
/// também o atalho para Configurações e o "Sair da conta".
class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key, this.standalone = false});
  final bool standalone;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return s.realMode ? _real(context, s) : _demo(context, s);
  }

  Widget _real(BuildContext context, AppServices s) {
    final link = s.link;
    final establishment = link?.establishmentName;
    final photo = s.photo;
    final days = link?.days ?? const <DayPlan>[];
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
      // O que é de quem bate ponto. Quem só gere (dono, administrador) não vê.
      if (s.hasPonto) ...[
        SettingRow(
          icon: Lucide.mapPin,
          title: 'Áreas autorizadas',
          subtitle: 'Onde você pode registrar o ponto',
          action: TextAction('Consultar áreas', onPressed: () => AppShell.of(context).openAreas()),
        ),
        if (days.isNotEmpty) _ScheduleCard(days: days),
      ],
      if (standalone) ..._standaloneTail(context),
    ]);
  }

  Widget _demo(BuildContext context, AppServices s) {
    final b = s.backend;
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
      if (standalone) ..._standaloneTail(context),
      const Note('App do colaborador • demonstração visual'),
    ]);
  }

  List<Widget> _standaloneTail(BuildContext context) => [
        const SizedBox(height: 20),
        MenuGroup(children: [
          MenuRow(
            key: const ValueKey('profile-settings'),
            icon: Lucide.settings,
            title: 'Configurações',
            subtitle: 'Senha, avisos e permissões',
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsPage())),
          ),
        ]),
        SecondaryButton('Sair da conta', top: 0, onPressed: () => confirmSignOut(context)),
      ];
}

/// Minha escala: hoje e os próximos 6 dias, como o servidor mandou.
class _ScheduleCard extends StatelessWidget {
  const _ScheduleCard({required this.days});
  final List<DayPlan> days;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Surface(
        key: const ValueKey('profile-schedule'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Lucide.calendarClock, size: CdfSize.icon, color: c.ink),
            const SizedBox(width: 10),
            const Expanded(child: H2('Minha escala')),
          ]),
          const Muted('Hoje e os próximos 6 dias. Mudou algo? Fale com o RH.', top: 4),
          const SizedBox(height: 8),
          for (final (i, d) in days.indexed)
            MergeSemantics(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(
                    width: 104,
                    child: Text(i == 0 ? 'Hoje' : shortDay(d.date),
                        style: cdfText(13, weight: i == 0 ? 750 : 600, color: c.ink)),
                  ),
                  Expanded(
                    child: Text(
                      d.summary,
                      style: cdfText(13, color: d.kind == DayKind.work ? c.ink : c.sub, height: 1.35),
                    ),
                  ),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}
