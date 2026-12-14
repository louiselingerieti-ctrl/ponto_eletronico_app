import 'package:flutter/foundation.dart';

import '../punch/punch_models.dart' show WorkArea;

/// Chegada ao local: com o aceite da pessoa, o celular (Android) anota a hora
/// em que ENTRA e SAI da área de trabalho. Serve só para o RH conferir o
/// horário quando ela esquece de bater o ponto. Não é marcação: não bate
/// ponto, não muda horas e não guarda coordenadas nem trajeto.

/// Versão do texto da tela de consentimento (vai para o servidor junto com o aceite).
const presenceConsentVersion = 'chegada-local-v1';

enum PresenceTransition {
  enter('Entrou'),
  exit('Saiu');

  const PresenceTransition(this.label);
  final String label;

  static PresenceTransition? parse(Object? v) => switch (v) { 'enter' => enter, 'exit' => exit, _ => null };
}

/// O que o aparelho permite agora.
@immutable
class GeofenceStatus {
  const GeofenceStatus({required this.fine, required this.background, required this.servicesOn, required this.configured});

  /// Localização liberada (com o app aberto).
  final bool fine;

  /// "Permitir o tempo todo".
  final bool background;

  /// Localização do celular ligada.
  final bool servicesOn;

  /// As áreas estão guardadas no aparelho para serem vigiadas.
  final bool configured;

  bool get ready => fine && background && servicesOn;
}

/// Entrada ou saída anotada pelo celular, ainda não enviada.
@immutable
class PendingPresence {
  const PendingPresence({required this.id, required this.tenantId, required this.employmentLinkId, required this.areaId, required this.transition, required this.observedAt});
  final String id;
  final String tenantId;
  final String employmentLinkId;
  final String areaId;
  final PresenceTransition transition;
  final DateTime observedAt;
}

/// Entrada ou saída já no servidor.
@immutable
class PresenceEvent {
  const PresenceEvent({required this.areaName, required this.transition, required this.observedAt, required this.workDate});
  final String areaName;
  final PresenceTransition transition;
  final DateTime observedAt;
  final String workDate;
}

/// Resposta do envio: o que o servidor já respondeu (aceito, repetido ou recusado) sai da fila.
@immutable
class PresenceSendResult {
  const PresenceSendResult({required this.accepted, required this.duplicates, required this.rejected});
  final int accepted;
  final int duplicates;
  final int rejected;
}

enum PresenceFailure {
  network('Sem conexão com o servidor. Tente de novo.'),
  sessionExpired('Sua sessão terminou. Entre de novo.'),
  notFound('Não encontramos o seu vínculo.'),
  server('Não foi possível concluir agora. Tente de novo.');

  const PresenceFailure(this.message);
  final String message;
}

class PresenceException implements Exception {
  const PresenceException(this.failure);
  final PresenceFailure failure;
  @override
  String toString() => 'PresenceException(${failure.name})';
}

/// O sistema do celular (Android): permissões, áreas vigiadas e a fila no aparelho.
abstract class GeofenceDevice {
  Future<GeofenceStatus> status();
  Future<bool> requestFine();
  Future<bool> requestBackground();
  Future<void> openSettings();

  /// Vigia estas áreas para este vínculo. false = o sistema não aceitou.
  Future<bool> start({required String tenantId, required String employmentLinkId, required List<WorkArea> areas});

  /// Para de vigiar. [discard] também apaga a fila (ao sair da conta).
  Future<void> stop({bool discard = false});
  Future<List<PendingPresence>> pending();
  Future<void> ack(Iterable<String> ids);
}

/// O servidor (rotas /v1/me/presence).
abstract class PresenceGateway {
  /// true = a chegada ao local está ligada no servidor para este vínculo.
  Future<bool> enabled(String tenantId, String employmentLinkId);
  Future<void> grant(String tenantId, String employmentLinkId);
  Future<void> revoke(String tenantId, String employmentLinkId);
  Future<PresenceSendResult> send(String tenantId, String employmentLinkId, List<PendingPresence> events);
  Future<List<PresenceEvent>> events(String tenantId, String employmentLinkId, {required String from, required String to});
}

/// Primeira chegada ao local do dia (a entrada mais cedo), para sugerir no pedido de correção.
PresenceEvent? firstArrival(Iterable<PresenceEvent> events, String workDate) {
  PresenceEvent? best;
  for (final e in events) {
    if (e.workDate != workDate || e.transition != PresenceTransition.enter) continue;
    if (best == null || e.observedAt.isBefore(best.observedAt)) best = e;
  }
  return best;
}
