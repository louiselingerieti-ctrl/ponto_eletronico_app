import '../punch/punch_models.dart' show PunchKind;
import '../punch/punch_roles.dart';
import '../records/adjustment_model.dart' show AdjustmentDraft, DraftInclude, draftProblem, includeInstant;
import '../records/history_model.dart' show civilSp, clockSp;
import '../records/records_models.dart' show AdjustmentItemInput, AttendanceEffects;
import 'management_models.dart';

/// Uma batida na tela "Recusar e corrigir": a que já existe no dia (que pode
/// mudar de horário ou sair) ou uma nova. A batida original nunca muda no
/// servidor: corrigir é desconsiderar a antiga e incluir a certa.
class CorrectionRow {
  CorrectionRow({this.punchId, this.original, this.originalNextDay = false, required this.time, this.nextDay = false, this.removed = false});

  /// Id da batida (ou da incluída por ajuste); null = batida nova.
  final String? punchId;
  final String? original;
  final bool originalNextDay;
  String time;
  bool nextDay;
  bool removed;

  bool get isNew => punchId == null;
  bool get changed => !isNew && !removed && (time != original || nextDay != originalNextDay);
}

/// O dia como vai ficar. Começa pelo que a pessoa pediu: o RH só acerta o
/// que estava errado. Mesmas regras do portal (draft.ts).
class CorrectionDraft {
  CorrectionDraft(this.workDate, this.rows) : _asked = '' {
    _asked = _signature;
  }

  factory CorrectionDraft.from(ManagedAdjustment a, List<ManagedPunch> punches, AttendanceEffects effects) {
    final gone = {for (final d in effects.disregarded) d.punchId};
    (String, bool) local(DateTime at) => (clockSp(at), civilSp(at).compareTo(a.workDate) > 0);
    final rows = <CorrectionRow>[];
    void existing(String id, DateTime at) {
      final (time, next) = local(at);
      rows.add(CorrectionRow(punchId: id, original: time, originalNextDay: next, time: time, nextDay: next));
    }

    for (final p in punches) {
      if (p.counts && !gone.contains(p.id)) existing(p.id, p.recordedAt);
    }
    for (final i in effects.included) {
      final id = i.itemId;
      if (id != null && i.workDate == a.workDate && !gone.contains(id)) existing(id, i.at);
    }

    final byTime = [...a.items]..sort((x, y) => x.at.compareTo(y.at));
    final out = [
      for (final i in byTime)
        if (i.kind == AdjustmentItemKind.disregard) i,
    ];
    final added = [
      for (final i in byTime)
        if (i.kind == AdjustmentItemKind.include) i,
    ];
    // Mesmo número de saídas e entradas: cada par é um horário trocado.
    final paired = out.isNotEmpty && out.length == added.length;
    for (final (n, i) in out.indexed) {
      final row = rows.where((r) => r.punchId == i.punchId).firstOrNull;
      if (row == null) continue;
      if (paired) {
        final (time, next) = local(added[n].at);
        row
          ..time = time
          ..nextDay = next;
      } else {
        row.removed = true;
      }
    }
    if (!paired) {
      for (final i in added) {
        final (time, next) = local(i.at);
        rows.add(CorrectionRow(time: time, nextDay: next));
      }
    }
    if (a.items.isEmpty) {
      for (final t in [a.requestedEntry, a.requestedExit]) {
        if (t != null) rows.add(CorrectionRow(time: t));
      }
    }
    return CorrectionDraft(a.workDate, rows);
  }

  final String workDate;
  final List<CorrectionRow> rows;

  /// O que a pessoa pediu, para não "corrigir" para a mesma coisa.
  String _asked;

  String get _signature {
    final d = _draft;
    return [...(d.disregard.toList()..sort()), ...(d.include.map((i) => '${i.time}${i.nextDay}').toList()..sort())].join('|');
  }

  AdjustmentDraft get _draft => AdjustmentDraft(
    disregard: {
      for (final r in rows)
        if (!r.isNew && (r.removed || r.changed)) r.punchId!,
    },
    include: [
      for (final r in rows)
        if (!r.removed && (r.isNew || r.changed)) DraftInclude(r.time, nextDay: r.nextDay),
    ],
  );

  List<AdjustmentItemInput> get items => _draft.items;

  /// As linhas na ordem do dia, com o nome de cada batida que vale
  /// (entrada, almoço, saída). As removidas ficam sem nome.
  List<(CorrectionRow, String?)> get ordered {
    DateTime at(CorrectionRow r) => includeInstant(workDate, r.time, r.nextDay);
    final sorted = [...rows]..sort((a, b) => at(a).compareTo(at(b)));
    final kept = [
      for (final r in sorted)
        if (!r.removed) r,
    ];
    final roles = dayRoles([for (final (i, r) in kept.indexed) (at: at(r), kind: i.isEven ? PunchKind.entry : PunchKind.exit)], closed: true);
    return [for (final r in sorted) (r, r.removed ? null : roles[kept.indexOf(r)].label)];
  }

  /// Sobra uma batida sem par: o dia fica sem saldo até ser completado.
  bool get unpaired => rows.where((r) => !r.removed).length.isOdd;

  /// O que impede de aplicar (ou null).
  String? problem(DateTime nowUtc) {
    if (items.isEmpty) return 'Mude pelo menos uma batida do dia.';
    if (_signature == _asked) return 'Estes são os horários que a pessoa pediu. Se estão certos, volte e toque em Aprovar.';
    final kept = [
      for (final r in rows)
        if (!r.removed) (r.time, r.nextDay),
    ];
    if (kept.toSet().length != kept.length) return 'Há duas batidas no mesmo horário.';
    return draftProblem(_draft, workDate, nowUtc);
  }
}
