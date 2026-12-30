import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../app/local_preferences.dart';
import '../registration/registration_models.dart';
import 'alarm_refresh.dart';
import 'leave_early.dart';
import 'lunch_return.dart';
import 'night_shift.dart';
import 'punch_models.dart';
import 'punch_roles.dart';
import 'stay_later.dart';

/// O que o registro de ponto precisa do mundo de fora (servidor e aparelho).
class PunchDeps {
  PunchDeps({required this.gateway, required this.location, required this.camera, required this.reminders, this.alarms, this.background, DateTime Function()? now, String Function()? newId})
      : now = now ?? DateTime.now,
        newId = newId ?? const Uuid().v4;

  final PunchGateway gateway;
  final LocationSource location;
  final SelfieCamera camera;
  final PunchReminders reminders;

  /// Alarme em dia com o app fechado (ver alarm_refresh.dart). Sem eles, o
  /// alarme se atualiza só ao abrir o app.
  final AlarmScheduleGateway? alarms;
  final BackgroundRefresh? background;
  final DateTime Function() now;
  final String Function() newId;
}

/// Estado do ponto REAL: a jornada de hoje, os avisos e as operações do
/// + Registrar (validar a localização, tirar a foto, gravar). Não guarda
/// coordenadas nem a foto: elas só passam por aqui a caminho do servidor.
class PunchController extends ChangeNotifier {
  PunchController(this._d, {LocalPreferences? preferences}) : _prefs = preferences ?? MemoryPreferences() {
    _d.reminders.onTap(_reminderTapped);
    _d.reminders.onAlarm(_alarmRang);
    _d.reminders.onStay((a) => unawaited(alarmStay(a)));
    _d.reminders.onOpenHome(() {
      _openHome = true;
      notifyListeners();
    });
    _d.background?.onRefresh(refreshAlarms);
  }
  final PunchDeps _d;
  final LocalPreferences _prefs;

  bool _openRegister = false;
  AlarmScreenData? _alarm;

  /// Um alarme abriu a tela cheia: o app mostra a tela do alarme.
  /// O mesmo alarme pode chegar duas vezes (o aviso e a tela por cima dos
  /// outros apps): com a tela dele já aberta, não há o que fazer.
  void _alarmRang(AlarmScreenData a) {
    if (alarmOnScreen && _shown == _key(a)) return;
    _alarm = a;
    notifyListeners();
  }

  /// A tela do alarme está aberta (o anfitrião do app marca ao abrir e fechar).
  bool alarmOnScreen = false;
  String? _shown;

  /// Alarmes cuja tela já fechou (pelo botão ou pelo tempo), com a hora.
  /// A verificação periódica não reabre a mesma tela: ela só volta pelo
  /// próprio alarme (o "Adiar" toca de novo como alarme novo).
  final _closed = <String, DateTime>{};
  static String _key(AlarmScreenData a) => '${a.id}:${a.snoozed}:${a.subtitle}';

  /// O anfitrião avisa que a tela deste alarme fechou.
  void alarmScreenClosed(AlarmScreenData a) {
    alarmOnScreen = false;
    _closed[_key(a)] = DateTime.now();
  }

  /// Se um alarme está tocando e a tela dele não está aberta, pede a tela.
  /// Chamado ao abrir o app, ao voltar para ele e de tempos em tempos com
  /// ele na frente (o Android não avisa o app quando o alarme toca com o
  /// celular em uso).
  Future<void> checkRinging() async {
    if (alarmOnScreen || _alarm != null) return;
    final AlarmScreenData? a;
    try {
      a = await _d.reminders.ringingAlarm();
    } catch (_) {
      return;
    }
    if (a == null || alarmOnScreen || _alarm != null) return;
    final closed = _closed[_key(a)];
    if (closed != null && DateTime.now().difference(closed) < const Duration(minutes: 10)) return;
    _alarm = a;
    notifyListeners();
  }

  /// O alarme desta tela ainda está tocando? (false = o som parou)
  Future<bool> stillRinging(AlarmScreenData a) async {
    try {
      return await _d.reminders.isRinging(a);
    } catch (_) {
      return true; // sem notícia do Android: a tela fecha pelo tempo máximo
    }
  }

  /// Consome o alarme a mostrar (uma vez).
  AlarmScreenData? takeAlarm() {
    final a = _alarm;
    _alarm = null;
    if (a != null) _shown = _key(a);
    return a;
  }

  /// "Registrar ponto" no alarme: para de tocar, pede para desbloquear e,
  /// desbloqueado, abre o + Registrar. Sem desbloquear, só volta à tela
  /// bloqueada (nada do app fica por cima dela).
  Future<void> alarmRegister(AlarmScreenData a) async {
    await _d.reminders.stopAlarm(a);
    if (await _d.reminders.unlock()) {
      _openRegister = true;
      notifyListeners();
    } else {
      await _d.reminders.leaveLockScreen();
    }
  }

  // ------------------------------------------------ "Vou ficar até mais tarde"

  bool _openHome = false;

  /// Consome o pedido de abrir o início (toque no aviso parado da saída).
  bool takeOpenHome() {
    final v = _openHome;
    _openHome = false;
    return v;
  }

  /// O que está guardado no aparelho, já lido (para as telas).
  List<StayPlan> _stayPlans = const [];

  /// Saídas pendentes agora: a mensagem do início, que não depende do alarme.
  List<PendingExit> get openExits {
    final a = _attendance;
    return a == null ? const [] : pendingExits(a, _stayPlans, civilNow(), leaves: [for (final p in _leavePlans) if (_stateOf(p) != null) p]);
  }

  /// A pessoa respondeu pela mensagem do início: abre a tela da escolha.
  void askStay(PendingExit e) {
    _stay = e.alarm;
    notifyListeners();
  }

