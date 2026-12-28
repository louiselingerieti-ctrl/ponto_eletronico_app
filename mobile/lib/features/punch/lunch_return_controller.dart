import 'package:flutter/foundation.dart';

import '../presence/presence_models.dart';
import '../records/history_model.dart' show addDays;
import '../records/records_models.dart';
import '../registration/registration_controller.dart';
import 'lunch_return.dart';
import 'punch_controller.dart';
import 'punch_models.dart';
import 'stay_later.dart' show stayClock;

/// Chama o servidor pela organização atual (AppServices.callRecords).
typedef RecordsCall = Future<T> Function<T>(Future<T> Function(RecordsGateway gateway, String tenantId) call);

/// Em que pé está a volta que a pessoa contou ao bater a saída.
enum ReturnSending { skipped, sending, sent, failed }

/// O que a pessoa respondeu na hora de bater a saída [punchId].
@immutable
class ExitAnswer {
  const ExitAnswer({required this.open, required this.punchId, required this.state, this.time, this.reason = '', this.error});
  final OpenReturn open;
  final String punchId;
  final ReturnSending state;
  final String? time;
  final String reason;
  final String? error;

  ExitAnswer _now(ReturnSending state, {String? error}) => ExitAnswer(open: open, punchId: punchId, state: state, time: time, reason: reason, error: error);
}

/// A volta do almoço esquecida: envia o pedido ao RH e confere no servidor se já
/// há um (feito no portal, por exemplo). A batida nunca espera por nada daqui.
class LunchReturnController extends ChangeNotifier {
  LunchReturnController({required this.punch, required this.records, required this.onSent});
  final PunchController punch;
  final RecordsCall records;

  /// Um pedido foi enviado: as outras telas se atualizam.
  final VoidCallback onSent;

  Attendance? _checked;
  bool _disposed = false;
  int _generation = 0;

  /// Já se sabe se há pedido para a jornada na tela: antes disso o início não
  /// pergunta, para não cobrar o que a pessoa já resolveu.
  bool get ready => punch.received != null && identical(_checked, punch.received);

  Attendance? _checking;

  /// Confere a jornada que acabou de chegar. Sem falta de volta, não pergunta nada ao servidor.
  Future<void> refresh() async {
    final a = punch.received;
    if (a == null || identical(a, _checking) || identical(a, _checked)) return;
    _checking = a;
    final generation = _generation;
    for (final link in a.links) {
      if (link.canPunch && _matters(link, a.today)) await _checkToday(link, a.today);
      if (generation != _generation) return;
    }
    if (!identical(a, punch.received)) return;
    _checked = a;
    _notify();
    await _lookBack(a, generation);
  }

  bool _matters(LinkAttendance link, String today) =>
      punch.returnNoteOf(link.employmentLinkId, today)?.time != null ||
      openReturnOf(link.employmentLinkId, link.today, link.punchesToday) != null ||
      lateReturnOf(link.employmentLinkId, link.today, link.punchesToday) != null;

  /// O pedido (pendente ou aprovado) que traz a volta de hoje, se houver.
  Future<void> _checkToday(LinkAttendance link, String today) async {
    final id = link.employmentLinkId;
    final note = punch.returnNoteOf(id, today);
    final AdjustmentPage page;
    final AttendanceEffects effects;
    try {
      (page, effects) = await records((g, t) async => (await g.adjustments(t, id), await g.effects(t, id, from: today, to: today)));
    } on RecordsException {
      return; // fica o que o aparelho já sabia
    }
    // A pessoa respondeu enquanto o servidor respondia: vale o que ela disse.
    if (!identical(note, punch.returnNoteOf(id, today))) return;
    final approved = [for (final i in effects.included) if (i.workDate == today) i.at]..sort();
    final asked = [
      for (final r in page.items)
        if (r.workDate == today && r.status == AdjustmentStatus.pending)
          for (final i in r.items)
            if (i.kind == AdjustmentItemKind.include) i.at,
    ]..sort();
    final done = link.punchesToday.where((p) => p.confirmed);
    // A primeira que cai logo depois de uma saída é a volta.
    DateTime? fits(List<DateTime> l) => l.where((at) {
          final before = done.where((p) => p.recordedAt.isBefore(at)).length;
          return before > 0 && before.isEven;
        }).firstOrNull;
    final at = fits(approved) ?? fits(asked);
    final time = at == null ? null : stayClock(civilOf(at));
    final ok = at != null && approved.contains(at);
    if (note?.time == time && (note?.approved ?? false) == ok) return;
    await punch.updateReturn(id, today, (n) => _withTime(n, id, today, time, approved: ok));
  }

