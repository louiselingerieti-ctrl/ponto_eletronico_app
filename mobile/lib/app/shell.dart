import 'dart:async';

import 'package:flutter/material.dart';

import '../features/areas/areas_page.dart';
import '../features/history/history_page.dart';
import '../features/home/home_page.dart';
import '../features/management/management_pages.dart';
import '../features/more/more_page.dart';
import '../features/profile/profile_page.dart';
import '../features/punch/punch_controller.dart';
import '../features/registration/register_page.dart';
import '../features/records/new_adjustment_page.dart';
import '../features/requests/new_request_page.dart';
import '../features/requests/requests_page.dart';
import '../features/session/device_login_widgets.dart';
import '../features/streak/streak_page.dart';
import '../shared/icons/lucide.dart';
import '../shared/layout/cdf_layout.dart';
import '../shared/theme/tokens.dart';
import '../shared/widgets/person_avatar.dart';
import '../features/registration/registration_controller.dart';
import 'app_services.dart';

/// Ordem fixa do menu: Início · Histórico · + Registrar · Solicitações · Mais.
/// Áreas não é aba: abre pelo Início (e pelo Perfil) com Início selecionado.
/// Mais reúne Meu perfil, Banco de horas, Ofensiva, Configurações e Ajuda.
enum AppTab { home, history, register, requests, more }

/// Estrutura principal: cabeçalho fixo, cinco áreas com navegação própria
/// (estado preservado) e menu inferior obrigatório.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  static AppShellState of(BuildContext context) =>
      context.findAncestorStateOfType<AppShellState>()!;

  @override
  State<AppShell> createState() => AppShellState();
}

class AppShellState extends State<AppShell> with WidgetsBindingObserver {
  AppTab _tab = AppTab.home;
  AppTab get tab => _tab;

