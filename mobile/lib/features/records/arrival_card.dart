import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../streak/streak_models.dart';
import 'history_model.dart' show clockSp;

/// A entrada saiu depois da tolerância, mas a pessoa já estava na área a
/// tempo: não é atraso. Quem decide é o servidor (month.arrivals).
class ArrivalCard extends StatelessWidget {
  const ArrivalCard({super.key, required this.arrival});
  final Arrival arrival;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Container(
      key: const ValueKey('arrival-card'),
      margin: const EdgeInsets.only(top: 6, bottom: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.paper, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(16)),
      child: MergeSemantics(
        child: Row(children: [
          Icon(Lucide.mapPinCheck, size: 22, color: c.success),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Atraso não descontado', style: cdfText(14, weight: 800, color: c.success)),
              Text('Localização identificada às ${clockSp(arrival.locatedAt)}, dentro da tolerância.', style: cdfText(13, color: c.ink, height: 1.4)),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// O mesmo aviso logo depois de registrar. Pergunta ao servidor sem segurar a
/// tela: sem resposta (ou sem o que avisar), nada aparece.
class ArrivalNotice extends StatefulWidget {
  const ArrivalNotice({super.key, required this.linkId, required this.date});
  final String linkId, date;

  @override
  State<ArrivalNotice> createState() => _ArrivalNoticeState();
}

class _ArrivalNoticeState extends State<ArrivalNotice> {
  Arrival? _arrival;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    _ask(AppScope.of(context));
  }

  Future<void> _ask(AppServices s) async {
    try {
      final score = await s.callRecords((g, t) => g.myAttendanceScore(t, widget.linkId));
      final found = score?.month.arrivals.where((a) => a.date == widget.date).firstOrNull;
      if (mounted && found != null) setState(() => _arrival = found);
    } on Object {
      // Melhor esforço: o Histórico mostra depois.
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = _arrival;
    return a == null ? const SizedBox.shrink() : Padding(padding: const EdgeInsets.only(top: 12), child: Semantics(liveRegion: true, child: ArrivalCard(arrival: a)));
  }
}
