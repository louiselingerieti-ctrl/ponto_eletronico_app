import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../app/shell.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../punch/lunch_return.dart' show civilOf, punchNowWindow;
import '../records/history_model.dart' show clockSp, shortDay;
import 'unfinished_controller.dart';

/// Lembra a pessoa do ponto que ela começou e não terminou. Some quando há um
/// ponto que vale perto do horário, quando ela pede a correção ou quando diz
/// que não era para bater.
class UnfinishedCard extends StatelessWidget {
  const UnfinishedCard({super.key, required this.controller});
  final UnfinishedController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([controller, AppScope.of(context).punch]),
        builder: (context, _) {
          final s = AppScope.of(context);
          final link = s.link;
          final group = controller.latestOf(link?.employmentLinkId);
          if (link == null || group.isEmpty) return const SizedBox.shrink();
          final c = context.cdf;
          final first = group.first, last = group.last;
          final time = clockSp(first.openedAt);
          final today = first.workDate == s.punch?.attendance?.today;
          // Passados 30 minutos, bater agora registraria outro horário.
          final now = s.punch?.civilNow();
          final canPunchNow = today && link.canPunch && now != null && !now.isAfter(civilOf(last.lastAt).add(punchNowWindow));
          final why = last.problem == null ? '' : '${last.problem!.text}. ';
          return Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: Material(
              key: const ValueKey('unfinished-punch'),
              color: c.paper,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(CdfSize.radiusSurface),
                side: BorderSide(color: c.orange, width: 2),
              ),
              child: Padding(
                padding: const EdgeInsets.all(CdfSize.surfacePadding),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Semantics(
                    liveRegion: true,
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(color: c.orangeSoft, borderRadius: BorderRadius.circular(16)),
                        child: Icon(Lucide.circleAlert, size: CdfSize.icon, color: c.orange),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          H2('Seu ponto ${today ? '' : 'de ${shortDay(first.workDate)} '}das $time não foi finalizado', size: 21),
                          BodyText('Você parou ${last.stoppedAt}. ${why}Ele ainda não vale.', top: 4),
                        ]),
                      ),
                    ]),
                  ),
                  if (controller.failed)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: StatusBadge('Não foi possível guardar a sua resposta. Tente de novo.', tone: BadgeTone.pending, icon: Lucide.circleAlert),
                    ),
                  PrimaryButton('Pedir correção para $time', onPressed: () => AppShell.of(context).openNewRequest(workDate: first.workDate, time: time)),
                  if (canPunchNow) SecondaryButton('Bater o ponto agora', top: 10, onPressed: () => AppShell.of(context).goTab(AppTab.register)),
                  TextAction('Não era para bater', onPressed: controller.busy ? null : () => unawaited(controller.dismiss(group))),
                ]),
              ),
            ),
          );
        },
      );
}