  /// O app voltou para a frente (ou segue aberto): confere de novo os pontos e
  /// a escala, se a última leitura já passou de [olderThan]. Vale também sem
  /// saída pendente: a jornada lida antes da entrada, ou ontem, não sabe que
  /// há uma saída por bater, e a mensagem do início não apareceria.
  Future<void> recheckExits({Duration olderThan = const Duration(minutes: 1)}) async {
    final at = _askedAt;
    if (at != null && _d.now().difference(at).abs() < olderThan) return;
    await refresh();
  }

  AlarmScreenData? _stay;

  /// "Vou ficar até mais tarde": para de tocar, pede para desbloquear e abre a
  /// tela da escolha. Sem desbloquear, volta à tela bloqueada (o alarme
  /// seguinte da saída, se houver, pergunta de novo).
  Future<void> alarmStay(AlarmScreenData a) async {
    await _d.reminders.stopAlarm(a);
    if (await _d.reminders.unlock()) {
      _stay = a;
      notifyListeners();
    } else {
      await _d.reminders.leaveLockScreen();
    }
  }

  /// Consome o pedido de abrir a tela da escolha.
  AlarmScreenData? takeStay() {
    final a = _stay;
    _stay = null;
    return a;
  }

  /// O relógio do servidor, avançado desde a última leitura (sem ela, o do
  /// aparelho).
  DateTime _serverNow() {
    final at = _loadedAt, a = _attendance;
    return at == null || a == null ? nowUtc() : a.serverTime.toUtc().add(_d.now().difference(at));
  }

  /// Agora na hora civil da operação (UTC "ingênuo", fuso fixo UTC−3).
  DateTime civilNow() => _serverNow().subtract(const Duration(hours: 3));

