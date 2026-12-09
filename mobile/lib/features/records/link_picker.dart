import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';

/// Vínculo (empresa · estabelecimento) quando a pessoa tem mais de um.
class LinkPicker extends StatelessWidget {
  const LinkPicker({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final links = s.links;
    final current = s.link;
    if (links.length < 2 || current == null) return const SizedBox.shrink();
    final c = context.cdf;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const FieldLabel('Vínculo'),
        DropdownButtonFormField<String>(
          initialValue: current.employmentLinkId,
          isExpanded: true,
          decoration: cdfInput(context),
          style: cdfText(14, color: c.ink),
          items: [
            for (final l in links)
              DropdownMenuItem(
                value: l.employmentLinkId,
                child: Text(l.establishmentName == null ? l.companyName : '${l.companyName} · ${l.establishmentName}', overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) {
            if (v != null) s.chooseLink(v);
          },
        ),
      ]),
    );
  }
}
