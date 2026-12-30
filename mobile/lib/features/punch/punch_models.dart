import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable;

import 'leave_early.dart';
import 'lunch_return.dart';
import 'night_shift.dart';
import 'punch_roles.dart';
import 'stay_later.dart';

/// Ponto REAL pelo app. Na tela (+ Registrar) a ordem é: validar a
/// localização atual → tirar a foto → confirmar. A pessoa NÃO escolhe Entrada
/// ou Saída: como no terminal, o servidor decide pela sequência dos pontos e
/// devolve o tipo na resposta.
/// Só na confirmação o app fala com o servidor, em duas chamadas seguidas:
///  1. POST /v1/me/punches: cria o ponto provisório com a localização;
///  2. POST /v1/me/punches/{id}/face: a foto confirma o ponto.
/// Sem localização validada dentro de uma área não há foto nem ponto. O
/// horário oficial é o do servidor.
enum PunchKind {
  entry('entrada', 'Entrada'),
  exit('saída', 'Saída');

  const PunchKind(this.lower, this.label);
  final String lower;
  final String label;
  String get wire => name;
  static PunchKind parse(Object? v) => v == 'exit' ? PunchKind.exit : PunchKind.entry;
}

/// Uma hora do dia que não é marcação original.
enum PunchGap {
  /// Pedido de correção esperando o RH.
  awaiting,

  /// Pedido já aprovado pelo RH.
  approved,

  /// A pessoa bateu a saída e não disse a que horas voltou.
  missing,

  /// Começou dentro da área e a própria pessoa confirmou com foto: já vale.
  selfConfirmed,
}

enum PunchStatus { pendingFace, confirmed }

/// Como o servidor avaliou a localização do ponto.
enum LocationVerdict { inside, outside, noArea, unavailable }

/// O que a escala prevê para um dia.
/// exempt = escala "Sem registro de ponto" (CLT art. 62): sem jornada prevista;
/// a marcação continua liberada (Portaria 671, art. 74), mas não conta horas.
enum DayKind { work, off, exempt, unassigned, outside }

/// Intervalo previsto na escala (HH:MM).
@immutable
class BreakPlan {
  const BreakPlan({required this.startsAt, required this.endsAt});
  final String startsAt;
  final String endsAt;
}

enum BankDayOffKind { full, lateEntry, earlyExit }

/// Folga do banco de horas combinada com o RH: o dia inteiro, ou a entrada
/// mais tarde / a saída mais cedo no horário [at].
@immutable
class BankDayOff {
  const BankDayOff({required this.kind, required this.usesMinutes, this.at});

  /// null = sem folga, ou formato que esta versão não conhece (vale a escala).
  static BankDayOff? parse(Object? raw) {
    if (raw is! Map) return null;
    final at = raw['at'], uses = raw['usesMinutes'];
    final kind = switch (raw['kind']) {
      'full' => BankDayOffKind.full,
      'late_entry' => BankDayOffKind.lateEntry,
      'early_exit' => BankDayOffKind.earlyExit,
      _ => null,
    };
    if (kind == null || uses is! num || (kind != BankDayOffKind.full && (at is! String || !_isHm(at)))) return null;
    return BankDayOff(kind: kind, usesMinutes: uses.round(), at: kind == BankDayOffKind.full ? null : at as String);
  }

  final BankDayOffKind kind;

  /// HH:MM combinado; null no dia inteiro.
  final String? at;

  /// Quanto usa do banco, pela escala.
  final int usesMinutes;

  bool get full => kind == BankDayOffKind.full;
}

@immutable
class DayPlan {
  const DayPlan({required this.date, required this.kind, this.startsAt, this.endsAt, this.breaks = const [], this.overnight = false, this.scheduleName, this.notExpected = false, this.freeReason, this.bankOff});

  /// Intervalos previstos do dia, em ordem. Vazio quando a escala não traz
  /// o horário do intervalo (só a duração, ou nenhum).
  final List<BreakPlan> breaks;

  /// Dia civil AAAA-MM-DD no fuso da operação.
  final String date;
  final DayKind kind;

  /// HH:MM; null fora de dia trabalhado.
  final String? startsAt;
  final String? endsAt;

  /// A saída cai no dia seguinte.
  final bool overnight;
  final String? scheduleName;

  /// A pessoa não é esperada neste dia, mesmo com jornada na escala: férias,
  /// outro afastamento, feriado ou folga do banco de dia inteiro. O ponto continua liberado; só os avisos calam.
  final bool notExpected;

  /// Por que a pessoa não é esperada, em poucas palavras ("Férias", "Feriado"); null = é esperada.
  final String? freeReason;

  /// Folga do banco de horas do dia, se houver.
  final BankDayOff? bankOff;

  bool get fullDayOff => kind == DayKind.work && (bankOff?.full ?? false);

  /// A entrada e a saída esperadas: as combinadas com o RH na folga do banco
  /// ou as da escala.
  String? get agreedStart => bankOff?.kind == BankDayOffKind.lateEntry ? bankOff!.at : startsAt;
  String? get agreedEnd => bankOff?.kind == BankDayOffKind.earlyExit ? bankOff!.at : endsAt;

  /// Os intervalos que ainda cabem entre a entrada e a saída combinadas.
  List<BreakPlan> get agreedBreaks {
    final starts = startsAt, from = agreedStart, to = agreedEnd;
    if (bankOff?.at == null || starts == null || from == null || to == null || !_isHm(starts) || !_isHm(to)) return breaks;
    // Minutos desde o começo da jornada: vale também no turno da noite.
    int since(String hm) => (_minutes(hm) - _minutes(starts)) % (24 * 60);
    return [
      for (final b in breaks)
        if (_isHm(b.startsAt) && _isHm(b.endsAt) && since(b.startsAt) >= since(from) && since(b.endsAt) <= since(to)) b,
    ];
  }