  static ReturnNote _withTime(ReturnNote? n, String linkId, String workDate, String? time, {bool approved = false}) =>
      ReturnNote(linkId: linkId, workDate: workDate, time: time, approved: approved, leftWith: n?.leftWith, backWith: n?.backWith, quietUntil: n?.quietUntil);

  // ------------------------------------------------------ quem saiu pelo tablet

  /// Quantos dias para trás o início procura uma volta esquecida.
  static const lookBackDays = 3;

  LateReturn? _past;
  String? _pastFor;

  /// A volta que faltou num dos últimos dias (quem saiu pelo tablet só abre o
  /// app no dia seguinte). Só a mais recente.
  LateReturn? get past => _past;

  Future<void> _lookBack(Attendance a, int generation) async {
    final link = a.links.where((l) => l.canPunch).firstOrNull;
    if (link == null) return;
    final id = link.employmentLinkId;
    final key = '$id/${a.today}';
    if (_pastFor == key) return;
    final LateReturn? found;
    try {
      found = await records((g, t) => _findPast(g, t, id, a.today));
    } on RecordsException {
      return; // tenta de novo na próxima leitura
    }
    if (generation != _generation) return;
    _pastFor = key;
    _past = found;
    _notify();
  }

  Future<LateReturn?> _findPast(RecordsGateway g, String t, String id, String today) async {
    final from = addDays(today, -lookBackDays), to = addDays(today, -1);
    final byDay = <String, List<OwnPunch>>{};
    for (final p in await g.punches(t, id, from: from, to: to)) {
      if (p.confirmed && !p.notThePerson) byDay.putIfAbsent(p.workDate, () => []).add(p);
    }
    // Só o dia com batida sem par interessa: na maioria das vezes, nenhum.
    final odd = [for (final MapEntry(:key, :value) in byDay.entries) if (value.length >= 3 && value.length.isOdd) key]..sort((x, y) => y.compareTo(x));
    if (odd.isEmpty) return null;
    final effects = await g.effects(t, id, from: from, to: to);
    final page = await g.adjustments(t, id);
    final settled = {
      for (final i in effects.included) i.workDate,
      for (final d in effects.disregarded) d.workDate,
      for (final r in page.items) if (r.status == AdjustmentStatus.pending) r.workDate,
    };
    for (final date in odd) {
      if (settled.contains(date)) continue;
      final day = (await g.mySchedule(t, id, month: date.substring(0, 7)))?.days.where((d) => d.date == date).firstOrNull;
      if (day == null) continue;
      final plan = DayPlan(
        date: date,
        kind: day.kind,
        startsAt: day.startsAt,
        endsAt: day.endsAt,
        breaks: day.breaks,
        overnight: day.endsNextDay,
        notExpected: !day.works,
        bankOff: day.bankOff,
      );
      final punches = byDay[date]!..sort((x, y) => x.recordedAt.compareTo(y.recordedAt));
      final late = lateReturnOf(id, plan, [
        for (final (i, p) in punches.indexed)
          PunchRecord(id: p.id, kind: i.isEven ? PunchKind.entry : PunchKind.exit, recordedAt: p.recordedAt, status: PunchStatus.confirmed, verdict: p.verdict),
      ]);
      if (late != null && punch.returnNoteOf(id, date)?.backWith != late.punchId) return late;
    }
    return null;
  }

  // ------------------------------------------------------------------ respostas

