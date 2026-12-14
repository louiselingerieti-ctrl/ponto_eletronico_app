import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/layout/cdf_layout.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../records/history_model.dart' show clockSp;
import 'management_models.dart';

/// Chave do topo para quem gere e também bate ponto: "Meu ponto | Gestão".
/// O número é o total de pedidos esperando decisão.
class ModeSwitch extends StatelessWidget {
  const ModeSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.cdf;
    final count = s.managementLocked ? 0 : (s.management?.pendingCount ?? 0);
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

String _weekdayDate(String workDate) {
  const days = ['Seg', 'Ter', 'Qua', 'Qui', 'Sex', 'Sáb', 'Dom'];
  final d = DateTime.parse('${workDate}T12:00:00Z');
  return '${days[d.weekday - 1]} · ${workDate.substring(8, 10)}/${workDate.substring(5, 7)}';
}

String _longDate(String workDate) {
  const days = ['Segunda', 'Terça', 'Quarta', 'Quinta', 'Sexta', 'Sábado', 'Domingo'];
  final d = DateTime.parse('${workDate}T12:00:00Z');
  return '${days[d.weekday - 1]}, ${workDate.substring(8, 10)}/${workDate.substring(5, 7)}';
}

/// Sem verificação em duas etapas: a Gestão fica bloqueada (dá para aprovar
/// ajustes pelo celular). "Meu ponto" continua funcionando.
class TwoFactorGate extends StatelessWidget {
  const TwoFactorGate({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.cdf;
    return PageBody(
      onRefresh: s.refresh,
      children: [
        Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: c.orangeSoft, borderRadius: BorderRadius.circular(15)),
          child: Icon(Lucide.shieldCheck, color: c.orangeStrong, size: 24),
        ),
        const SizedBox(height: 14),
        const PageIntro(
          'Ative a verificação em duas etapas',
          'Pelo celular dá para aprovar ajustes. Para isso, sua conta precisa do código do app autenticador ao entrar.',
        ),
        const BodyText('Ative no portal, em Minha conta. Depois volte aqui e puxe a tela para baixo para atualizar.'),
        PrimaryButton('Abrir no portal', onPressed: () => _openOrCopy(context, s, '/conta')),
        if (s.hasPonto) const Muted('Seu ponto continua funcionando normalmente em “Meu ponto”.', top: 12),
      ],
    );
  }
}

Future<void> _openOrCopy(BuildContext context, AppServices s, String path) async {
  if (await s.openPortal(path)) return;
  final url = s.portalPage(path).toString();
  await Clipboard.setData(ClipboardData(text: url));
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('Não deu para abrir o navegador. Link copiado: $url')));
  }
}

/// Painel: o que está esperando decisão.
class ManagementDashboard extends StatelessWidget {
  const ManagementDashboard({super.key, required this.onOpenRequests});
  final VoidCallback onOpenRequests;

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
        PageIntro('Para decidir', [if (!s.hasPonto) 'Olá, ${s.firstName}', if (scope.isNotEmpty) scope].join(' · ')),
        if (m.error != null && !m.loaded)
          _Problem(message: m.error!.message, onRetry: m.load)
        else if (!m.loaded)
          const _Loading('Buscando os pedidos.')
        else ...[
          _CountTile(
            key: const ValueKey('tile-adjustments'),
            count: m.pendingCount,
            title: 'Pedidos de ajuste',
            subtitle: m.pendingCount == 0
                ? 'Nenhum pedido esperando decisão.'
                : oldest == null
                ? 'Esperando decisão'
                : 'O mais antigo é de ${_longDate(oldest.workDate).toLowerCase()}',
            onTap: onOpenRequests,
          ),
          const Muted('Cadastros, escalas, relatórios e AFD continuam no portal.', top: 4),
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

class _Loading extends StatelessWidget {
  const _Loading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 28),
    child: Column(
      children: [
        SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5, color: context.cdf.orange)),
        Muted(text, top: 12),
      ],
    ),
  );
}

class _Problem extends StatelessWidget {
  const _Problem({required this.message, required this.onRetry});
  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        liveRegion: true,
        child: StatusBadge(message, tone: BadgeTone.pending, icon: Lucide.circleAlert),
      ),
      SecondaryButton('Tentar de novo', onPressed: onRetry),
    ],
  );
}