  /// A saída esperada cai no dia seguinte.
  bool get agreedOvernight {
    final starts = startsAt, to = agreedEnd;
    if (bankOff?.kind != BankDayOffKind.earlyExit || starts == null || to == null) return overnight;
    return to.compareTo(starts) < 0;
  }

  String get summary => switch (kind) {
        DayKind.work when fullDayOff => 'Folga do banco de horas',
        DayKind.work => '$agreedStart às $agreedEnd${agreedOvernight ? ' (do dia seguinte)' : ''}',
        DayKind.off => 'Folga',
        DayKind.exempt => 'Sem registro de ponto',
        DayKind.unassigned => 'Sem escala definida',
        DayKind.outside => 'Fora do período do vínculo',
      };
}

@immutable
class PunchRecord {
  const PunchRecord({
    required this.id,
    required this.kind,
    required this.recordedAt,
    required this.status,
    required this.verdict,
    this.areaName,
    this.distanceM,
    this.mockLocation = false,
    this.faceDeadline,
    this.fromTerminal = false,
    this.byCode = false,
    this.gap,
    this.locatedAt,
  });

  /// null = batida de verdade. Senão, é a volta do almoço que a pessoa contou
  /// (lunch_return.dart) ou a batida que ela confirmou com foto: só entra na ordem do dia, na tela e nos alarmes.
  final PunchGap? gap;

  /// A mesma batida com o tipo pela ordem do dia.
  PunchRecord withKind(PunchKind k) => k == kind
      ? this
      : PunchRecord(
          id: id,
          kind: k,
          recordedAt: recordedAt,
          status: status,
          verdict: verdict,
          areaName: areaName,
          distanceM: distanceM,
          mockLocation: mockLocation,
          faceDeadline: faceDeadline,
          fromTerminal: fromTerminal,
          byCode: byCode,
          gap: gap,
          locatedAt: locatedAt,
        );

  final String id;
  final PunchKind kind;

  /// Horário oficial (do servidor), em UTC.
  final DateTime recordedAt;
  final PunchStatus status;
  final LocationVerdict verdict;
  final String? areaName;
  final int? distanceM;
  final bool mockLocation;

  /// Só no ponto provisório: até quando a selfie ainda é aceita (UTC).
  final DateTime? faceDeadline;

  /// Registrado no tablet da empresa (terminal de ponto), não no celular:
  /// não tem localização do aparelho, e isso não é problema.
  final bool fromTerminal;

  /// No terminal, identificado pelo código + foto (e não pelo rosto).
  final bool byCode;

  /// Quando a localização foi validada na área (UTC); null = não há, ou
  /// servidor antigo. Não é batida.
  final DateTime? locatedAt;

  bool get confirmed => status == PunchStatus.confirmed;

  /// O que dizer à pessoa sobre onde o ponto foi registrado.
  String get locationText => fromTerminal ? terminalText : _deviceLocationText;

  /// Ponto do tablet: de onde veio e como a pessoa foi identificada.
  String get terminalText => 'No tablet da empresa · ${byCode ? 'código + foto' : 'reconhecimento facial'}';

  String get _deviceLocationText => switch (verdict) {
        LocationVerdict.inside => 'Dentro de ${areaName ?? 'uma área de trabalho'}',
        LocationVerdict.outside =>
          'Fora da área de trabalho${distanceM == null ? '' : ' (a ${_distance(distanceM!)} de ${areaName ?? 'a mais próxima'})'}',
        LocationVerdict.noArea => 'A empresa ainda não cadastrou a área de trabalho',
        LocationVerdict.unavailable => 'Sem localização do aparelho',
      };

  /// Fora do esperado: o ponto vale, mas o RH vai avaliar.
  /// No tablet não há localização do aparelho: o ponto não fica sinalizado por isso.
  bool get flagged => !fromTerminal && (verdict == LocationVerdict.outside || verdict == LocationVerdict.unavailable || mockLocation);

  static String _distance(int m) => m >= 1000 ? '${(m / 1000).toStringAsFixed(1).replaceAll('.', ',')} km' : '$m m';
}

/// Área de trabalho do vínculo, como o servidor informa (centro e raio).
@immutable
class WorkArea {
  const WorkArea({required this.id, required this.name, required this.latitude, required this.longitude, required this.radiusM});
  final String id;
  final String name;
  final double latitude;
  final double longitude;
  final int radiusM;
}

@immutable
class LinkAttendance {
  const LinkAttendance({
    required this.employmentLinkId,
    required this.companyName,
    required this.canPunch,
    required this.nextKind,
    required this.days,
    required this.punchesToday,
    required this.areas,
    this.establishmentName,
  });

  final String employmentLinkId;
  final String companyName;
  final String? establishmentName;

  /// false quando a empresa está desativada.
  final bool canPunch;
  final PunchKind nextKind;

  /// Hoje e os 6 dias seguintes.
  final List<DayPlan> days;
  final List<PunchRecord> punchesToday;

  /// Áreas autorizadas a este vínculo (só as dele, vindas do servidor).
  final List<WorkArea> areas;
  bool get hasArea => areas.isNotEmpty;

  DayPlan? get today => days.isEmpty ? null : days.first;

  LinkAttendance copyWith({required PunchKind nextKind, required List<PunchRecord> punchesToday}) => LinkAttendance(
        employmentLinkId: employmentLinkId,
        companyName: companyName,
        establishmentName: establishmentName,
        canPunch: canPunch,
        nextKind: nextKind,
        days: days,
        punchesToday: punchesToday,
        areas: areas,
      );

  /// Hoje o vínculo está sem escala cadastrada (folga NÃO conta). O ponto
  /// continua liberado (Portaria 671, art. 74: o sistema não pode restringir
  /// a marcação); o app só avisa a pessoa.
  bool get noScheduleToday => today?.kind == DayKind.unassigned;

  /// Hoje vale a escala "Sem registro de ponto": a pessoa não precisa bater
  /// ponto. A batida continua liberada (o sistema não pode restringir a
  /// marcação); o app só avisa que ela não conta horas.
  bool get exemptToday => today?.kind == DayKind.exempt;
}

