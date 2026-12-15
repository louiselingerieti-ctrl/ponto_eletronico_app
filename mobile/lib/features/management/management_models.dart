import '../records/history_model.dart' show clockSp, civilSp;
import '../records/records_models.dart' show AdjustmentItemInput, AttendanceEffects;
import 'overtime_models.dart';
import 'team_models.dart';

/// Gestão no app (dono, administrador, RH e gestor): decidir pedidos de ajuste
/// pelo celular. O que cada pessoa pode fazer vem do SERVIDOR (`canDecide`);
/// o app só decide se mostra a Gestão (papéis da conta).

/// Empresa visível para quem gere (o servidor filtra pelo escopo).
class ManagedCompany {
  const ManagedCompany({required this.id, required this.name});
  final String id;
  final String name;
}

enum AdjustmentItemKind { include, disregard }

class ManagedAdjustmentItem {
  const ManagedAdjustmentItem({required this.kind, required this.at, this.punchId});
  final AdjustmentItemKind kind;
  final DateTime at;
  final String? punchId;
}

/// Um pedido de ajuste como o RH vê.
class ManagedAdjustment {
  const ManagedAdjustment({
    required this.id,
    required this.tenantId,
    required this.companyId,
    required this.employmentLinkId,
    required this.personName,
    required this.workDate,
    required this.items,
    required this.reason,
    required this.status,
    required this.createdAt,
    required this.canDecide,
    this.registrationCode,
    this.requestedEntry,
    this.requestedExit,
  });

  final String id;
  final String tenantId;
  final String companyId;
  final String employmentLinkId;
  final String personName;
  final String? registrationCode;

  /// Dia civil AAAA-MM-DD.
  final String workDate;
  final List<ManagedAdjustmentItem> items;

  /// Pedidos antigos: horários HH:MM (os novos usam [items]).
  final String? requestedEntry;
  final String? requestedExit;
  final String reason;
  final String status;
  final DateTime createdAt;

  /// Decidido pelo servidor: quem consulta pode aprovar/recusar agora.
  final bool canDecide;

  /// "Incluir batida às 08:41", uma linha por item.
  List<String> get describe {
    if (items.isEmpty) {
      return [if (requestedEntry != null) 'Entrada às $requestedEntry', if (requestedExit != null) 'Saída às $requestedExit'];
    }
    return [
      for (final i in items)
        () {
          final next = civilSp(i.at).compareTo(workDate) > 0 ? ' (dia seguinte)' : '';
          final c = clockSp(i.at) + next;
          return i.kind == AdjustmentItemKind.include ? 'Incluir batida às $c' : 'Desconsiderar a batida das $c';
        }(),
    ];
  }

  /// Primeira batida a incluir no próprio dia (para conferir com o celular).
  DateTime? get firstInclude {
    DateTime? best;
    for (final i in items) {
      if (i.kind != AdjustmentItemKind.include || civilSp(i.at) != workDate) continue;
      if (best == null || i.at.isBefore(best)) best = i.at;
    }
    return best;
  }
}

/// Batida original do dia (só leitura).
class ManagedPunch {
  const ManagedPunch({required this.id, required this.recordedAt, required this.workDate, required this.confirmed, this.notThePerson = false});
  final String id;
  final DateTime recordedAt;
  final String workDate;
  final bool confirmed;

  /// O RH conferiu e disse que não é a pessoa: não conta.
  final bool notThePerson;
  bool get counts => confirmed && !notThePerson;
}

enum PresenceMove { enter, exit }

class ManagedPresenceEvent {
  const ManagedPresenceEvent({required this.move, required this.at, required this.areaName, required this.workDate});
  final PresenceMove move;
  final DateTime at;
  final String areaName;
  final String workDate;
}

/// Chegada ao local no dia do pedido.
///  - null em [AdjustmentDay.presence]: sem permissão (gestor) ou falha: não aparece;
///  - [covered] false e sem eventos: estava desligada nesse dia.
class PresenceOfDay {
  const PresenceOfDay({required this.events, required this.covered});
  final List<ManagedPresenceEvent> events;
  final bool covered;
  bool get off => events.isEmpty && !covered;

  ManagedPresenceEvent? get firstArrival {
    ManagedPresenceEvent? best;
    for (final e in events) {
      if (e.move != PresenceMove.enter) continue;
      if (best == null || e.at.isBefore(best.at)) best = e;
    }
    return best;
  }
}

/// O que a tela do pedido mostra além do próprio pedido.
class AdjustmentDay {
  const AdjustmentDay({required this.punches, required this.presence});
  final List<ManagedPunch> punches;
  final PresenceOfDay? presence;
}

enum CheckTone { ok, warn, neutral }

