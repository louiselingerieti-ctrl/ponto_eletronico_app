import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../punch/punch_models.dart';
import '../punch/punch_roles.dart';
import '../records/history_model.dart' show clockSp;
import '../registration/register_page.dart' show PhotoFrame;
import '../registration/registration_models.dart';
import 'attempt_models.dart';

/// Confirma com uma foto a saída que a pessoa começou dentro da área e não
/// terminou: vale na hora, sem solicitação. A hora é a do servidor.
class ConfirmAttemptPage extends StatefulWidget {
  const ConfirmAttemptPage({super.key, required this.attempt, required this.linkId, required this.role});
  final UnfinishedAttempt attempt;
  final String linkId;

  /// Que batida é, pela ordem do dia.
  final PunchRole? role;

  @override
  State<ConfirmAttemptPage> createState() => _ConfirmAttemptPageState();
}

class _ConfirmAttemptPageState extends State<ConfirmAttemptPage> {
  CapturedPhoto? _photo;
  String? _problem;
  bool _busy = false;

  /// Confirmada: a hora que valeu.
  DateTime? _done;

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A câmera abre logo: a pessoa já tocou em "Confirmar".
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_take()));
  }

  Future<void> _take() async {
    if (_busy || !mounted) return;
    final punch = AppScope.of(context).punch;
    if (punch == null) return;
    setState(() {
      _busy = true;
      _photo = null;
      _problem = null;
    });
    final r = await punch.takePhoto();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _photo = r.photo;
      _problem = r.photo == null ? (r.problem ?? SelfieProblem.unavailable).message : null;
    });
  }

  Future<void> _confirm() async {
    final s = AppScope.of(context), bytes = _photo?.bytes;
    final punch = s.punch, unfinished = s.unfinished;
    if (_busy || bytes == null || punch == null || unfinished == null) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    final r = await unfinished.confirm(widget.attempt, bytes, alreadyCounts: () async {
      await punch.reload();
      return punch.selfConfirmedAt(widget.linkId, widget.attempt.confirmableAt!);
    });
    if (mounted) {
      setState(() {
        _busy = false;
        _done = r.at;
        _problem = r.problem;
        if (r.retakePhoto) _photo = null;
      });
    }
    // O dia, os alarmes, o histórico e o aviso do início seguem a jornada nova.
    if (r.at != null) {
      await punch.reload();
      await unfinished.refresh();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: context.cdf.bg,
        body: SafeArea(child: PageBody(children: _done == null ? _asking(context) : _confirmed(context, _done!))),
      );

  List<Widget> _asking(BuildContext context) {
    final time = clockSp(widget.attempt.confirmableAt!);
    final photo = _photo;
    return [
      PageIntro('Confirme com uma foto', 'Vai valer: ${widget.role?.label ?? 'Ponto'}, $time'),
      PhotoFrame(caption: photo == null ? 'A câmera frontal abre ao tocar no botão' : 'Foto capturada', photo: photo, accepted: photo != null),
      if (_problem case final p?)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: StatusBadge(p, tone: BadgeTone.pending, icon: Lucide.circleAlert)),
        ),
      if (photo == null)
        PrimaryButton(_busy ? 'Abrindo a câmera…' : 'Tirar foto', onPressed: _busy ? null : _take)
      else ...[
        PrimaryButton(_busy ? 'Confirmando…' : 'Confirmar $time', onPressed: _busy ? null : _confirm),
        SecondaryButton('Tirar outra foto', top: 10, onPressed: _busy ? null : _take),
      ],
      Align(alignment: Alignment.centerLeft, child: TextAction('Voltar', onPressed: _busy ? null : () => Navigator.of(context).maybePop())),
      const Note('A foto pode ser vista por você e pelo RH, que é avisado desta confirmação. O app só confere se há um rosto na foto; não faz reconhecimento facial.'),
    ];
  }

  List<Widget> _confirmed(BuildContext context, DateTime at) {
    final c = context.cdf;
    return [
      const SizedBox(height: 48),
      Center(child: Icon(Lucide.circleCheck, size: 44, color: c.success)),
      const SizedBox(height: 16),
      Semantics(
        header: true,
        liveRegion: true,
        child: Text('${widget.role?.label ?? 'Batida'} confirmada às ${clockSp(at)}', textAlign: TextAlign.center, style: cdfText(28, weight: 650, color: c.ink, height: 1.2)),
      ),
      const SizedBox(height: 8),
      Text('Já vale. Não precisa de solicitação.', textAlign: TextAlign.center, style: cdfText(14, color: c.sub)),
      PrimaryButton('Voltar ao início', top: 24, onPressed: () => Navigator.of(context).maybePop()),
    ];
  }
}