/// Aviso antes de bater o ponto num dia de escala "Sem registro de ponto".
const exemptBefore = 'Você está dispensado de registrar ponto (escala "Sem registro de ponto"). Se registrar mesmo assim, o ponto fica gravado, mas não conta horas.';

/// Aviso antes de bater o ponto em dia sem escala.
const noScheduleBefore = 'Você está sem escala definida hoje. O ponto pode ser registrado normalmente; procure o RH para cadastrar sua escala.';

/// Aviso no resultado, depois de bater o ponto em dia sem escala.
const noScheduleAfter = 'Seu ponto foi registrado. Você está sem escala definida — procure o RH para cadastrar sua escala.';

@immutable
class Attendance {
  const Attendance({required this.serverTime, required this.today, required this.timeZone, required this.faceWindowSeconds, required this.links});
  final DateTime serverTime;
  final String today;
  final String timeZone;
  final int faceWindowSeconds;
  final List<LinkAttendance> links;
}

@immutable
class DeviceLocation {
  const DeviceLocation({required this.latitude, required this.longitude, this.accuracyM, this.mock = false});
  final double latitude;
  final double longitude;
  final double? accuracyM;

  /// O sistema sinalizou localização simulada (app de GPS falso).
  final bool mock;
}

/// Por que o aparelho não entregou a localização. Sem localização validada
/// não há registro de ponto.
enum LocationProblem {
  denied('Você não permitiu o acesso à localização.'),
  deniedForever('O acesso à localização está bloqueado nas configurações do aparelho.'),
  serviceOff('A localização do aparelho está desligada.'),
  timeout('O aparelho não conseguiu obter a localização a tempo.');

  const LocationProblem(this.message);
  final String message;
}

@immutable
class LocationResult {
  const LocationResult.ok(DeviceLocation this.location) : problem = null;
  const LocationResult.failed(LocationProblem this.problem) : location = null;
  final DeviceLocation? location;
  final LocationProblem? problem;
}

/// Resultado da câmera. A checagem de rosto é feita no aparelho e só confere
/// que há UM rosto na foto; ela não identifica a pessoa.
enum SelfieProblem {
  cancelled('A foto não foi tirada, seu ponto ainda não foi registrado.'),
  noFace('Não encontrei um rosto na foto. Fique de frente para a câmera, em um lugar iluminado, e tente de novo.'),
  manyFaces('Há mais de um rosto na foto. A selfie precisa ser só sua.'),
  tooLarge('A foto ficou grande demais para enviar. Tente de novo.'),
  cameraDenied('Você não permitiu o uso da câmera. Sem a foto, o ponto não pode ser registrado.'),
  noCamera('Não encontramos um app de câmera neste celular.'),
  checkFailed('Não foi possível conferir a foto agora. Tente de novo.'),
  unreadable('Não foi possível ler a foto tirada. Tente de novo.'),
  unavailable('Não foi possível usar a câmera agora.');

  const SelfieProblem(this.message);
  final String message;
}

@immutable
class SelfieResult {
  const SelfieResult.ok(Uint8List this.bytes)
      : problem = null,
        detail = null;
  const SelfieResult.failed(SelfieProblem this.problem, {this.detail}) : bytes = null;
  final Uint8List? bytes;
  final SelfieProblem? problem;

  /// Código curto do erro técnico (ex.: "picker:no_available_camera"), para
  /// diagnóstico. Nunca leva imagem, caminho de arquivo ou dado pessoal.
  final String? detail;
}

/// Falhas ao falar com o servidor, já traduzidas para a tela.
enum PunchFailure {
  network('Sem conexão com o servidor. Verifique a internet e tente de novo.'),
  sessionExpired('Sua sessão terminou. Entre novamente.'),
  tooSoon('Você acabou de registrar um ponto. Aguarde um minuto para registrar outro.'),
  windowExpired('O tempo para a selfie acabou. Registre o ponto de novo.'),
  alreadyConfirmed('Este ponto já estava confirmado.'),
  invalidSelfie('O servidor não aceitou a foto. Tire outra selfie.'),
  noLink('Sua conta não está ligada a um vínculo ativo. Procure o RH.'),
  companyInactive('A empresa está desativada no sistema. Procure o RH.'),
  tenantSuspended('O acesso desta empresa ao ponto está suspenso.'),
  server('O servidor não respondeu como esperado. Tente de novo em instantes.');

  const PunchFailure(this.message);
  final String message;
}

final class PunchException implements Exception {
  const PunchException(this.failure);
  final PunchFailure failure;
  @override
  String toString() => 'PunchException(${failure.name})';
}

/// Porta do servidor (implementação real em lib/integration/backend).
abstract interface class PunchGateway {
  Future<Attendance> attendance(String tenantId);

  /// Etapa 1. [clientEventId] torna o envio repetível sem duplicar o ponto.
  /// O pedido não leva tipo: Entrada/Saída vem decidido na resposta.
  /// [locationAge] = há quanto tempo a localização foi validada: o tempo da
  /// foto e da confirmação não conta como atraso (o servidor decide).
  Future<PunchRecord> register(String tenantId,
      {required String employmentLinkId, required String clientEventId, required DeviceLocation? location, Duration? locationAge});

  /// Etapa 2: a selfie (JPEG) confirma o ponto.
  Future<PunchRecord> confirm(String tenantId, String punchId, Uint8List selfie);
}

/// Porta da localização do aparelho (lib/integration/device).
abstract interface class LocationSource {
  /// Pede a permissão se preciso e lê a posição atual, uma vez.
  Future<LocationResult> current();
}

/// Porta da câmera frontal + checagem de rosto no aparelho.
abstract interface class SelfieCamera {
  /// Pede a permissão da câmera (se preciso), abre a câmera frontal e confere
  /// que há um rosto.
  Future<SelfieResult> capture();

