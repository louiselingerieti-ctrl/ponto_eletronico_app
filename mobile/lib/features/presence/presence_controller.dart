import 'dart:async';

import 'package:flutter/foundation.dart';

import '../punch/punch_models.dart' show WorkArea;
import 'presence_models.dart';

enum PresenceState {
  /// Ainda não sabemos (carregando).
  unknown,

  /// Desligada (a pessoa não aceitou ou desligou).
  off,

  /// Ligada e funcionando.
  on,

  /// Ligada, mas o celular não está vigiando (permissão, localização ou área).
  paused,
}

enum PresencePause {
  noPermission('A localização do app foi negada.'),
  noBackground('Falta "Permitir o tempo todo" na localização do app.'),
  servicesOff('A localização do celular está desligada.'),
  noArea('O seu vínculo não tem área de trabalho cadastrada.'),
  failed('O celular não aceitou vigiar a área agora.');

  const PresencePause(this.message);
  final String message;
}

enum EnableOutcome { enabled, deniedFine, deniedBackground, failed }

/// Liga, desliga e mantém a chegada ao local do vínculo atual: confere o que
/// o servidor diz, recadastra as áreas no celular e envia a fila do aparelho.
class PresenceController extends ChangeNotifier {
  PresenceController({required this.device, required this.gateway});

  final GeofenceDevice device;
  final PresenceGateway gateway;

  PresenceState state = PresenceState.unknown;
  PresencePause? pause;
  bool busy = false;

  /// Entradas e saídas de hoje (já no servidor).
  List<PresenceEvent> today = const [];

  String? _tenant;
  String? _link;
  String? _day;
  List<WorkArea> _areas = const [];
  String? _key;
  bool _disposed = false;

  /// Chamado pelo app quando muda a organização, o vínculo, o dia ou as áreas.
  Future<void> attach({required String tenantId, required String employmentLinkId, required List<WorkArea> areas, required String today}) async {
    final key = '$tenantId/$employmentLinkId/$today/${areas.map((a) => '${a.id}:${a.latitude}:${a.longitude}:${a.radiusM}').join(',')}';
    if (key == _key) return;
    if ('$_tenant/$_link' != '$tenantId/$employmentLinkId') {
      state = PresenceState.unknown;
      this.today = const [];
    }
    _key = key;
    _tenant = tenantId;
    _link = employmentLinkId;
    _day = today;
    _areas = areas;
    await refresh();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Confere o servidor e o celular, recadastra as áreas, envia a fila e busca as de hoje.
  Future<void> refresh() async {
    final t = _tenant, l = _link;
    if (t == null || l == null) return;
    try {
      final enabled = await gateway.enabled(t, l);
      if (t != _tenant || l != _link) return;
      if (!enabled) {
        if ((await device.status()).configured) await device.stop();
        state = PresenceState.off;
        pause = null;
      } else {
        await _arm(t, l);
      }
    } on PresenceException {
      // Sem conexão: mantém o que estava (o celular segue vigiando).
    } catch (_) {
      // Celular sem o recurso (ex.: sem Google Play Services): fica como está.
    }
    _notify();
    await sync();
    await _loadToday();
  }

  Future<void> _arm(String tenantId, String linkId) async {
    final s = await device.status();
    PresencePause? why;
    if (!s.fine) {
      why = PresencePause.noPermission;
    } else if (!s.background) {
      why = PresencePause.noBackground;
    } else if (!s.servicesOn) {
      why = PresencePause.servicesOff;
    } else if (_areas.isEmpty) {
      why = PresencePause.noArea;
    } else if (!await device.start(tenantId: tenantId, employmentLinkId: linkId, areas: _areas)) {
      why = PresencePause.failed;
    }
    pause = why;
    state = why == null ? PresenceState.on : PresenceState.paused;
  }

  /// Liga: pede as permissões, registra o aceite no servidor e começa a vigiar.
  Future<EnableOutcome> enable() async {
    final t = _tenant, l = _link;
    if (t == null || l == null || busy) return EnableOutcome.failed;
    busy = true;
    _notify();
    try {
      if (!await device.requestFine()) return EnableOutcome.deniedFine;
      if (!await device.requestBackground()) return EnableOutcome.deniedBackground;
      await gateway.grant(t, l);
      await _arm(t, l);
      return EnableOutcome.enabled;
    } on PresenceException {
      return EnableOutcome.failed;
    } catch (_) {
      return EnableOutcome.failed;
    } finally {
      busy = false;
      _notify();
    }
  }

  /// Desliga: registra no servidor, para de vigiar e envia o que ainda estava
  /// no aparelho (anotado antes de desligar, então ainda vale). Sem conexão,
  /// nada muda.
  Future<bool> disable() async {
    final t = _tenant, l = _link;
    if (t == null || l == null || busy) return false;
    busy = true;
    _notify();
    try {
      await gateway.revoke(t, l);
      await device.stop();
      await sync();
      state = PresenceState.off;
      pause = null;
      return true;
    } catch (_) {
      return false;
    } finally {
      busy = false;
      _notify();
    }
  }

  bool _syncing = false;

  /// Envia a fila do aparelho em lotes. O que o servidor respondeu sai da fila;
  /// sem conexão, fica para a próxima vez.
  Future<void> sync() async {
    if (_syncing) return;
    _syncing = true;
    try {
      final all = await device.pending();
      final groups = <String, List<PendingPresence>>{};
      for (final e in all) {
        groups.putIfAbsent('${e.tenantId}/${e.employmentLinkId}', () => []).add(e);
      }
      for (final g in groups.values) {
        for (var i = 0; i < g.length; i += 100) {
          final batch = g.sublist(i, i + 100 > g.length ? g.length : i + 100);
          try {
            await gateway.send(batch.first.tenantId, batch.first.employmentLinkId, batch);
          } on PresenceException catch (e) {
            // Vínculo encerrado: o servidor nunca vai aceitar; tira da fila.
            if (e.failure != PresenceFailure.notFound) return;
          }
          await device.ack(batch.map((e) => e.id));
        }
      }
    } catch (_) {
      return;
    } finally {
      _syncing = false;
    }
  }

  Future<void> _loadToday() async {
    final t = _tenant, l = _link, d = _day;
    if (t == null || l == null || d == null || state == PresenceState.off) {
      if (today.isNotEmpty) {
        today = const [];
        _notify();
      }
      return;
    }
    try {
      final list = await gateway.events(t, l, from: d, to: d);
      if (t != _tenant || l != _link) return;
      today = list;
      _notify();
    } catch (_) {
      return;
    }
  }

  /// Entradas e saídas de um dia (para o pedido de correção). Vazio se não houver ou der erro.
  Future<List<PresenceEvent>> eventsOf(String workDate) async {
    final t = _tenant, l = _link;
    if (t == null || l == null) return const [];
    try {
      await sync();
      return await gateway.events(t, l, from: workDate, to: workDate);
    } catch (_) {
      return const [];
    }
  }

  /// Ao sair da conta: para de vigiar e apaga a fila do aparelho.
  Future<void> reset() async {
    _tenant = null;
    _link = null;
    _key = null;
    _day = null;
    state = PresenceState.unknown;
    pause = null;
    today = const [];
    try {
      await device.stop(discard: true);
    } catch (_) {}
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
