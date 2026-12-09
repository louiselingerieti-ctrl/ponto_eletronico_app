import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// Avatar redondo da pessoa: a foto da ficha quando houver; senão (ou se a
/// imagem não abrir) as iniciais.
class PersonAvatar extends StatelessWidget {
  const PersonAvatar({super.key, required this.initials, this.photo, this.size = 40});
  final String initials;
  final Uint8List? photo;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c.orangeSoft, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(initials, style: cdfText(size * 0.3, weight: 700, color: c.ink)),
    );
    final p = photo;
    if (p == null) return fallback;
    return ClipOval(
      child: Image.memory(
        p,
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}
