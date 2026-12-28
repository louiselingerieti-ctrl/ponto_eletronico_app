import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

import 'punch_models.dart';
import 'punch_roles.dart';

/// A volta do almoço (ou de outro intervalo) que a pessoa esqueceu de bater.
///
/// O servidor decide entrada e saída só pela ordem das batidas: sem a volta, a
/// saída das 18h entra como "Volta do almoço" e o dia fica sem fechar. Aqui o
/// app percebe a falta, pergunta a hora e, enquanto o RH não aprova o pedido,
/// mostra o dia como a pessoa contou. Nada disto bate o ponto nem conta horas.

/// Quanto depois da volta prevista o início pergunta.
const returnAskAfter = Duration(minutes: 10);

/// Até quanto depois da hora esquecida ainda se oferece bater agora. Passado
/// isso, o horário atual já não é o da batida: vale dizer a hora ao RH.
const punchNowWindow = Duration(minutes: 30);

/// "Ainda estou no almoço": quanto tempo o aviso fica quieto.
const returnSnooze = Duration(minutes: 15);

/// O motivo que já vem escrito no pedido.
const returnReason = 'Esqueci de bater a volta do almoço';
const breakReturnReason = 'Esqueci de bater a volta do intervalo';

/// O que se sabe da volta de um dia, guardado SÓ neste aparelho.
@immutable
class ReturnNote {
  const ReturnNote({required this.linkId, required this.workDate, this.time, this.approved = false, this.leftWith, this.backWith, this.quietUntil});

  factory ReturnNote.fromJson(Map<String, dynamic> j) => ReturnNote(
        linkId: j['linkId'] as String,
        workDate: j['workDate'] as String,
        time: j['time'] as String?,
        approved: j['approved'] as bool? ?? false,
        leftWith: j['leftWith'] as String?,
        backWith: j['backWith'] as String?,
        quietUntil: j['quietUntil'] == null ? null : DateTime.parse(j['quietUntil'] as String),
      );

  static const storageKey = 'cdf.lunchReturn';

  final String linkId;
  final String workDate;

  /// HH:MM da volta que está num pedido de correção (enviado ou já aprovado).
  final String? time;
  final bool approved;

  /// A batida (id) que a pessoa disse ser a saída, sem dizer a hora da volta.
  final String? leftWith;

  /// A batida (id) que a pessoa disse ser mesmo a volta: não perguntar mais.
  final String? backWith;

  /// "Ainda estou no almoço": até quando não perguntar (hora civil).
  final DateTime? quietUntil;

  Map<String, Object?> toJson() => {
        'linkId': linkId,
        'workDate': workDate,
        'time': ?time,
        if (approved) 'approved': true,
        'leftWith': ?leftWith,
        'backWith': ?backWith,
        'quietUntil': ?quietUntil?.toIso8601String(),
      };

  static String? encodeAll(List<ReturnNote> l) => l.isEmpty ? null : jsonEncode([for (final n in l) n.toJson()]);

  /// Conteúdo estragado vale como nada guardado.
  static List<ReturnNote> decodeAll(String? raw) {
    if (raw == null) return const [];
    try {
      return [for (final j in jsonDecode(raw) as List) ReturnNote.fromJson(j as Map<String, dynamic>)];
    } catch (_) {
      return const [];
    }
  }
}

ReturnNote? noteOf(List<ReturnNote> notes, String linkId, String workDate) =>
    notes.where((n) => n.linkId == linkId && n.workDate == workDate).firstOrNull;

/// Hora civil da operação (UTC−3 fixo), como nos demais avisos, sem os segundos.
DateTime civilOf(DateTime utc) {
  final t = utc.toUtc().subtract(const Duration(hours: 3));
  return DateTime.utc(t.year, t.month, t.day, t.hour, t.minute);
}

DateTime _civilAt(String workDate, String hm) => DateTime.parse('${workDate}T$hm:00Z');

List<PunchRecord> _confirmed(Iterable<PunchRecord> punches) => punches.where((p) => p.confirmed).toList()..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));

/// A jornada como a pessoa contou: a volta que está num pedido (ou que ela
/// disse que faltou) entra na ordem, e as batidas de depois ganham o tipo certo.
/// Só em memória: o que está no servidor não muda.
Attendance withReturns(Attendance a, List<ReturnNote> notes) {
  final merged = [for (final l in a.links) _withReturn(l, noteOf(notes, l.employmentLinkId, a.today))];
  if (merged.every((l) => l == null)) return a;
  return Attendance(
    serverTime: a.serverTime,
    today: a.today,
    timeZone: a.timeZone,
    faceWindowSeconds: a.faceWindowSeconds,
    links: [for (final (i, l) in a.links.indexed) merged[i] ?? l],
  );
}

/// null = nada a acrescentar.
LinkAttendance? _withReturn(LinkAttendance link, ReturnNote? note) {
  final day = link.today;
  if (note == null || day == null || day.agreedOvernight) return null;
  final done = _confirmed(link.punchesToday);
  final DateTime at;
  final PunchGap gap;
  if (note.time case final hm?) {
    at = _civilAt(note.workDate, hm).add(const Duration(hours: 3));
    gap = note.approved ? PunchGap.approved : PunchGap.awaiting;
  } else if (done.where((p) => p.id == note.leftWith).firstOrNull case final left?) {
    at = left.recordedAt.subtract(const Duration(seconds: 1));
    gap = PunchGap.missing;
  } else {
    return null;
  }
  final before = done.where((p) => p.recordedAt.isBefore(at)).length;
  // Só cabe onde falta uma entrada: depois de uma saída.
  if (before == 0 || before.isOdd) return null;
  final merged = [
    ...done.take(before),
    PunchRecord(id: 'volta-${note.workDate}', kind: PunchKind.entry, recordedAt: at, status: PunchStatus.confirmed, verdict: LocationVerdict.unavailable, gap: gap),
    ...done.skip(before),
  ];
  final next = merged.length.isEven ? PunchKind.entry : PunchKind.exit;
  return link.copyWith(nextKind: next, punchesToday: [
    for (final (i, p) in merged.indexed) p.withKind(i.isEven ? PunchKind.entry : PunchKind.exit),
    ...link.punchesToday.where((p) => !p.confirmed),
  ]);
}

