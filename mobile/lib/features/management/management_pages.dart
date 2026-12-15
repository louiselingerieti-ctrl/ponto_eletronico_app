import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/layout/cdf_layout.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../profile/profile_page.dart' show openPortalPage;
import '../records/history_model.dart' show clockSp;
import '../session/two_factor_setup_page.dart';
import 'correction_page.dart';
import 'management_models.dart';
import 'management_more_page.dart';
import 'management_widgets.dart';
import 'overtime_models.dart' show minutesText;
import 'overtime_pages.dart';
import 'team_page.dart';

/// Chave do topo para quem gere e também bate ponto: "Meu ponto | Gestão".
/// O número é tudo o que espera decisão (ajustes e hora a mais).
class ModeSwitch extends StatelessWidget {
  const ModeSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.cdf;
    final count = s.managementLocked ? 0 : (s.management?.totalCount ?? 0);
    Widget option(AppMode m, String label) {
      final on = s.mode == m;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          label: m == AppMode.management && count > 0 ? '$label, $count pendentes' : label,
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => s.setMode(m),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              constraints: const BoxConstraints(minHeight: 40),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: on ? c.paper : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                boxShadow: on ? const [BoxShadow(color: Color(0x14000000), blurRadius: 3, offset: Offset(0, 1))] : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label, style: cdfText(13, weight: 700, color: on ? c.ink : c.sub)),
                  if (m == AppMode.management && count > 0) ...[
                    const SizedBox(width: 6),
                    Container(
                      constraints: const BoxConstraints(minWidth: 18),
                      height: 18,
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: c.orange, borderRadius: BorderRadius.circular(9)),
                      child: Text(count > 99 ? '99+' : '$count', style: cdfText(11, weight: 700, color: c.onOrange)),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: ContentWidth(
        child: Container(
          key: const ValueKey('mode-switch'),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: c.line, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [option(AppMode.ponto, 'Meu ponto'), option(AppMode.management, 'Gestão')]),
        ),
      ),
    );
  }
}

/// Sem verificação em duas etapas: a Gestão fica bloqueada (dá para aprovar
/// ajustes pelo celular). Dá para ligar aqui mesmo. "Meu ponto" continua
/// funcionando.
class TwoFactorGate extends StatelessWidget {
  const TwoFactorGate({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.cdf;
    return PageBody(
      onRefresh: s.refresh,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: c.orangeSoft, borderRadius: BorderRadius.circular(15)),
            child: Icon(Lucide.shieldCheck, color: c.orangeStrong, size: 24),
          ),
        ),
        const SizedBox(height: 14),
        const PageIntro(
          'Ative a verificação em duas etapas',
          'Pelo celular dá para aprovar ajustes e hora a mais. Para isso, sua conta precisa do código do app autenticador ao entrar.',
        ),
        const BodyText('Leva uns dois minutos. Você vai precisar da sua senha e de um app autenticador, como o Google Authenticator.'),
        PrimaryButton('Ativar agora', onPressed: () => TwoFactorSetupPage.open(context)),
        TextAction('Prefiro ativar no portal', onPressed: () => openPortalPage(context, '/conta')),
        if (s.hasPonto) const Muted('Seu ponto continua funcionando normalmente em “Meu ponto”.', top: 12),
      ],
    );
  }
}

/// Painel: o que está esperando decisão e como a equipe está agora.
class ManagementDashboard extends StatelessWidget {
  const ManagementDashboard({super.key, required this.onOpenRequests, required this.onOpenTeam});
  final VoidCallback onOpenTeam;
  final ValueChanged<RequestsTab> onOpenRequests;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final m = s.management!;
    final oldest = m.oldest;
    final scope = m.scopeLabel;
    return PageBody(
      onRefresh: () async {
        await m.load();
        return m.error?.message;
      },
      children: [
        PageIntro('Hoje', [if (m.team case final t?) longDate(t.date) else if (!s.hasPonto) 'Olá, ${s.firstName}', if (scope.isNotEmpty) scope].join(' · ')),
        const H2('Para decidir'),
        const SizedBox(height: 10),
        if (m.error != null && !m.loaded)
          ManagementProblem(message: m.error!.message, onRetry: m.load)
        else if (!m.loaded)
          const ManagementLoading('Buscando os pedidos.')
        else ...[
          _CountTile(
            key: const ValueKey('tile-adjustments'),
            count: m.pendingCount,
            title: 'Pedidos de ajuste',
            subtitle: m.pendingCount == 0
                ? 'Nenhum pedido esperando decisão.'
                : oldest == null
                ? 'Esperando decisão'
                : 'O mais antigo é de ${longDate(oldest.workDate).toLowerCase()}',
            onTap: () => onOpenRequests(RequestsTab.adjustments),
          ),
          if (m.overtimeError case final e? when !m.overtimeLoaded)
            ManagementProblem(message: 'Hora a mais: ${e.message}', onRetry: m.load)
          else if (m.overtimeLoaded)
            _CountTile(
              key: const ValueKey('tile-overtime'),
              count: m.overtimeCount,
              title: 'Hora a mais',
              subtitle: m.overtimeCount == 0
                  ? (m.overtime.isEmpty ? 'Nada esperando aprovação.' : 'Nada para você decidir. Toque para consultar.')
                  : '${minutesText(m.overtimeMinutes)} esperando aprovação',
              onTap: () => onOpenRequests(RequestsTab.overtime),
            ),
          const SizedBox(height: 10),
          const H2('Equipe agora'),
          const SizedBox(height: 10),
          TeamSummary(onOpen: onOpenTeam),
        ],
      ],
    );
  }
}

