import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable;

import '../profile/email_alerts.dart' show EmailAlert;
import '../punch/punch_models.dart' show PunchKind, LocationVerdict;
import '../schedule/month_schedule_models.dart';
import '../streak/streak_models.dart';
import 'certificate_kinds.dart';
import 'certificate_models.dart';
import 'hour_bank_model.dart';

/// O lado do PRÓPRIO colaborador no servidor (mesmas rotas do portal):
/// histórico de pontos, correções aprovadas, comprovante de cada marcação e
/// solicitações de ajuste. O servidor resolve tudo pela conta da sessão.

/// A foto da ficha da própria pessoa (GET /v1/me/photo), a mesma do
/// reconhecimento facial. Só em memória: nunca gravada no aparelho.
@immutable
class ProfilePhoto {
  const ProfilePhoto({required this.bytes, required this.mime});
  final Uint8List bytes;
  final String mime;
}

/// Um ponto (GET /v1/me/punches). Horários em UTC.
@immutable
class OwnPunch {
  const OwnPunch({
    required this.id,
    required this.kind,
    required this.recordedAt,
    required this.workDate,
    required this.confirmed,
    required this.fromTerminal,
    required this.verdict,
    this.byCode = false,
    this.areaName,
    this.distanceM,
    this.mockLocation = false,
    this.notThePerson = false,
    this.nsr,
  });

  final String id;
  final PunchKind kind;
  final DateTime recordedAt;

  /// Dia civil AAAA-MM-DD no fuso da operação (calculado pelo servidor).
  final String workDate;

  /// false = provisório (só a localização, sem selfie): não conta.
  final bool confirmed;
  final bool fromTerminal;

  /// Terminal: código + foto (o RH confere). false = rosto.
  final bool byCode;
  final LocationVerdict verdict;
  final String? areaName;
  final int? distanceM;
  final bool mockLocation;

  /// O RH conferiu o ponto por código e disse que não é a pessoa.
  final bool notThePerson;

  /// Número sequencial do registro; só no ponto que vale.
  final int? nsr;

  /// Ponto do app fora do esperado: vale, mas fica sinalizado para o RH.
  bool get flagged => !fromTerminal && (verdict == LocationVerdict.outside || verdict == LocationVerdict.unavailable || mockLocation);
}

@immutable
class IncludedEffect {
  const IncludedEffect({this.itemId, required this.adjustmentId, required this.workDate, required this.at, required this.reason, required this.decidedByName, this.selfConfirmed = false});

  /// A própria pessoa confirmou com foto um ponto começado dentro da área.
  final bool selfConfirmed;

  /// Id do item incluído: outro ajuste pode desconsiderá-lo (correção de uma correção).
  final String? itemId;
  final String adjustmentId;
  final String workDate;
  final DateTime at;
  final String reason;
  final String decidedByName;
}

@immutable
class DisregardedEffect {
  const DisregardedEffect({required this.punchId, required this.workDate, required this.reason, required this.decidedByName});
  final String punchId;
  final String workDate;
  final String reason;
  final String decidedByName;
}

/// O que as solicitações APROVADAS mudaram (GET /v1/me/attendance-effects).
/// As batidas originais nunca mudam.
@immutable
class AttendanceEffects {
  const AttendanceEffects({this.included = const [], this.disregarded = const []});
  final List<IncludedEffect> included;
  final List<DisregardedEffect> disregarded;
}

/// Comprovante de Registro de Ponto do Trabalhador (Portaria 671).
@immutable
class PunchReceipt {
  const PunchReceipt({
    required this.punchId,
    required this.title,
    required this.employerName,
    required this.employerCnpj,
    required this.place,
    required this.employeeName,
    required this.employeeCpf,
    required this.markedAtLocal,
    required this.kind,
    required this.nsr,
    required this.hash,
    required this.fromTerminal,
    required this.signed,
  });

  final String punchId;
  final String title;
  final String employerName;
  final String? employerCnpj;
  final String place;
  final String employeeName;
  final String employeeCpf;

  /// dd/mm/aaaa hh:mm no fuso da operação, já formatado pelo servidor.
  final String markedAtLocal;
  final PunchKind kind;
  final int nsr;
  final String hash;
  final bool fromTerminal;
  final bool signed;
}

enum AdjustmentStatus {
  pending('Pendente'),
  approved('Aprovada'),
  rejected('Recusada'),
  cancelled('Cancelada');

  const AdjustmentStatus(this.label);
  final String label;
}

enum AdjustmentItemKind { include, disregard }

@immutable
class AdjustmentItem {
  const AdjustmentItem({required this.kind, required this.at, this.punchId});
  final AdjustmentItemKind kind;