  /// Abre a tela de configurações do app (para liberar câmera ou localização).
  Future<void> openSettings();
}

/// Marcações previstas de um dia de trabalho, na ordem da escala. O servidor
/// decide o tipo do ponto pela alternância, então a 1ª batida do dia é a
/// entrada, a 2ª a saída para o intervalo (ou a saída, sem intervalo) etc.
enum PunchMark {
  entry('a entrada'),
  breakOut('a saída para o intervalo'),
  breakIn('a volta do intervalo'),
  exit('a saída');

  const PunchMark(this.what);
  final String what;
}

/// Os três avisos de cada marcação. Tempos fixos, sem configuração.
enum ReminderStage {
  before(-5),
  onTime(0),
  late(10),

  /// Só na saída do expediente: "Vai ficar até mais tarde?".
  ask(5);

  const ReminderStage(this.offsetMinutes);
  final int offsetMinutes;

  /// Na hora e 10 min depois tocam como ALARME (som em repetição, tela
  /// cheia); 5 min antes é só um lembrete que vibra.
  bool get alarm => this != before;
}

/// Quanto tempo o alarme toca se ninguém mexer; depois vira um aviso parado.
const alarmRingFor = Duration(minutes: 1);

/// O aviso parado aparece quando o alarme para sozinho.
const alarmFollowUpAfter = Duration(minutes: 1);

/// "Adiar": o alarme toca de novo depois deste tempo.
const snoozeFor = Duration(minutes: 5);

/// Teto de avisos agendados de uma vez (o Android limita os alarmes de cada
/// app; ficam os mais próximos e o resto entra no próximo reagendamento).
const maxReminders = 120;

/// Um aviso agendado no aparelho.
@immutable
class PunchReminder {
  const PunchReminder(
      {required this.id, required this.date, required this.time, required this.markTime, required this.mark, required this.stage, required this.companyName, this.leftAt, this.exit, this.stay, this.leave, this.target});
  final int id;

  /// HH:MM da saída real para o intervalo, quando a volta conta a partir dela.
  final String? leftAt;

  /// A marcação deste aviso, para conferir na hora de tocar se já foi batida.
  final AlarmTarget? target;

  /// A saída prevista (só nos avisos da saída do expediente).
  final ExitInfo? exit;

  /// Lembrete que a pessoa pediu em "Vou ficar até mais tarde".
  final StayPlan? stay;

  /// Lembrete da hora escolhida em "Vou sair mais cedo".
  final LeavePlan? leave;

  /// Lembrete pedido pela própria pessoa: faixa de ids própria, só ele e o aviso parado.
  bool get _asked => stay != null || leave != null;

  /// Pergunta se a pessoa vai ficar: 5 e 10 min depois da saída prevista.
  bool get asksToStay => exit != null && (stage == ReminderStage.ask || stage == ReminderStage.late);

  /// HH:MM da marcação na escala (o aviso pode ser antes ou depois dela).
  final String markTime;

  /// Dia civil AAAA-MM-DD e hora HH:MM do AVISO, no fuso da operação.
  final String date;
  final String time;
  final PunchMark mark;
  final ReminderStage stage;
  final String companyName;

  String get title => switch (stage) {
        _ when _asked => 'Hora de bater a saída',
        _ when asksToStay => 'Vai ficar até mais tarde?',
        ReminderStage.before => 'Faltam 5 min para bater ${mark.what}',
        ReminderStage.onTime => 'Hora de bater ${mark.what}',
        ReminderStage.late || ReminderStage.ask => 'Você ainda não bateu ${mark.what}',
      };
  String get body => 'Toque para registrar o ponto: localização e foto. ($companyName)';

  bool get ringsAlarm => stage.alarm;

  /// Só o alarme da hora pode ser adiado; o de 10 min depois é o último.
  bool get canSnooze => stage == ReminderStage.onTime;

  /// Id comum aos avisos da mesma marcação (início da faixa dela: 4 ids; na
  /// saída, que é a última do dia, 5).
  int get baseId => _asked ? id : id - stage.index;

  /// Aviso parado quando o ÚLTIMO alarme (10 min depois) para sozinho: a 4ª
  /// posição da faixa da marcação (os três avisos usam as posições 0 a 2).
  /// O alarme da hora não tem: o de 10 min depois ainda vai tocar.
  int? get followUpId => _asked
      ? id + 1
      : stage == ReminderStage.late
          ? baseId + (exit == null ? 3 : 4)
          : null;
}

/// A marcação a que um alarme se refere. Não usa a posição do dia na lista do
/// servidor: ela muda de um dia para o outro, e o alarme fica dias agendado.
@immutable
class AlarmTarget {
  const AlarmTarget({required this.linkId, required this.workDate, required this.index, required this.mark});
  factory AlarmTarget.fromJson(Map<String, dynamic> j) => AlarmTarget(
        linkId: j['linkId'] as String,
        workDate: j['workDate'] as String,
        index: j['index'] as int,
        mark: PunchMark.values.byName(j['mark'] as String),
      );
  final String linkId;

  /// Dia da jornada (AAAA-MM-DD).
  final String workDate;

  /// Posição da marcação no dia (0 = entrada).
  final int index;
  final PunchMark mark;

  Map<String, Object?> toJson() => {'linkId': linkId, 'workDate': workDate, 'index': index, 'mark': mark.name};
}

/// O que a tela do alarme mostra; vai no payload da notificação.
@immutable
class AlarmScreenData {
  const AlarmScreenData({
    required this.id,
    this.followUpId,
    required this.baseId,
    required this.title,
    required this.subtitle,
    required this.canSnooze,
    this.snoozed = false,
    this.exit,
    this.reason,
    this.target,
  });