class PresenceCheck {
  const PresenceCheck(this.tone, this.title, this.text);
  final CheckTone tone;
  final String title;
  final String text;
}

/// O aviso do celular pode atrasar alguns minutos: até isso, "bate".
const presenceMatchMinutes = 5;

/// Confere a primeira batida pedida com a primeira chegada do celular (mesma
/// regra do portal).
PresenceCheck? checkWithPhone(ManagedAdjustment a, PresenceOfDay? p) {
  final asked = a.firstInclude;
  final arrival = p?.firstArrival;
  if (asked == null || arrival == null) return null;
  final diff = arrival.at.difference(asked).inMinutes;
  final asks = clockSp(asked);
  final came = clockSp(arrival.at);
  if (diff.abs() <= presenceMatchMinutes) {
    return PresenceCheck(
      CheckTone.ok,
      'Bate com o celular',
      'A entrada pedida ($asks) é o horário em que o celular chegou à ${arrival.areaName} ($came).',
    );
  }
  if (diff > 0) {
    return PresenceCheck(
      CheckTone.warn,
      '$diff min antes da chegada registrada',
      'Pede entrada às $asks, mas o celular só chegou à ${arrival.areaName} às $came. O aviso do celular pode atrasar alguns minutos.',
    );
  }
  return PresenceCheck(
    CheckTone.neutral,
    'Depois da chegada registrada',
    'O celular chegou à ${arrival.areaName} às $came, antes da entrada pedida ($asks).',
  );
}

enum ManagementFailure {
  network('Sem conexão com o servidor. Verifique a internet e tente de novo.'),
  sessionExpired('Sua sessão terminou. Entre novamente.'),
  forbidden('Você não tem permissão para isso. Fale com o administrador.'),
  notFound('Esta solicitação não está mais disponível para você.'),
  stale('Esta solicitação já foi decidida ou cancelada por outra pessoa. A lista foi atualizada.'),
  selfDecision('Quem abriu a solicitação não pode decidir. Peça para outra pessoa do RH ou da gestão.'),
  ownPunch('Você não pode decidir sobre o seu próprio ponto.'),
  noteRequired('Informe o motivo da recusa (pelo menos 5 caracteres).'),
  companyInactive('Esta empresa está inativa: não dá para corrigir o ponto dela.'),
  timesRejected('O servidor não aceitou estes horários. Confira as batidas do dia e tente de novo.'),
  overtimeChanged('Esta hora a mais mudou ou já foi decidida por outra pessoa. A lista foi atualizada.'),
  overtimeMinutes('O tempo informado não vale para este dia. Confira e tente de novo.'),
  server('Não foi possível concluir agora. Tente de novo em instantes.');

  const ManagementFailure(this.message);
  final String message;
}

class ManagementException implements Exception {
  const ManagementException(this.failure);
  final ManagementFailure failure;
  @override
  String toString() => 'ManagementException(${failure.name})';
}

/// Página de pedidos pendentes de uma empresa.
class AdjustmentPage {
  const AdjustmentPage({required this.items, required this.pendingCount, this.nextCursor});
  final List<ManagedAdjustment> items;
  final int pendingCount;
  final String? nextCursor;
}

/// Porta para o servidor (o adaptador real fica em lib/integration/backend).
abstract interface class ManagementGateway {
  Future<List<ManagedCompany>> companies(String tenantId);
  Future<AdjustmentPage> pendingAdjustments(String tenantId, String companyId, {String? cursor});
  Future<List<ManagedPunch>> dayPunches(String tenantId, ManagedAdjustment a);

  /// null = sem permissão para a chegada ao local (gestor) ou indisponível.
  Future<PresenceOfDay?> presence(String tenantId, ManagedAdjustment a);
  Future<void> decide(String tenantId, String adjustmentId, {required bool approve, String? note});

  /// O que os ajustes já aprovados mudaram nas batidas de [a] neste dia.
  Future<AttendanceEffects> effects(String tenantId, ManagedAdjustment a);

  /// Recusa o pedido e aplica a correção certa, numa operação só.
  Future<void> rejectAndCorrect(String tenantId, String adjustmentId, {required String note, required List<AdjustmentItemInput> items});

  /// A situação da equipe da empresa hoje.
  Future<TeamToday> teamToday(String tenantId, String companyId);

  /// Hora a mais esperando decisão na empresa.
  Future<OvertimeQueue> overtime(String tenantId, String companyId);

  /// Aprova (tudo, ou [minutes] do que está pendente) ou recusa um dia.
  Future<void> decideOvertime(String tenantId, OvertimeItem item, {required bool approve, int? minutes, String? reason});

  /// Desfaz a decisão do dia: ele volta à fila.
  Future<void> undoOvertime(String tenantId, OvertimeItem item);
}
