import 'dart:async';
import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../app/local_preferences.dart';
import 'attempt_models.dart';

/// De quem é a tentativa: a fila é de UMA conta em UMA organização.
typedef AttemptOwner = ({String accountId, String tenantId});

/// Anota até onde a pessoa chegou ao bater o ponto, para o caso de ela não
/// terminar. Nunca atrasa nem impede o ponto: grava no aparelho e envia por
/// fora, e nenhum erro sai daqui. A fila nunca sai pela sessão de outra pessoa.
class AttemptTrail {
  AttemptTrail({required this.gateway, required LocalPreferences preferences, required this.owner, required this.linkId, DateTime Function()? now, String Function()? newId})
      : _prefs = preferences,
        _now = now ?? DateTime.now,
        _newId = newId ?? const Uuid().v4;

  final AttemptGateway gateway;
  final LocalPreferences _prefs;
  final AttemptOwner? Function() owner;

  /// O vínculo escolhido, quando já se sabe.
  final String? Function() linkId;
  final DateTime Function() _now;
  final String Function() _newId;

  static const _maxKept = 20;
  static const _maxAge = Duration(days: 7);

  /// Parada há mais que isto (o mesmo prazo do servidor), voltar é começar outra.
  static const _idle = Duration(minutes: 10);

  static String _keyOf(AttemptOwner o) => 'cdf.attempts.${o.accountId}.${o.tenantId}';

  AttemptDraft? _current;
  AttemptOwner? _currentOwner;

  /// Tentativas que o aparelho não aceitou guardar: ainda saem com o app aberto.
  final _unsaved = <String, (AttemptOwner, String)>{};

  /// Começou a bater. Repetir ("Tentar novamente") continua a mesma tentativa.
  void begin() {
    final o = owner();
    if (o == null) return;
    final c = _current;
    if (c == null || _currentOwner != o || _now().difference(c.lastAt) >= _idle) {
      _current = AttemptDraft(clientAttemptId: _newId(), employmentLinkId: linkId(), openedAt: _now().toUtc());
      _currentOwner = o;
    }
    _update((_, _) {});
  }

  /// Passou de uma etapa: o que impedia antes foi resolvido.
  void mark(AttemptStep step, {AttemptArea? area, String? linkId}) => _update((d, at) {
        // Localizar de novo renova a hora: é ela que diz até quando a foto vale
        // (o servidor guarda a primeira).
        if (step == AttemptStep.located) {
          d.steps[step] = at;
        } else {
          d.steps.putIfAbsent(step, () => at);
        }
        d.problem = null;
        d.area = area ?? d.area;
        d.employmentLinkId = linkId ?? d.employmentLinkId;
      });

  void problem(AttemptProblem p, {AttemptArea? area}) => _update((d, _) {
        d.problem = p;
        d.area = area ?? d.area;
      }, touch: p != AttemptProblem.expired);

  /// Desistiu na tela, de propósito.
  void cancel() => _update((d, at) => d.cancelledAt = at);

  /// A próxima vez é outra tentativa.
  void end() {
    _current = null;
    _currentOwner = null;
  }

  /// [touch] false: não conta como mexer no ponto (a hora em que parou fica).
  void _update(void Function(AttemptDraft d, DateTime at) change, {bool touch = true}) {
    final d = _current, o = _currentOwner;
    if (d == null || o == null) return;
    final now = _now().toUtc();
    final at = touch && now.isAfter(d.lastAt) ? now : d.lastAt;
    change(d, at);
    d.lastAt = at;
    final id = d.clientAttemptId, json = jsonEncode(d.toJson());
    unawaited(_store(() async {
      try {
        await _write(o, {...await _read(o)}..remove(id)..[id] = json);
        _unsaved.remove(id);
      } catch (_) {
        _unsaved[id] = (o, json);
      }
    }));
    unawaited(flush());
  }

  // ------------------------------------------------------------ no aparelho

  Future<void> _queue = Future.value();

  /// Lê e grava um de cada vez: um envio que termina não apaga a etapa nova.
  Future<T> _store<T>(Future<T> Function() work) {
    final r = _queue.then((_) => work());
    _queue = r.then<void>((_) {}, onError: (_) {});
    return r;
  }

  /// id → tentativa em JSON, da mais antiga para a mais nova.
  Future<Map<String, String>> _read(AttemptOwner o) async {
    final raw = await _prefs.read(_keyOf(o));
    if (raw == null) return {};
    try {
      final list = jsonDecode(raw);
      return {
        for (final d in (list as List).map(AttemptDraft.parse).nonNulls)
          if (_now().difference(d.openedAt) < _maxAge) d.clientAttemptId: jsonEncode(d.toJson()),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _write(AttemptOwner o, Map<String, String> items) =>
      _prefs.write(_keyOf(o), items.isEmpty ? null : '[${items.values.skip(items.length > _maxKept ? items.length - _maxKept : 0).join(',')}]');

  // ----------------------------------------------------------------- envio

  Future<void>? _sending;
  bool _again = false;

  /// Envia o que estiver guardado da conta atual. Nunca lança.
  Future<void> flush() {
    if (_sending case final s?) {
      _again = true;
      return s;
    }
    return _sending = () async {
      do {
        _again = false;
        try {
          await _sendAll();
        } catch (_) {
          // fica guardado: tenta de novo na próxima
        }
      } while (_again);
      _sending = null;
    }();
  }

  /// Termina quando não há mais nada a gravar nem a enviar.
  Future<void> get settled async {
    await _queue;
    await _sending;
  }

  Future<void> _sendAll() async {
    final o = owner();
    if (o == null) return;
    final batch = await _store(() async {
      Map<String, String> kept;
      try {
        kept = await _read(o);
      } catch (_) {
        kept = {};
      }
      return {
        ...kept,
        for (final MapEntry(:key, :value) in _unsaved.entries)
          if (value.$1 == o) key: value.$2,
      };
    });
    // A pessoa saiu ou trocou de conta enquanto o aparelho lia.
    if (batch.isEmpty || owner() != o) return;
    final ids = batch.keys.skip(batch.length > _maxKept ? batch.length - _maxKept : 0).toList();
    try {
      await gateway.send(o.tenantId, [for (final id in ids) AttemptDraft.parse(jsonDecode(batch[id]!))!], _now().toUtc());
    } on AttemptException catch (e) {
      if (e.retry) return;
    }
    // Só sai da fila o que não mudou durante o envio.
    await _store(() async {
      _unsaved.removeWhere((id, v) => v.$2 == batch[id]);
      final kept = await _read(o);
      await _write(o, {...kept}..removeWhere((id, json) => ids.contains(id) && json == batch[id]));
    });
  }
}
