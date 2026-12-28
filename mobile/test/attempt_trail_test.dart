import 'dart:async';
import 'dart:typed_data';

import 'package:casa_futuro_colaborador/app/local_preferences.dart';
import 'package:casa_futuro_colaborador/features/attempts/attempt_models.dart';
import 'package:casa_futuro_colaborador/features/attempts/attempt_trail.dart';
import 'package:flutter_test/flutter_test.dart';

/// Servidor falso: guarda o que chegou e falha quando o teste manda.
class FakeAttemptGateway implements AttemptGateway {
  final sent = <({String tenantId, DateTime sentAt, List<AttemptDraft> attempts})>[];
  AttemptException? failure;
  Completer<void>? hold;
  List<UnfinishedAttempt> unfinished = const [];
  final dismissed = <String>[];

  @override
  Future<void> send(String tenantId, List<AttemptDraft> attempts, DateTime sentAt) async {
    await hold?.future;
    if (failure case final f?) throw f;
    sent.add((tenantId: tenantId, sentAt: sentAt, attempts: attempts));
  }

  @override
  Future<List<UnfinishedAttempt>> own(String tenantId) async => failure == null ? unfinished : throw failure!;

  final confirmed = <({String id, Uint8List photo})>[];

  /// O que o servidor faz ao aceitar (ex.: a jornada passa a trazer a batida).
  void Function(String id)? onConfirm;

  @override
  Future<DateTime?> confirm(String tenantId, String id, Uint8List photo) async {
    if (failure case final f?) throw f;
    confirmed.add((id: id, photo: photo));
    final at = unfinished.firstWhere((a) => a.id == id).confirmableAt;
    onConfirm?.call(id);
    return at;
  }

  @override
  Future<void> dismiss(String tenantId, String id) async {
    if (failure case final f?) throw f;
    dismissed.add(id);
  }
}