  /// As áreas ficam vivas fora da tela: a que mostra dado que o RH pode mudar
  /// (o banco de horas) escuta aqui para buscar de novo quando volta à tela.
  final areaShown = AreaShown();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) areaShown.notify();
  }

  final _keys = {for (final t in AppTab.values) t: GlobalKey<NavigatorState>()};
  late final _observers = {for (final t in AppTab.values) t: _StackObserver(_onStackChanged)};
  bool _nestedCanPop = false;

  /// Deslizar a tela troca de área (PageView, recurso nativo do Flutter).
  final _pages = PageController();

  /// Ponto real: o toque num aviso do ponto abre o + Registrar.
  PunchController? _punch;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.of(context);
    if (s.takeDeviceInvite()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(showDeviceLoginInvite(context));
      });
    }
    final p = s.punch;
    if (identical(p, _punch)) return;
    _punch?.removeListener(_openRegisterIfAsked);
    _punch = p?..addListener(_openRegisterIfAsked);
    // O toque pode ter aberto o app antes desta tela existir (login).
    WidgetsBinding.instance.addPostFrameCallback((_) => _openRegisterIfAsked());
  }

  void _openRegisterIfAsked() {
    if (!mounted) return;
    if (_punch?.takeOpenHome() == true) {
      _keys[AppTab.home]!.currentState?.popUntil((r) => r.isFirst);
      _go(AppTab.home, tapped: true);
    }
    if (_punch?.takeOpenRegister() != true) return;
    _keys[AppTab.register]!.currentState?.popUntil((r) => r.isFirst);
    _go(AppTab.register, tapped: true);
  }

  @override
  void dispose() {
    _punch?.removeListener(_openRegisterIfAsked);
    _pages.dispose();
    bankRequest.dispose();
    WidgetsBinding.instance.removeObserver(this);
    areaShown.dispose();
    super.dispose();
  }

  /// A página mudou por deslize (ou pelo menu): o menu acompanha.
  void _onPageChanged(int i) {
    final t = AppTab.values[i];
    if (t == _tab) return;
    final from = _tab;
    setState(() {
      _tab = t;
      _nestedCanPop = _keys[t]!.currentState?.canPop() ?? false;
    });
    _registerFollows(from, t, tapped: false, swiped: true);
    areaShown.notify();
  }

  /// + Registrar começa pela localização ao entrar e descarta a sessão ao
  /// sair (uma gravação em curso termina e o resultado fica guardado).
  /// [swiped]: chegou deslizando, o que ainda não é querer bater o ponto.
  void _registerFollows(AppTab from, AppTab to, {required bool tapped, bool swiped = false}) {
    final r = AppScope.of(context).registration;
    if (from == AppTab.register && to != AppTab.register) r.leave();
    if (to != AppTab.register) return;
    // Tocar no + recomeça a validação; chegar deslizando só começa se nada
    // estiver em andamento.
    if (tapped || r.step == RegStep.idle) r.begin(deliberate: !swiped);
  }

  /// Leva o PageView até a área: animação curta para a vizinha; troca direta
  /// para as distantes (sem passar pelas do meio) e com movimento reduzido.
  void _showPage(AppTab t) {
    if (!_pages.hasClients) return;
    final current = (_pages.page ?? _pages.initialPage.toDouble()).round();
    if (current == t.index) return;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!reduce && (current - t.index).abs() == 1) {
      _pages.animateToPage(t.index,
          duration: const Duration(milliseconds: 220), curve: const Cubic(0.65, 0, 0.35, 1));
    } else {
      _pages.jumpToPage(t.index);
    }
  }

  void _onStackChanged() {
    final can = _keys[_tab]?.currentState?.canPop() ?? false;
    if (can != _nestedCanPop && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _nestedCanPop = can);
      });
    }
  }

  /// Toque no menu. Tocar na área já aberta volta ao início dela.
  void goTab(AppTab t) => _go(t, tapped: false);

  void _go(AppTab t, {required bool tapped}) {
    final nav = _keys[t]!.currentState;
    if (t == _tab && nav != null && nav.canPop()) {
      nav.popUntil((r) => r.isFirst);
    }
    final from = _tab;
    setState(() {
      _tab = t;
      _nestedCanPop = _keys[t]!.currentState?.canPop() ?? false;
    });
    _showPage(t);
    _registerFollows(from, t, tapped: tapped);
    if (from != t) areaShown.notify();
  }

  /// Toque no item do menu (inclusive o +).
  void _tap(AppTab t) => _go(t, tapped: true);

  /// Áreas autorizadas: abre dentro do Início (Início fica selecionado).
  void openAreas() => _openIn(AppTab.home, const AreasPage());

  /// Minha ofensiva: abre dentro do Início (o sol fica no cabeçalho).
  void openStreak() => _openIn(AppTab.home, const StreakPage());

  /// Meu perfil (foto do cabeçalho): abre dentro do Mais, sobre a lista.
  void openProfile() {
    _keys[AppTab.more]!.currentState?.popUntil((r) => r.isFirst);
    _openIn(AppTab.more, const ProfilePage());
  }

  /// Banco de horas (Mais): o Histórico já na visão "Banco de horas".
  /// O pedido fica guardado até o Histórico existir e atendê-lo.
  final bankRequest = ValueNotifier<bool>(false);

  void openBank() {
    _keys[AppTab.history]!.currentState?.popUntil((r) => r.isFirst);
    bankRequest.value = true;
    goTab(AppTab.history);
  }

  /// "Relatar um problema" (e o aviso de batida esquecida do histórico, já
  /// com o dia [workDate] e a dica [hint], ou o de ponto não finalizado, com a
  /// hora [time]): nova solicitação, dentro de Solicitações.
  void openNewRequest({String? workDate, String? hint, String? time}) {
    final s = AppScope.of(context);
    final link = s.link;
    if (s.realMode) {
      // Sem vínculo carregado, a lista mostra o motivo; a tela de
      // solicitação da demonstração nunca abre no modo real.
      if (link == null) return goTab(AppTab.requests);
      return _openIn(AppTab.requests, NewAdjustmentPage(employmentLinkId: link.employmentLinkId, workDate: workDate, hint: hint, time: time));
    }
    _openIn(AppTab.requests, const NewRequestPage());
  }

  /// Vai para a área e abre a página nela. A área que ainda não foi aberta
  /// só ganha o seu Navigator depois do próximo quadro.
  void _openIn(AppTab t, Widget page) {
    goTab(t);
    // Troca direta (sem animação): a área precisa existir já no próximo quadro.
    if (_pages.hasClients && (_pages.page ?? -1).round() != t.index) _pages.jumpToPage(t.index);
    void push() => _keys[t]!.currentState?.push(MaterialPageRoute<void>(builder: (_) => page));
    if (_keys[t]!.currentState != null) {
      push();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) push();
      });
    }
  }

  /// "Voltar ao início": fecha o que estiver aberto na área atual e vai para
  /// a primeira área.
  void backToHome() {
    _keys[_tab]!.currentState?.popUntil((r) => r.isFirst);
    goTab(AppTab.home);
  }

  static Widget _root(AppTab t) => switch (t) {
        AppTab.home => const HomePage(),
        AppTab.history => const HistoryPage(),
        AppTab.register => const RegisterPage(),
        AppTab.requests => const RequestsPage(),
        AppTab.more => const MorePage(),
      };

  /// Gestão (quem gere pessoas): Painel, Pedidos e Mais.
  final _management = GlobalKey<ManagementAreaState>();

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    // "Gestão" no lugar de "Meu ponto": o ponto fica guardado (estado
    // preservado), só sai da tela. Quem só gere nunca vê o ponto.
    final managing = s.mode == AppMode.management;
    final management = s.canManage
        ? ManagementArea(
            key: _management,
            navBuilder: (current, onSelect) => ManagementNav(current: current, onSelect: onSelect),
          )
        : null;
    return PopScope(
      // Voltar do Android fecha detalhe/formulário antes de sair da área.
      // Na Gestão, quem trata o voltar é a própria área.
      canPop: managing || !_nestedCanPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !managing) _keys[_tab]!.currentState?.maybePop();
      },
      child: Scaffold(
        // O conteúdo rola por baixo da faixa transparente onde o círculo
        // central sobe; PageBody compensa com o respiro inferior.
        extendBody: !managing,
        body: SafeArea(
          bottom: false,
          child: Column(children: [
            BrandHeader(
              onAvatar: managing ? () => _management.currentState?.go(ManagementTab.more) : openProfile,
              // O sol em todas as áreas, na tela principal delas (não sobre um
              // detalhe nem sobre a própria Minha ofensiva, que abre no Início).
              onSun: managing || _nestedCanPop ? null : openStreak,
            ),
            if (s.hasPonto && s.canManage) const ModeSwitch(),
            Expanded(
              child: !s.hasPonto && management != null
                  ? management
                  : IndexedStack(
                      index: managing && management != null ? 1 : 0,
                      children: [
                        TickerMode(
                          enabled: !managing,
                          child: ExcludeSemantics(excluding: managing, child: _pontoPages()),
                        ),
                        ?management,
                      ],
                    ),
            ),
          ]),
        ),
        bottomNavigationBar: managing ? null : CdfBottomNav(current: _tab, onSelect: _tap),
      ),
    );
  }

  Widget _pontoPages() {
    return PageView(
                controller: _pages,
                onPageChanged: _onPageChanged,
                // Dentro de um detalhe ou formulário, deslizar não troca de
                // área (evita sair sem querer); o menu continua funcionando.
                physics: _nestedCanPop
                    ? const NeverScrollableScrollPhysics()
                    : const PageScrollPhysics(),
                children: [
                  for (final t in AppTab.values)
                    // Mantém o estado da área fora da tela (rascunho, rolagem).
                    _KeepAlive(
                      // Áreas fora de foco saem da árvore de acessibilidade.
                      child: ExcludeSemantics(
                        excluding: t != _tab,
                        // Contêiner próprio: a barreira das rotas aninhadas
                        // (BlockSemantics) não pode apagar o cabeçalho.
                        child: Semantics(
                          container: true,
                          explicitChildNodes: true,
                          child: Navigator(
                            key: _keys[t],
                            observers: [_observers[t]!],
                            onGenerateRoute: (_) =>
                                MaterialPageRoute<void>(builder: (_) => _root(t)),
                          ),
                        ),
                      ),
                    ),
                ],
              );
  }
}

