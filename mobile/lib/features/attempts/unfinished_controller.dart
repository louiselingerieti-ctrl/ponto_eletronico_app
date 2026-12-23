import 'package:flutter/foundation.dart';

import 'attempt_models.dart';
import 'attempt_trail.dart';

/// O que a pessoa começou e não terminou, segundo o servidor. Se a consulta
/// falhar, o início continua como sempre.
class UnfinishedController extends ChangeNotifier {
  UnfinishedController(this.trail);
  final AttemptTrail trail;

  List<UnfinishedAttempt> _items = const [];
  AttemptOwner? _of;
  bool _disposed = false;

  bool _busy = false;
  bool get busy => _busy;

  /// A resposta "Não era para bater" não chegou ao servidor.
  bool _failed = false;
  bool get failed => _failed;

  /// O esquecimento mais recente deste vínculo, da primeira à última tentativa.
  List<UnfinishedAttempt> latestOf(String? linkId) =>
      groupAttempts(_items.where((a) => a.employmentLinkId == null || a.employmentLinkId == linkId)).lastOrNull ?? const [];

  Future<void> refresh() async {
    final o = trail.owner();
    if (o != _of) {
      _of = o;
      _set(const []);
    }
    if (o == null) return;
    // O que ficou no aparelho sem internet vai antes de perguntar.
    await trail.flush();
    try {
      final items = await trail.gateway.own(o.tenantId);
      if (trail.owner() == o) _set(items);
    } catch (_) {
      // fica o que já se sabia
    }
  }

  /// "Não era para bater."
  Future<void> dismiss(List<UnfinishedAttempt> group) async {
    final o = trail.owner();
    if (_busy || o == null) return;
    _busy = true;
    _failed = false;
    _notify();
    try {
      await Future.wait([for (final a in group) trail.gateway.dismiss(o.tenantId, a.id)]);
      if (trail.owner() == o) _items = [for (final a in _items) if (!group.contains(a)) a];
    } catch (_) {
      _failed = true;
    } finally {
      _busy = false;
      _notify();
    }
    await refresh();
  }

  void reset() {
    _of = null;
    _failed = false;
    _set(const []);
  }

  void _set(List<UnfinishedAttempt> items) {
    if (_items.isEmpty && items.isEmpty) return;
    _items = items;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
