import 'dart:async';

import 'package:flutter/material.dart';

import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import 'leave_early.dart';
import 'punch_controller.dart';
import 'punch_models.dart';

/// Tela do alarme do ponto: abre em tela cheia quando o alarme toca (por
/// cima da tela bloqueada, como o despertador). O som é da notificação do
/// alarme; esta tela só oferece os botões. Fecha junto quando o som para
/// (confere a cada [alarmScreenCheck]) e nunca passa de [alarmScreenMax].
class AlarmPage extends StatefulWidget {
  const AlarmPage({super.key, required this.controller, required this.alarm});
  final PunchController controller;
  final AlarmScreenData alarm;

  @override
  State<AlarmPage> createState() => _AlarmPageState();
}

/// De quanto em quanto tempo a tela confere se o som ainda toca.
const alarmScreenCheck = Duration(seconds: 3);

/// Teto da tela aberta (o som para em [alarmRingFor]; folga para o atraso).
const alarmScreenMax = Duration(seconds: 70);

class _AlarmPageState extends State<AlarmPage> {
  Timer? _timeout;
  Timer? _watch;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _timeout = Timer(alarmScreenMax, () => _close(widget.controller.alarmTimedOut));
    _watch = Timer.periodic(alarmScreenCheck, (_) async {
      if (_busy) return;
      if (!await widget.controller.stillRinging(widget.alarm)) unawaited(_close(widget.controller.alarmTimedOut));
    });
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _watch?.cancel();
    super.dispose();
  }

  Future<void> _close(Future<void> Function() action) async {
    if (_busy) return;
    _busy = true;
    _timeout?.cancel();
    _watch?.cancel();
    await action();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.alarm;
    final c = CdfColors.dark;
    final now = widget.controller.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: c.bg,
        body: Container(
          decoration: BoxDecoration(
            gradient: RadialGradient(center: const Alignment(0, -.5), radius: 1.1, colors: [c.orangeSoft, c.bg]),
          ),
          child: SafeArea(
            // Celular pequeno ou letra grande: rola em vez de cortar os botões.
            child: LayoutBuilder(builder: (context, box) => SingleChildScrollView(child: ConstrainedBox(constraints: BoxConstraints(minHeight: box.maxHeight), child: IntrinsicHeight(child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('PONTO CASA DO FUTURO', textAlign: TextAlign.center, style: cdfText(13, weight: 700, color: c.sub, spacing: .4)),
                const SizedBox(height: 28),
                Center(
                  child: Container(
                    width: 112,
                    height: 112,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: c.orange.withValues(alpha: .16)),
                    child: Icon(Lucide.clock, size: 54, color: c.orange),
                  ),
                ),
                const SizedBox(height: 24),
                Text('${two(now.hour)}:${two(now.minute)}', textAlign: TextAlign.center, style: cdfText(64, weight: 800, color: c.ink, height: 1)),
                const SizedBox(height: 12),
                Semantics(
                  header: true,
                  child: Text(a.title, textAlign: TextAlign.center, style: cdfText(22, weight: 800, color: c.ink)),
                ),
                const SizedBox(height: 4),
                Text(a.subtitle, textAlign: TextAlign.center, style: cdfText(14, color: c.sub)),
                if (a.reason case final r? when r.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(color: c.paper, borderRadius: BorderRadius.circular(20)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Lucide.messageSquare, size: 15, color: c.orange),
                        const SizedBox(width: 8),
                        Flexible(child: Text('Motivo: $r', maxLines: 2, overflow: TextOverflow.ellipsis, style: cdfText(13, weight: 600, color: c.ink))),
                      ]),
                    ),
                  ),
                ],
                const Spacer(),
                _AlarmButton(
                  key: const ValueKey('alarm-register'),
                  label: a.asksToStay ? 'Bater a saída agora' : 'Registrar ponto',
                  background: c.orange,
                  foreground: c.onOrange,
                  onPressed: () => _close(() => widget.controller.alarmRegister(a)),
                ),
                if (a.asksToStay) ...[
                  const SizedBox(height: 12),
                  _AlarmButton(
                    key: const ValueKey('alarm-stay'),
                    label: 'Vou ficar até mais tarde',
                    background: c.paper,
                    foreground: c.ink,
                    onPressed: () => _close(() => widget.controller.alarmStay(a)),
                  ),
                ],
                if (a.asksIfBack) ...[
                  const SizedBox(height: 12),
                  _AlarmButton(
                    key: const ValueKey('alarm-leave'),
                    label: stayOutLabel,
                    background: c.paper,
                    foreground: c.ink,
                    onPressed: () => _close(() => widget.controller.alarmLeave(a)),
                  ),
                ],
                if (a.canSnooze) ...[
                  const SizedBox(height: 12),
                  _AlarmButton(
                    label: 'Adiar ${snoozeFor.inMinutes} min',
                    background: c.paper,
                    foreground: c.ink,
                    onPressed: () => _close(() => widget.controller.alarmSnooze(a)),
                  ),
                ],
                const SizedBox(height: 8),
                SizedBox(
                  height: CdfSize.minTouch,
                  child: TextButton(
                    onPressed: () => _close(() => widget.controller.alarmDismiss(a)),
                    child: Text('Dispensar', style: cdfText(15, weight: 700, color: c.sub)),
                  ),
                ),
              ]),
            ))))),
          ),
        ),
      ),
    );
  }
}

class _AlarmButton extends StatelessWidget {
  const _AlarmButton({super.key, required this.label, required this.background, required this.foreground, required this.onPressed});
  final String label;
  final Color background, foreground;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 58,
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: background,
            foregroundColor: foreground,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          ),
          onPressed: onPressed,
          child: Text(label, style: cdfText(17, weight: 800, color: foreground)),
        ),
      );
}
