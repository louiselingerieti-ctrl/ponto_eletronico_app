import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

/// "Vou ficar até mais tarde": a pessoa diz até que horas fica e por quê, e o
/// celular a lembra de bater a saída nessa hora. É SÓ um lembrete, guardado
/// neste aparelho: não bate o ponto, não vai para o servidor e não aprova
/// hora a mais.
enum StayReason {
  customer('Atendendo cliente'),
  closing('Fechamento'),
  delivery('Entrega ou estoque'),
  manager('A pedido do gestor'),
  other('Outro motivo');

  const StayReason(this.label);
  final String label;
}

/// A saída prevista de um vínculo. [at] e [StayPlan.until] são a hora civil da
/// operação, guardada como UTC "ingênuo" (como em plannedMarks).
@immutable
class ExitInfo {
  const ExitInfo({required this.linkId, required this.workDate, required this.at, required this.timeZone});
  factory ExitInfo.fromJson(Map<String, dynamic> j) => ExitInfo(
        linkId: j['linkId'] as String,
        workDate: j['workDate'] as String,
        at: DateTime.parse(j['at'] as String),
        timeZone: j['timeZone'] as String,
      );
  final String linkId;

  /// Dia da jornada (AAAA-MM-DD); no turno noturno, a saída é no dia seguinte.
  final String workDate;
  final DateTime at;
  final String timeZone;

  Map<String, Object?> toJson() => {'linkId': linkId, 'workDate': workDate, 'at': at.toIso8601String(), 'timeZone': timeZone};
}

@immutable
class StayPlan {
  const StayPlan({required this.exit, required this.until, required this.reason, this.note = '', required this.createdAt});
  factory StayPlan.fromJson(Map<String, dynamic> j) => StayPlan(
        exit: ExitInfo.fromJson(j['exit'] as Map<String, dynamic>),
        until: DateTime.parse(j['until'] as String),
        reason: StayReason.values.byName(j['reason'] as String),
        note: j['note'] as String,
        createdAt: DateTime.parse(j['createdAt'] as String),
      );
  /// Onde as respostas ficam neste aparelho.
  static const storageKey = 'cdf.stayLater';

  final ExitInfo exit;
  final DateTime until;
  final StayReason reason;
  final String note;

  /// Quando a pessoa avisou (UTC, pelo relógio do servidor): qualquer ponto
  /// batido depois disso encerra o lembrete.
  final DateTime createdAt;

  /// O que aparece no lembrete: em "Outro motivo", o texto da pessoa.
  String get reasonText => reason == StayReason.other ? note : reason.label;

  Map<String, Object?> toJson() =>
      {'exit': exit.toJson(), 'until': until.toIso8601String(), 'reason': reason.name, 'note': note, 'createdAt': createdAt.toIso8601String()};

  static String encodeAll(List<StayPlan> l) => jsonEncode([for (final p in l) p.toJson()]);

  /// Conteúdo estragado vale como nada guardado.
  static List<StayPlan> decodeAll(String? raw) {
    if (raw == null) return const [];
    try {
      return [for (final j in jsonDecode(raw) as List) StayPlan.fromJson(j as Map<String, dynamic>)];
    } catch (_) {
      return const [];
    }
  }
}

/// Passou disto depois do horário escolhido, o lembrete é esquecido.
const stayForgottenAfter = Duration(hours: 12);

/// Até quando dá para escolher, a partir de agora.
const stayMax = Duration(hours: 12);

/// As meias horas cheias seguintes (com pelo menos 10 min de folga).
List<DateTime> stayOptions(DateTime now, {int count = 4}) {
  final from = DateTime.utc(now.year, now.month, now.day, now.hour, now.minute).add(const Duration(minutes: 10));
  final rest = from.minute % 30;
  final first = rest == 0 ? from : from.add(Duration(minutes: 30 - rest));
  return [for (var i = 0; i < count; i++) first.add(Duration(minutes: 30 * i))];
}

/// "Outro horário": a próxima vez que o relógio marca essa hora; null quando
/// está longe demais (horário que já passou hoje).
DateTime? stayAt(DateTime now, {required int hour, required int minute}) {
  var t = DateTime.utc(now.year, now.month, now.day, hour, minute);
  if (!t.isAfter(now)) t = t.add(const Duration(days: 1));
  return t.difference(now) > stayMax ? null : t;
}

String stayClock(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
