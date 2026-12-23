import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'certificate_file_page.dart';
import 'certificate_models.dart';
import 'history_model.dart' show dateTimeSp;
import 'new_certificate_page.dart';
import 'records_models.dart';

/// Em Minhas solicitações: o botão "Enviar documento" e os documentos que a
/// própria pessoa enviou. Busca separada das correções: se uma falha, a outra
/// continua. Com o servidor ainda sem a rota, não mostra nada.
class OwnCertificates extends StatefulWidget {
  const OwnCertificates({super.key, required this.employmentLinkId, required this.today, required this.round, required this.onCount});
  final String employmentLinkId;
  final String today;

  /// Muda quando a tela recarrega (puxar para atualizar).
  final int round;
  final ValueChanged<int> onCount;

  @override
  State<OwnCertificates> createState() => _OwnCertificatesState();
}

class _OwnCertificatesState extends State<OwnCertificates> {
  final _items = <Certificate>[];
  String? _next;

  /// null = ainda não se sabe se o servidor tem a rota.
  bool? _available;
  RecordsFailure? _error;
  String? _notice;
  String? _problem;
  String? _cancelling;
  bool _loadingMore = false;
  int _gen = 0;

  AppServices get _s => AppScope.of(context);

  @override
  void initState() {
    super.initState();
    // Na rodada 0 a tela ainda vai pedir a primeira busca (rodada 1): não busca duas vezes.
    if (widget.round > 0) WidgetsBinding.instance.addPostFrameCallback((_) => _reload());
  }

  @override
  void didUpdateWidget(OwnCertificates old) {
    super.didUpdateWidget(old);
    if (old.employmentLinkId == widget.employmentLinkId && old.round == widget.round) return;
    if (old.employmentLinkId != widget.employmentLinkId) {
      _items.clear();
      _notice = null;
      _problem = null;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _reload());
  }

  Future<void> _reload() => _load(null);

  /// Cada recarga abre uma geração nova; a resposta atrasada da anterior é descartada.
  Future<void> _load(String? cursor) async {
    if (!mounted) return;
    final gen = cursor == null ? ++_gen : _gen;
    if (cursor != null) setState(() => _loadingMore = true);
    try {
      final page = await _s.callRecords((g, t) => g.certificates(t, widget.employmentLinkId, cursor: cursor));
      if (!mounted || gen != _gen) return;
      setState(() {
        _error = null;
        _available = page != null;
        if (cursor == null) _items.clear();
        _items.addAll(page?.items ?? const []);
        _next = page?.nextCursor;
      });
      widget.onCount(_items.length);
    } on RecordsException catch (e) {
      if (mounted && gen == _gen) setState(() => _error = e.failure);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// [again] = o envio recusado que a pessoa vai refazer.
  Future<void> _new([Certificate? again]) async {
    final sent = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => NewCertificatePage(employmentLinkId: widget.employmentLinkId, today: widget.today, again: again)));
    if (!mounted || sent != true) return;
    setState(() {
      _notice = 'Documento enviado. Você acompanha a decisão do RH aqui.';
      _problem = null;
    });
    await _reload();
  }

  Future<void> _cancel(Certificate a) async {
    if (_cancelling != null) return;
    setState(() {
      _cancelling = a.id;
      _notice = null;
      _problem = null;
    });
    try {
      await _s.callRecords((g, t) => g.cancelCertificate(t, a.id));
      if (mounted) setState(() => _notice = 'Envio cancelado. O arquivo foi apagado.');
    } on RecordsException catch (e) {
      if (mounted) setState(() => _problem = e.failure.message);
    } finally {
      if (mounted) setState(() => _cancelling = null);
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (_available == false || (_available == null && error == null) || _s.certificatePicker == null) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_available == true) SecondaryButton('Enviar documento', top: 8, onPressed: () => _new()),
      if (_notice case final n?)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: StatusBadge(n, tone: BadgeTone.ok, icon: Lucide.check)),
        ),
      if (_problem case final p?)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: StatusBadge(p, tone: BadgeTone.pending, icon: Lucide.circleAlert)),
        ),
      if (error != null) ...[
        const SizedBox(height: 12),
        const StatusBadge('Não foi possível carregar os seus documentos agora.', tone: BadgeTone.pending, icon: Lucide.circleAlert),
        SecondaryButton('Buscar os documentos de novo', top: 8, onPressed: _reload),
      ],
      for (final a in _items)
        _CertificateCard(
          a,
          cancelling: _cancelling == a.id,
          onCancel: _cancelling == null ? () => _cancel(a) : null,
          onOpen: () => Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => CertificateFilePage(certificate: a))),
          onResend: () => _new(a),
        ),
      if (_next != null && error == null) SecondaryButton('Carregar mais documentos', onPressed: _loadingMore ? null : () => _load(_next)),
    ]);
  }
}

class _CertificateCard extends StatelessWidget {
  const _CertificateCard(this.a, {required this.cancelling, required this.onCancel, required this.onOpen, required this.onResend});
  final Certificate a;
  final bool cancelling;
  final VoidCallback? onCancel;
  final VoidCallback onOpen;
  final VoidCallback onResend;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final decidedAt = a.status == CertificateStatus.approved || a.status == CertificateStatus.rejected ? a.decidedAt : null;
    Widget text(String t) => Padding(padding: const EdgeInsets.only(top: 4), child: Text(t, style: cdfText(14, color: c.ink, height: 1.4)));
    return Surface(
      margin: const EdgeInsets.only(top: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(a.validKindLabel, style: cdfText(15, weight: 700, color: c.ink))),
          StatusBadge(a.statusLabel, tone: a.status == CertificateStatus.approved ? BadgeTone.ok : BadgeTone.pending, small: true),
        ]),
        const SizedBox(height: 8),
        Text(a.validPeriod, style: cdfText(14, weight: 600, color: c.ink)),
        const SizedBox(height: 6),
        Text('Enviado em ${dateTimeSp(a.createdAt)}', style: cdfText(12, color: c.sub)),
        if (decidedAt != null)
          Text('${a.status.label}${a.decidedByName == null ? '' : ' por ${a.decidedByName}'} em ${dateTimeSp(decidedAt)}', style: cdfText(12, color: c.sub)),
        if (a.adjusted) text('O RH aprovou com ajuste. Você enviou ${[if (a.kindAdjusted) a.sentKindLabel, if (a.periodAdjusted) a.sentPeriod].join(', ')}.'),
        if (a.decisionNote case final n?) text(n),
        if (a.status == CertificateStatus.approved && a.validHours != null && !a.leaveCancelled) text('Horas abonadas: não são descontadas do seu banco.'),
        if (a.leaveCancelled)
          text(a.validHours != null
              ? 'Depois, o RH cancelou este abono. As horas voltaram a contar no seu ponto.'
              : 'Depois, o RH cancelou este afastamento. Os dias voltaram a contar no seu ponto.'),
        Wrap(spacing: 16, children: [
          if (a.hasFile) IntrinsicWidth(child: TextAction('Ver arquivo', onPressed: onOpen)),
          if (a.canCancel) IntrinsicWidth(child: TextAction(cancelling ? 'Cancelando…' : 'Cancelar envio', onPressed: onCancel)),
          if (a.status == CertificateStatus.rejected) IntrinsicWidth(child: TextAction('Enviar de novo', onPressed: onResend)),
        ]),
      ]),
    );
  }
}