  /// Instante da batida incluída, ou o horário da batida desconsiderada (UTC).
  final DateTime at;
  final String? punchId;
}

/// Solicitação de ajuste (pedido de correção do ponto).
@immutable
class Adjustment {
  const Adjustment({
    required this.id,
    required this.workDate,
    required this.items,
    required this.reason,
    required this.status,
    required this.createdAt,
    required this.createdByName,
    required this.createdByEmployee,
    required this.canCancel,
    this.appliedDirectly = false,
    this.selfConfirmed = false,
    this.requestedEntry,
    this.requestedExit,
    this.decisionNote,
    this.decidedByName,
    this.decidedAt,
    this.correctsAdjustmentId,
    this.correctedByAdjustmentId,
  });

  final String id;
  final String workDate;
  final List<AdjustmentItem> items;
  final String reason;
  final AdjustmentStatus status;
  final DateTime createdAt;
  final String createdByName;
  final bool createdByEmployee;
  final bool appliedDirectly;

  /// Confirmada com foto pela própria pessoa: vale sem decisão do RH.
  final bool selfConfirmed;
  final bool canCancel;

  /// Pedidos antigos: horários pedidos HH:MM.
  final String? requestedEntry;
  final String? requestedExit;
  final String? decisionNote;
  final String? decidedByName;
  final DateTime? decidedAt;

  /// Correção do RH: o pedido recusado que este ajuste corrige.
  final String? correctsAdjustmentId;

  /// Pedido recusado e corrigido: o ajuste que o RH aplicou no lugar dele.
  final String? correctedByAdjustmentId;

  /// Pedido recusado, mas o RH já aplicou a correção certa no mesmo dia.
  bool get rejectedAndCorrected => status == AdjustmentStatus.rejected && correctedByAdjustmentId != null;

  /// Situação para exibir: a correção do RH, o ajuste direto e a recusa corrigida aparecem como tal.
  String get statusLabel {
    if (correctsAdjustmentId != null) return 'Correção do RH';
    if (selfConfirmed) return 'Confirmada com foto';
    if (appliedDirectly) return 'Ajuste direto';
    if (rejectedAndCorrected) return 'Recusada e corrigida';
    return status.label;
  }
}

@immutable
class AdjustmentPage {
  const AdjustmentPage({required this.items, this.nextCursor});
  final List<Adjustment> items;
  final String? nextCursor;
}

/// O que se pede: incluir uma batida (HH:MM; [nextDay] = depois da
/// meia-noite de uma jornada noturna) ou desconsiderar uma batida original.
@immutable
class AdjustmentItemInput {
  const AdjustmentItemInput.include(String this.time, {this.nextDay = false})
      : kind = AdjustmentItemKind.include,
        punchId = null;
  const AdjustmentItemInput.disregard(String this.punchId)
      : kind = AdjustmentItemKind.disregard,
        time = null,
        nextDay = false;

  final AdjustmentItemKind kind;
  final String? time;
  final bool nextDay;
  final String? punchId;

  Map<String, Object?> toJson() => kind == AdjustmentItemKind.include
      ? {'kind': 'include', 'time': time, 'nextDay': nextDay}
      : {'kind': 'disregard', 'punchId': punchId};
}

/// Falhas, já com o texto da tela (os do pedido são os mesmos do portal).
enum RecordsFailure {
  network('Sem conexão com o servidor. Verifique a internet e tente de novo.'),
  sessionExpired('Sua sessão terminou. Entre novamente.'),
  tenantSuspended('O acesso desta empresa ao ponto está suspenso.'),
  noLink('Sua conta não está ligada a um funcionário. Peça ao RH para ligar o seu cadastro à sua conta.'),
  receiptNotAvailable('O comprovante só existe para o ponto que vale (com a selfie).'),
  pendingConflict('Já existe uma solicitação pendente para este funcionário neste dia.'),
  invalidWorkDate('Data inválida. A solicitação não pode ser de um dia futuro.'),
  outsideEmployment('O dia está fora do período do vínculo (antes da admissão ou depois do desligamento).'),
  timeRequired('Informe ao menos uma batida a incluir ou a desconsiderar.'),
  invalidClock('Horário inválido.'),
  inFuture('A batida incluída não pode ser num horário que ainda não chegou.'),
  punchNotFound('Uma das batidas escolhidas não pode ser desconsiderada (não é deste funcionário neste dia). Atualize e tente de novo.'),
  duplicateItem('A mesma batida foi escolhida duas vezes.'),
  alreadyDisregarded('Essa batida já foi desconsiderada por outra solicitação aprovada.'),
  alreadyClosed('Esta solicitação já foi decidida ou cancelada. A lista foi atualizada.'),
  companyInactive('A empresa está desativada no sistema. Procure o RH.'),
  certificateFileTooLarge('O arquivo passa de 5 MB. Envie uma foto ou um PDF menor.'),
  certificateFileInvalid('Não conseguimos ler este arquivo. Envie uma foto ou um PDF.'),
  certificateTooManyPending('Você já tem muitos documentos esperando o RH. Espere a decisão ou cancele algum antes de enviar outro.'),
  certificateOverlap('Você já enviou um documento para estes dias. Para trocar, cancele o outro antes.'),
  certificateLeaveOverlap('Já existe um afastamento lançado neste período. Confira com o RH.'),
  certificateOutsideEmployment('O período está fora do seu vínculo (antes da admissão ou depois do desligamento).'),
  certificatePeriodTooLong('O período é longo demais. Confira o ano das duas datas.'),
  certificateHoursInvalid('A hora de volta precisa ser depois da de saída.'),
  certificateHoursOverlap('Já existem horas abonadas neste dia que batem com este período.'),
  certificateNeedsFullDays('Este motivo vale por dias inteiros.'),
  certificateClosed('Este documento já foi decidido ou cancelado. A lista foi atualizada.'),
  certificateNotFound('Este documento não está mais disponível.'),
  alertMandatory('Este aviso é obrigatório e não pode ser desligado.'),
  server('O servidor não respondeu como esperado. Tente de novo em instantes.');