  factory AlarmScreenData.fromReminder(PunchReminder r) => AlarmScreenData(
        id: r.id,
        followUpId: r.followUpId,
        baseId: r.baseId,
        title: r.title,
        subtitle: switch (r) {
          PunchReminder(stay: final s?) => 'Você disse que ficaria até as ${stayClock(s.until)}',
          PunchReminder(leave: final l?) => 'Você avisou que sairia às ${stayClock(l.at)}',
          PunchReminder(asksToStay: true) => 'Sua saída era às ${r.markTime} e ainda não foi batida',
          PunchReminder(canSnooze: true, leftAt: final left?) => '${r.companyName} · você saiu às $left',
          PunchReminder(canSnooze: true) => '${r.companyName} · escala das ${r.markTime}',
          _ => 'Era às ${r.markTime} · ${r.companyName}',
        },
        canSnooze: r.canSnooze,
        exit: r.exit,
        reason: r.stay?.reasonText,
        target: r.target,
      );

  static const _prefix = 'alarme:';

  /// null quando o payload não é de alarme (lembrete comum ou estragado).
  static AlarmScreenData? fromPayload(String? payload) {
    if (payload == null || !payload.startsWith(_prefix)) return null;
    try {
      final m = jsonDecode(payload.substring(_prefix.length)) as Map<String, dynamic>;
      return AlarmScreenData(
        id: m['id'] as int,
        followUpId: m['followUpId'] as int?,
        baseId: m['baseId'] as int,
        title: m['title'] as String,
        subtitle: m['subtitle'] as String,
        canSnooze: m['canSnooze'] as bool,
        snoozed: m['snoozed'] as bool? ?? false,
        exit: m['exit'] == null ? null : ExitInfo.fromJson(m['exit'] as Map<String, dynamic>),
        reason: m['reason'] as String?,
        target: m['target'] == null ? null : AlarmTarget.fromJson(m['target'] as Map<String, dynamic>),
      );
    } catch (_) {
      return null;
    }
  }

  final int id;
  final int? followUpId;
  final int baseId;
  final String title;
  final String subtitle;
  final bool canSnooze;

  /// Alarme que voltou pelo "Adiar".
  final bool snoozed;

  /// A saída do expediente a que este alarme se refere (null nas outras marcações).
  final ExitInfo? exit;

  /// O motivo que a pessoa deu para ficar (só no lembrete que ela pediu).
  final String? reason;

  /// A marcação deste alarme (null no lembrete "Vou ficar" e nos alarmes
  /// agendados por versões antigas do app).
  final AlarmTarget? target;

  /// É o lembrete que a pessoa pediu em "Vou ficar até mais tarde".
  bool get isStay => baseId >= _stayIds && baseId < _leaveIds;

  /// É o lembrete da hora escolhida em "Vou sair mais cedo".
  bool get isLeave => baseId >= _leaveIds;

  /// Mostra "Não volto mais hoje": o alarme é da volta do intervalo.
  bool get asksIfBack => target?.mark == PunchMark.breakIn;

  /// Faixa de ids de todos os avisos da jornada deste alarme.
  ({int from, int to})? get dayIds {
    final t = target;
    if (t == null || isLeave) return null;
    final from = baseId - t.index * 4;
    return (from: from, to: from + 99);
  }

  /// Todos os avisos desta marcação (5 min antes, na hora, depois e o parado).
  List<int> get markIds => [for (var i = 0; i < (isStay || isLeave ? 2 : exit == null ? 4 : 5); i++) baseId + i];

  /// Mostra "Vou ficar até mais tarde".
  bool get asksToStay => exit != null && !canSnooze;

  /// "Adiar" na hora da saída só silencia: 5 min depois já vem a pergunta
  /// "Vai ficar até mais tarde?" (senão tocariam dois alarmes juntos).
  bool get snoozeOnlyStops => exit != null && canSnooze;

  String toPayload() =>
      _prefix +
      jsonEncode({
        'id': id,
        'followUpId': followUpId,
        'baseId': baseId,
        'title': title,
        'subtitle': subtitle,
        'canSnooze': canSnooze,
        'snoozed': snoozed,
        'exit': ?exit?.toJson(),
        'reason': ?reason,
        'target': ?target?.toJson(),
      });

  AlarmScreenData snoozedCopy() =>
      AlarmScreenData(id: id, followUpId: followUpId, baseId: baseId, title: title, subtitle: subtitle, canSnooze: canSnooze, snoozed: true, target: target);
}

/// Um alarme adiado continua agendado ao reagendar só enquanto a marcação
/// dele ainda não foi batida (ela segue com algum aviso na lista nova).
bool keepSnoozedAlarm(AlarmScreenData a, List<PunchReminder> next) => a.snoozed && next.any((r) => r.baseId == a.baseId);

/// Porta dos avisos locais (vibram e aparecem perto do horário da escala).
abstract interface class PunchReminders {
  /// Os avisos já podem ser mostrados? Não pede nada à pessoa.
  Future<bool> enabled();

  /// Pede a permissão de notificações (só em resposta a um toque).
  Future<bool> request();

  /// O aviso pode chegar na hora certa (alarme exato liberado)? Não pede nada.
  Future<bool> exactEnabled();

  /// Pede a permissão de alarme exato ("Alarmes e lembretes", Android 12+),
  /// só em resposta a um toque. Sem ela os avisos seguem, aproximados.
  Future<bool> requestExact();

  /// [handler] é chamado quando a pessoa toca num aviso (também quando o
  /// toque abriu o app).
  void onTap(void Function() handler);

  /// [handler] é chamado quando um ALARME abre a tela cheia (ou a pessoa
  /// toca nele): o app mostra a tela do alarme com os botões.
  void onAlarm(void Function(AlarmScreenData alarm) handler);

  /// O alarme pode acender a tela cheia ("Notificações em tela cheia",
  /// Android 14+)? Não pede nada. Sem ela o alarme toca no alto da tela.
  Future<bool> fullScreenEnabled();

  /// Abre a tela do Android para liberar a tela cheia (só em resposta a um toque).
  Future<bool> requestFullScreen();