class _CountTile extends StatelessWidget {
  const _CountTile({super.key, required this.count, required this.title, required this.subtitle, required this.onTap});
  final int count;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: c.paper,
        borderRadius: BorderRadius.circular(CdfSize.radiusSurface),
        child: InkWell(
          borderRadius: BorderRadius.circular(CdfSize.radiusSurface),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                SizedBox(
                  width: 44,
                  child: Text('$count', style: cdfText(30, weight: 750, color: c.ink, spacing: -1.2)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: cdfText(15, weight: 700, color: c.ink)),
                      const SizedBox(height: 2),
                      Text(subtitle, style: cdfText(12, color: c.sub, height: 1.4)),
                    ],
                  ),
                ),
                Icon(Lucide.chevronRight, color: c.sub, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum RequestsTab { adjustments, overtime }

/// Pedidos: "Ajustes" e "Hora a mais". A aba vem de fora para o Painel abrir
/// direto na certa.
class ManagementRequestsPage extends StatelessWidget {
  const ManagementRequestsPage({super.key, required this.tab});
  final ValueNotifier<RequestsTab> tab;

  @override
  Widget build(BuildContext context) {
    final m = AppScope.of(context).management!;
    return ValueListenableBuilder<RequestsTab>(
      valueListenable: tab,
      builder: (context, current, _) => PageBody(
        onRefresh: () async {
          await m.load();
          return (m.error ?? m.overtimeError)?.message;
        },
        children: [
          const PageIntro('Pedidos', 'Esperando decisão'),
          _RequestsTabs(
            current: current,
            adjustments: m.loaded ? m.pendingCount : null,
            overtime: m.overtimeLoaded ? m.overtimeCount : null,
            onChanged: (t) => tab.value = t,
          ),
          switch (current) {
            RequestsTab.adjustments => const _AdjustmentQueue(),
            RequestsTab.overtime => const OvertimeQueueView(),
          },
        ],
      ),
    );
  }
}

class _RequestsTabs extends StatelessWidget {
  const _RequestsTabs({required this.current, required this.adjustments, required this.overtime, required this.onChanged});
  final RequestsTab current;
  final int? adjustments;
  final int? overtime;
  final ValueChanged<RequestsTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    Widget tab(RequestsTab value, String label, int? count) {
      final on = current == value;
      final text = count == null ? label : '$label ($count)';
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          label: text,
          excludeSemantics: true,
          child: Material(
            color: on ? c.orangeSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
            child: InkWell(
              key: ValueKey('requests-${value.name}'),
              borderRadius: BorderRadius.circular(11),
              onTap: on ? null : () => onChanged(value),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: CdfSize.minTouch),
                child: Center(
                  child: Text(
                    text,
                    textAlign: TextAlign.center,
                    style: cdfText(14, weight: on ? 800 : 700, color: on ? c.orangeStrong : c.sub),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.paper,
        border: Border.all(color: c.line),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [tab(RequestsTab.adjustments, 'Ajustes', adjustments), tab(RequestsTab.overtime, 'Hora a mais', overtime)]),
    );
  }
}

/// Pedidos de ajuste pendentes.
class _AdjustmentQueue extends StatelessWidget {
  const _AdjustmentQueue();

  @override
  Widget build(BuildContext context) {
    final m = AppScope.of(context).management!;
    final c = context.cdf;
    if (!m.loaded) {
      final e = m.error;
      return e != null ? ManagementProblem(message: e.message, onRetry: m.load) : const ManagementLoading('Buscando os pedidos.');
    }
    if (m.pending.isEmpty) return const NothingToDecide('Quando alguém pedir ajuste do ponto, o pedido aparece aqui.');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Surface(
          child: Column(
            children: [
              for (final (i, a) in m.pending.indexed) ...[if (i > 0) Divider(height: 1, color: c.line), _QueueItem(adjustment: a)],
            ],
          ),
        ),
        if (m.pendingCount > m.pending.length)
          Muted('Mostrando ${m.pending.length} de ${m.pendingCount}. Os demais estão no portal, em Solicitações.'),
      ],
    );
  }
}

