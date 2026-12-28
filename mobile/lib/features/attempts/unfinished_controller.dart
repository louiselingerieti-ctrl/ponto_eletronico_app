import 'package:flutter/foundation.dart';

import 'attempt_models.dart';
import 'attempt_trail.dart';

/// O resultado de confirmar com foto: valeu ([at] = a hora) ou o que dizer.
typedef ConfirmOutcome = ({DateTime? at, String? problem, bool retakePhoto});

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

  /// Confirma [a] com a foto. [alreadyCounts] relê a jornada e diz se a hora já
  /// vale: a resposta de um envio anterior pode ter se perdido.
  Future<ConfirmOutcome> confirm(UnfinishedAttempt a, Uint8List photo, {required Future<bool> Function() alreadyCounts}) async {
    final o = trail.owner();
    ConfirmOutcome refused(String text, {bool retakePhoto = false}) => (at: null, problem: text, retakePhoto: retakePhoto);
    if (o == null) return refused('Sua sessão terminou. Entre novamente.');
    try {
      final at = await trail.gateway.confirm(o.tenantId, a.id, photo);
      if (trail.owner() == o) _set([for (final x in _items) if (x.id != a.id) x]);
      return (at: at ?? a.confirmableAt, problem: null, retakePhoto: false);
    } on AttemptException catch (e) {
      switch (e.code) {
        case 'attempt_not_confirmable' || 'punch_attempt_not_found':
          if (await alreadyCounts()) return (at: a.confirmableAt, problem: null, retakePhoto: false);
          // O prazo pode ter acabado com a tela aberta: o cartão volta a oferecer a correção.
          await refresh();
          return refused('Este ponto não pode mais ser confirmado com foto. Se a hora ainda faltar, volte e peça a correção.');
        case 'adjustment_pending_conflict':
          return refused('Você tem uma solicitação deste dia esperando o RH. Este ponto só pode ser confirmado depois que ela for decidida ou cancelada.');
        case 'selfie_too_large' || 'invalid_selfie':
          return refused('O servidor não aceitou a foto. Tire outra.', retakePhoto: true);
        default:
          return refused(e.retry
              ? 'Não foi possível enviar agora. Seu ponto ainda não foi confirmado: confira a internet e tente de novo.'
              : 'O servidor não aceitou a confirmação. Volte e peça a correção do ponto.');
      }
    } catch (_) {
      return refused('Não foi possível enviar agora. Seu ponto ainda não foi confirmado: tente de novo.');
    }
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
