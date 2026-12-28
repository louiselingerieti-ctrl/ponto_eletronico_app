import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable;

/// Ponto começado e não terminado (servidor: módulo punch-attempts, migração
/// 0064). É só apoio: não é marcação, não conta horas e só vira batida por
/// pedido de correção aprovado ou, se é uma saída começada dentro da área, quando a
/// própria pessoa confirma com uma foto em até 30 minutos (0070). Sem foto e sem coordenadas.

/// Até onde a pessoa chegou, em ordem. [field] é o nome no servidor.
enum AttemptStep {
  located('locatedAt'),
  photo('photoAt'),
  review('reviewAt'),
  submitted('submittedAt');

  const AttemptStep(this.field);
  final String field;
}

enum AttemptArea { inside, outside, unavailable }

/// O que impediu a pessoa de seguir.
enum AttemptProblem {
  locationDenied('location_denied', 'A localização não estava permitida'),
  locationOff('location_off', 'A localização do celular não respondeu'),
  locationImprecise('location_imprecise', 'A localização estava imprecisa'),
  outsideArea('outside_area', 'Você estava fora da área de trabalho'),
  noArea('no_area', 'A empresa não tem área de trabalho cadastrada'),
  cameraDenied('camera_denied', 'A câmera não abriu'),
  noFace('no_face', 'O rosto não apareceu na foto'),
  expired('expired', 'O tempo para confirmar acabou'),
  offline('offline', 'Ficou sem internet'),
  server('server', 'O sistema não respondeu'),
  other('other', 'O registro não foi aceito');

  const AttemptProblem(this.code, this.text);
  final String code;
  final String text;

  static AttemptProblem? parse(Object? code) => values.where((p) => p.code == code).firstOrNull;
}

/// Uma tentativa neste aparelho, a caminho do servidor.
class AttemptDraft {
  AttemptDraft({required this.clientAttemptId, required this.employmentLinkId, required this.openedAt}) : lastAt = openedAt;

  final String clientAttemptId;
  String? employmentLinkId;
  final DateTime openedAt;
  final steps = <AttemptStep, DateTime>{};
  DateTime lastAt;
  DateTime? cancelledAt;
  AttemptProblem? problem;
  AttemptArea? area;

  Map<String, Object?> toJson() => {
        'clientAttemptId': clientAttemptId,
        'employmentLinkId': ?employmentLinkId,
        'openedAt': openedAt.toUtc().toIso8601String(),
        for (final MapEntry(:key, :value) in steps.entries) key.field: value.toUtc().toIso8601String(),
        'lastAt': lastAt.toUtc().toIso8601String(),
        'cancelledAt': ?cancelledAt?.toUtc().toIso8601String(),
        'problem': ?problem?.code,
        'area': ?area?.name,
      };

  /// null = guardado estragado: descarta.
  static AttemptDraft? parse(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    DateTime? at(String k) => DateTime.tryParse('${raw[k]}')?.toUtc();
    final id = raw['clientAttemptId'], opened = at('openedAt'), last = at('lastAt');
    if (id is! String || opened == null || last == null) return null;
    final d = AttemptDraft(clientAttemptId: id, employmentLinkId: raw['employmentLinkId'] as String?, openedAt: opened)
      ..lastAt = last
      ..cancelledAt = at('cancelledAt')
      ..problem = AttemptProblem.parse(raw['problem'])
      ..area = AttemptArea.values.where((a) => a.name == raw['area']).firstOrNull;
    for (final s in AttemptStep.values) {
      if (at(s.field) case final t?) d.steps[s] = t;
    }
    return d;
  }
}

/// Prazo do servidor para confirmar com foto (CONFIRM_WINDOW_MIN no backend);
/// aqui é só o aviso.
const confirmWindow = Duration(minutes: 30);

/// Uma tentativa que o servidor diz que ficou pela metade.
@immutable
class UnfinishedAttempt {
  const UnfinishedAttempt({required this.id, required this.employmentLinkId, required this.workDate, required this.stage, required this.problem, required this.openedAt, required this.lastAt, this.confirmableAt});
  final String id;

  /// null = parou antes de saber em qual empresa bateria.
  final String? employmentLinkId;
  final String workDate;
  final String stage;
  final AttemptProblem? problem;
  final DateTime openedAt;
  final DateTime lastAt;

  /// A hora que passa a valer se a pessoa confirmar com uma foto; null = não
  /// dá para confirmar (ou servidor antigo): só por pedido de correção.
  final DateTime? confirmableAt;

  /// "na confirmação": até onde a pessoa chegou.
  String get stoppedAt => switch (stage) {
        'opened' => 'na localização',
        'located' => 'antes da foto',
        'photo' => 'depois da foto',
        'review' => 'na confirmação',
        'submitted' => 'no envio',
        _ => 'no meio',
      };
}

/// Tentativas seguidas (menos de 30 min entre elas) são o mesmo esquecimento.
List<List<UnfinishedAttempt>> groupAttempts(Iterable<UnfinishedAttempt> items) {
  final groups = <List<UnfinishedAttempt>>[];
  DateTime? until;
  for (final a in [...items]..sort((x, y) => x.openedAt.compareTo(y.openedAt))) {
    if (until == null || a.openedAt.isAfter(until)) groups.add([]);
    groups.last.add(a);
    final end = a.lastAt.add(const Duration(minutes: 30));
    if (until == null || end.isAfter(until)) until = end;
  }
  return groups;
}

class AttemptException implements Exception {
  const AttemptException({required this.retry, this.code});

  /// O motivo da recusa, como o servidor o chama.
  final String? code;

  /// false = o servidor recusou de vez (ou não tem este recurso): não insistir.
  final bool retry;
}

/// O servidor (rotas /v1/me/punch-attempts).
abstract interface class AttemptGateway {
  Future<void> send(String tenantId, List<AttemptDraft> attempts, DateTime sentAt);

  /// O que ficou pela metade nos últimos 7 dias.
  Future<List<UnfinishedAttempt>> own(String tenantId);

  /// "Não era para bater."
  Future<void> dismiss(String tenantId, String id);

  /// Confirma com uma foto o que começou dentro da área: vale na hora.
  /// Devolve a hora que valeu (a do servidor), se ela vier na resposta.
  Future<DateTime?> confirm(String tenantId, String id, Uint8List photo);
}
