import 'package:flutter/foundation.dart';

import 'management_models.dart';

/// Estado da Gestão: as empresas visíveis e a fila de pedidos de ajuste
/// pendentes. Carrega quando a pessoa entra com um acesso de gestão; a
/// decisão vai ao servidor e a fila tira o pedido decidido.
class ManagementController extends ChangeNotifier {
  ManagementController(this._gateway);

  final ManagementGateway _gateway;

  String? _tenantId;
  List<ManagedCompany> _companies = const [];
  List<ManagedAdjustment> _pending = const [];
  int _pendingCount = 0;
  bool _loading = false;
  bool _loaded = false;
  ManagementFailure? _error;
  int _generation = 0;

  List<ManagedCompany> get companies => _companies;
  List<ManagedAdjustment> get pending => _pending;

  /// Total pendente no servidor (pode passar do que a lista mostra).
  int get pendingCount => _pendingCount;
  bool get loading => _loading;
  bool get loaded => _loaded;
  ManagementFailure? get error => _error;

  /// "Casa do Futuro" ou "2 empresas".
  String get scopeLabel => switch (_companies.length) {
    0 => '',
    1 => _companies.single.name,
    final n => '$n empresas',
  };

  /// O pedido pendente mais antigo (pelo dia a corrigir).
  ManagedAdjustment? get oldest {
    ManagedAdjustment? best;
    for (final a in _pending) {
      if (best == null || a.workDate.compareTo(best.workDate) < 0) best = a;
    }
    return best;
  }

  /// Liga ao acesso escolhido e busca a fila.
  Future<void> attach(String tenantId, {bool force = false}) async {
    if (!force && _tenantId == tenantId && (_loaded || _loading)) return;
    _tenantId = tenantId;
    _loaded = false;
    await load();
  }

  Future<void> load() async {
    final t = _tenantId;
    if (t == null) return;
    final gen = ++_generation;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final companies = await _gateway.companies(t);
      final items = <ManagedAdjustment>[];
      var count = 0;
      for (final c in companies) {
        final page = await _gateway.pendingAdjustments(t, c.id);
        items.addAll(page.items);
        count += page.pendingCount;
      }
      if (gen != _generation) return;
      // Mais recentes primeiro (dia a corrigir), como a lista do portal.
      items.sort((a, b) {
        final d = b.workDate.compareTo(a.workDate);
        return d != 0 ? d : b.createdAt.compareTo(a.createdAt);
      });
      _companies = companies;
      _pending = items;
      _pendingCount = count;
      _loaded = true;
    } on ManagementException catch (e) {
      if (gen != _generation) return;
      _error = e.failure;
    } finally {
      if (gen == _generation) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  /// Batidas do dia e chegada ao local do pedido.
  Future<AdjustmentDay> day(ManagedAdjustment a) async {
    final punches = await _gateway.dayPunches(a.tenantId, a);
    PresenceOfDay? presence;
    try {
      presence = await _gateway.presence(a.tenantId, a);
    } on ManagementException catch (e) {
      // A chegada ao local é só apoio: se falhar, o resto da tela continua.
      if (e.failure == ManagementFailure.sessionExpired) rethrow;
    }
    return AdjustmentDay(punches: punches, presence: presence);
  }

  /// Aprova ou recusa. Lança [ManagementException]; pedido já fechado por
  /// outra pessoa recarrega a fila antes de lançar.
  Future<void> decide(ManagedAdjustment a, {required bool approve, String? note}) async {
    final text = note?.trim();
    if (!approve && (text == null || text.length < 5)) {
      throw const ManagementException(ManagementFailure.noteRequired);
    }
    try {
      await _gateway.decide(a.tenantId, a.id, approve: approve, note: (text == null || text.isEmpty) ? null : text);
    } on ManagementException catch (e) {
      if (e.failure == ManagementFailure.stale || e.failure == ManagementFailure.notFound) await load();
      rethrow;
    }
    _pending = [
      for (final p in _pending)
        if (p.id != a.id) p,
    ];
    if (_pendingCount > 0) _pendingCount--;
    notifyListeners();
  }

  /// Saída da conta ou troca de acesso: nada da conta anterior fica.
  void reset() {
    _generation++;
    _tenantId = null;
    _companies = const [];
    _pending = const [];
    _pendingCount = 0;
    _loading = false;
    _loaded = false;
    _error = null;
    notifyListeners();
  }
}
