import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable;

import 'certificate_kinds.dart';

/// Documento que o PRÓPRIO colaborador envia para justificar dias de ausência
/// (/v1/me/medical-certificates), com as mesmas regras e textos do portal. Quem
/// decide é o RH. O nome "certificate" vem de quando só havia atestado médico.

enum CertificateStatus {
  pending('Em análise'),
  approved('Aprovado'),
  rejected('Recusado'),
  cancelled('Cancelado');

  const CertificateStatus(this.label);
  final String label;
}

/// Algumas horas de um dia só: a hora em que saiu e a em que voltou (HH:MM).
typedef CertificateHours = ({String startsAt, String endsAt});

@immutable
class Certificate {
  const Certificate({
    required this.id,
    required this.kind,
    required this.startsOn,
    required this.endsOn,
    required this.status,
    required this.createdAt,
    required this.hasFile,
    required this.canCancel,
    this.hours,
    this.approvedKind,
    this.approvedStartsOn,
    this.approvedEndsOn,
    this.approvedHours,
    this.leaveCancelled = false,
    this.decisionNote,
    this.decidedByName,
    this.decidedAt,
  });

  final String id;

  /// O motivo que a pessoa enviou; null = um que esta versão ainda não conhece.
  final CertificateKind? kind;

  /// O motivo que o RH aprovou, só quando é outro (aprovado com ajuste).
  final CertificateKind? approvedKind;

  /// Como a pessoa enviou (dias civis AAAA-MM-DD, os dois incluídos).
  final String startsOn;
  final String endsOn;

  /// null = dias inteiros.
  final CertificateHours? hours;

  /// O período que o RH aprovou; diferente do enviado = aprovado com ajuste.
  final String? approvedStartsOn;
  final String? approvedEndsOn;
  final CertificateHours? approvedHours;
  final CertificateStatus status;
  final DateTime createdAt;

  /// false = o arquivo foi apagado (envio cancelado).
  final bool hasFile;
  final bool canCancel;

  /// O RH cancelou depois, o afastamento ou o abono de horas que este documento criou.
  final bool leaveCancelled;
  final String? decisionNote;
  final String? decidedByName;
  final DateTime? decidedAt;

  bool get kindAdjusted => approvedKind != null && approvedKind != kind;
  bool get periodAdjusted => approvedStartsOn != null && (approvedStartsOn != startsOn || approvedEndsOn != endsOn || approvedHours != hours);
  bool get adjusted => kindAdjusted || periodAdjusted;
  String get statusLabel => adjusted ? 'Aprovado com ajuste' : status.label;

  /// O motivo que vale: o aprovado, quando há; senão o enviado.
  String get validKindLabel => (approvedKind ?? kind)?.label ?? 'Documento';
  String get sentKindLabel => kind?.label ?? 'Documento';

  /// O período que vale: o aprovado, quando há; senão o enviado.
  CertificateHours? get validHours => approvedStartsOn == null ? hours : approvedHours;
  String get validPeriod => certificatePeriod(approvedStartsOn ?? startsOn, approvedEndsOn ?? endsOn, validHours);
  String get sentPeriod => certificatePeriod(startsOn, endsOn, hours);
}

@immutable
class CertificatePage {
  const CertificatePage({required this.items, this.nextCursor});
  final List<Certificate> items;
  final String? nextCursor;
}

/// O arquivo como o servidor devolve. Só em memória: nunca gravado no aparelho.
@immutable
class CertificateFile {
  const CertificateFile({required this.bytes, required this.mime});
  final Uint8List bytes;
  final String mime;
  bool get isPdf => mime == 'application/pdf';
}

/// O arquivo escolhido, pronto para enviar.
@immutable
class PickedCertificate {
  const PickedCertificate({required this.bytes, required this.name});
  final Uint8List bytes;
  final String name;
  bool get isPdf => name.toLowerCase().endsWith('.pdf');
}

/// Limite do servidor.
const maxCertificateBytes = 5000000;

enum CertificatePickProblem {
  cameraDenied('O app está sem permissão para usar a câmera. Libere nas configurações do celular ou escolha uma foto já tirada.'),
  noCamera('Não encontramos a câmera deste celular. Escolha uma foto já tirada ou um PDF.'),
  tooLarge('O arquivo passa de 5 MB. Envie uma foto ou um PDF menor.'),
  unreadable('Não foi possível ler este arquivo. Tente outro.');

  const CertificatePickProblem(this.message);
  final String message;
}

final class CertificatePickException implements Exception {
  const CertificatePickException(this.problem);
  final CertificatePickProblem problem;
}

/// Porta da câmera, da galeria e dos arquivos (real em lib/integration/device).
/// null = a pessoa desistiu. Falha: [CertificatePickException].
abstract interface class CertificatePicker {
  Future<PickedCertificate?> takePhoto();
  Future<PickedCertificate?> choosePhoto();
  Future<PickedCertificate?> choosePdf();
}

DateTime _civil(String d) => DateTime.utc(int.parse(d.substring(0, 4)), int.parse(d.substring(5, 7)), int.parse(d.substring(8, 10)));

/// "21/12/2026".
String civilBr(String d) => '${d.substring(8, 10)}/${d.substring(5, 7)}/${d.substring(0, 4)}';

/// Dias corridos, contando o primeiro e o último.
int certificateDays(String startsOn, String endsOn) => _civil(endsOn).difference(_civil(startsOn)).inDays + 1;

/// "2h30", "2h" ou "45min".
String certificateHoursText(CertificateHours h) {
  int minutes(String t) => int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3, 5));
  final total = minutes(h.endsAt) - minutes(h.startsAt);
  final rest = total % 60;
  if (total < 60) return '${total}min';
  return '${total ~/ 60}h${rest == 0 ? '' : '$rest'.padLeft(2, '0')}';
}

/// "21/12/2026 a 22/12/2026 · 2 dias", "21/12/2026 · 1 dia" ou
/// "21/12/2026, das 09:00 às 11:30 · 2h30" (igual ao portal).
String certificatePeriod(String startsOn, String endsOn, [CertificateHours? hours]) {
  if (hours != null) return '${civilBr(startsOn)}, das ${hours.startsAt} às ${hours.endsAt} · ${certificateHoursText(hours)}';
  final n = certificateDays(startsOn, endsOn);
  return '${startsOn == endsOn ? civilBr(startsOn) : '${civilBr(startsOn)} a ${civilBr(endsOn)}'} · $n ${n == 1 ? 'dia' : 'dias'}';
}
