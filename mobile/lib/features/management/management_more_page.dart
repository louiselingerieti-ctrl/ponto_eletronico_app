import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../more/menu_widgets.dart';
import '../more/more_page.dart';
import '../profile/profile_page.dart';
import '../profile/settings_page.dart';

/// Mais da Gestão: a pessoa, atalhos para o que só existe no portal e a
/// conta. O banco de horas e a ofensiva de quem também bate ponto ficam no
/// Mais de "Meu ponto".
class ManagementMorePage extends StatelessWidget {
  const ManagementMorePage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    void push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    Widget portal(String key, IconData icon, String title, String path, {String? subtitle}) => MenuRow(
      key: ValueKey('management-$key'),
      icon: icon,
      title: title,
      subtitle: subtitle,
      external: true,
      onTap: () => openPortalPage(context, path),
    );
    return PageBody(
      onRefresh: s.refresh,
      children: [
        const PageIntro('Mais', 'Atalhos da gestão, sua conta e ajuda', spokenTitle: 'Tela Mais'),
        PersonCard(place: s.companyName, onTap: () => push(const ProfilePage())),
        const MenuLabel('Abrir no portal'),
        MenuGroup(
          children: [
            portal('employees', Lucide.userRound, 'Funcionários', '/funcionarios'),
            portal('schedules', Lucide.calendarClock, 'Jornada e escalas', '/jornada-da-equipe'),
            portal('hour-bank', Lucide.piggyBank, 'Banco de horas da equipe', '/banco-de-horas'),
            portal('reports', Lucide.fileText, 'Relatórios', '/relatorios'),
          ],
        ),
        const MenuLabel('Conta e app'),
        MenuGroup(
          children: [
            MenuRow(
              key: const ValueKey('management-settings'),
              icon: Lucide.settings,
              title: 'Configurações',
              subtitle: 'Senha, verificação em duas etapas e avisos',
              onTap: () => push(const SettingsPage()),
            ),
            portal('help', Lucide.circleHelp, 'Ajuda', '/ajuda', subtitle: 'Como usar, passo a passo (abre no navegador)'),
          ],
        ),
        SecondaryButton('Sair da conta', top: 0, onPressed: () => confirmSignOut(context)),
      ],
    );
  }
}
