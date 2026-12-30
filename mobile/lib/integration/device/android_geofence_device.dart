import 'dart:convert';

import 'package:flutter/services.dart';

import '../../features/presence/presence_models.dart';
import '../../features/punch/punch_models.dart' show WorkArea;

/// Chegada ao local no Android: fala com PresenceGeofence (Kotlin) pelo canal
/// `br.com.ponto.colaborador/presence`. O sistema vigia as áreas; a entrada e
/// a saída ficam numa fila no aparelho até o app enviar.
/// Fora do Android (testes, outra plataforma): tudo desligado.
class AndroidGeofenceDevice implements GeofenceDevice {
  const AndroidGeofenceDevice({this._now = DateTime.now});
  final DateTime Function() _now;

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

  /// De tempos em tempos cadastra de novo mesmo sem mudança: se o sistema
  /// largou as áreas sem avisar, a chegada volta a ser anotada.
  static const _renewAfter = Duration(days: 30);

  /// Áreas já vigiadas ficam como estão. Cadastrar de novo faz o sistema
  /// esquecer que a pessoa estava fora: quem abre o app ao chegar, antes de o
  /// Android perceber a entrada (leva alguns minutos), perderia a entrada.
  @override
  Future<bool> start({required String tenantId, required String employmentLinkId, required List<WorkArea> areas}) async {
    final config = jsonEncode({
      'tenantId': tenantId,
      'employmentLinkId': employmentLinkId,
      'areas': [
        // Sempre na mesma ordem: a do servidor não conta como mudança.
        for (final a in [...areas]..sort((x, y) => x.id.compareTo(y.id))) {'id': a.id, 'latitude': a.latitude, 'longitude': a.longitude, 'radiusM': a.radiusM},
      ],
    });
    final s = await _call<Map<Object?, Object?>>('status') ?? const {};
    if (s['watched'] == config && s['watchedAtMs'] is int) {
      final age = _now().difference(DateTime.fromMillisecondsSinceEpoch(s['watchedAtMs']! as int));
      if (!age.isNegative && age < _renewAfter) return true;
    }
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