  /// "Ainda estou no almoço": o aviso volta em 15 minutos.
  Future<void> stillOut(OpenReturn r) => punch.updateReturn(
      r.linkId, r.workDate, (n) => ReturnNote(linkId: r.linkId, workDate: r.workDate, leftWith: n?.leftWith, backWith: n?.backWith, quietUntil: punch.civilNow().add(returnSnooze)));

  /// A batida [punchId] foi mesmo a volta: não perguntar mais.
  Future<void> wasReturn(OpenReturn r, String punchId) async {
    if (_past?.punchId == punchId) _past = null;
    await punch.updateReturn(r.linkId, r.workDate, (_) => ReturnNote(linkId: r.linkId, workDate: r.workDate, backWith: punchId));
    _notify();
  }

  /// Envia ao RH a hora em que a pessoa voltou. null = enviado; senão, o aviso.
  Future<String?> send(OpenReturn r, String time, String reason) async {
    try {
      await records((g, t) => g.createAdjustment(t, employmentLinkId: r.linkId, workDate: r.workDate, reason: reason.trim(), items: [AdjustmentItemInput.include(time)]));
    } on RecordsException catch (e) {
      return e.failure.message;
    }
    if (_past?.open.workDate == r.workDate) _past = null;
    await punch.updateReturn(r.linkId, r.workDate, (n) => _withTime(n, r.linkId, r.workDate, time));
    onSent();
    _notify();
    return null;
  }

  // --------------------------------------------------------- ao bater a saída

  ExitAnswer? _exit;

  /// O que a pessoa respondeu ao bater a saída [punchId].
  ExitAnswer? exitAnswer(String? punchId) => punchId != null && _exit?.punchId == punchId ? _exit : null;

  /// Bate a saída e SÓ DEPOIS envia a volta: a saída nunca depende do pedido.
  /// [time] null = "sem responder".
  Future<void> punchExit(RegistrationController registration, OpenReturn r, {String? time, String reason = ''}) async {
    final id = await _punch(registration);
    if (id == null) return;
    _exit = ExitAnswer(open: r, punchId: id, state: time == null ? ReturnSending.skipped : ReturnSending.sending, time: time, reason: reason);
    _notify();
    // Já saiu: os alarmes da saída não tocam mais, mesmo que o pedido falhe.
    await punch.updateReturn(r.linkId, r.workDate, (_) => ReturnNote(linkId: r.linkId, workDate: r.workDate, leftWith: id));
    if (time != null) await sendExitAnswer();
  }

  /// Envia (ou reenvia) a volta que ficou da saída.
  Future<void> sendExitAnswer() async {
    final a = _exit, time = a?.time;
    if (a == null || time == null) return;
    _exit = a._now(ReturnSending.sending);
    _notify();
    final error = await send(a.open, time, a.reason);
    if (_exit?.punchId != a.punchId) return;
    _exit = error == null ? a._now(ReturnSending.sent) : a._now(ReturnSending.failed, error: error);
    _notify();
  }

  /// "Estou voltando agora": a batida segue como volta, e ninguém pergunta depois.
  Future<void> punchReturn(RegistrationController registration, OpenReturn r) async {
    final id = await _punch(registration);
    if (id != null) await wasReturn(r, id);
  }

  Future<String?> _punch(RegistrationController registration) async {
    if (registration.step != RegStep.confirm) return null;
    await registration.confirm();
    return registration.step == RegStep.done ? registration.receipt?.punchId : null;
  }

  void reset() {
    _generation++;
    _checked = null;
    _checking = null;
    _past = null;
    _pastFor = null;
    _exit = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// A chegada ao local anotada pelo celular depois da saída para o almoço (e
/// antes de [before]): só uma sugestão, quem escolhe a hora é a pessoa.
PresenceEvent? arrivalAfter(Iterable<PresenceEvent> events, OpenReturn r, {required DateTime before}) =>
    firstArrival([for (final e in events) if (civilOf(e.observedAt).isAfter(r.leftAt) && !civilOf(e.observedAt).isAfter(before)) e], r.workDate);
