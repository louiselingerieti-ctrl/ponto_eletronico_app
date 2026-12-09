import 'package:casa_futuro_colaborador/features/records/adjustment_model.dart';
import 'package:casa_futuro_colaborador/features/records/records_models.dart';
import 'package:flutter_test/flutter_test.dart';

Adjustment adj(List<AdjustmentItem> items, {String? entry, String? exit}) => Adjustment(
      id: 'a',
      workDate: '2026-11-10',
      items: items,
      reason: 'Motivo.',
      status: AdjustmentStatus.pending,
      createdAt: DateTime.utc(2026, 11, 10, 22),
      createdByName: 'Pessoa Exemplo',
      createdByEmployee: true,
      canCancel: true,
      requestedEntry: entry,
      requestedExit: exit,
    );

void main() {
  test('cada item numa frase, como no portal (inclusive o dia seguinte e o pedido antigo)', () {
    expect(
        describeItems(adj([
          AdjustmentItem(kind: AdjustmentItemKind.include, at: DateTime.utc(2026, 11, 10, 21)),
          AdjustmentItem(kind: AdjustmentItemKind.disregard, at: DateTime.utc(2026, 11, 10, 15), punchId: 'p'),
          AdjustmentItem(kind: AdjustmentItemKind.include, at: DateTime.utc(2026, 11, 11, 5)),
        ])),
        ['Incluir batida às 18:00', 'Desconsiderar a batida das 12:00', 'Incluir batida às 02:00 (dia seguinte)']);
    expect(describeItems(adj(const [], entry: '08:00', exit: '17:00')), ['Entrada 08:00 · Saída 17:00']);
  });

  group('o que impede de enviar (mesmas regras do portal)', () {
    final now = DateTime.utc(2026, 11, 11, 11); // 08:00 em Brasília
    test('nada marcado', () {
      expect(draftProblem(const AdjustmentDraft(), '2026-11-10', now), 'Marque uma batida para desconsiderar ou inclua uma batida.');
    });
    test('mais de 10 mudanças', () {
      final d = AdjustmentDraft(disregard: {for (var i = 0; i < 11; i++) 'p$i'});
      expect(draftProblem(d, '2026-11-10', now), 'No máximo 10 mudanças por solicitação.');
    });
    test('horário inválido, no futuro ou repetido', () {
      expect(draftProblem(const AdjustmentDraft(include: [DraftInclude('8h')]), '2026-11-10', now), 'Informe o horário de cada batida incluída.');
      expect(draftProblem(const AdjustmentDraft(include: [DraftInclude('09:00')]), '2026-11-11', now),
          'A batida incluída não pode ser num horário que ainda não chegou.');
      expect(draftProblem(const AdjustmentDraft(include: [DraftInclude('07:59')]), '2026-11-11', now), isNull);
      expect(draftProblem(const AdjustmentDraft(include: [DraftInclude('18:00'), DraftInclude('18:00')]), '2026-11-10', now),
          'Há duas batidas incluídas no mesmo horário.');
    });
    test('itens no formato do servidor: desconsiderar e depois incluir', () {
      final d = const AdjustmentDraft(disregard: {'p1'}, include: [DraftInclude('01:30', nextDay: true)]);
      expect([for (final i in d.items) i.toJson()], [
        {'kind': 'disregard', 'punchId': 'p1'},
        {'kind': 'include', 'time': '01:30', 'nextDay': true},
      ]);
    });
  });
}