  /// Com o celular EM USO, a tela do alarme pode abrir por cima do que a
  /// pessoa estiver vendo ("Aparecer sobre outros apps")? Não pede nada. Sem
  /// ela aparece só uma faixa, que some com o som ainda tocando.
  Future<bool> overAppsEnabled();

  /// Abre a tela do Android para liberar (só em resposta a um toque); responde
  /// quando a pessoa volta.
  Future<bool> requestOverApps();

  /// O aviso de 5 min antes foi desligado, posto no silencioso ou ficou sem
  /// vibrar nas notificações do Android? É separado do alarme: um pode estar
  /// desligado e o outro não. Não pede nada.
  Future<bool> beforeSilenced();

  /// Abre os ajustes do Android desse aviso (só em resposta a um toque);
  /// responde como [beforeSilenced] quando a pessoa volta.
  Future<bool> openBeforeSettings();

  /// Toca o alarme agora, por poucos segundos, para a pessoa ouvir o som.
  Future<void> testAlarm();

  /// O alarme que está tocando agora (na barra de notificações), ou null.
  /// Liga a tela do alarme ao som: abre se estiver tocando, fecha se parou.
  Future<AlarmScreenData?> ringingAlarm();

  /// ESTE alarme ainda toca? (false = o som parou)
  Future<bool> isRinging(AlarmScreenData alarm);

  /// Para o alarme (e o aviso parado que viria depois dele).
  Future<void> stopAlarm(AlarmScreenData alarm);

  /// A marcação deste alarme já foi batida: apaga todos os avisos dela.
  Future<void> cancelMark(AlarmScreenData alarm);

  /// "Não volto mais hoje": apaga todos os avisos da jornada deste alarme.
  Future<void> cancelDay(AlarmScreenData alarm);

  /// Para o alarme e agenda de novo para daqui a [snoozeFor].
  Future<void> snoozeAlarm(AlarmScreenData alarm);

  /// [handler] é chamado quando a pessoa toca no aviso parado da saída: o
  /// app abre no início, onde a mensagem espera a resposta.
  void onOpenHome(void Function() handler);

  /// [handler] é chamado quando a pessoa toca em "Vou ficar" na notificação.
  void onStay(void Function(AlarmScreenData alarm) handler);

  /// Agenda o lembrete que a pessoa pediu e apaga os avisos [replaces] (os da
  /// saída prevista). Lança se não der para agendar.
  Future<void> scheduleStay(PunchReminder reminder, {required List<int> replaces, required String timeZone});

  /// Pede para desbloquear o celular (a tela do alarme abre por cima da
  /// tela bloqueada). true = desbloqueado (ou já estava).
  Future<bool> unlock();

  /// Fecha a tela do alarme e devolve a tela bloqueada, se estava bloqueada.
  Future<void> leaveLockScreen();

  /// Substitui todos os avisos agendados por estes.
  Future<void> schedule(List<PunchReminder> reminders, {required String timeZone});
  Future<void> clear();
}

/// Marcações previstas do dia (na folga do banco de parte do dia, com a entrada
/// ou a saída combinada), com o instante (no fuso da operação, guardado
/// como UTC "ingênuo"). Horário depois da meia-noite em turno noturno cai no
/// dia seguinte.
List<(PunchMark, DateTime)> plannedMarks(DayPlan d) {
  final starts = d.startsAt, ends = d.agreedEnd, enters = d.agreedStart;
  if (d.kind != DayKind.work || starts == null || ends == null || enters == null || !_isHm(starts) || !_isHm(ends) || !_isHm(enters)) return const [];
  final start = _at(d.date, starts);
  DateTime after(String hm) {
    final t = _at(d.date, hm);
    return t.isBefore(start) ? t.add(const Duration(days: 1)) : t;
  }

  final end = _at(d.date, ends).add(Duration(days: d.agreedOvernight ? 1 : 0));
  return [
    (PunchMark.entry, after(enters)),
    for (final b in d.agreedBreaks.where((b) => _isHm(b.startsAt) && _isHm(b.endsAt))) ...[
      (PunchMark.breakOut, after(b.startsAt)),
      (PunchMark.breakIn, after(b.endsAt)),
    ],
    (PunchMark.exit, end),
  ];
}

/// Ids dos lembretes "Vou ficar até mais tarde": faixa própria, 10 por vínculo.
const _stayIds = 900000;

/// Ids dos lembretes "Vou sair mais cedo": idem.
const _leaveIds = 950000;

/// O lembrete pedido em [plan], a partir do alarme em que a pessoa respondeu
/// (dele sai a posição do vínculo, sem depender da jornada já carregada).
PunchReminder stayReminderFrom(AlarmScreenData a, StayPlan plan) =>
    _stayReminder(a.baseId >= _stayIds ? a.baseId : _stayIds + (a.baseId - 1000) ~/ 10000 * 10, plan);

PunchReminder _stayReminder(int id, StayPlan p) => PunchReminder(
      id: id,
      date: _dateOf(p.until),
      time: _timeOf(p.until),
      markTime: _timeOf(p.exit.at),
      mark: PunchMark.exit,
      stage: ReminderStage.late,
      companyName: '',
      exit: p.exit,
      stay: p,
    );

PunchReminder _leaveReminder(int id, LeavePlan p) => PunchReminder(
      id: id,
      date: _dateOf(p.at),
      time: _timeOf(p.at),
      markTime: _timeOf(p.at),
      mark: PunchMark.exit,
      stage: ReminderStage.late,
      companyName: '',
      leave: p,
      // Não é uma marcação da escala: serve para conferir, na hora, se já saiu.
      target: AlarmTarget(linkId: p.linkId, workDate: p.workDate, index: 0, mark: PunchMark.exit),
    );

