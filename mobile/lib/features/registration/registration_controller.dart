import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../attempts/attempt_models.dart';
import '../attempts/attempt_trail.dart';
import '../punch/punch_models.dart';
import 'registration_models.dart';

enum RegStep {
  /// Nada em andamento (ex.: saiu de + Registrar).
  idle,

  /// 1. Conferindo a posição atual.
  locating,

  /// 1. Localização não validada: tudo bloqueado.
  locationFailed,

  /// 2. Localização validada; falta a foto.
  photo,

  /// 2. Câmera aberta.
  capturing,

  /// 2. Conferir a foto (registrar ou tirar outra).
  review,

  /// 2. Foto aceita e ainda não gravada: falta a pergunta da volta do almoço, ou o envio falhou.
  confirm,

  /// 2. Gravando.
  committing,

  /// Ponto gravado.
  done,
}

/// Sessão de registro com estado explícito. Cada sessão tem um número:
/// respostas que chegam depois de cancelar, sair ou recomeçar são ignoradas,
/// então uma foto ou localização de outra tentativa nunca libera o ponto.
class RegistrationController extends ChangeNotifier {
  RegistrationController(this.port, {String Function()? newId, this.trail}) : _newId = newId ?? const Uuid().v4;

  /// null = registro indisponível nesta versão (modo real sem os adaptadores).
  final RegistrationPort? port;

  /// Anota as etapas, para o caso de a pessoa não terminar (null na
  /// demonstração). Nunca interfere no ponto.
  final AttemptTrail? trail;

  /// Chegou aqui só deslizando entre as áreas: ainda não é bater o ponto.
  bool _passing = false;
  final String Function() _newId;

  int _session = 0;
  RegStep _step = RegStep.idle;
  RegStep get step => _step;

  ValidatedLocation? _location;
  ValidatedLocation? get location => _location;
  LocationCheck? _failure;
  LocationFailure? get locationFailure => _failure?.failure;

  /// Fora da área: área mais próxima e distância até ela.
  String? get nearestArea => _failure?.areaName;
  int? get nearestDistanceM => _failure?.distanceM;

  CapturedPhoto? _photo;
  CapturedPhoto? get photo => _photo;
  SelfieProblem? _photoProblem;
  SelfieProblem? get photoProblem => _photoProblem;
  String? _photoDetail;

  /// Código técnico curto do último problema da câmera (diagnóstico).
  String? get photoDetail => _photoDetail;

  String? _attemptId;
  String? _commitError;
  String? get commitError => _commitError;
  CommitRecovery _recovery = CommitRecovery.none;
  CommitRecovery get recovery => _recovery;

  RegistrationReceipt? _receipt;
  RegistrationReceipt? get receipt => _receipt;

  /// "Não volto mais hoje", no recibo da saída. false = não deu.
  Future<bool> stayOut() async {
    final r = _receipt;
    if (r == null || r.stayOut == null || !await r.stayOut!()) return false;
    // Outro registro começou enquanto os alarmes eram gravados.
    if (identical(r, _receipt)) {
      _receipt = r.left();
      notifyListeners();
    }
    return true;
  }

  bool get busy => _step == RegStep.locating || _step == RegStep.capturing || _step == RegStep.committing;
  bool get simulated => port?.simulated ?? false;

  void _reset() {
    _session++;
    _location = null;
    _failure = null;
    _photo = null;
    _photoProblem = null;
    _photoDetail = null;
    _attemptId = null;
    _commitError = null;
    _recovery = CommitRecovery.none;
    _receipt = null;
  }

  /// Começa (ou recomeça) pela localização. Nunca interrompe uma gravação.
  /// [deliberate] false: a pessoa só passou por aqui deslizando.
  Future<void> begin({bool deliberate = true}) async {
    final p = port;
    if (p == null || _step == RegStep.committing) return;
    _reset();
    final session = _session;
    _passing = !deliberate;
    if (deliberate) trail?.begin();
    _step = RegStep.locating;
    notifyListeners();
    final r = await p.validateLocation();
    if (session != _session) return;
    if (r.location != null) {
      _location = r.location;
      trail?.mark(AttemptStep.located, area: AttemptArea.inside, linkId: r.location!.linkId);
      _step = RegStep.photo;
    } else {
      _failure = r;
      final (problem, area) = _locationProblem(r);
      trail?.problem(problem, area: area);
      _step = RegStep.locationFailed;
    }
    notifyListeners();
  }

  /// Saiu de + Registrar (outra área do menu, troca de conta): descarta a
  /// sessão. Uma gravação em curso termina e o resultado fica para quando a
  /// pessoa voltar.
  void leave() {
    if (_step == RegStep.committing || _step == RegStep.idle) return;
    trail?.end();
    _reset();
    _step = RegStep.idle;
    notifyListeners();
  }

  /// "Cancelar registro": desistiu de propósito.
  void cancel() {
    if (_step != RegStep.committing) trail?.cancel();
    leave();
  }

  /// Saída da conta: descarta tudo, inclusive o resultado de uma gravação
  /// em curso (ele não aparece para a próxima pessoa).
  void discard() {
    trail?.end();
    _reset();
    _step = RegStep.idle;
    notifyListeners();
  }