class _QueueItem extends StatelessWidget {
  const _QueueItem({required this.adjustment});
  final ManagedAdjustment adjustment;

  @override
  Widget build(BuildContext context) {
    final a = adjustment;
    final c = context.cdf;
    return InkWell(
      key: ValueKey('adjustment-${a.id}'),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AdjustmentDetailPage(adjustment: a))),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(a.personName, style: cdfText(14, weight: 700, color: c.ink)),
                      ),
                      Text(weekdayDate(a.workDate), style: cdfText(12, color: c.sub)),
                    ],
                  ),
                  const SizedBox(height: 3),
                  for (final line in a.describe) Text(line, style: cdfText(13, color: c.ink, height: 1.4)),
                  if (!a.canDecide) ...[const SizedBox(height: 6), Text('Só para consulta', style: cdfText(11, weight: 700, color: c.sub))],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Lucide.chevronRight, color: c.sub, size: 18),
          ],
        ),
      ),
    );
  }
}

/// Um pedido: o que pede, as batidas do dia, o celular e a decisão.
class AdjustmentDetailPage extends StatefulWidget {
  const AdjustmentDetailPage({super.key, required this.adjustment});
  final ManagedAdjustment adjustment;

  @override
  State<AdjustmentDetailPage> createState() => _AdjustmentDetailPageState();
}

class _AdjustmentDetailPageState extends State<AdjustmentDetailPage> {
  Future<AdjustmentDay>? _day;
  bool _busy = false;
  String? _problem;

