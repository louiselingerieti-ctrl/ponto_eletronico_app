import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'adjustment_model.dart';
import 'history_model.dart';
import 'link_picker.dart';
import 'new_adjustment_page.dart';
import 'own_certificates.dart';
import 'records_models.dart';

/// As solicitações do PRÓPRIO colaborador (como "Minhas solicitações" do
/// portal): pedir a correção de um dia e acompanhar a decisão do RH ou da
/// gestão. Os registros originais nunca mudam. Aqui também se envia o
/// documento que justifica a ausência, que só o RH decide ([OwnCertificates]).
class RealRequestsPage extends StatefulWidget {
  const RealRequestsPage({super.key});

  @override
  State<RealRequestsPage> createState() => _RealRequestsPageState();
}

class _RealRequestsPageState extends State<RealRequestsPage> {
  String? _linkId;
  final _items = <Adjustment>[];
  String? _next;
  bool _loaded = false;
  bool _loading = false;
  RecordsFailure? _error;
  String? _notice;
  String? _problem;
  String? _cancelling;
  int? _sent;

  /// Documentos na tela: com algum, não se diz "Nenhuma solicitação".
  int _certificates = 0;

  AppServices get _s => AppScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final link = _s.link;
    final sent = _s.adjustmentsSent;
    final newSend = _sent != null && sent != _sent;
    _sent = sent;
    if (newSend) {
      _notice = 'Pedido enviado. Você acompanha a decisão aqui.';
      _problem = null;
    }
    if (link != null && (link.employmentLinkId != _linkId || newSend)) {
      _linkId = link.employmentLinkId;
      WidgetsBinding.instance.addPostFrameCallback((_) => _reload());
    }
  }

  /// Cada recarga abre uma nova geração: a busca em andamento da geração
  /// anterior (ex.: "Carregar mais") é descartada, e a nova sempre sai.
  int _gen = 0;

  Future<void> _reload() async {
    _gen++;
    _items.clear();
    _next = null;
    _loaded = false;
    _loading = false;
    await _loadPage(null);
  }

  Future<void> _loadPage(String? cursor) async {
    final linkId = _linkId;
    if (linkId == null || _loading) return;
    final gen = _gen;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _s.callRecords((g, t) => g.adjustments(t, linkId, cursor: cursor));
      if (!mounted || gen != _gen) return;
      setState(() {
        _items.addAll(page.items);
        _next = page.nextCursor;
        _loaded = true;
      });
    } on RecordsException catch (e) {
      if (mounted && gen == _gen) setState(() => _error = e.failure);
    } finally {
      if (mounted && gen == _gen) setState(() => _loading = false);
    }
  }

  Future<String?> _refresh() async {
    final problem = await _s.refresh();
    if (mounted) await _reload();
    return problem ?? _error?.message;
  }

  /// O envio avisa o AppServices (adjustmentSent); a lista se recarrega em
  /// didChangeDependencies.
  Future<void> _new() async {
    final link = _s.link;
    if (link == null) return;
    await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => NewAdjustmentPage(employmentLinkId: link.employmentLinkId)));
  }

  Future<void> _cancel(Adjustment a) async {
    if (_cancelling != null) return;
    setState(() {
      _cancelling = a.id;
      _problem = null;
      _notice = null;
    });
    try {
      await _s.callRecords((g, t) => g.cancelAdjustment(t, a.id));
      if (mounted) setState(() => _notice = 'Pedido cancelado.');
    } on RecordsException catch (e) {
      if (mounted) setState(() => _problem = e.failure.message);
    } finally {
      if (mounted) setState(() => _cancelling = null);
      if (mounted) await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final children = <Widget>[
      const PageIntro('Minhas solicitações', 'Corrija o seu ponto ou envie um documento que justifica a ausência.'),
      const LinkPicker(),
    ];
    final notice = _notice;
    final problem = _problem;
    if (notice != null) {
      children.add(Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Semantics(liveRegion: true, child: StatusBadge(notice, tone: BadgeTone.ok, icon: Lucide.check))));
    }
    if (problem != null) {
      children.add(Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Semantics(liveRegion: true, child: StatusBadge(problem, tone: BadgeTone.pending, icon: Lucide.circleAlert))));
    }
    if (s.punch?.attendance == null) {
      children.add(Note(s.punch?.error?.message ?? 'Buscando os seus dados.'));
    } else if (s.link == null) {
      children.addAll(const [
        _Empty('Sua conta não está ligada a um funcionário', 'Peça ao RH para ligar o seu cadastro à sua conta.'),
      ]);
    } else {
      children.add(PrimaryButton('Pedir correção', top: 0, onPressed: _new));
      children.add(OwnCertificates(
        employmentLinkId: s.link!.employmentLinkId,
        today: s.punch!.attendance!.today,
        round: _gen,
        onCount: (n) => setState(() => _certificates = n),
      ));
      children.add(const SizedBox(height: 8));
      final error = _error;
      if (_loaded && _items.isEmpty && error == null && _certificates == 0) {
        children.add(const _Empty('Nenhuma solicitação ainda', 'Se uma batida ficou faltando ou saiu errada, use “Pedir correção”.'));
      }
      for (final a in _items) {
        children.add(_AdjustmentCard(a, cancelling: _cancelling == a.id, onCancel: _cancelling == null ? () => _cancel(a) : null));
      }
      if (error != null) {
        children.addAll([
          const SizedBox(height: 12),
          StatusBadge(error.message, tone: BadgeTone.pending, icon: Lucide.circleAlert),
          SecondaryButton('Tentar de novo', onPressed: _loading ? null : () => _loadPage(_items.isEmpty ? null : _next)),
        ]);
      } else if (_loading) {
        children.add(const Padding(padding: EdgeInsets.only(top: 16), child: Note('Buscando as suas solicitações.')));
      } else if (_next != null) {
        children.add(SecondaryButton('Carregar mais', onPressed: () => _loadPage(_next)));
      }
    }
    children.add(const Note('Uma solicitação não muda os registros originais: o RH ou a gestão analisa o pedido, e a correção aprovada aparece no seu histórico.'));
    return PageBody(onRefresh: _refresh, children: children);
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.title, this.text);
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32),
      child: Column(children: [
        Icon(Lucide.inbox, size: 40, color: c.sub),
        const SizedBox(height: 18),
        Text(title, textAlign: TextAlign.center, style: cdfText(14, weight: 700, color: c.ink)),
        const SizedBox(height: 6),
        Text(text, textAlign: TextAlign.center, style: cdfText(12, color: c.sub, height: 1.5)),
      ]),
    );
  }
}

