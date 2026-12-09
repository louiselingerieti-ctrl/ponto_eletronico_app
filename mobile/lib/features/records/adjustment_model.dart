import 'package:flutter/foundation.dart' show immutable;

import 'history_model.dart';
import 'records_models.dart';

/// O pedido numa lista de frases ("Incluir batida às 18:00", "Desconsiderar a
/// batida das 12:00"); pedido antigo: os horários pedidos. Igual ao portal.
List<String> describeItems(Adjustment a) {
  if (a.items.isEmpty) {
    final legacy = [if (a.requestedEntry != null) 'Entrada ${a.requestedEntry}', if (a.requestedExit != null) 'Saída ${a.requestedExit}'].join(' · ');
    return legacy.isEmpty ? const [] : [legacy];
  }
  return [
    for (final i in a.items)
      '${i.kind == AdjustmentItemKind.include ? 'Incluir batida às' : 'Desconsiderar a batida das'} ${clockSp(i.at)}'
          '${civilSp(i.at).compareTo(a.workDate) > 0 ? ' (dia seguinte)' : ''}',
  ];
}

/// Uma batida a incluir: HH:MM; [nextDay] = depois da meia-noite de uma
/// jornada noturna (dia seguinte ao dia de trabalho).
@immutable
class DraftInclude {
  const DraftInclude(this.time, {this.nextDay = false});
  final String time;
  final bool nextDay;
}

/// O rascunho do pedido: batidas a desconsiderar (pelo id) e a incluir.
@immutable
class AdjustmentDraft {
  const AdjustmentDraft({this.disregard = const {}, this.include = const []});
  final Set<String> disregard;
  final List<DraftInclude> include;

  int get size => disregard.length + include.length;

  /// O corpo `items` da API: desconsiderações e depois inclusões.
  List<AdjustmentItemInput> get items => [
        for (final id in disregard) AdjustmentItemInput.disregard(id),
        for (final i in include) AdjustmentItemInput.include(i.time.trim(), nextDay: i.nextDay),
      ];
}

/// Mesmo limite do servidor.
const maxDraftItems = 10;
final _clock = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

/// O instante (UTC) de uma batida incluída: dia de trabalho + horário, no
/// fuso da operação (UTC−3).
DateTime includeInstant(String workDate, String time, bool nextDay) {
  final h = int.parse(time.substring(0, 2));
  final m = int.parse(time.substring(3, 5));
  final d = DateTime.utc(int.parse(workDate.substring(0, 4)), int.parse(workDate.substring(5, 7)), int.parse(workDate.substring(8, 10)) + (nextDay ? 1 : 0), h, m);
  return d.add(const Duration(hours: 3));
}

/// O que impede de enviar (ou null). Mesmas regras do portal (draft.ts).
String? draftProblem(AdjustmentDraft d, String workDate, DateTime nowUtc) {
  if (d.size == 0) return 'Marque uma batida para desconsiderar ou inclua uma batida.';
  if (d.size > maxDraftItems) return 'No máximo $maxDraftItems mudanças por solicitação.';
  if (d.include.any((i) => !_clock.hasMatch(i.time.trim()))) return 'Informe o horário de cada batida incluída.';
  final instants = [for (final i in d.include) includeInstant(workDate, i.time.trim(), i.nextDay)];
  if (instants.any((at) => at.isAfter(nowUtc))) return 'A batida incluída não pode ser num horário que ainda não chegou.';
  if (instants.toSet().length != instants.length) return 'Há duas batidas incluídas no mesmo horário.';
  return null;
}
