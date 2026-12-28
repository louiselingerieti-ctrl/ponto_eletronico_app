import 'dart:async';

import 'package:casa_futuro_colaborador/app/local_preferences.dart';
import 'package:casa_futuro_colaborador/features/attempts/attempt_models.dart';
import 'package:casa_futuro_colaborador/features/attempts/attempt_trail.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_models.dart';
import 'package:casa_futuro_colaborador/features/registration/registration_controller.dart';
import 'package:casa_futuro_colaborador/features/registration/registration_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'attempt_trail_test.dart' show FakeAttemptGateway;
import 'registration_test.dart' show StepPort, okAt, shot;

/// O que o + Registrar anota em cada caminho.
void main() {
  late StepPort port;
  late FakeAttemptGateway gateway;
  late AttemptTrail trail;
  late RegistrationController r;
  var n = 0;

  setUp(() {
    n = 0;
    port = StepPort();
    gateway = FakeAttemptGateway();
    trail = AttemptTrail(gateway: gateway, preferences: MemoryPreferences(), owner: () => (accountId: 'ana', tenantId: 'org'), linkId: () => null, now: port.now, newId: () => 't${++n}');
    r = RegistrationController(port, newId: () => 'batida', trail: trail);
  });

  Future<AttemptDraft?> last() async {
    await pumpEventQueue();
    await trail.settled;
    return gateway.sent.lastOrNull?.attempts.last;
  }

  Future<void> locate([LocationCheck? check]) async {
    port.location!.complete(check ?? LocationCheck.ok(okAt(port.clock)));
    await pumpEventQueue();
  }

  Future<void> photo(PhotoResult p) async {
    unawaited(r.takePhoto());
    port.photo!.complete(p);
    await pumpEventQueue();
  }

  Future<void> toConfirm() async {
    unawaited(r.begin());
    await locate();
    await photo(PhotoResult.ok(shot(port.clock)));
    r.usePhoto();
  }

  test('foto tirada mais de 5 minutos depois da localização: não vira etapa, e localizar de novo atualiza a hora', () async {
    unawaited(r.begin());
    await locate();
    unawaited(r.takePhoto());
    final located = port.clock;
    port.clock = port.clock.add(const Duration(minutes: 6));
    port.photo!.complete(PhotoResult.ok(shot(port.clock)));
    final late = (await last())!;
    expect(r.step, RegStep.locationFailed);
    expect(late.steps, {AttemptStep.located: located.toUtc()});
    expect((late.problem, late.lastAt), (AttemptProblem.expired, located.toUtc()));
    unawaited(r.begin());
    await locate();
    final again = (await last())!;
    expect(again.clientAttemptId, late.clientAttemptId);
    expect(again.steps, {AttemptStep.located: port.clock.toUtc()});
  });

  test('parou na confirmação: ficam as etapas feitas e sair do menu não é desistir', () async {
    await toConfirm();
    r.leave();
    final a = (await last())!;
    expect(a.steps.keys, [AttemptStep.located, AttemptStep.photo, AttemptStep.review]);
    expect(a.area, AttemptArea.inside);
    expect(a.cancelledAt, isNull);
  });

  test('"Cancelar registro" é desistir, e a próxima é outra tentativa', () async {
    await toConfirm();
    r.cancel();
    expect((await last())!.cancelledAt, isNotNull);
    unawaited(r.begin());
    expect((await last())!.clientAttemptId, 't2');
  });

  test('ponto gravado encerra a tentativa', () async {
    await toConfirm();
    unawaited(r.confirm());
    port.commitCall!.complete(CommitOutcome.ok(RegistrationReceipt(kind: PunchKind.entry, recordedAt: port.clock, areaName: 'Loja Centro', received: true)));
    expect((await last())!.steps.keys, contains(AttemptStep.submitted));
    unawaited(r.begin());
    expect((await last())!.clientAttemptId, 't2');
  });

  for (final (check, problem, area) in [
    (const LocationCheck.failed(LocationFailure.outside, areaName: 'Loja', distanceM: 900), AttemptProblem.outsideArea, AttemptArea.outside),
    (const LocationCheck.failed(LocationFailure.denied), AttemptProblem.locationDenied, AttemptArea.unavailable),
    (const LocationCheck.failed(LocationFailure.blocked), AttemptProblem.locationDenied, AttemptArea.unavailable),
    (const LocationCheck.failed(LocationFailure.serviceOff), AttemptProblem.locationOff, AttemptArea.unavailable),
    (const LocationCheck.failed(LocationFailure.unavailable), AttemptProblem.locationOff, AttemptArea.unavailable),
    (const LocationCheck.failed(LocationFailure.imprecise), AttemptProblem.locationImprecise, AttemptArea.unavailable),
    (const LocationCheck.failed(LocationFailure.noArea), AttemptProblem.noArea, AttemptArea.unavailable),
    (const LocationCheck.failed(LocationFailure.network, offline: true), AttemptProblem.offline, null),
    (const LocationCheck.failed(LocationFailure.network), AttemptProblem.server, null),
    (const LocationCheck.failed(LocationFailure.noLink), AttemptProblem.other, null),
  ]) {
    test('barrado na localização (${check.failure!.name}, offline ${check.offline}): segue barrado e fica anotado', () async {
      unawaited(r.begin());
      await locate(check);
      expect(r.step, RegStep.locationFailed);
      final a = (await last())!;
      expect((a.problem, a.area), (problem, area));
      expect(a.steps, isEmpty);
    });
  }

  for (final (selfie, problem) in [
    (SelfieProblem.cameraDenied, AttemptProblem.cameraDenied),
    (SelfieProblem.unavailable, AttemptProblem.cameraDenied),
    (SelfieProblem.noFace, AttemptProblem.noFace),
    (SelfieProblem.manyFaces, AttemptProblem.noFace),
    (SelfieProblem.unreadable, AttemptProblem.other),
    (SelfieProblem.cancelled, null),
  ]) {
    test('foto que não saiu (${selfie.name})', () async {
      unawaited(r.begin());
      await locate();
      await photo(PhotoResult.failed(selfie));
      expect((await last())!.problem, problem);
    });
  }

  for (final (outcome, problem) in [
    (const CommitOutcome.failed('sem rede', CommitRecovery.retry, offline: true), AttemptProblem.offline),
    (const CommitOutcome.failed('servidor', CommitRecovery.retry), AttemptProblem.server),
    (const CommitOutcome.failed('foto', CommitRecovery.retakePhoto), AttemptProblem.noFace),
    (const CommitOutcome.failed('prazo', CommitRecovery.restart), AttemptProblem.expired),
    (const CommitOutcome.failed('recusado', CommitRecovery.none), AttemptProblem.other),
  ]) {
    test('envio que falhou (${outcome.message})', () async {
      await toConfirm();
      unawaited(r.confirm());
      port.commitCall!.complete(outcome);
      final a = (await last())!;
      expect(a.problem, problem);
      expect(a.steps.keys, contains(AttemptStep.submitted));
    });
  }

  test('deixou aberto de manhã e só voltou à tarde: a da manhã fica como prova', () async {
    await toConfirm();
    await last();
    final morning = port.clock;
    port.clock = morning.add(const Duration(hours: 5));
    unawaited(r.confirm());
    expect(r.locationFailure, LocationFailure.expired);
    final a = (await last())!;
    expect((a.clientAttemptId, a.lastAt, a.problem), ('t1', morning.toUtc(), AttemptProblem.expired));
    unawaited(r.begin());
    expect((await last())!.clientAttemptId, 't2');
  });

  test('chegar deslizando entre as áreas não é bater ponto; tirar a foto é', () async {
    unawaited(r.begin(deliberate: false));
    await locate();
    expect(await last(), isNull);
    unawaited(r.takePhoto());
    expect((await last())!.steps.keys, [AttemptStep.located]);
  });

  test('saída da conta no meio não vira desistência', () async {
    await toConfirm();
    r.discard();
    expect((await last())!.cancelledAt, isNull);
  });
}
