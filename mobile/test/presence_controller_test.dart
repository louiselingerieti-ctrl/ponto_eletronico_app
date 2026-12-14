import 'package:casa_futuro_colaborador/features/presence/presence_controller.dart';
import 'package:casa_futuro_colaborador/features/presence/presence_models.dart';
import 'package:casa_futuro_colaborador/features/punch/punch_models.dart' show WorkArea;
import 'package:flutter_test/flutter_test.dart';

class FakeDevice implements GeofenceDevice {
  bool fine = false, background = false, servicesOn = true, configured = false, startOk = true;
  bool grantFine = true, grantBackground = true;
  final queue = <PendingPresence>[];
  List<WorkArea>? started;
  int stops = 0;
  bool discarded = false;

  @override
  Future<GeofenceStatus> status() async => GeofenceStatus(fine: fine, background: background, servicesOn: servicesOn, configured: configured);
  @override
  Future<bool> requestFine() async => fine = fine || grantFine;
  @override
  Future<bool> requestBackground() async => background = background || grantBackground;
  @override
  Future<void> openSettings() async {}
  @override
  Future<bool> start({required String tenantId, required String employmentLinkId, required List<WorkArea> areas}) async {
    started = areas;
    configured = startOk;
    return startOk;
  }

  @override
  Future<void> stop({bool discard = false}) async {
    stops++;
    configured = false;
    if (discard) {
      discarded = true;
      queue.clear();
    }
  }

  @override
  Future<List<PendingPresence>> pending() async => List.of(queue);
  @override
  Future<void> ack(Iterable<String> ids) async {
    final s = ids.toSet();
    queue.removeWhere((e) => s.contains(e.id));
  }
}

class FakeGateway implements PresenceGateway {
  bool on = false;
  PresenceFailure? sendFails;
  final sent = <List<PendingPresence>>[];
  List<PresenceEvent> stored = const [];

  @override
  Future<bool> enabled(String tenantId, String employmentLinkId) async => on;
  @override
  Future<void> grant(String tenantId, String employmentLinkId) async => on = true;
  @override
  Future<void> revoke(String tenantId, String employmentLinkId) async => on = false;
  @override
  Future<PresenceSendResult> send(String tenantId, String employmentLinkId, List<PendingPresence> batch) async {
    if (sendFails case final f?) throw PresenceException(f);
    sent.add(batch);
    return PresenceSendResult(accepted: batch.length, duplicates: 0, rejected: 0);
  }

  @override
  Future<List<PresenceEvent>> events(String tenantId, String employmentLinkId, {required String from, required String to}) async => stored;
}

const loja = WorkArea(id: 'a1', name: 'Loja Centro', latitude: -23.5, longitude: -46.6, radiusM: 150);

PendingPresence pending(int n, {String link = 'l1'}) => PendingPresence(
      id: 'e$n',
      tenantId: 't1',
      employmentLinkId: link,
      areaId: 'a1',
      transition: PresenceTransition.enter,
      observedAt: DateTime.utc(2026, 12, 14, 11, n % 60),
    );

void main() {
  late FakeDevice device;
  late FakeGateway gateway;
  late PresenceController c;

  setUp(() {
    device = FakeDevice();
    gateway = FakeGateway();
    c = PresenceController(device: device, gateway: gateway);
  });

  Future<void> attach({List<WorkArea> areas = const [loja]}) => c.attach(tenantId: 't1', employmentLinkId: 'l1', areas: areas, today: '2026-12-14');

  test('desligada no servidor: fica desligada e não vigia nada', () async {
    await attach();
    expect(c.state, PresenceState.off);
    expect(device.started, isNull);
  });

  test('ligar: pede as permissões, registra o aceite e vigia as áreas do vínculo', () async {
    await attach();
    expect(await c.enable(), EnableOutcome.enabled);
    expect(gateway.on, isTrue);
    expect(c.state, PresenceState.on);
    expect(device.started, [loja]);
  });

  test('sem "Permitir o tempo todo": não liga no servidor', () async {
    device.grantBackground = false;
    await attach();
    expect(await c.enable(), EnableOutcome.deniedBackground);
    expect(gateway.on, isFalse);
    expect(c.state, PresenceState.off);
  });

  test('ligada no servidor mas a permissão saiu: pausada com o motivo', () async {
    gateway.on = true;
    device.fine = true;
    await attach();
    expect(c.state, PresenceState.paused);
    expect(c.pause, PresencePause.noBackground);
  });

  test('vínculo sem área: pausada (noArea)', () async {
    gateway.on = true;
    device
      ..fine = true
      ..background = true;
    await attach(areas: const []);
    expect(c.pause, PresencePause.noArea);
  });

  test('envia a fila em lotes de 100 e tira do aparelho o que o servidor respondeu', () async {
    gateway.on = true;
    device
      ..fine = true
      ..background = true;
    device.queue.addAll([for (var i = 0; i < 150; i++) pending(i)]);
    await attach();
    expect(gateway.sent.map((b) => b.length), [100, 50]);
    expect(device.queue, isEmpty);
  });

  test('sem conexão: a fila fica para a próxima vez; vínculo encerrado: sai da fila', () async {
    gateway.on = true;
    device
      ..fine = true
      ..background = true;
    device.queue.add(pending(1));
    gateway.sendFails = PresenceFailure.network;
    await attach();
    expect(device.queue, hasLength(1));
    gateway.sendFails = PresenceFailure.notFound;
    await c.sync();
    expect(device.queue, isEmpty);
  });

  test('desligar: registra no servidor e para de vigiar; sair da conta apaga a fila', () async {
    gateway.on = true;
    device
      ..fine = true
      ..background = true
      ..configured = true;
    await attach();
    expect(await c.disable(), isTrue);
    expect(gateway.on, isFalse);
    expect(c.state, PresenceState.off);
    expect(device.configured, isFalse);
    device.queue.add(pending(2));
    await c.reset();
    expect(device.discarded, isTrue);
    expect(device.queue, isEmpty);
  });

  test('primeira chegada do dia: a entrada mais cedo daquele dia', () {
    PresenceEvent e(PresenceTransition t, int h, int m, [String day = '2026-12-14']) =>
        PresenceEvent(areaName: 'Loja Centro', transition: t, observedAt: DateTime.utc(2026, 12, 14, h, m), workDate: day);
    final arrival = firstArrival([
      e(PresenceTransition.exit, 15, 4),
      e(PresenceTransition.enter, 15, 58),
      e(PresenceTransition.enter, 11, 41),
      e(PresenceTransition.enter, 10, 0, '2026-12-13'),
    ], '2026-12-14');
    expect(arrival?.observedAt, DateTime.utc(2026, 12, 14, 11, 41));
    expect(firstArrival(const <PresenceEvent>[], '2026-12-14'), isNull);
  });
}