  ManagedAdjustment get a => widget.adjustment;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _day ??= AppScope.of(context).management!.day(a);
  }

  Future<void> _decide({required bool approve, String? note}) async {
    if (_busy) return;
    final m = AppScope.of(context).management!;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await m.decide(a, approve: approve, note: note);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.of(context).pop();
      messenger?.showSnackBar(SnackBar(content: Text('Pedido de ${a.personName} ${approve ? 'aprovado' : 'recusado'}.')));
    } on ManagementException catch (e) {
      if (!mounted) return;
      setState(() => _problem = e.failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reject() async {
    final note = await DecisionSheet.show<String>(context, RejectSheet(personName: a.personName));
    if (note != null && mounted) await _decide(approve: false, note: note);
  }

  /// Recusar e corrigir: o RH acerta o horário no próprio app.
  Future<void> _correct() async {
    final future = _day;
    AdjustmentDay? day;
    try {
      day = await future;
    } on ManagementException {
      // Sem a chegada ao local, a correção abre do mesmo jeito.
    }
    if (!mounted) return;
    final arrival = day?.presence?.events.where((e) => e.move == PresenceMove.enter).firstOrNull;
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => CorrectionPage(adjustment: a, arrival: arrival)));
    if (done != true || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.of(context).pop();
    messenger?.showSnackBar(SnackBar(content: Text('Pedido de ${a.personName} recusado e horário corrigido.')));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final s = AppScope.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      body: Column(
        children: [
          Expanded(
            child: PageBody(
              children: [
                TextAction('Voltar aos pedidos', onPressed: () => Navigator.of(context).maybePop()),
                PageIntro(
                  a.personName,
                  [longDate(a.workDate), if (a.registrationCode != null) 'Matrícula ${a.registrationCode}'].join(' · '),
                ),
                Surface(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const _Label('Pede'),
                      for (final line in a.describe) Text(line, style: cdfText(14, weight: 650, color: c.ink, height: 1.45)),
                      const SizedBox(height: 6),
                      Text('“${a.reason}”', style: cdfText(13, color: c.sub, height: 1.45)),
                    ],
                  ),
                ),
                FutureBuilder<AdjustmentDay>(
                  future: _day,
                  builder: (context, snap) {
                    if (snap.connectionState != ConnectionState.done) return const ManagementLoading('Buscando as batidas do dia.');
                    if (snap.hasError) {
                      final e = snap.error;
                      return ManagementProblem(
                        message: e is ManagementException ? e.failure.message : ManagementFailure.server.message,
                        onRetry: () async => setState(() => _day = s.management!.day(a)),
                      );
                    }
                    return _DayDetails(adjustment: a, day: snap.data!);
                  },
                ),
                if (_problem case final p?) ProblemNotice(p),
                if (!a.canDecide)
                  const Muted(
                    'Você pode consultar este pedido, mas a decisão é de outra pessoa (por exemplo, quem abriu o pedido não decide).',
                    top: 8,
                  )
                else
                  SecondaryButton('Recusar e corrigir o horário', key: const ValueKey('adjustment-correct'), top: 8, onPressed: _busy ? null : _correct),
              ],
            ),
          ),
          if (a.canDecide)
            Container(
              color: c.paper,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: ContentWidth(
                    child: Row(
                      children: [
                        Expanded(
                          child: DecisionButton('Recusar', key: const ValueKey('adjustment-reject'), tone: DecisionTone.reject, onPressed: _busy ? null : _reject),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DecisionButton(
                            _busy ? 'Enviando…' : 'Aprovar',
                            key: const ValueKey('adjustment-approve'),
                            tone: DecisionTone.approve,
                            onPressed: _busy ? null : () => _decide(approve: true),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(text.toUpperCase(), style: cdfText(11, weight: 700, color: context.cdf.sub, spacing: .5)),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value, {this.tag});
  final String label;
  final String value;
  final String? tag;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: cdfText(13, color: c.sub)),
          ),
          if (tag != null) ...[Text(tag!, style: cdfText(11, weight: 700, color: c.danger)), const SizedBox(width: 8)],
          Text(
            value,
            style: cdfText(13, weight: 700, color: c.ink).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ],
      ),
    );
  }
}

class _DayDetails extends StatelessWidget {
  const _DayDetails({required this.adjustment, required this.day});
  final ManagedAdjustment adjustment;
  final AdjustmentDay day;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final a = adjustment;
    final disregard = {
      for (final i in a.items)
        if (i.kind == AdjustmentItemKind.disregard) ?i.punchId,
    };
    final presence = day.presence;
    final check = checkWithPhone(a, presence);
    final area = presence == null || presence.events.isEmpty ? null : presence.events.first.areaName;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Surface(
          margin: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _Label('Batidas do dia'),
              if (day.punches.isEmpty)
                Text('Nenhuma batida registrada neste dia.', style: cdfText(13, color: c.sub))
              else
                for (final p in day.punches)
                  _Line(
                    p.confirmed ? 'Batida' : 'Batida (sem selfie)',
                    clockSp(p.recordedAt) + (p.workDate != a.workDate ? ' (dia seguinte)' : ''),
                    tag: disregard.contains(p.id) ? 'Pedido: desconsiderar' : null,
                  ),
            ],
          ),
        ),
        if (presence != null)
          if (presence.off)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: c.line.withValues(alpha: .5), borderRadius: BorderRadius.circular(14)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Sem registro do celular', style: cdfText(13, weight: 700, color: c.ink)),
                  const SizedBox(height: 2),
                  Text(
                    'A chegada ao local estava desligada para esta pessoa neste dia. Decida como hoje.',
                    style: cdfText(12.5, color: c.sub, height: 1.45),
                  ),
                ],
              ),
            )
          else ...[
            Surface(
              margin: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Label(area == null ? 'No local, pelo celular' : 'No local, pelo celular · $area'),
                  if (presence.events.isEmpty)
                    Text('O celular não registrou entrada nem saída da área neste dia.', style: cdfText(13, color: c.sub))
                  else
                    for (final e in presence.events) _Line(e.move == PresenceMove.enter ? 'Entrou' : 'Saiu', clockSp(e.at)),
                ],
              ),
            ),
            if (check != null)
              Container(
                key: const ValueKey('presence-check'),
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: switch (check.tone) {
                    CheckTone.ok => c.successBg,
                    CheckTone.warn => c.warnSoft,
                    CheckTone.neutral => c.line.withValues(alpha: .5),
                  },
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      check.title,
                      style: cdfText(
                        13,
                        weight: 700,
                        color: switch (check.tone) {
                          CheckTone.ok => c.success,
                          CheckTone.warn => c.warn,
                          CheckTone.neutral => c.ink,
                        },
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(check.text, style: cdfText(12.5, color: c.ink, height: 1.45)),
                  ],
                ),
              ),
          ],
      ],
    );
  }
}

/// Recusa: o motivo vai para o funcionário (mínimo de 5 caracteres).
class RejectSheet extends StatefulWidget {
  const RejectSheet({super.key, required this.personName});
  final String personName;

  @override
  State<RejectSheet> createState() => _RejectSheetState();
}