  Future<List<StayPlan>> _stays() async {
    try {
      return StayPlan.decodeAll(await _prefs.read(StayPlan.storageKey));
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveStays(List<StayPlan> l) async {
    await _prefs.write(StayPlan.storageKey, l.isEmpty ? null : StayPlan.encodeAll(l));
    _stayPlans = l;
  }

  /// O que a pessoa já tinha respondido para esta saída (para mudar).
  Future<StayPlan?> stayFor(ExitInfo exit) async =>
      (await _stays()).where((p) => p.exit.linkId == exit.linkId && p.exit.workDate == exit.workDate).firstOrNull;

  /// Guarda a escolha neste aparelho e agenda o lembrete no lugar dos avisos
  /// daquela saída. false = não deu para agendar (nada muda).
  Future<bool> stayUntil(AlarmScreenData a, {required DateTime until, required StayReason reason, String note = ''}) {
    final exit = a.exit;
    if (exit == null || !until.isAfter(civilNow())) return Future.value(false);
    return _inOrder(() async {
      final before = await _stays();
      final plan = StayPlan(exit: exit, until: until, reason: reason, note: note.trim(), createdAt: _serverNow());
      try {
        await _saveStays([...before.where((p) => p.exit.linkId != exit.linkId), plan]);
        // Vai ficar: o "Vou sair mais cedo" deste vínculo não vale mais.
        await _saveLeaves([for (final p in await _leaves()) if (p.linkId != exit.linkId) p]);
        try {
          await _d.reminders.scheduleStay(stayReminderFrom(a, plan), replaces: [for (var i = 0; i < 5; i++) a.baseId + i], timeZone: exit.timeZone);
        } catch (_) {
          // Com os avisos desligados, o lembrete é a mensagem do início.
          if (!remindersKnownOff) rethrow;
        }
        notifyListeners();
        return true;
      } catch (_) {
        try {
          await _saveStays(before);
        } catch (_) {}
        return false;
      }
    });
  }

  // ------------------------------ "Vou sair mais cedo" e "Não volto mais hoje"

  List<LeavePlan> _leavePlans = const [];

  /// As jornadas da noite da última conferência dos alarmes.
  List<NightShift> _nights = const [];

  LeaveState? _stateOf(LeavePlan p) {
    final a = _attendance;
    return a == null ? null : leaveState(p, a, civilNow(), nights: _nights);
  }

  /// O que a pessoa avisou neste vínculo e em que pé está (null = nada valendo).
  ({LeavePlan plan, LeaveState state})? leaveOf(String linkId) {
    for (final p in _leavePlans) {
      if (p.linkId != linkId) continue;
      if (_stateOf(p) case final s?) return (plan: p, state: s);
    }
    return null;
  }

  /// A saída prevista de hoje, para "Vou sair mais cedo" (ou mudar a hora): só
  /// para quem está trabalhando agora, antes dela.
  DateTime? canLeaveEarly(LinkAttendance link) {
    final day = link.today;
    if (day == null || !link.canPunch || _confirmedToday(link).lastOrNull?.kind != PunchKind.entry) return null;
    final end = plannedMarks(day).lastOrNull?.$2;
    return end != null && civilNow().isBefore(end) ? end : null;
  }

  /// "Não volto mais hoje": quem bateu uma saída e ainda tem horário da escala
  /// pela frente (o app não sabe se foi almoço ou o fim do dia).
  bool canStayOut(LinkAttendance link) {
    final day = link.today;
    if (day == null || !link.canPunch || leaveOf(link.employmentLinkId)?.state == LeaveState.done) return false;
    if (_confirmedToday(link).lastOrNull?.kind != PunchKind.exit) return false;
    final now = civilNow();
    return plannedMarks(day).any((m) => m.$2.isAfter(now));
  }

  /// Guarda o aviso e troca os alarmes. [at] null = já saiu ou sai agora.
  /// false = não deu (nada muda).
  Future<bool> leaveEarly(LinkAttendance link, {DateTime? at}) {
    final day = link.today;
    final now = civilNow();
    if (day == null || (at != null && !at.isAfter(now))) return Future.value(false);
    return _changeLeave(link.employmentLinkId, LeavePlan(linkId: link.employmentLinkId, workDate: day.date, at: at ?? now, remind: at != null));
  }

  /// "Desfazer": os alarmes da escala voltam.
  Future<bool> undoLeave(String linkId) => _changeLeave(linkId, null);

  Future<bool> _changeLeave(String linkId, LeavePlan? plan) => _inOrder(() async {
        final before = await _leaves();
        final stays = await _stays();
        try {
          await _saveLeaves([...before.where((p) => p.linkId != linkId), ?plan]);
          // Um aviso só por vínculo: quem sai mais cedo não fica até mais tarde.
          if (plan != null && stays.any((p) => p.exit.linkId == linkId)) await _saveStays([for (final p in stays) if (p.exit.linkId != linkId) p]);
          if (!await _rescheduleNow()) throw StateError('os alarmes não foram gravados');
          return true;
        } catch (_) {
          try {
            await _saveLeaves(before);
            await _saveStays(stays);
          } catch (_) {}
          return false;
        } finally {
          if (!_disposed) notifyListeners();
        }
      });

  /// "Não volto mais hoje" na tela do alarme: funciona só com o que veio nele
  /// (a jornada pode ainda não ter carregado) e sem desbloquear o celular.
  Future<void> alarmLeave(AlarmScreenData a) async {
    final t = a.target;
    if (t == null) return alarmDismiss(a);
    try {
      await _d.reminders.stopAlarm(a);
      await _inOrder(() async {
        final plan = LeavePlan(linkId: t.linkId, workDate: t.workDate, at: civilNow(), remind: false);
        await _saveLeaves([...(await _leaves()).where((p) => p.linkId != t.linkId), plan]);
        await _d.reminders.cancelDay(a);
      });
    } catch (_) {
      // Sem conseguir guardar, vale como "Dispensar".
    }
    if (!_disposed) notifyListeners();
    await _d.reminders.leaveLockScreen();
  }

  Future<List<LeavePlan>> _leaves() async {
    try {
      return LeavePlan.decodeAll(await _prefs.read(LeavePlan.storageKey));
    } catch (_) {
      return const [];
    }
  }

  Future<void> _saveLeaves(List<LeavePlan> l) async {
    await _prefs.write(LeavePlan.storageKey, l.isEmpty ? null : LeavePlan.encodeAll(l));
    _leavePlans = l;
  }

  // ------------------------------------------------- volta do almoço esquecida

  /// A jornada como o servidor mandou; [_attendance] é ela com a volta contada.
  Attendance? _received;
  Attendance? get received => _received;
  List<ReturnNote> _returns = const [];

  bool _returnsRead = false;

  /// Uma vez por conta: depois, quem sabe é a memória.
  Future<void> _readReturns() async {
    if (_returnsRead) return;
    final saved = ReturnNote.decodeAll(await _prefs.read(ReturnNote.storageKey));
    if (_returnsRead || _tenantId == null) return;
    _returnsRead = true;
    _returns = [...saved, ..._returns];
  }

  ReturnNote? returnNoteOf(String linkId, String workDate) => noteOf(_returns, linkId, workDate);

  /// Troca o que se sabe da volta de um dia ([change] recebe o que havia). A
  /// tela muda na hora; os alarmes, na fila. Sem conseguir gravar no aparelho,
  /// vale só até fechar o app.
  Future<void> updateReturn(String linkId, String workDate, ReturnNote Function(ReturnNote? before) change) async {
    final a = _received;
    if (a == null) return;
    // O que passou de uma semana não serve mais.
    final oldest = DateTime.parse('${a.today}T00:00:00Z').subtract(const Duration(days: 7)).toIso8601String().substring(0, 10);
    final notes = _returns = [
      for (final n in _returns)
        if (!(n.linkId == linkId && n.workDate == workDate) && n.workDate.compareTo(oldest) >= 0) n,
      change(returnNoteOf(linkId, workDate)),
    ];
    _attendance = withReturns(a, notes);
    _alarmAttendance = null;
    notifyListeners();
    await _inOrder(() async {
      if (!identical(notes, _returns)) return; // outra resposta (ou a saída da conta) já entrou na fila
      try {
        await _prefs.write(ReturnNote.storageKey, ReturnNote.encodeAll(notes));
      } catch (_) {}
      await _rescheduleNow();
    });
    if (!_disposed) notifyListeners();
  }

  DateTime? _leaveAt(String linkId) => leaveOf(linkId)?.plan.at;

  /// A volta que falta bater hoje, a qualquer hora depois da saída.
  OpenReturn? openReturn(LinkAttendance link) {
    if (!link.canPunch || leaveOf(link.employmentLinkId)?.state == LeaveState.done) return null;
    return openReturnOf(link.employmentLinkId, link.today, link.punchesToday, leaveAt: _leaveAt(link.employmentLinkId));
  }

  /// A mesma volta, quando já é hora de o início perguntar por ela. Chegada a
  /// hora da saída, quem fala é "Vai ficar até mais tarde?".
  OpenReturn? returnToAsk(LinkAttendance link) {
    final r = openReturn(link);
    if (r == null) return null;
    final now = civilNow();
    final quiet = returnNoteOf(r.linkId, r.workDate)?.quietUntil;
    if (now.isBefore(r.backAt.add(returnAskAfter)) || (quiet != null && now.isBefore(quiet))) return null;
    return openExits.any((e) => e.alarm.exit?.linkId == r.linkId) ? null : r;
  }

  /// A volta que falta quando a batida de AGORA parece ser a saída: a
  /// confirmação pergunta a hora antes de gravar.
  OpenReturn? returnBeforeExit(String? linkId) {
    final link = _attendance?.links.where((l) => l.employmentLinkId == linkId).firstOrNull;
    final r = link == null ? null : openReturn(link);
    return r == null || civilNow().isBefore(r.likelyExit) ? null : r;
  }

  /// A volta esquecida há mais de 30 minutos, quando a batida de AGORA ainda não
  /// parece ser a saída: gravar o horário atual como volta seria errado para
  /// quem já voltou, então a confirmação pergunta antes.
  OpenReturn? returnOverdue(String? linkId) {
    final link = _attendance?.links.where((l) => l.employmentLinkId == linkId).firstOrNull;
    final r = link == null ? null : openReturn(link);
    final now = civilNow();
    return r == null || r.canPunchNow(now) || !now.isBefore(r.likelyExit) ? null : r;
  }

  /// A saída de hoje que entrou no lugar da volta (no tablet, por exemplo).
  LateReturn? lateReturn(LinkAttendance link) {
    final raw = _received?.links.where((l) => l.employmentLinkId == link.employmentLinkId).firstOrNull;
    if (raw == null || !raw.canPunch) return null;
    final note = returnNoteOf(link.employmentLinkId, _received!.today);
    if (note?.time != null) return null;
    final late = lateReturnOf(link.employmentLinkId, raw.today, raw.punchesToday, leaveAt: _leaveAt(link.employmentLinkId));
    return late == null || note?.backWith == late.punchId ? null : late;
  }

  /// A pessoa está com os avisos desligados neste celular (já conferido).
  bool get remindersKnownOff => _attendance != null && !_remindersOn;

  /// Um de cada vez: a jornada que termina de carregar enquanto a pessoa
  /// escolhe não pode apagar o lembrete recém-criado.
  Future<void> _queue = Future.value();
  Future<T> _inOrder<T>(Future<T> Function() work) {
    final r = _queue.then((_) => work());
    _queue = r.then<void>((_) {}, onError: (_) {});
    return r;
  }

  /// Termina quando o Android já gravou tudo o que estava na fila.
  @visibleForTesting
  Future<void> get remindersSettled => _queue;

  /// "Adiar 5 min": para agora e toca de novo depois.
  Future<void> alarmSnooze(AlarmScreenData a) async {
    await _d.reminders.snoozeAlarm(a);
    await _d.reminders.leaveLockScreen();
  }

  /// "Dispensar": para de tocar (o aviso de 10 min depois continua, se houver).
  Future<void> alarmDismiss(AlarmScreenData a) async {
    await _d.reminders.stopAlarm(a);
    await _d.reminders.leaveLockScreen();
  }

  /// Ninguém mexeu: o alarme já parou sozinho; a tela fecha.
  Future<void> alarmTimedOut() => _d.reminders.leaveLockScreen();

  bool _fullScreen = false;

  /// O alarme acende a tela cheia (Android 14+ pede liberação).
  bool get alarmFullScreen => _fullScreen;

  Future<void> enableFullScreen() async {
    _fullScreen = await _d.reminders.requestFullScreen();
    notifyListeners();
  }

  bool _overApps = false;

  /// A tela do alarme abre por cima de outros apps, com o celular em uso.
  bool get alarmOverApps => _overApps;

  bool _overAppsRefused = false;

  /// A pessoa foi à tela do Android e voltou sem liberar: pode ter sido a
  /// "Configuração restrita", que pede um passo a mais.
  bool get overAppsRefused => _overAppsRefused && !_overApps;

  Future<void> enableOverApps() async {
    _overApps = await _d.reminders.requestOverApps();
    _overAppsRefused = !_overApps;
    notifyListeners();
  }

  bool _beforeSilenced = false;

  /// O aviso de 5 min antes está desligado ou silencioso no Android.
  bool get beforeSilenced => _remindersOn && _beforeSilenced;

  Future<void> fixBefore() async {
    _beforeSilenced = await _d.reminders.openBeforeSettings();
    notifyListeners();
  }

  Future<void> testAlarm() => _d.reminders.testAlarm();

  /// A pessoa tocou num aviso: o app deve abrir o + Registrar.
  void _reminderTapped() {
    _openRegister = true;
    notifyListeners();
  }

  /// Consome o pedido de abrir o + Registrar vindo do toque num aviso.
  bool takeOpenRegister() {
    final v = _openRegister;
    _openRegister = false;
    return v;
  }

  String? _tenantId;
  String? _accountId;
  Attendance? _attendance;

  /// A escala mais nova só para os alarmes, lida pela conferência com o app
  /// parado (vem sem áreas: as telas seguem com [_attendance]).
  Attendance? _alarmAttendance;
  Attendance? get _forAlarms => _alarmAttendance ?? _attendance;
  DateTime? _keyTriedAt;

  /// Quando [_attendance] chegou, pelo relógio do aparelho.
  DateTime? _loadedAt;

  /// Quando a jornada foi pedida pela última vez, mesmo sem resposta.
  DateTime? _askedAt;
  Attendance? get attendance => _attendance;
  bool _loading = false;
  bool get loading => _loading;
  PunchFailure? _error;
  PunchFailure? get error => _error;

  bool _remindersOn = false;
  bool get remindersOn => _remindersOn;
  bool _onTime = false;

  /// O alarme exato está liberado: o aviso chega na hora certa (sem ele, o
  /// Android pode atrasar alguns minutos).
  bool get remindersOnTime => _onTime;
  int _scheduled = 0;

  /// Quantos avisos estão agendados para os próximos dias.
  int get scheduledReminders => _scheduled;

  /// Pontos provisórios já criados no servidor e ainda sem foto, por
  /// tentativa: tentar de novo reaproveita o mesmo (não cria outro).
  final _provisional = <String, PunchRecord>{};

  /// Agora, em UTC, pelo mesmo relógio usado nas regras (injetável nos testes).
  DateTime nowUtc() => _d.now().toUtc();

  /// Agora, pelo mesmo relógio (validade da localização e da foto).
  DateTime now() => _d.now();

  /// Carrega (ou recarrega) a jornada do vínculo. Os avisos são reagendados
  /// em seguida, sem segurar quem espera por esta carga.
  /// [accountId]: quem entrou, para a chave do alarme não passar de uma
  /// pessoa para outra no mesmo celular (null = segue a mesma).
  Future<void> load(String tenantId, {String? accountId}) async {
    if (accountId != null && (accountId != _accountId || tenantId != _tenantId)) {
      _accountId = accountId;
      _keyTriedAt = null;
    }
    _tenantId = tenantId;
    _askedAt = _d.now();
    _loading = true;
    _error = null;
    notifyListeners();
    // As permissões do aparelho são lidas enquanto o servidor responde.
    final flags = _readReminderFlags();
    final stays = _readStays();
    final key = _dropOthersKey(tenantId);
    try {
      final a = await _d.gateway.attendance(tenantId);
      await flags;
      await stays;
      await key;
      _received = a;
      _attendance = withReturns(a, _returns);
      _alarmAttendance = null;
      _loadedAt = _d.now();
      unawaited(_rescheduleLater());
      unawaited(_keepAlarmKey(tenantId));
    } on PunchException catch (e) {
      _error = e.failure;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// A resposta guardada ("fico até 19:00") entra junto com a jornada: a
  /// mensagem do início não pergunta de novo enquanto os avisos são gravados.
  Future<void> _readStays() async {
    try {
      _stayPlans = await _stays();
      _leavePlans = await _leaves();
      await _readReturns();
    } catch (_) {
      // Sem leitura: fica o que já se sabia.
    }
  }

  Future<void> _readReminderFlags() async {
    try {
      _remindersOn = await _d.reminders.enabled();
      _onTime = _remindersOn && await _d.reminders.exactEnabled();
      _fullScreen = _remindersOn && await _d.reminders.fullScreenEnabled();
      _overApps = _remindersOn && await _d.reminders.overAppsEnabled();
      _beforeSilenced = _remindersOn && await _d.reminders.beforeSilenced();
    } catch (_) {
      // Sem resposta do aparelho: fica o que já se sabia.
    }
  }

  /// Reagenda SEM segurar a tela: gravar os alarmes um a um no Android leva
  /// cerca de um segundo. Ninguém espera por esta chamada, então um erro para aqui.
  Future<void> _rescheduleLater() async {
    try {
      await _reschedule();
    } catch (_) {
      _scheduled = 0;
    }
    if (!_disposed) notifyListeners();
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> refresh() async {
    final t = _tenantId;
    if (t != null && !_loading) await load(t);
  }

  /// Uma leitura nova mesmo com outra em andamento, que pode ter saído antes do
  /// que acabou de mudar.
  Future<void> reload() async {
    final t = _tenantId;
    if (t != null) await load(t);
  }

  /// Aceite (em resposta a um toque): pede a permissão de notificações e,
  /// se a pessoa aceitar, a de alarme exato (para o aviso chegar na hora
  /// certa). Recusar qualquer uma não trava nada.
  Future<void> enableReminders() async {
    _remindersOn = await _d.reminders.request();
    _onTime = _remindersOn && await _d.reminders.requestExact();
    _fullScreen = _remindersOn && await _d.reminders.fullScreenEnabled();
    _overApps = _remindersOn && await _d.reminders.overAppsEnabled();
    _beforeSilenced = _remindersOn && await _d.reminders.beforeSilenced();
    await _reschedule();
    notifyListeners();
  }

  /// Pede de novo só o alarme exato (quem recusou da primeira vez).
  Future<void> enableOnTime() async {
    _onTime = await _d.reminders.requestExact();
    await _reschedule();
    notifyListeners();
  }

  Future<void> _reschedule() => _inOrder(_rescheduleNow);

  /// false = o Android não gravou os avisos.
  Future<bool> _rescheduleNow() async {
    final a = _forAlarms;
    if (a == null) {
      _scheduled = 0;
      return true;
    }
    final saved = await _stays();
    // Chegou outra jornada (ou a pessoa saiu): quem trocou já pôs o seu na fila.
    if (!identical(a, _forAlarms)) return true;
    final stays = _stayPlans = [for (final p in saved) if (!stayIsOver(p, a, civilNow())) p];
    final savedLeaves = await _leaves();
    if (!_remindersOn) {
      _leavePlans = savedLeaves;
      _scheduled = 0;
      return true;
    }
    // Compara com o relógio do SERVIDOR, no fuso da operação: "hoje" vem dele.
    final t = a.serverTime;
    final nights = await keepNightShifts(_prefs, a);
    if (!identical(a, _forAlarms)) return true;
    _nights = nights;
    final leaves = _leavePlans = [for (final p in savedLeaves) if (leaveState(p, a, civilNow(), nights: nights) != null) p];
    final reminders = buildReminders(a, nowDate: a.today, nowTime: localTimeOf(t), stays: stays, leaves: leaves, nights: nights);
    _scheduled = reminders.length; // a tela já mostra o total enquanto o Android grava
    try {
      if (stays.length != saved.length) await _saveStays(stays);
      if (leaves.length != savedLeaves.length) await _saveLeaves(leaves);
      await _d.reminders.schedule(reminders, timeZone: a.timeZone);
      return true;
    } catch (_) {
      _scheduled = 0;
      return false;
    }
  }

  // --------------------------------------- alarme em dia com o app fechado

  /// Abaixo disto a jornada lida pelo app ainda serve.
  static const _freshFor = Duration(minutes: 10);

  /// A conferência de tempos em tempos, com o app vivo. Usa a chave do alarme
  /// (nunca o login, que se renovaria sozinho) e entra na mesma fila das
  /// outras mudanças nos alarmes.
  @visibleForTesting
  Future<void> refreshAlarms() async {
    final gateway = _d.alarms;
    final raw = await _prefs.read(AlarmKey.storageKey);
    final key = AlarmKey.decode(raw);
    if (gateway == null || key == null) return;
    final loaded = _loadedAt, asked = _askedAt;
    if (loaded != null && _d.now().difference(loaded).abs() < _freshFor) return;
    final Attendance a;
    try {
      a = await gateway.schedule(key.key);
    } on AlarmKeyInvalid {
      if (await _prefs.read(AlarmKey.storageKey) == raw) await _prefs.write(AlarmKey.storageKey, null);
      return;
    } on PunchException {
      return;
    }
    await _readReminderFlags();
    await _inOrder(() async {
      // Saiu, trocou de conta ou o app leu a jornada nesse meio-tempo.
      if (_askedAt != asked || await _prefs.read(AlarmKey.storageKey) != raw) return;
      _alarmAttendance = withReturns(a, _returns);
      await _rescheduleNow();
    });
    if (!_disposed) notifyListeners();
  }

  /// Depois de carregar a jornada: deixa este celular com uma chave desta
  /// conta e a conferência ligada. Servidor sem a rota, sem rede ou aparelho
  /// que recusa: o alarme segue como antes, atualizado ao abrir o app.
  Future<void> _keepAlarmKey(String tenantId) async {
    final gateway = _d.alarms, background = _d.background, account = _accountId;
    if (gateway == null || background == null || account == null) return;
    try {
      final saved = AlarmKey.decode(await _prefs.read(AlarmKey.storageKey));
      final mine = saved != null && saved.belongsTo(account, tenantId);
      if (!mine || _d.now().difference(saved.issuedAt).abs() >= AlarmKey.renewAfter) {
        final tried = _keyTriedAt;
        if (tried != null && _d.now().difference(tried).abs() < const Duration(hours: 1)) return;
        _keyTriedAt = _d.now();
        final key = await gateway.issueKey(tenantId);
        // Saiu ou trocou de acesso enquanto o servidor respondia.
        if (_tenantId != tenantId || _accountId != account) return await gateway.revokeKey(key);
        await _prefs.write(AlarmKey.storageKey, AlarmKey(accountId: account, tenantId: tenantId, key: key, issuedAt: _d.now()).encode());
        if (saved != null) unawaited(_revokeKey(saved));
      }
      await background.start();
    } catch (_) {
      // tenta de novo na próxima vez que o app abrir
    }
  }

  Future<void> _revokeKey(AlarmKey k) async {
    try {
      await _d.alarms?.revokeKey(k.key);
    } catch (_) {
      // sem rede: a chave vence sozinha
    }
  }

  /// Entrou outra pessoa (ou outra organização) neste celular: a chave da
  /// anterior sai já, mesmo que a jornada não carregue.
  Future<void> _dropOthersKey(String tenantId) async {
    final account = _accountId;
    if (_d.alarms == null || account == null) return;
    try {
      final saved = AlarmKey.decode(await _prefs.read(AlarmKey.storageKey));
      if (saved != null && !saved.belongsTo(account, tenantId)) await _dropAlarmKey();
    } catch (_) {
      // a chave nova, ao carregar, substitui esta
    }
  }

  /// Apaga a chave deste celular (saída ou outra conta) e desliga a conferência.
  Future<void> _dropAlarmKey() async {
    if (_d.alarms == null) return;
    try {
      final saved = AlarmKey.decode(await _prefs.read(AlarmKey.storageKey));
      await _prefs.write(AlarmKey.storageKey, null);
      await _d.background?.stop();
      if (saved != null) unawaited(_revokeKey(saved));
    } catch (_) {
      // sem chave guardada, a conferência não faz nada
    }
  }

  /// O vínculo [linkId] (ou, sem ele, algum vínculo que pode bater ponto)
  /// está sem escala hoje. Só serve para AVISAR: nunca bloqueia a batida.
  bool noScheduleToday([String? linkId]) =>
      _attendance?.links.any((l) => l.canPunch && (linkId == null || l.employmentLinkId == linkId) && l.noScheduleToday) ?? false;

  /// O vínculo [linkId] (ou algum que pode bater ponto) tem hoje a escala
  /// "Sem registro de ponto". Só serve para AVISAR: nunca bloqueia a batida.
  bool exemptToday([String? linkId]) =>
      _attendance?.links.any((l) => l.canPunch && (linkId == null || l.employmentLinkId == linkId) && l.exemptToday) ?? false;

  // ------------------------------------------------------------- registro

  /// O papel de cada ponto CONFIRMADO de hoje do vínculo, por id (Entrada,
  /// Saída para o almoço, Volta do almoço, Saída do expediente…). Só o nome na
  /// tela: o tipo continua o que o servidor decidiu.
  Map<String, PunchRole> rolesToday(LinkAttendance link) {
    final done = _confirmedToday(link);
    final roles = dayRoles([for (final p in done) (at: p.recordedAt, kind: p.kind)], plan: link.today, closed: leaveOf(link.employmentLinkId)?.state == LeaveState.done);
    return {for (final (i, p) in done.indexed) p.id: roles[i]};
  }

  /// Que batida de hoje seria a de [at], pela ordem do dia; null = sem jornada.
  PunchRole? roleAt(String linkId, DateTime at) {
    final link = _attendance?.links.where((l) => l.employmentLinkId == linkId).firstOrNull;
    if (link == null) return null;
    final others = [for (final p in _confirmedToday(link)) p.recordedAt];
    final index = others.where((t) => !t.isAfter(at)).length;
    final day = [...others.take(index), at, ...others.skip(index)];
    return dayRoles([for (final (i, t) in day.indexed) (at: t, kind: i.isEven ? PunchKind.entry : PunchKind.exit)], plan: link.today)[index];
  }

  /// A hora [at] já vale hoje porque a própria pessoa a confirmou com foto.
  bool selfConfirmedAt(String linkId, DateTime at) =>
      _attendance?.links.any((l) => l.employmentLinkId == linkId && l.punchesToday.any((p) => p.gap == PunchGap.selfConfirmed && p.recordedAt.isAtSameMomentAs(at))) ?? false;

  /// A próxima batida de hoje do vínculo [linkId] (ou do primeiro que pode
  /// bater ponto), se fosse feita agora, e o horário previsto na escala.
  /// [skippedLunch]: a escala tem almoço, ele não foi batido e esta saída
  /// já conta como fim do expediente. [leaving]: o horário é o que a pessoa
  /// avisou em "Vou sair mais cedo", e não o da escala. [fromExit]: é a volta,
  /// contada da saída real para o intervalo.
  ({PunchRole role, String? planned, bool skippedLunch, bool leaving, bool fromExit})? nextPunch([String? linkId]) {
    final links = _attendance?.links ?? const <LinkAttendance>[];
    final link = links.where((l) => linkId == null ? l.canPunch : l.employmentLinkId == linkId).firstOrNull;
    if (link == null) return null;
    final done = [for (final p in _confirmedToday(link)) (at: p.recordedAt, kind: p.kind)];
    final role = nextRole(done, link.nextKind, plan: link.today, now: nowUtc());
    final pauses = dayRoles(done, plan: link.today).where((r) => r.isBreakOut).length;
    // Avisou que sai antes do próximo intervalo: a próxima batida é a do fim do dia.
    final leave = leaveOf(link.employmentLinkId);
    if (leave != null && !role.isEntry) {
      final planned = plannedTime(link.today, role, pausesDone: pauses);
      final leavesAt = stayClock(leave.plan.at);
      final breakAt = !role.isBreakOut || planned == null ? null : plannedMarks(link.today!).where((m) => m.$1 == PunchMark.breakOut).elementAtOrNull(pauses)?.$2;
      if (breakAt == null || !breakAt.isBefore(leave.plan.at)) return (role: PunchRole.end, planned: leavesAt, skippedLunch: false, leaving: true, fromExit: false);
    }
    final skipped = role == PunchRole.end && pauses == 0 && (link.today?.agreedBreaks.isNotEmpty ?? false);
    final inPlan = plannedTime(link.today, role, pausesDone: pauses);
    final back = _backTime(link, role);
    return (role: role, planned: back ?? inPlan, skippedLunch: skipped, leaving: false, fromExit: back != null && back != inPlan);
  }

  /// A volta prevista contada da saída real (HH:MM), a mesma hora do alarme.
  static String? _backTime(LinkAttendance link, PunchRole role) {
    if (role != PunchRole.lunchIn && role != PunchRole.breakIn) return null;
    final r = openReturnOf(link.employmentLinkId, link.today, link.punchesToday);
    return r == null ? null : stayClock(r.backAt);
  }

  static List<PunchRecord> _confirmedToday(LinkAttendance link) =>
      [...link.punchesToday.where((p) => p.confirmed)]..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));

  /// A localização e a foto valem pela janela que o servidor dá para a foto.
  Duration get evidenceValidity => Duration(seconds: _attendance?.faceWindowSeconds ?? 300);

  /// 1. Busca a configuração vigente (áreas do vínculo) e confere a posição
  /// atual do aparelho contra ela. Não grava nada no servidor.
  Future<LocationCheck> validateLocation() async {
    final t = _tenantId;
    if (t == null) return const LocationCheck.failed(LocationFailure.sessionExpired);
    // Sempre a configuração vigente: sem conseguir buscá-la, não valida.
    await load(t);
    final a = _attendance;
    if (a == null || _error != null) {
      return LocationCheck.failed(_error == PunchFailure.sessionExpired ? LocationFailure.sessionExpired : LocationFailure.network, offline: _error == PunchFailure.network);
    }
    if (a.links.isEmpty) return const LocationCheck.failed(LocationFailure.noLink);
    final links = a.links.where((l) => l.canPunch).toList();
    if (links.isEmpty) return const LocationCheck.failed(LocationFailure.companyInactive);
    if (links.every((l) => l.areas.isEmpty)) return const LocationCheck.failed(LocationFailure.noArea);

    final r = await _d.location.current();
    final loc = r.location;
    if (loc == null) {
      return LocationCheck.failed(switch (r.problem) {
        LocationProblem.denied => LocationFailure.denied,
        LocationProblem.deniedForever => LocationFailure.blocked,
        LocationProblem.serviceOff => LocationFailure.serviceOff,
        _ => LocationFailure.unavailable,
      });
    }

    // A área mais próxima (pelo centro) entre as autorizadas.
    (LinkAttendance, WorkArea, double)? best;
    for (final l in links) {
      for (final w in l.areas) {
        final d = distanceMeters(loc.latitude, loc.longitude, w.latitude, w.longitude);
        if (best == null || d < best.$3) best = (l, w, d);
      }
    }
    final (link, area, d) = best!;
    // Precisão pior que o raio da área: não dá para afirmar dentro nem fora.
    final acc = loc.accuracyM;
    if (acc == null || acc > area.radiusM) return const LocationCheck.failed(LocationFailure.imprecise);
    if (d > area.radiusM) return LocationCheck.failed(LocationFailure.outside, areaName: area.name, distanceM: d.round());
    return LocationCheck.ok(ValidatedLocation(
      areaName: area.name,
      companyName: link.companyName,
      linkId: link.employmentLinkId,
      location: loc,
      at: _d.now(),
    ));
  }

  /// 2. Câmera frontal + checagem de que há um rosto (no aparelho).
  Future<PhotoResult> takePhoto() async {
    final shot = await _d.camera.capture();
    final bytes = shot.bytes;
    if (bytes == null) return PhotoResult.failed(shot.problem ?? SelfieProblem.unavailable, detail: shot.detail);
    return PhotoResult.ok(CapturedPhoto(at: _d.now(), bytes: bytes));
  }

  /// Configurações do app no celular (câmera ou localização negadas).
  Future<void> openAppSettings() => _d.camera.openSettings();

  /// 3. Grava: cria o ponto com a localização e, em seguida, confirma com a
  /// foto. Só diz que deu certo depois da confirmação do servidor.
  Future<CommitOutcome> commit(RegistrationDraft draft) async {
    final t = _tenantId;
    final bytes = draft.photo.bytes;
    final linkId = draft.location.linkId;
    if (t == null) return CommitOutcome.failed(PunchFailure.sessionExpired.message, CommitRecovery.none);
    if (bytes == null || linkId == null) return const CommitOutcome.failed('Faltam a localização ou a foto deste registro.', CommitRecovery.restart);
    try {
      final record = _provisional[draft.attemptId] ??
          await _d.gateway.register(t, employmentLinkId: linkId, clientEventId: draft.attemptId, location: draft.location.location, locationAge: _d.now().difference(draft.location.at));
      _provisional[draft.attemptId] = record;
      PunchRecord done;
      try {
        done = await _d.gateway.confirm(t, record.id, bytes);
      } on PunchException catch (e) {
        // Outra tentativa já tinha confirmado: o ponto vale.
        if (e.failure != PunchFailure.alreadyConfirmed) rethrow;
        done = record;
      }
      _provisional.remove(draft.attemptId);
      await _endStay(linkId);
      // Sempre uma leitura nova: a que estiver em andamento (o app acabou de
      // voltar da câmera) pode ter saído antes deste ponto.
      await load(t);
      // Sem rede logo depois do ponto: o lembrete sai mesmo assim.
      if (_error != null) await _reschedule();
      // O tipo é o que o SERVIDOR decidiu (nunca suposto pelo app).
      // O papel (almoço ou expediente) sai da escala e dos pontos de hoje, já com este.
      final link = _attendance?.links.where((l) => l.employmentLinkId == linkId).firstOrNull;
      final role = link == null ? null : rolesToday(link)[done.id];
      final pauses = link == null ? 0 : rolesToday(link).values.where((r) => r.isBreakOut).length;
      return CommitOutcome.ok(RegistrationReceipt(
        kind: done.kind,
        role: role,
        nextPlanned: link != null && role != null && role.isBreakOut
            ? _backTime(link, PunchRole.lunchIn) ?? plannedTime(link.today, role == PunchRole.lunchOut ? PunchRole.lunchIn : PunchRole.breakIn, pausesDone: pauses)
            : null,
        punchId: done.id,
        recordedAt: done.recordedAt,
        areaName: done.areaName ?? draft.location.areaName,
        received: true,
        serverNote: done.flagged ? '${done.locationText}. O ponto fica sinalizado para o RH avaliar.' : null,
        noSchedule: noScheduleToday(linkId),
        leftToday: leaveOf(linkId)?.state == LeaveState.done,
        // Só a primeira entrada do dia pode ter o atraso perdoado pela chegada.
        arrivalCheck: link != null && done.locatedAt != null && done.kind == PunchKind.entry && link.punchesToday.where((p) => p.confirmed).length == 1
            ? (linkId: linkId, date: _attendance!.today)
            : null,
        stayOut: link != null && canStayOut(link) ? () => leaveEarly(link) : null,
      ));
    } on PunchException catch (e) {
      return switch (e.failure) {
        PunchFailure.windowExpired => () {
            _provisional.remove(draft.attemptId);
            return CommitOutcome.failed(e.failure.message, CommitRecovery.restart);
          }(),
        PunchFailure.invalidSelfie => () {
            _provisional.remove(draft.attemptId);
            return CommitOutcome.failed(e.failure.message, CommitRecovery.retakePhoto);
          }(),
        PunchFailure.network || PunchFailure.server => CommitOutcome.failed('${e.failure.message} O ponto ainda não foi registrado.', CommitRecovery.retry,
            offline: e.failure == PunchFailure.network),
        _ => CommitOutcome.failed(e.failure.message, CommitRecovery.none),
      };
    }
  }

  /// Bateu o ponto: o lembrete de "Vou ficar até mais tarde" acabou.
  Future<void> _endStay(String linkId) => _inOrder(() async {
        final saved = await _stays();
        final rest = [for (final p in saved) if (p.exit.linkId != linkId) p];
        try {
          if (rest.length != saved.length) await _saveStays(rest);
        } catch (_) {
          // a próxima leitura da jornada encerra (stayIsOver)
        }
      });

  /// Troca de conta ou saída: nada da pessoa anterior fica aqui, e os avisos
  /// agendados no aparelho são apagados.
  Future<void> reset() async {
    _tenantId = null;
    _accountId = null;
    _attendance = null;
    _received = null;
    _returns = const [];
    _returnsRead = false;
    _alarmAttendance = null;
    _provisional.clear();
    _error = null;
    _scheduled = 0;
    _openRegister = false;
    _stay = null;
    _stayPlans = const [];
    _leavePlans = const [];
    _nights = const [];
    _openHome = false;
    _loadedAt = null;
    _askedAt = null;
    notifyListeners();
    await _inOrder(() async {
      try {
        await _saveStays(const []);
      } catch (_) {}
      try {
        await _saveLeaves(const []);
      } catch (_) {}
      try {
        await clearNightShifts(_prefs);
      } catch (_) {}
      try {
        await _prefs.write(ReturnNote.storageKey, null);
      } catch (_) {}
      await _dropAlarmKey();
      await _d.reminders.clear();
    });
  }
}

/// Distância em metros entre dois pontos (fórmula de haversine).
double distanceMeters(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLon = rad(lon2 - lon1);
  final h = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(h));
}