/// O lembrete não vale mais: a pessoa bateu o ponto depois de avisar (ou já
/// tinha fechado o dia), o vínculo saiu, ou faz tempo demais.
bool stayIsOver(StayPlan p, Attendance a, DateTime now) {
  final link = a.links.where((l) => l.employmentLinkId == p.exit.linkId && l.canPunch).firstOrNull;
  if (link == null || now.difference(p.until) > stayForgottenAfter) return true;
  final done = link.punchesToday.where((x) => x.confirmed).toList();
  if (done.any((x) => x.recordedAt.isAfter(p.createdAt))) return true;
  final day = link.days.where((d) => d.date == p.exit.workDate).firstOrNull;
  return p.exit.workDate == a.today && day != null && !exitOpen(link, day);
}

/// A saída do expediente de HOJE ainda falta? Olha a ÚLTIMA batida, e não só
/// a quantidade: na escala sem horário de almoço, quem bateu entrada, almoço
/// e volta já tem mais batidas que marcações previstas e segue trabalhando.
bool exitOpen(LinkAttendance link, DayPlan today) => _exitOpen(link.punchesToday, today);

bool _exitOpen(List<PunchRecord> punches, DayPlan today) {
  final done = punches.where((p) => p.confirmed).toList()..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
  if (done.isEmpty || done.last.kind == PunchKind.entry) return true;
  return dayRoles([for (final p in done) (at: p.recordedAt, kind: p.kind)], plan: today).last.isBreakOut;
}

/// Depois de quanto tempo da saída prevista a mensagem do início pergunta.
const _askAfter = Duration(minutes: 5);

/// Saída pendente, para a mensagem do início do app. Não depende de o alarme
/// ter tocado nem de permissão nenhuma.
@immutable
class PendingExit {
  const PendingExit({required this.alarm, required this.companyName, required this.stay, required this.waiting});

  /// O mesmo conteúdo do alarme da pergunta (abre a tela da escolha).
  final AlarmScreenData alarm;
  final String companyName;

  /// O que a pessoa já respondeu, se respondeu.
  final StayPlan? stay;

  /// Ainda não chegou a hora que a pessoa escolheu: só informa.
  final bool waiting;
}

/// As saídas pendentes agora ([now] na hora civil da operação): passou 5 min
/// da saída prevista sem bater, ou a pessoa disse que ficaria. Quem não bateu
/// nenhum ponto hoje não é perguntado, nem quem avisou que saía mais cedo
/// ([leaves], só os que ainda valem).
List<PendingExit> pendingExits(Attendance a, List<StayPlan> stays, DateTime now, {List<LeavePlan> leaves = const []}) {
  final out = <PendingExit>[];
  for (final (li, link) in a.links.indexed) {
    if (!link.canPunch) continue;
    final stay = stays.where((p) => p.exit.linkId == link.employmentLinkId && !stayIsOver(p, a, now)).firstOrNull;
    if (stay != null) {
      final alarm = AlarmScreenData.fromReminder(_stayReminder(_stayIds + li * 10, stay));
      out.add(PendingExit(alarm: alarm, companyName: link.companyName, stay: stay, waiting: stay.until.isAfter(now)));
      continue;
    }
    final done = link.punchesToday.where((p) => p.confirmed).length;
    if (done == 0) continue;
    for (final (di, day) in link.days.indexed) {
      if (day.date != a.today || !exitOpen(link, day)) continue;
      if (leaves.any((p) => p.linkId == link.employmentLinkId && p.workDate == day.date)) continue;
      // Férias, afastamento e feriado: só pergunta a quem está trabalhando.
      if (day.notExpected && done.isEven) continue;
      final marks = plannedMarks(day);
      if (marks.isEmpty) continue;
      final at = marks.last.$2;
      if (now.isBefore(at.add(_askAfter)) || now.difference(at) > stayForgottenAfter) continue;
      final ask = PunchReminder(
        id: _markBaseId(li, di, marks.length - 1) + ReminderStage.ask.index,
        date: _dateOf(now),
        time: _timeOf(now),
        markTime: _timeOf(at),
        mark: PunchMark.exit,
        stage: ReminderStage.ask,
        companyName: link.companyName,
        exit: ExitInfo(linkId: link.employmentLinkId, workDate: day.date, at: at, timeZone: a.timeZone),
      );
      out.add(PendingExit(alarm: AlarmScreenData.fromReminder(ask), companyName: link.companyName, stay: null, waiting: false));
    }
  }
  return out;
}

/// Posição da jornada da noite de ontem na faixa de ids (os dias do servidor usam 0 a 6).
const _nightIndex = 9;

/// Começo da faixa de ids dos avisos de uma marcação.
int _markBaseId(int link, int day, int mark) => 1000 + link * 10000 + day * 100 + mark * 4;

/// A marcação de posição [index] já foi batida? [punches]: os pontos da jornada.
bool _markDone(List<PunchRecord> punches, DayPlan day, int index, PunchMark mark) =>
    mark == PunchMark.exit ? !_exitOpen(punches, day) : index < punches.length;

/// A jornada do dia [workDate] e os pontos dela: a de hoje ou a da noite que
/// começou ontem ([nights]). null = não é nenhuma das duas.
({DayPlan day, List<PunchRecord> punches})? shiftOf(Attendance a, LinkAttendance link, String workDate, List<NightShift> nights) {
  final split = splitNight(a, link, nights);
  if (split.night case final night? when night.date == workDate) return (day: night, punches: split.ofNight);
  final day = workDate == a.today ? link.days.where((d) => d.date == workDate).firstOrNull : null;
  return day == null ? null : (day: day, punches: split.today);
}

