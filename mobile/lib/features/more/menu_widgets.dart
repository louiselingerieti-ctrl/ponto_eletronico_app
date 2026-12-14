import 'package:flutter/material.dart';

import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';

/// Rótulo de grupo (Mais e Configurações): caixa alta, pequeno, cinza.
class MenuLabel extends StatelessWidget {
  const MenuLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
        child: Semantics(
          header: true,
          child: Text(text.toUpperCase(), style: cdfText(12, weight: 750, color: context.cdf.sub, spacing: .6)),
        ),
      );
}

/// Grupo de linhas num cartão, com divisória entre elas.
class MenuGroup extends StatelessWidget {
  const MenuGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Material(
        color: c.paper,
        borderRadius: BorderRadius.circular(CdfSize.radiusSurface),
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: c.line),
            child,
          ],
        ]),
      ),
    );
  }
}

/// Linha que abre outra tela: ícone num quadrado laranja claro, título,
/// texto de apoio, valor opcional à direita e a seta.
class MenuRow extends StatelessWidget {
  const MenuRow({super.key, required this.icon, required this.title, this.subtitle, this.value, required this.onTap, this.external = false});
  final IconData icon;
  final String title;
  final String? subtitle;

  /// Valor curto à direita (ex.: saldo do banco, nota do mês).
  final Widget? value;
  final VoidCallback onTap;

  /// Abre fora do app (portal no navegador): ícone de link no lugar da seta.
  final bool external;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final sub = subtitle;
    final v = value;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              MenuIcon(icon),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: cdfText(15, weight: 700, color: c.ink)),
                  if (sub != null) ...[
                    const SizedBox(height: 2),
                    Text(sub, style: cdfText(12, color: c.sub, height: 1.35)),
                  ],
                ]),
              ),
              if (v != null) ...[const SizedBox(width: 8), v],
              const SizedBox(width: 4),
              ExcludeSemantics(
                child: Icon(external ? Lucide.externalLink : Lucide.chevronRight, size: 20, color: c.sub),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Ícone da linha: quadrado de 38 com cantos arredondados.
class MenuIcon extends StatelessWidget {
  const MenuIcon(this.icon, {super.key});
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(color: c.orangeSoft, borderRadius: BorderRadius.circular(12)),
      child: Icon(icon, size: 20, color: c.orangeStrong),
    );
  }
}
