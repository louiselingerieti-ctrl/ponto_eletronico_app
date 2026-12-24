import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../app/shell.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../../shared/widgets/person_avatar.dart';
import '../profile/profile_page.dart';
import '../profile/settings_page.dart';
import '../records/hour_bank_model.dart';
import '../schedule/month_schedule_page.dart';
import '../streak/streak_page.dart';
import 'menu_widgets.dart';

/// Mais: o que não está no menu de baixo. O cartão da pessoa abre o Meu
/// perfil; depois vêm Minha escala, Banco de horas, Ofensiva, Configurações e Ajuda.
class MorePage extends StatefulWidget {
  const MorePage({super.key});

  @override
  State<MorePage> createState() => _MorePageState();
}

class _MorePageState extends State<MorePage> {
  String? _linkId;

  /// Saldo do banco do vínculo escolhido; null enquanto não veio, quando a
  /// empresa não usa banco ou quando a busca falhou (a linha fica sem valor).
  int? _balance;
  int _gen = 0;

  AppServices get _s => AppScope.of(context);

  /// Ao voltar para o Mais, o saldo é buscado de novo: o RH pode ter aprovado algo.
  AppShellState? _shell;
  void _onAreaShown() {
    if (mounted && _shell?.tab == AppTab.more) _loadBalance();
  }

  @override
  void dispose() {
    _shell?.areaShown.removeListener(_onAreaShown);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shell = context.findAncestorStateOfType<AppShellState>();
    if (!identical(shell, _shell)) {
      _shell?.areaShown.removeListener(_onAreaShown);
      _shell = shell?..areaShown.addListener(_onAreaShown);
    }
    final link = _s.realMode && _s.hasPonto ? _s.link : null;
    if (link != null && link.employmentLinkId != _linkId) {
      _linkId = link.employmentLinkId;
      _balance = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadBalance());
    }
  }

  /// Melhor esforço: sem o saldo, a linha continua abrindo o banco.
  Future<void> _loadBalance() async {
    final linkId = _linkId;
    if (linkId == null || !mounted) return;
    final gen = ++_gen;
    try {
      final links = await _s.callRecords((g, t) => g.myHourBank(t));
      if (!mounted || gen != _gen) return;
      final mine = links?.where((b) => b.employmentLinkId == linkId).firstOrNull;
      setState(() => _balance = mine != null && mine.configured ? mine.balanceMinutes : null);
    } on Object {
      // Fica sem o valor.
    }
  }

  Future<String?> _refresh() async {
    final problem = await _s.refresh();
    await _loadBalance();
    return problem;
  }

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final c = context.cdf;
    final score = s.hasPonto ? s.attendanceScore : null;
    final balance = _balance;
    final link = s.link;
    final place = [link?.companyName ?? s.companyName, link?.establishmentName]
        .whereType<String>()
        .where((t) => t.isNotEmpty)
        .join(' · ');
    final bank = s.realMode && s.hasPonto;
    return PageBody(onRefresh: _refresh, children: [
      const PageIntro('Mais', 'Perfil, escala, banco de horas e configurações', spokenTitle: 'Tela Mais'),
      PersonCard(key: const ValueKey('more-profile'), place: place, onTap: () => _push(const ProfilePage())),
      if (bank || score != null) ...[
        const MenuLabel('Acompanhar'),
        MenuGroup(children: [
          if (bank)
            MenuRow(
              key: const ValueKey('more-schedule'),
              icon: Lucide.calendarClock,
              title: 'Minha escala',
              subtitle: 'Horários e folgas do mês, dia por dia',
              onTap: () => _push(const MonthSchedulePage()),
            ),
          if (bank)
            MenuRow(
              key: const ValueKey('more-bank'),
              icon: Lucide.piggyBank,
              title: 'Banco de horas',
              subtitle: 'Saldo até ontem e o que aguarda aprovação',
              value: balance == null
                  ? null
                  : Text(formatDelta(balance),
                      style: cdfText(14, weight: 800, color: balance < 0 ? c.danger : c.success)),
              onTap: () => AppShell.of(context).openBank(),
            ),
          if (score != null)
            MenuRow(
              key: const ValueKey('more-streak'),
              icon: Lucide.sun,
              title: 'Ofensiva e assiduidade',
              subtitle: score.title,
              value: score.month.score == null
                  ? null
                  : Text('Nota ${score.month.score}', style: cdfText(14, weight: 800, color: c.ink)),
              onTap: () => _push(const StreakPage()),
            ),
        ]),
      ],
      const MenuLabel('Conta e app'),
      MenuGroup(children: [
        MenuRow(
          key: const ValueKey('more-settings'),
          icon: Lucide.settings,
          title: 'Configurações',
          subtitle: 'Senha, avisos e preferências',
          onTap: () => _push(const SettingsPage()),
        ),
        if (s.realMode)
          MenuRow(
            key: const ValueKey('more-help'),
            icon: Lucide.circleHelp,
            title: 'Ajuda',
            subtitle: 'Como usar, passo a passo (abre no navegador)',
            external: true,
            onTap: () => openPortalPage(context, '/ajuda'),
          ),
      ]),
      SecondaryButton('Sair da conta', top: 0, onPressed: () => confirmSignOut(context)),
    ]);
  }
}

/// A pessoa no topo de Mais (do ponto e da Gestão): abre o Meu perfil.
class PersonCard extends StatelessWidget {
  const PersonCard({super.key, required this.place, required this.onTap});

  /// Empresa e estabelecimento; vazio = não mostra.
  final String place;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.cdf;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Material(
        color: c.paper,
        borderRadius: BorderRadius.circular(CdfSize.radiusSurface),
        clipBehavior: Clip.antiAlias,
        child: Semantics(
          button: true,
          label: 'Ver meu perfil: ${s.fullName}',
          excludeSemantics: true,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(children: [
                PersonAvatar(initials: s.initials, photo: s.photo?.bytes, size: 56),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.fullName, style: cdfText(17, weight: 750, color: c.ink)),
                    if (place.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(place, style: cdfText(12, color: c.sub, height: 1.35)),
                    ],
                    const SizedBox(height: 4),
                    Text('Ver meu perfil', style: cdfText(13, weight: 700, color: c.orangeStrong)),
                  ]),
                ),
                Icon(Lucide.chevronRight, size: 20, color: c.sub),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