/// Avisa que uma área entrou na tela (menu, deslize ou volta ao app); quem
/// escuta confere em [AppShellState.tab] se é a sua.
class AreaShown extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// Menu da Gestão: Painel, Equipe, Pedidos e Mais (mesmo estilo do menu do app).
class ManagementNav extends StatelessWidget {
  const ManagementNav({super.key, required this.current, required this.onSelect});
  final ManagementTab current;
  final ValueChanged<ManagementTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final labelLine = MediaQuery.textScalerOf(context).scale(16);
    final itemHeight = (8 + CdfSize.icon + 5 + labelLine + 1).clamp(50.0, double.infinity);
    final s = AppScope.of(context);
    final waiting = s.managementLocked ? 0 : (s.management?.totalCount ?? 0);
    Widget item(ManagementTab t, IconData icon, String label, {int count = 0}) => Expanded(
          child: _NavItem(icon: icon, label: label, selected: current == t, center: false, count: count, onTap: () => onSelect(t)),
        );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        key: const ValueKey('management-nav'),
        decoration: BoxDecoration(color: c.paper, border: Border(top: BorderSide(color: c.line))),
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 8),
        child: ContentWidth(
          child: SizedBox(
            height: itemHeight,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              item(ManagementTab.dashboard, Lucide.house, 'Painel'),
              item(ManagementTab.team, Lucide.clock, 'Equipe'),
              item(ManagementTab.requests, Lucide.inbox, 'Pedidos', count: waiting),
              item(ManagementTab.more, Lucide.ellipsis, 'Mais'),
            ]),
          ),
        ),
      ),
      const DemoFooter(),
    ]);
  }
}