  bool _expired() {
    final p = port;
    final l = _location;
    if (p == null || l == null) return true;
    if (p.now().difference(l.at) <= p.evidenceValidity) return false;
    trail?.problem(AttemptProblem.expired);
    _reset();
    _failure = const LocationCheck.failed(LocationFailure.expired);
    _step = RegStep.locationFailed;
    notifyListeners();
    return true;
  }

  /// 2. Abre a câmera. Só depois da localização validada.
  Future<void> takePhoto() async {
    final p = port;
    if (p == null || (_step != RegStep.photo && _step != RegStep.review)) return;
    if (_expired()) return;
    if (_passing) {
      _passing = false;
      trail
        ?..begin()
        ..mark(AttemptStep.located, area: AttemptArea.inside, linkId: _location!.linkId);
    }
    final session = _session;
    _photo = null;
    _photoProblem = null;
    _photoDetail = null;
    _step = RegStep.capturing;
    notifyListeners();
    final r = await p.takePhoto();
    if (session != _session) return;
    if (r.photo != null) {
      // A câmera pode ter ficado aberta: a localização já não vale para esta foto.
      if (_expired()) return;
      _photo = r.photo;
      trail?.mark(AttemptStep.photo);
      _step = RegStep.review;
    } else {
      // Voltar da câmera sem foto não é problema dela: a tela só avisa que o
      // ponto ainda não foi registrado.
      final cancelled = r.problem == SelfieProblem.cancelled;
      _photoProblem = r.problem;
      _photoDetail = cancelled ? null : r.detail;
      if (r.problem case final p? when !cancelled) trail?.problem(_selfieProblem(p));
      _step = RegStep.photo;
    }
    notifyListeners();
  }

  /// Abre as configurações do app (câmera ou localização negadas). Ao
  /// voltar, a pessoa toca em "Tentar novamente".
  Future<void> openAppSettings() async => port?.openAppSettings();

  /// 2. "Registrar ponto" na tela da foto (e "Tentar de novo"): a foto já
  /// registra, sem outra tela para confirmar.
  Future<void> register() async {
    usePhoto();
    await confirm();
  }

  /// 2. Aceita a foto sem gravar ainda: só quando falta perguntar algo antes
  /// (a volta do almoço que não foi batida). A pessoa não escolhe Entrada ou
  /// Saída; o servidor decide quando aceita o ponto.
  void usePhoto() {
    if (_step != RegStep.review || _photo == null || _expired()) return;
    _commitError = null;
    trail?.mark(AttemptStep.review);
    _step = RegStep.confirm;
    notifyListeners();
  }

  /// Grava o ponto. Toque duplo não gera dois pontos.
  Future<void> confirm() async {
    final p = port;
    final l = _location;
    final ph = _photo;
    if (p == null || _step != RegStep.confirm || l == null || ph == null) return;
    if (_expired()) return;
    final session = _session;
    _attemptId ??= _newId();
    _commitError = null;
    trail?.mark(AttemptStep.submitted);
    _step = RegStep.committing;
    notifyListeners();
    final r = await p.commit(RegistrationDraft(attemptId: _attemptId!, location: l, photo: ph));
    if (session != _session) return;
    if (r.receipt != null) {
      _receipt = r.receipt;
      trail?.end();
      _step = RegStep.done;
      notifyListeners();
      return;
    }
    trail?.problem(switch (r.recovery) {
      CommitRecovery.restart => AttemptProblem.expired,
      CommitRecovery.retakePhoto => AttemptProblem.noFace,
      CommitRecovery.retry => r.offline ? AttemptProblem.offline : AttemptProblem.server,
      CommitRecovery.none => AttemptProblem.other,
    });
    switch (r.recovery) {
      case CommitRecovery.restart:
        _reset();
        _failure = const LocationCheck.failed(LocationFailure.expired);
        _step = RegStep.locationFailed;
      case CommitRecovery.retakePhoto:
        _photo = null;
        _photoProblem = null;
        _attemptId = null;
        _commitError = r.message;
        _step = RegStep.photo;
      case CommitRecovery.retry:
      case CommitRecovery.none:
        _commitError = r.message;
        _recovery = r.recovery;
        _step = RegStep.confirm;
    }
    notifyListeners();
  }

  static (AttemptProblem, AttemptArea?) _locationProblem(LocationCheck c) => switch (c.failure!) {
        LocationFailure.outside => (AttemptProblem.outsideArea, AttemptArea.outside),
        LocationFailure.denied || LocationFailure.blocked => (AttemptProblem.locationDenied, AttemptArea.unavailable),
        LocationFailure.serviceOff || LocationFailure.unavailable => (AttemptProblem.locationOff, AttemptArea.unavailable),
        LocationFailure.imprecise => (AttemptProblem.locationImprecise, AttemptArea.unavailable),
        LocationFailure.noArea => (AttemptProblem.noArea, AttemptArea.unavailable),
        LocationFailure.network => (c.offline ? AttemptProblem.offline : AttemptProblem.server, null),
        LocationFailure.expired => (AttemptProblem.expired, null),
        LocationFailure.noLink || LocationFailure.companyInactive || LocationFailure.sessionExpired => (AttemptProblem.other, null),
      };

  static AttemptProblem _selfieProblem(SelfieProblem p) => switch (p) {
        SelfieProblem.cameraDenied || SelfieProblem.noCamera || SelfieProblem.unavailable => AttemptProblem.cameraDenied,
        SelfieProblem.noFace || SelfieProblem.manyFaces => AttemptProblem.noFace,
        _ => AttemptProblem.other,
      };
}