  const RecordsFailure(this.message);
  final String message;
}

final class RecordsException implements Exception {
  const RecordsException(this.failure);
  final RecordsFailure failure;
  @override
  String toString() => 'RecordsException(${failure.name})';
}

/// Porta do servidor (implementação real em lib/integration/backend).
abstract interface class RecordsGateway {
  /// Os pontos de um vínculo de [from] a [to] (dias civis, até 31 dias),
  /// do mais antigo ao mais recente, inclusive os provisórios.
  Future<List<OwnPunch>> punches(String tenantId, String employmentLinkId, {required String from, required String to});

  Future<AttendanceEffects> effects(String tenantId, String employmentLinkId, {required String from, required String to});

  Future<PunchReceipt> receipt(String tenantId, String punchId);

  Future<AdjustmentPage> adjustments(String tenantId, String employmentLinkId, {String? cursor});

  Future<Adjustment> createAdjustment(String tenantId,
      {required String employmentLinkId, required String workDate, required String reason, required List<AdjustmentItemInput> items});

  Future<Adjustment> cancelAdjustment(String tenantId, String adjustmentId);

  /// Os documentos que a própria pessoa enviou, do mais novo ao mais antigo.
  /// null = o servidor ainda não tem a rota: o envio não aparece.
  Future<CertificatePage?> certificates(String tenantId, String employmentLinkId, {String? cursor});

  Future<Certificate> sendCertificate(String tenantId,
      {required String employmentLinkId, required CertificateKind kind, required PickedCertificate file, required String startsOn, required String endsOn, CertificateHours? hours, String? note});

  /// Desiste de um envio ainda sem decisão; o servidor apaga o arquivo.
  Future<Certificate> cancelCertificate(String tenantId, String certificateId);

  Future<CertificateFile> certificateFile(String tenantId, String certificateId);

  /// Alertas por e-mail da própria pessoa: o catálogo inteiro, como o
  /// servidor devolve (a tela filtra o que a pessoa escolhe).
  Future<List<EmailAlert>> emailAlerts(String tenantId);

  /// Grava só os tipos mudados ({kind: enabled}); devolve o estado salvo.
  Future<List<EmailAlert>> updateEmailAlerts(String tenantId, Map<String, bool> changes);

  /// A foto da ficha do vínculo (da própria pessoa). null = sem foto, ou o
  /// servidor não a mostra (vínculo que não é dela, servidor sem a rota).
  Future<ProfilePhoto?> myPhoto(String tenantId, String employmentLinkId);

  /// A própria ofensiva e a assiduidade do mês (a conta é do servidor).
  /// null = o servidor ainda não tem a rota (404 sem código): o sol não aparece.
  Future<AttendanceScore?> myAttendanceScore(String tenantId, String employmentLinkId);

  /// O banco de horas da própria pessoa, de todos os vínculos (o servidor
  /// resolve pela conta). null = o servidor ainda não tem a rota.
  Future<List<HourBankLink>?> myHourBank(String tenantId);

  /// A escala da própria pessoa no mês [month] (AAAA-MM), dia por dia.
  /// null = o servidor ainda não tem a rota.
  Future<MonthSchedule?> mySchedule(String tenantId, String employmentLinkId, {required String month});
}