/// O PageView descarta páginas fora da tela; isto as mantém vivas.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _StackObserver extends NavigatorObserver {
  _StackObserver(this.onChange);
  final VoidCallback onChange;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => onChange();
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => onChange();
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => onChange();
  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => onChange();
}

/// Marca + avatar (abre o perfil). Sem relógio/bateria: a barra é a do sistema.
class BrandHeader extends StatelessWidget {
  const BrandHeader({super.key, this.onAvatar, this.onSun});
  final VoidCallback? onAvatar;

  /// Com valor e com a ofensiva carregada, o sol aparece à esquerda da foto.
  final VoidCallback? onSun;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final l = CdfLayout.of(context);
    final initials = onAvatar == null ? null : AppScope.of(context).initials;
    final sun = onSun;
    final score = sun == null ? null : AppScope.of(context).attendanceScore;
    return Padding(
      padding: EdgeInsets.fromLTRB(l.hPad, l.headerTop, l.hPad, l.headerBottom),
      child: ContentWidth(child: Row(children: [
        Semantics(
          label: 'Casa do Futuro',
          image: true,
          child: ClipOval(
            child: Image.asset('assets/brand/logo.png', width: 38, height: 38, fit: BoxFit.cover),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: ExcludeSemantics(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Casa do Futuro', style: cdfText(14, weight: 700, color: c.ink)),
              const SizedBox(height: 3),
              Text('Meu espaço', style: cdfText(12, color: c.sub)),
            ]),
          ),
        ),
        if (sun != null && score != null) ...[
          SunChip(score: score, onTap: sun),
          const SizedBox(width: 6),
        ],
        if (initials != null)
          Semantics(
            button: true,
            label: 'Abrir perfil',
            excludeSemantics: true,
            // Círculo visual de 40 (protótipo) numa área de toque de 48.
            child: InkResponse(
              onTap: onAvatar,
              radius: 24,
              child: SizedBox(
                width: CdfSize.minTouch,
                height: CdfSize.minTouch,
                child: Center(
                  child: PersonAvatar(key: const ValueKey('avatar-header'), initials: initials, photo: AppScope.of(context).photo?.bytes),
                ),
              ),
            ),
          ),
      ])),
    );
  }
}

/// Menu inferior: Início, Histórico, + Registrar, Solicitações, Mais.
/// O círculo laranja (52, contorno 4 na cor da superfície) sobe ~24 acima
/// dos outros ícones; o rótulo "Registrar" fica na mesma linha dos demais.
class CdfBottomNav extends StatelessWidget {
  const CdfBottomNav({super.key, required this.current, required this.onSelect});
  final AppTab current;
  final ValueChanged<AppTab> onSelect;