class _RejectSheetState extends State<RejectSheet> {
  final _note = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _note.text.trim();
    if (t.length < 5) {
      setState(() => _error = 'Explique o motivo em pelo menos 5 caracteres.');
      return;
    }
    Navigator.of(context).pop(t);
  }

  @override
  Widget build(BuildContext context) {
    return DecisionSheet(
      title: 'Recusar o pedido',
      subtitle: 'Explique a ${widget.personName} por que o pedido foi recusado.',
      children: [
        TextField(
          key: const ValueKey('reject-note'),
          controller: _note,
          minLines: 3,
          maxLines: 5,
          maxLength: 1000,
          autofocus: true,
          style: cdfText(16, color: context.cdf.ink),
          decoration: cdfInput(context, hint: 'Motivo da recusa').copyWith(errorText: _error),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: DecisionButton('Voltar', tone: DecisionTone.plain, onPressed: () => Navigator.of(context).pop()),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DecisionButton('Recusar', key: const ValueKey('reject-confirm'), tone: DecisionTone.reject, onPressed: _submit),
            ),
          ],
        ),
      ],
    );
  }
}

/// Área da Gestão: Painel, Equipe, Pedidos e Mais, cada um com a sua
/// navegação.
enum ManagementTab { dashboard, team, requests, more }

class ManagementArea extends StatefulWidget {
  const ManagementArea({super.key, required this.navBuilder});

  /// Menu inferior (desenhado pelo shell, com o mesmo estilo do app).
  final Widget Function(ManagementTab current, ValueChanged<ManagementTab> onSelect) navBuilder;

  @override
  State<ManagementArea> createState() => ManagementAreaState();
}

class ManagementAreaState extends State<ManagementArea> {
  ManagementTab _tab = ManagementTab.dashboard;
  final _keys = {for (final t in ManagementTab.values) t: GlobalKey<NavigatorState>()};
  bool _nestedCanPop = false;

  /// Aba aberta em Pedidos.
  final _requests = ValueNotifier(RequestsTab.adjustments);

  @override
  void dispose() {
    _requests.dispose();
    super.dispose();
  }

  void _openRequests(RequestsTab t) {
    _requests.value = t;
    _keys[ManagementTab.requests]!.currentState?.popUntil((r) => r.isFirst);
    go(ManagementTab.requests);
  }

  void go(ManagementTab t) {
    final s = AppScope.of(context);
    if (t == ManagementTab.team && !s.managementLocked) unawaited(s.management?.refreshTeam());
    final nav = _keys[t]!.currentState;
    if (t == _tab && nav != null && nav.canPop()) nav.popUntil((r) => r.isFirst);
    setState(() {
      _tab = t;
      _nestedCanPop = _keys[t]!.currentState?.canPop() ?? false;
    });
  }

  void _stackChanged() {
    final can = _keys[_tab]?.currentState?.canPop() ?? false;
    if (can != _nestedCanPop && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _nestedCanPop = can);
      });
    }
  }

  Widget _root(ManagementTab t) => switch (t) {
    ManagementTab.dashboard => ManagementDashboard(onOpenRequests: _openRequests, onOpenTeam: () => go(ManagementTab.team)),
    ManagementTab.team => const TeamPage(),
    ManagementTab.requests => ManagementRequestsPage(tab: _requests),
    ManagementTab.more => const ManagementMorePage(),
  };

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_nestedCanPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _keys[_tab]!.currentState?.maybePop();
      },
      child: Column(
        children: [
          Expanded(
            child: IndexedStack(
              index: _tab.index,
              children: [
                for (final t in ManagementTab.values)
                  ExcludeSemantics(
                    excluding: t != _tab,
                    child: Navigator(
                      key: _keys[t],
                      observers: [_Observer(_stackChanged)],
                      onGenerateRoute: (_) =>
                          MaterialPageRoute<void>(builder: (_) => t == ManagementTab.more ? _root(t) : _Gated(child: _root(t))),
                    ),
                  ),
              ],
            ),
          ),
          widget.navBuilder(_tab, go),
        ],
      ),
    );
  }
}

class _Observer extends NavigatorObserver {
  _Observer(this.onChange);
  final VoidCallback onChange;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => onChange();
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => onChange();
  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => onChange();
}

/// Sem verificação em duas etapas, Painel e Pedidos mostram o aviso; ao
/// atualizar (a pessoa ativou a verificação), a tela certa aparece sozinha.
class _Gated extends StatelessWidget {
  const _Gated({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => AppScope.of(context).managementLocked ? const TwoFactorGate() : child;
}
