import 'dart:convert';

import 'package:flutter/services.dart';

import '../../features/presence/presence_models.dart';
import '../../features/punch/punch_models.dart' show WorkArea;

/// Chegada ao local no Android: fala com PresenceGeofence (Kotlin) pelo canal
/// `br.com.ponto.colaborador/presence`. O sistema vigia as áreas; a entrada e
/// a saída ficam numa fila no aparelho até o app enviar.
/// Fora do Android (testes, outra plataforma): tudo desligado.
class AndroidGeofenceDevice implements GeofenceDevice {
  const AndroidGeofenceDevice();

  static const _channel = MethodChannel('br.com.ponto.colaborador/presence');

  Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<GeofenceStatus> status() async {
    final m = await _call<Map<Object?, Object?>>('status') ?? const {};
    bool flag(String k) => m[k] == true;
    return GeofenceStatus(fine: flag('fine'), background: flag('background'), servicesOn: flag('servicesOn'), configured: flag('configured'));
  }

  @override
  Future<bool> requestFine() async => await _call<bool>('requestFine') ?? false;

  @override
  Future<bool> requestBackground() async => await _call<bool>('requestBackground') ?? false;

  @override
  Future<void> openSettings() => _call<void>('openSettings');

  @override
  Future<bool> start({required String tenantId, required String employmentLinkId, required List<WorkArea> areas}) async {
    final config = jsonEncode({
      'tenantId': tenantId,
      'employmentLinkId': employmentLinkId,
      'areas': [
        for (final a in areas) {'id': a.id, 'latitude': a.latitude, 'longitude': a.longitude, 'radiusM': a.radiusM},
      ],
    });
    return await _call<bool>('start', {'config': config}) ?? false;
  }

  @override
  Future<void> stop({bool discard = false}) => _call<void>('stop', {'discard': discard});

  @override
  Future<List<PendingPresence>> pending() async {
    final raw = await _call<String>('pending');
    if (raw == null) return const [];
    final list = jsonDecode(raw);
    if (list is! List) return const [];
    return [for (final e in list) ?_pending(e)];
  }

  static PendingPresence? _pending(Object? raw) {
    if (raw is! Map<String, Object?>) return null;
    final t = PresenceTransition.parse(raw['transition']);
    final at = raw['observedAtMs'];
    if (t == null || at is! num) return null;
    return PendingPresence(
      id: '${raw['id']}',
      tenantId: '${raw['tenantId']}',
      employmentLinkId: '${raw['employmentLinkId']}',
      areaId: '${raw['areaId']}',
      transition: t,
      observedAt: DateTime.fromMillisecondsSinceEpoch(at.toInt(), isUtc: true),
    );
  }

  @override
  Future<void> ack(Iterable<String> ids) => _call<void>('ack', {'ids': ids.toList()});
}
