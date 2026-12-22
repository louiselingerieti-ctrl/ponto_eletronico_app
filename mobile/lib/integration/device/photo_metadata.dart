import 'dart:typed_data';

/// Tira de um JPEG os dados embutidos (localização, modelo do celular, data),
/// sem mexer na imagem. Fica só a orientação: sem ela a foto abriria deitada.
/// O que não for um JPEG reconhecível volta como veio.
Uint8List stripJpegMetadata(Uint8List jpeg) {
  if (jpeg.length < 4 || jpeg[0] != 0xFF || jpeg[1] != 0xD8) return jpeg;
  final kept = BytesBuilder(copy: false);
  int? orientation;
  var i = 2;
  while (i + 4 <= jpeg.length) {
    if (jpeg[i] != 0xFF) return jpeg;
    final marker = jpeg[i + 1];
    if (marker == 0xFF) {
      i++; // preenchimento permitido entre os segmentos
      continue;
    }
    if (marker == 0xDA) {
      // Começa a imagem: o resto vai inteiro.
      final out = BytesBuilder(copy: false)..add(const [0xFF, 0xD8]);
      if (orientation != null && orientation != 1) out.add(_orientationSegment(orientation));
      out
        ..add(kept.takeBytes())
        ..add(Uint8List.sublistView(jpeg, i));
      return out.takeBytes();
    }
    final length = (jpeg[i + 2] << 8) | jpeg[i + 3];
    final end = i + 2 + length;
    if (length < 2 || end > jpeg.length) return jpeg;
    // APP1 (EXIF e XMP), APP13 (IPTC) e comentário (COM) saem; o resto fica.
    if (marker == 0xE1) {
      orientation ??= _orientation(Uint8List.sublistView(jpeg, i + 4, end));
    } else if (marker != 0xED && marker != 0xFE) {
      kept.add(Uint8List.sublistView(jpeg, i, end));
    }
    i = end;
  }
  return jpeg;
}

/// A orientação (1 a 8) do bloco EXIF; null = não informada.
int? _orientation(Uint8List app1) {
  const header = [0x45, 0x78, 0x69, 0x66, 0, 0]; // "Exif\0\0"
  if (app1.length < 14) return null;
  for (var k = 0; k < header.length; k++) {
    if (app1[k] != header[k]) return null;
  }
  final tiff = ByteData.sublistView(app1, 6);
  final Endian endian;
  if (tiff.getUint16(0) == 0x4949) {
    endian = Endian.little;
  } else if (tiff.getUint16(0) == 0x4D4D) {
    endian = Endian.big;
  } else {
    return null;
  }
  final ifd = tiff.getUint32(4, endian);
  if (ifd + 2 > tiff.lengthInBytes) return null;
  final count = tiff.getUint16(ifd, endian);
  for (var k = 0; k < count; k++) {
    final at = ifd + 2 + k * 12;
    if (at + 12 > tiff.lengthInBytes) return null;
    if (tiff.getUint16(at, endian) == 0x0112) {
      final v = tiff.getUint16(at + 8, endian);
      return v >= 1 && v <= 8 ? v : null;
    }
  }
  return null;
}

/// Um EXIF mínimo, só com a orientação.
List<int> _orientationSegment(int orientation) => [
      0xFF, 0xE1, 0x00, 0x22, // APP1, 34 bytes
      0x45, 0x78, 0x69, 0x66, 0, 0, // "Exif\0\0"
      0x4D, 0x4D, 0x00, 0x2A, 0, 0, 0, 8, // TIFF, big-endian, IFD em 8
      0, 1, // um campo
      0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0, // Orientation (SHORT)
      0, 0, 0, 0, // fim
    ];