void main() {
  late FakeAttemptGateway gateway;
  late MemoryPreferences prefs;
  late DateTime clock;
  late AttemptOwner? owner;
  late AttemptTrail trail;
  var n = 0;

  AttemptTrail build() => AttemptTrail(gateway: gateway, preferences: prefs, owner: () => owner, linkId: () => 'vinculo', now: () => clock, newId: () => 'tentativa-${++n}');

  setUp(() {
    n = 0;
    gateway = FakeAttemptGateway();
    prefs = MemoryPreferences();
    clock = DateTime.utc(2026, 11, 11, 11, 2);
    owner = (accountId: 'ana', tenantId: 'org');
    trail = build();
  });

  void pass(Duration d) => clock = clock.add(d);
  AttemptDraft last() => gateway.sent.last.attempts.last;

  test('cada etapa vai com a sua hora, sempre na mesma tentativa, e a fila esvazia', () async {
    trail.begin();
    pass(const Duration(seconds: 5));
    trail.mark(AttemptStep.located, area: AttemptArea.inside, linkId: 'outro-vinculo');
    pass(const Duration(seconds: 5));
    trail.mark(AttemptStep.photo);
    await trail.settled;
    final a = last();
    expect(gateway.sent.expand((s) => s.attempts).map((x) => x.clientAttemptId).toSet(), {'tentativa-1'});
    expect(a.employmentLinkId, 'outro-vinculo');
    expect(a.steps, {AttemptStep.located: DateTime.utc(2026, 11, 11, 11, 2, 5), AttemptStep.photo: DateTime.utc(2026, 11, 11, 11, 2, 10)});
    expect(a.lastAt, DateTime.utc(2026, 11, 11, 11, 2, 10));
    expect(a.area, AttemptArea.inside);
    expect(prefs.values, isEmpty);
  });

  test('o que barrou fica anotado, e passar da etapa resolve', () async {
    trail.begin();
    trail.problem(AttemptProblem.outsideArea, area: AttemptArea.outside);
    await trail.settled;
    expect(last().problem, AttemptProblem.outsideArea);
    trail.begin(); // Tentar novamente
    trail.mark(AttemptStep.located, area: AttemptArea.inside);
    await trail.settled;
    expect(last().problem, isNull);
    expect(last().clientAttemptId, 'tentativa-1');
  });

  test('sem internet fica no aparelho, sobrevive a fechar o app e vai depois', () async {
    gateway.failure = const AttemptException(retry: true);
    trail.begin();
    trail.mark(AttemptStep.located);
    await trail.settled;
    expect(prefs.values, hasLength(1));
    gateway.failure = null;
    pass(const Duration(hours: 3));
    final reopened = build();
    await reopened.flush();
    expect(last().openedAt, DateTime.utc(2026, 11, 11, 11, 2));
    expect(gateway.sent.last.sentAt, clock);
    expect(prefs.values, isEmpty);
  });

  test('a fila de uma conta nunca sai pela outra', () async {
    gateway.failure = const AttemptException(retry: true);
    trail.begin();
    await trail.settled;
    trail.end();
    gateway.failure = null;
    owner = (accountId: 'bia', tenantId: 'org');
    await trail.flush();
    expect(gateway.sent, isEmpty);
    owner = (accountId: 'ana', tenantId: 'org');
    await trail.flush();
    expect(gateway.sent.single.attempts.single.clientAttemptId, 'tentativa-1');
  });

  test('sem conta, ou com o aparelho recusando gravar, nada quebra', () async {
    owner = null;
    trail
      ..begin()
      ..mark(AttemptStep.photo)
      ..cancel();
    await trail.settled;
    expect(gateway.sent, isEmpty);

    owner = (accountId: 'ana', tenantId: 'org');
    final broken = AttemptTrail(gateway: gateway, preferences: _BrokenPreferences(), owner: () => owner, linkId: () => null, now: () => clock, newId: () => 'x');
    broken.begin();
    await broken.settled;
    expect(gateway.sent.last.attempts.single.clientAttemptId, 'x', reason: 'ainda sai enquanto o app está aberto');
  });

  test('recusa definitiva sai da fila; servidor fora do ar, não', () async {
    gateway.failure = const AttemptException(retry: false);
    trail.begin();
    await trail.settled;
    expect(prefs.values, isEmpty);
  });

  test('etapa feita durante um envio lento vai no envio seguinte', () async {
    gateway.hold = Completer();
    trail.begin();
    await pumpEventQueue();
    trail.mark(AttemptStep.located);
    gateway.hold!.complete();
    await trail.settled;
    expect(last().steps.keys, [AttemptStep.located]);
    expect(prefs.values, isEmpty);
  });

  test('voltar horas depois à tela aberta é outra tentativa: a da manhã continua como prova', () async {
    trail.begin();
    trail.mark(AttemptStep.located);
    final stopped = clock;
    await trail.settled;
    pass(const Duration(hours: 4));
    trail.problem(AttemptProblem.expired);
    await trail.settled;
    expect(last().clientAttemptId, 'tentativa-1');
    expect(last().lastAt, stopped, reason: 'descobrir que venceu não é mexer no ponto');
    trail.begin();
    await trail.settled;
    expect(last().clientAttemptId, 'tentativa-2');
    expect(last().openedAt, clock);
  });

  test('cancelar de propósito fica anotado; depois de terminar, a próxima é outra', () async {
    trail.begin();
    trail.cancel();
    trail.end();
    await trail.settled;
    expect(last().cancelledAt, clock);
    trail.begin();
    await trail.settled;
    expect(last().clientAttemptId, 'tentativa-2');
  });

  test('relógio que volta no meio não põe uma etapa antes da abertura', () async {
    trail.begin();
    final opened = clock;
    pass(const Duration(minutes: -5));
    trail.mark(AttemptStep.located);
    await trail.settled;
    expect(last().steps[AttemptStep.located], opened);
  });

  test('guarda só horas e o que impediu: nem foto nem coordenadas', () {
    final j = AttemptDraft(clientAttemptId: 'x', employmentLinkId: null, openedAt: clock).toJson();
    expect(j.keys.toSet(), {'clientAttemptId', 'openedAt', 'lastAt'});
  });

  group('agrupar', () {
    UnfinishedAttempt at(String id, int h, int m) => UnfinishedAttempt(
        id: id, employmentLinkId: null, workDate: '2026-11-11', stage: 'located', problem: null, openedAt: DateTime.utc(2026, 11, 11, h, m), lastAt: DateTime.utc(2026, 11, 11, h, m));
    test('seguidas são um esquecimento só; horas depois é outro', () {
      final g = groupAttempts([at('c', 15, 0), at('b', 11, 20), at('a', 11, 2)]);
      expect([for (final x in g) [for (final a in x) a.id]], [
        ['a', 'b'],
        ['c'],
      ]);
    });
  });
}

class _BrokenPreferences implements LocalPreferences {
  @override
  Future<String?> read(String key) => throw StateError('sem armazenamento');
  @override
  Future<void> write(String key, String? value) => throw StateError('sem armazenamento');
}