/// Fila de pedidos pendentes.
class AdjustmentQueuePage extends StatelessWidget {
  const AdjustmentQueuePage({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppScope.of(context).management!;
    final c = context.cdf;
    return PageBody(
      onRefresh: () async {
        await m.load();
        return m.error?.message;
      },
      children: [
        PageIntro('Pedidos de ajuste', m.loaded ? '${m.pendingCount} esperando decisão' : 'Esperando decisão'),
        if (m.error != null && !m.loaded)
          _Problem(message: m.error!.message, onRetry: m.load)
        else if (!m.loaded)
          const _Loading('Buscando os pedidos.')
        else if (m.pending.isEmpty)
          Surface(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Lucide.circleCheck, color: c.success),
                const SizedBox(height: 8),
                const H2('Nada para decidir'),
                const Muted('Quando alguém pedir ajuste do ponto, o pedido aparece aqui.', top: 4),
              ],
            ),
          )
        else
          Surface(
            child: Column(
              children: [
                for (final (i, a) in m.pending.indexed) ...[if (i > 0) Divider(height: 1, color: c.line), _QueueItem(adjustment: a)],
              ],
            ),
          ),
        if (m.loaded && m.pendingCount > m.pending.length)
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
                      Text(_weekdayDate(a.workDate), style: cdfText(12, color: c.sub)),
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
    final note = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.cdf.paper,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (_) => RejectSheet(personName: a.personName),
    );
    if (note != null) await _decide(approve: false, note: note);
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
                  [_longDate(a.workDate), if (a.registrationCode != null) 'Matrícula ${a.registrationCode}'].join(' · '),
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
                    if (snap.connectionState != ConnectionState.done) return const _Loading('Buscando as batidas do dia.');
                    if (snap.hasError) {
                      final e = snap.error;
                      return _Problem(
                        message: e is ManagementException ? e.failure.message : ManagementFailure.server.message,
                        onRetry: () async => setState(() => _day = s.management!.day(a)),
                      );
                    }
                    return _DayDetails(adjustment: a, day: snap.data!);
                  },
                ),
                if (_problem != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Semantics(
                      liveRegion: true,
                      child: StatusBadge(_problem!, tone: BadgeTone.pending, icon: Lucide.circleAlert),
                    ),
                  ),
                if (!a.canDecide)
                  const Muted(
                    'Você pode consultar este pedido, mas a decisão é de outra pessoa (por exemplo, quem abriu o pedido não decide).',
                    top: 8,
                  )
                else
                  TextAction(
                    'Recusar e corrigir: abrir no portal',
                    onPressed: _busy ? null : () => _openOrCopy(context, s, '/solicitacoes?pedido=${a.id}'),
                  ),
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
                          child: FilledButton(
                            key: const ValueKey('adjustment-reject'),
                            onPressed: _busy ? null : _reject,
                            style: FilledButton.styleFrom(
                              backgroundColor: c.danger,
                              foregroundColor: c.paper,
                              minimumSize: const Size.fromHeight(CdfSize.minTouch),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CdfSize.radiusButton)),
                              textStyle: cdfText(14, weight: 650),
                            ),
                            child: const Text('Recusar'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton(
                            key: const ValueKey('adjustment-approve'),
                            onPressed: _busy ? null : () => _decide(approve: true),
                            style: FilledButton.styleFrom(
                              backgroundColor: c.orange,
                              foregroundColor: c.onOrange,
                              minimumSize: const Size.fromHeight(CdfSize.minTouch),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CdfSize.radiusButton)),
                              textStyle: cdfText(14, weight: 650),
                            ),
                            child: Text(_busy ? 'Enviando…' : 'Aprovar'),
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
    final c = context.cdf;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: c.line, borderRadius: BorderRadius.circular(4)),
              ),
            ),
            const SizedBox(height: 12),
            const H2('Recusar o pedido', size: 18),
            Muted('Explique a ${widget.personName} por que o pedido foi recusado.', top: 4),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('reject-note'),
              controller: _note,
              minLines: 3,
              maxLines: 5,
              maxLength: 1000,
              autofocus: true,
              style: cdfText(16, color: c.ink),
              decoration: cdfInput(context, hint: 'Motivo da recusa').copyWith(errorText: _error),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            Row(
              children: [
                Expanded(child: SecondaryButton('Voltar', top: 8, onPressed: () => Navigator.of(context).pop())),
                const SizedBox(width: 10),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: FilledButton(
                      key: const ValueKey('reject-confirm'),
                      onPressed: _submit,
                      style: FilledButton.styleFrom(
                        backgroundColor: c.danger,
                        foregroundColor: c.paper,
                        minimumSize: const Size.fromHeight(CdfSize.minTouch),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CdfSize.radiusButton)),
                        textStyle: cdfText(14, weight: 650),
                      ),
                      child: const Text('Recusar'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Área da Gestão: Painel, Pedidos e Perfil, cada um com a sua navegação.
enum ManagementTab { dashboard, requests, profile }

class ManagementArea extends StatefulWidget {
  const ManagementArea({super.key, required this.profile, required this.navBuilder});

  /// A tela de Perfil do app (a mesma de "Meu ponto").
  final Widget profile;

  /// Menu inferior (desenhado pelo shell, com o mesmo estilo do app).
  final Widget Function(ManagementTab current, ValueChanged<ManagementTab> onSelect) navBuilder;

  @override
  State<ManagementArea> createState() => ManagementAreaState();
}

class ManagementAreaState extends State<ManagementArea> {
  ManagementTab _tab = ManagementTab.dashboard;
  final _keys = {for (final t in ManagementTab.values) t: GlobalKey<NavigatorState>()};
  bool _nestedCanPop = false;

  void go(ManagementTab t) {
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
    ManagementTab.dashboard => ManagementDashboard(onOpenRequests: () => go(ManagementTab.requests)),
    ManagementTab.requests => const AdjustmentQueuePage(),
    ManagementTab.profile => widget.profile,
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
                          MaterialPageRoute<void>(builder: (_) => t == ManagementTab.profile ? _root(t) : _Gated(child: _root(t))),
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
/// atualizar (a pessoa ativou no portal), a tela certa aparece sozinha.
class _Gated extends StatelessWidget {
  const _Gated({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => AppScope.of(context).managementLocked ? const TwoFactorGate() : child;
}