/// A marcação de [alarm] já foi batida, pelo que o servidor acabou de mandar?
/// Só responde sim com certeza: vínculo, dia ou marcação que não aparecem mais
/// dão não, e o alarme toca. Quem avisou que saía mais cedo ([leaves]) também
/// não é chamado para o que viria depois.
bool alarmPunched(AlarmScreenData alarm, Attendance a, {required DateTime now, List<StayPlan> stays = const [], List<LeavePlan> leaves = const [], List<NightShift> nights = const []}) {
  if (alarm.isStay) {
    final plan = stays.where((p) => p.exit.linkId == alarm.exit?.linkId && p.exit.workDate == alarm.exit?.workDate).firstOrNull;
    return plan != null && a.links.any((l) => l.employmentLinkId == plan.exit.linkId && l.canPunch) && stayIsOver(plan, a, now);
  }
  final t = alarm.target;
  final link = a.links.where((l) => l.employmentLinkId == t?.linkId).firstOrNull;
  if (t == null || link == null) return false;
  final shift = shiftOf(a, link, t.workDate, nights);
  if (shift == null) return false;
  final (:day, :punches) = shift;
  final leave = leaves.where((p) => p.linkId == t.linkId && p.workDate == t.workDate).firstOrNull;
  final leaving = leave == null ? null : leaveState(leave, a, now, nights: nights);
  // O lembrete de "Vou sair mais cedo": quem já está fora não precisa dele.
  if (alarm.isLeave) return leaving == LeaveState.done || punches.lastOrNull?.kind == PunchKind.exit;
  final marks = marksAfter(day, punches);
  if (t.index >= marks.length || marks[t.index].$1 != t.mark) return false;
  return _markDone(punches, day, t.index, t.mark) || (leaving != null && leaveSilences(leave, markAt: marks[t.index].$2, when: now));
}

/// Avisos dos próximos dias: para cada marcação prevista, 5 min antes, na
/// hora e 10 min depois; na saída do expediente, também 5 min depois
/// (pergunta se vai ficar). Quem já disse até que horas fica ([stays]) recebe
/// só o lembrete que pediu no lugar dos avisos daquela saída. O que já passou não é agendado. As marcações de
/// HOJE já feitas saem pela contagem de pontos CONFIRMADOS de hoje (o
/// servidor decide o tipo por alternância): com 1 ponto, a entrada já foi
/// batida; com 2, também a marcação seguinte; e assim por diante.
/// Quem avisou que sai mais cedo ([leaves]) recebe só o lembrete daquela hora no
/// lugar de tudo o que viria depois dela na jornada.
/// Férias, afastamento, feriado e folga do banco não avisam, salvo HOJE para quem bateu a
/// entrada e está trabalhando: aí os avisos que faltam valem até a saída.
/// A jornada da noite que começou ONTEM ([nights], guardada no aparelho) segue
/// avisando depois da meia-noite, até a saída.
List<PunchReminder> buildReminders(Attendance a, {required String nowDate, required String nowTime, List<StayPlan> stays = const [], List<LeavePlan> leaves = const [], List<NightShift> nights = const []}) {
  final now = _at(nowDate, nowTime);
  final out = <(DateTime, PunchReminder)>[];
  for (final (li, link) in a.links.indexed) {
    if (!link.canPunch) continue;
    final stay = stays.where((p) => p.exit.linkId == link.employmentLinkId).firstOrNull;
    if (stay != null && stay.until.isAfter(now)) out.add((stay.until, _stayReminder(_stayIds + li * 10, stay)));
    final split = splitNight(a, link, nights);
    for (final (di, day) in [
      if (split.night case final night?) (_nightIndex, night),
      ...link.days.indexed,
    ]) {
      // As batidas da jornada em curso; null nos dias que ainda não começaram.
      final punches = di == _nightIndex ? split.ofNight : (day.date == a.today ? split.today : null);
      if (day.notExpected && !(punches?.length.isOdd ?? false)) continue;
      final leave = leaves.where((p) => p.linkId == link.employmentLinkId && p.workDate == day.date).firstOrNull;
      final leaving = leave == null ? null : leaveState(leave, a, now, nights: nights);
      if (leave != null && leave.remind && leaving == LeaveState.planned) out.add((leave.at, _leaveReminder(_leaveIds + li * 10, leave)));
      final planned = plannedMarks(day);
      for (final (mi, (mark, at)) in marksAfter(day, punches).indexed) {
        // A volta do intervalo conta da saída real, e não do horário da escala.
        final moved = at != planned[mi].$2;
        final isExit = mark == PunchMark.exit;
        if (punches != null && _markDone(punches, day, mi, mark)) continue;
        if (isExit && stay?.exit.workDate == day.date) continue;
        final exit = isExit ? ExitInfo(linkId: link.employmentLinkId, workDate: day.date, at: at, timeZone: a.timeZone) : null;
        for (final stage in ReminderStage.values) {
          if (stage == ReminderStage.ask && !isExit) continue;
          final when = at.add(Duration(minutes: stage.offsetMinutes));
          if (!when.isAfter(now)) continue;
          if (leaving != null && leaveSilences(leave, markAt: at, when: when)) continue;
          out.add((
            when,
            PunchReminder(
              id: _markBaseId(li, di, mi) + stage.index,
              date: _dateOf(when),
              time: _timeOf(when),
              markTime: _timeOf(at),
              mark: mark,
              stage: stage,
              companyName: link.companyName,
              leftAt: moved ? _timeOf(civilOf(punches![mi - 1].recordedAt)) : null,
              exit: exit,
              target: AlarmTarget(linkId: link.employmentLinkId, workDate: day.date, index: mi, mark: mark),
            ),
          ));
        }
      }
    }
  }
  out.sort((x, y) => x.$1.compareTo(y.$1));
  return [for (final (_, r) in out.take(maxReminders)) r];
}

final _hm = RegExp(r'^\d{2}:\d{2}$');
bool _isHm(String s) => _hm.hasMatch(s);
int _minutes(String hm) => int.parse(hm.substring(0, 2)) * 60 + int.parse(hm.substring(3, 5));

DateTime _at(String date, String hm) => DateTime.utc(
      int.parse(date.substring(0, 4)),
      int.parse(date.substring(5, 7)),
      int.parse(date.substring(8, 10)),
      int.parse(hm.substring(0, 2)),
      int.parse(hm.substring(3, 5)),
    );

String _two(int n) => n.toString().padLeft(2, '0');
String _dateOf(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-${_two(d.day)}';
String _timeOf(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';