  static const _overhang = 24.0;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    // Altura acompanha a escala de texto do sistema (mínimo 50, protótipo).
    final labelLine = MediaQuery.textScalerOf(context).scale(16);
    final itemHeight = (8 + CdfSize.icon + 5 + labelLine + 1).clamp(50.0, double.infinity);
    Widget item(AppTab t, IconData icon, String label) => Expanded(
          child: _NavItem(
            icon: icon,
            label: label,
            selected: current == t,
            center: t == AppTab.register,
            onTap: () => onSelect(t),
          ),
        );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Stack(clipBehavior: Clip.none, children: [
        Container(
          margin: const EdgeInsets.only(top: _overhang),
          decoration: BoxDecoration(
            color: c.paper,
            border: Border(top: BorderSide(color: c.line)),
          ),
          padding: const EdgeInsets.fromLTRB(6, 10, 6, 8),
          // Em tela larga, os cinco itens ficam na coluna central (não se
          // espalham pela largura toda); o fundo da barra ocupa tudo.
          child: ContentWidth(
            child: SizedBox(
              height: itemHeight,
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                item(AppTab.home, Lucide.house, 'Início'),
                item(AppTab.history, Lucide.listChecks, 'Histórico'),
                item(AppTab.register, Lucide.plus, 'Registrar'),
                item(AppTab.requests, Lucide.messageSquare, 'Solicitações'),
                item(AppTab.more, Lucide.ellipsis, 'Mais'),
              ]),
            ),
          ),
        ),
        // Círculo central na pilha externa: a parte que sobe acima da barra
        // também recebe toque. Fundo do círculo 6 acima do rótulo.
        Positioned(
          top: _overhang + 10 + itemHeight - 8 - labelLine - 6 - 52,
          left: 0,
          right: 0,
          child: Center(
            child: ExcludeSemantics(
              child: GestureDetector(
                onTap: () => onSelect(AppTab.register),
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: c.orange,
                    shape: BoxShape.circle,
                    border: Border.all(color: c.paper, width: 4),
                    boxShadow: const [
                      BoxShadow(color: Color(0x2E000000), blurRadius: 12, offset: Offset(0, 4)),
                    ],
                  ),
                  alignment: Alignment.center,
                  // Ícone de 24, cor do texto sobre laranja, igual no estado ativo.
                  child: Icon(Lucide.plus, size: 24, color: c.onOrange),
                ),
              ),
            ),
          ),
        ),
      ]),
      const DemoFooter(),
    ]);
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.center,
    required this.onTap,
    this.count = 0,
  });
  final IconData icon;
  final String label;
  final bool selected;
  final bool center;

  /// Número sobre o ícone (0 = sem número).
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    // O rótulo "Registrar" é sempre na cor do texto (protótipo); os demais
    // ficam em cinza quando não selecionados.
    final labelStyle = cdfText(11,
        weight: selected ? 700 : 400,
        color: selected || center ? c.ink : c.sub,
        height: 16 / 11);
    final text = Text(label, style: labelStyle, maxLines: 1, overflow: TextOverflow.visible, softWrap: false);

    // Rótulo sempre no mesmo lugar (8 do fundo, linha de 16). O círculo do
    // item central é desenhado pela barra (CdfBottomNav).
    Widget content;
    if (center) {
      content = Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Align(alignment: Alignment.bottomCenter, child: text),
      );
    } else {
      content = Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
          Stack(clipBehavior: Clip.none, children: [
            Icon(icon, size: CdfSize.icon, color: selected ? c.orange : c.sub),
            if (count > 0)
              Positioned(
                left: 13,
                top: -6,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 16),
                  height: 16,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: c.orange, borderRadius: BorderRadius.circular(8)),
                  child: Text(count > 99 ? '99+' : '$count',
                      textScaler: TextScaler.noScaling, style: cdfText(10, weight: 700, color: c.onOrange)),
                ),
              ),
          ]),
          const SizedBox(height: 5),
          text,
        ]),
      );
    }

    return Semantics(
      button: true,
      selected: selected,
      label: count > 0 ? '$label, $count pendentes' : label,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        containedInkWell: true,
        highlightShape: BoxShape.rectangle,
        // Área de toque inclui o círculo que sobe acima da barra.
        child: SizedBox.expand(child: content),
      ),
    );
  }
}

/// Rodapé: na apresentação identifica os dados fictícios; com a conta real
/// não há o que avisar e fica só o respiro da área segura do sistema.
class DemoFooter extends StatelessWidget {
  const DemoFooter({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    if (AppScope.of(context).realMode) {
      return Container(width: double.infinity, color: c.paper, child: const SafeArea(top: false, child: SizedBox(height: 4)));
    }
    return Container(
      width: double.infinity,
      color: c.paper,
      child: SafeArea(
        top: false,
        child: Padding(
          // Em tela baixa fica mais fino, mas não some: identifica os dados
          // fictícios.
          padding: EdgeInsets.all(CdfLayout.of(context).isShort ? 4 : 9),
          child: Text('Demonstração • dados fictícios', textAlign: TextAlign.center, style: cdfText(11, color: c.sub)),
        ),
      ),
    );
  }
}
