import 'package:flutter/foundation.dart';

import '../records/records_models.dart' show AdjustmentItemInput;
import 'correction_model.dart';
import 'management_models.dart';
import 'overtime_models.dart';
import 'team_models.dart';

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
  List<OvertimeItem> _overtime = const [];
  bool _overtimeLoaded = false;
  ManagementFailure? _overtimeError;
  TeamToday? _team;
  ManagementFailure? _teamError;
  int _teamRequest = 0;
  int _generation = 0;

  List<ManagedCompany> get companies => _companies;
  List<ManagedAdjustment> get pending => _pending;

  /// Total pendente no servidor (pode passar do que a lista mostra).
  int get pendingCount => _pendingCount;
  /// Dias com hora a mais pendente, do mais recente ao mais antigo.
  List<OvertimeItem> get overtime => _overtime;

  /// Quantos desses dias esta pessoa pode decidir (o dela mesma não conta).
  int get overtimeCount => _overtime.where((o) => o.canDecide).length;
  int get overtimeMinutes => _overtime.where((o) => o.canDecide).fold(0, (sum, o) => sum + o.pendingMin);
  bool get overtimeLoaded => _overtimeLoaded;
  ManagementFailure? get overtimeError => _overtimeError;

  /// A equipe hoje; null enquanto não veio. Se uma atualização falhar, fica a
  /// última (com a hora dela) e [teamError] diz por quê.
  TeamToday? get team => _team;
  ManagementFailure? get teamError => _teamError;

  /// Tudo o que espera decisão: o número do topo e do menu.
  int get totalCount => _pendingCount + overtimeCount;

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
    _overtimeLoaded = false;
    _team = null;
    await load();
  }

  Future<void> load() async {
    final t = _tenantId;
    if (t == null) return;
    final gen = ++_generation;
    _loading = true;
    _error = null;
    _overtimeError = null;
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
      notifyListeners();
      await Future.wait([_loadOvertime(t, gen), _loadTeam(t, gen)]);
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

  /// Hora a mais à parte: se falhar, os pedidos de ajuste continuam na tela.
  Future<void> _loadOvertime(String t, int gen) async {
    try {
      final queues = await Future.wait([for (final c in _companies) _gateway.overtime(t, c.id)]);
      if (gen != _generation) return;
      _overtime = [for (final q in queues) ...q.items]
        ..sort((a, b) {
          final d = b.date.compareTo(a.date);
          return d != 0 ? d : a.personName.compareTo(b.personName);
        });
      _overtimeLoaded = true;
    } on ManagementException catch (e) {
      if (gen == _generation) _overtimeError = e.failure;
    }
  }

  /// Atualiza só a equipe (ao abrir a lista: ela muda o dia todo).
  Future<void> refreshTeam() async {
    final t = _tenantId;
    if (t == null || !_loaded || _loading) return;
    await _loadTeam(t, _generation);
    notifyListeners();
  }

  Future<void> _loadTeam(String t, int gen) async {
    final request = ++_teamRequest;
    bool current() => gen == _generation && request == _teamRequest;
    try {
      final all = await Future.wait([for (final c in _companies) _gateway.teamToday(t, c.id)]);
      if (!current()) return;
      _team = TeamToday.merge(all);
      _teamError = null;
    } on ManagementException catch (e) {
      if (current()) _teamError = e.failure;
    }
  }

  /// As batidas que valem hoje no dia do pedido, para o RH corrigir.
  Future<CorrectionDraft> correction(ManagedAdjustment a) async {
    final punches = await _gateway.dayPunches(a.tenantId, a);
    final effects = await _gateway.effects(a.tenantId, a);
    return CorrectionDraft.from(a, punches, effects);
  }

  /// Recusa o pedido e aplica a correção. Lança [ManagementException].
  Future<void> rejectAndCorrect(ManagedAdjustment a, {required String note, required List<AdjustmentItemInput> items}) async {
    final text = note.trim();
    if (text.length < 5) throw const ManagementException(ManagementFailure.noteRequired);
    await _closing(a, () => _gateway.rejectAndCorrect(a.tenantId, a.id, note: text, items: items));
  }

  /// Aprova ou recusa a hora a mais de um dia; o dia sai da fila.
  Future<void> decideOvertime(OvertimeItem o, {required bool approve, int? minutes, String? reason}) async {
    final t = _tenantId;
    if (t == null) return;
    final text = reason?.trim();
    try {
      await _gateway.decideOvertime(t, o, approve: approve, minutes: minutes, reason: (text == null || text.isEmpty) ? null : text);
    } on ManagementException catch (e) {
      if (e.failure == ManagementFailure.overtimeChanged || e.failure == ManagementFailure.notFound) await load();
      rethrow;
    }
    _overtime = [
      for (final x in _overtime)
        if (x.key != o.key) x,
    ];
    notifyListeners();
  }

  /// Desfaz a decisão que acabou de ser tomada e busca a fila de novo.
  Future<void> undoOvertime(OvertimeItem o) async {
    final t = _tenantId;
    if (t == null) return;
    await _gateway.undoOvertime(t, o);
    await load();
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
    await _closing(a, () => _gateway.decide(a.tenantId, a.id, approve: approve, note: (text == null || text.isEmpty) ? null : text));
  }

  /// Fecha o pedido no servidor e o tira da fila.
  Future<void> _closing(ManagedAdjustment a, Future<void> Function() send) async {
    try {
      await send();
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
    _overtime = const [];
    _overtimeLoaded = false;
    _overtimeError = null;
    _team = null;
    _teamError = null;
    _loading = false;
    _loaded = false;
    _error = null;
    notifyListeners();
  }
}