class _AdjustmentCard extends StatelessWidget {
  const _AdjustmentCard(this.a, {required this.cancelling, required this.onCancel});
  final Adjustment a;
  final bool cancelling;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final decided = a.decidedByName != null && a.decidedAt != null && a.status != AdjustmentStatus.pending && !a.selfConfirmed;
    final tone = a.status == AdjustmentStatus.approved ? BadgeTone.ok : BadgeTone.pending;
    return Surface(
      margin: const EdgeInsets.only(top: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(shortDay(a.workDate), style: cdfText(15, weight: 700, color: c.ink))),
          StatusBadge(a.statusLabel, tone: tone, small: true),
        ]),
        const SizedBox(height: 8),
        for (final line in describeItems(a)) Text(line, style: cdfText(14, weight: 600, color: c.ink)),
        const SizedBox(height: 6),
        Text(a.reason, style: cdfText(14, color: c.sub, height: 1.4)),
        const SizedBox(height: 6),
        Text('${a.selfConfirmed ? 'Confirmada' : 'Enviada'} em ${dateTimeSp(a.createdAt)}${a.createdByEmployee ? '' : ' por ${a.createdByName}'}', style: cdfText(12, color: c.sub)),
        if (decided) Text('${a.status.label} por ${a.decidedByName} em ${dateTimeSp(a.decidedAt!)}', style: cdfText(12, color: c.sub)),
        if (a.decisionNote != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(a.decisionNote!, style: cdfText(14, color: c.ink, height: 1.4))),
        if (a.rejectedAndCorrected)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('O RH aplicou a correção certa no seu ponto deste dia. Ela aparece logo acima, como "Correção do RH".', style: cdfText(13, color: c.ink, height: 1.4)),
          ),
        if (a.canCancel) TextAction(cancelling ? 'Cancelando…' : 'Cancelar pedido', onPressed: onCancel),
      ]),
    );
  }
}