/// Uma volta que falta bater: a pessoa saiu para o almoço e não voltou, para o
/// sistema. As horas são civis.
@immutable
class OpenReturn {
  const OpenReturn({required this.linkId, required this.workDate, required this.leftAt, required this.backAt, required this.exitAt, required this.lunch});
  final String linkId;
  final String workDate;
  final DateTime leftAt;

  /// Quando devia voltar, contado da saída real.
  final DateTime backAt;

  /// A saída do expediente prevista (ou a que a pessoa avisou).
  final DateTime exitAt;

  /// O primeiro intervalo do dia é o almoço.
  final bool lunch;

  String get what => lunch ? 'almoço' : 'intervalo';
  String get reason => lunch ? returnReason : breakReturnReason;

  /// Bater agora ainda registra uma hora próxima da volta prevista.
  bool canPunchNow(DateTime now) => !now.isAfter(backAt.add(punchNowWindow));

  /// A partir daqui, bater o ponto é mais provável de ser a saída: a última
  /// hora do expediente, ou a metade final quando sobra pouco dele. Só decide
  /// se a pergunta aparece; quem responde é a pessoa.
  DateTime get likelyExit {
    final half = exitAt.difference(backAt) ~/ 2;
    final t = exitAt.subtract(half < const Duration(hours: 1) ? half : const Duration(hours: 1));
    final ask = backAt.add(returnAskAfter);
    return t.isBefore(ask) ? ask : t;
  }
}

/// A volta em aberto depois das batidas [punches] do dia, ou null. [leaveAt]:
/// a hora de "Vou sair mais cedo". O turno que passa da meia-noite fica de fora:
/// as batidas dele chegam em dois dias, e a pergunta poderia errar o dia.
OpenReturn? openReturnOf(String linkId, DayPlan? day, List<PunchRecord> punches, {DateTime? leaveAt}) {
  if (day == null || day.notExpected || day.agreedOvernight) return null;
  final done = _confirmed(punches);
  final n = done.length;
  final marks = plannedMarks(day);
  if (n == 0 || n >= marks.length || marks[n].$1 != PunchMark.breakIn || !_leftForBreak(day, done)) return null;
  final back = marksAfter(day, done)[n].$2;
  final end = marks.last.$2;
  return OpenReturn(
    linkId: linkId,
    workDate: day.date,
    leftAt: civilOf(done.last.recordedAt),
    backAt: back,
    exitAt: leaveAt != null && leaveAt.isBefore(end) ? leaveAt : end,
    lunch: n == 2,
  );
}

bool _leftForBreak(DayPlan day, List<PunchRecord> done) =>
    done.isNotEmpty && done.last.kind == PunchKind.exit && dayRoles([for (final p in done) (at: p.recordedAt, kind: p.kind)], plan: day).last.isBreakOut;

/// As marcações do dia com a volta do intervalo em curso contada da saída REAL:
/// quem saiu 12:20 para uma hora de almoço é esperado 13:20, e não 13:00.
List<(PunchMark, DateTime)> marksAfter(DayPlan day, List<PunchRecord>? punches) {
  final marks = plannedMarks(day);
  final done = _confirmed(punches ?? const []);
  final n = done.length;
  if (n == 0 || n >= marks.length || marks[n].$1 != PunchMark.breakIn || !_leftForBreak(day, done)) return marks;
  final back = civilOf(done.last.recordedAt).add(marks[n].$2.difference(marks[n - 1].$2));
  // Voltaria depois do fim do expediente: não há o que deslocar.
  if (!back.isBefore(marks.last.$2)) return marks;
  return [...marks.take(n), (PunchMark.breakIn, back), ...marks.skip(n + 1)];
}

/// A saída que entrou no lugar da volta: a pessoa saiu para o almoço, não bateu
/// a volta e bateu de novo já perto do fim do expediente.
@immutable
class LateReturn {
  const LateReturn({required this.open, required this.punchId, required this.at});
  final OpenReturn open;

  /// A batida que parece ser a saída.
  final String punchId;
  final DateTime at;
}

LateReturn? lateReturnOf(String linkId, DayPlan? day, List<PunchRecord> punches, {DateTime? leaveAt}) {
  final done = _confirmed(punches);
  if (done.length < 3 || done.length.isEven || done.last.gap != null) return null;
  final open = openReturnOf(linkId, day, done.sublist(0, done.length - 1), leaveAt: leaveAt);
  final at = civilOf(done.last.recordedAt);
  return open == null || at.isBefore(open.likelyExit) ? null : LateReturn(open: open, punchId: done.last.id, at: at);
}

/// O que impede de enviar a hora da volta (ou null). [before]: a saída já
/// batida, quando houver; senão vale agora.
String? returnProblem(OpenReturn r, String? time, {required DateTime now, DateTime? before}) {
  if (time == null) return 'Escolha a hora em que você voltou.';
  final at = _civilAt(r.workDate, time);
  if (!at.isAfter(r.leftAt)) return 'A volta precisa ser depois das ${_hm(r.leftAt)}.';
  if (before != null && !at.isBefore(before)) return 'A volta precisa ser antes das ${_hm(before)}.';
  if (at.isAfter(now)) return 'A volta não pode ser depois de agora.';
  return null;
}

String _hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
