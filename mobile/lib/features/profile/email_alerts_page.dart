import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../records/records_models.dart';
import 'email_alerts.dart';

/// Alertas por e-mail (igual à página do portal): o que a pessoa escolhe
/// receber na empresa do vínculo ativo. As chaves mexem num rascunho;
/// "Salvar avisos" grava só o que mudou, "Desfazer" volta ao que veio do
/// servidor. Se salvar falhar, nada se perde e nada muda no servidor.
class EmailAlertsPage extends StatefulWidget {
  const EmailAlertsPage({super.key});

  @override
  State<EmailAlertsPage> createState() => _EmailAlertsPageState();
}

class _EmailAlertsPageState extends State<EmailAlertsPage> {
  List<EmailAlert>? _items;
  RecordsFailure? _loadError;
  bool _loading = true;
  bool _saving = false;
  Map<String, bool> _draft = {};
  String? _problem;
  String? _notice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final items = await AppScope.of(context).callRecords((g, t) => g.emailAlerts(t));
      if (mounted) setState(() => _items = items);
    } on RecordsException catch (e) {
      if (mounted) setState(() => _loadError = e.failure);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Só os escolhíveis que o rascunho mudou (obrigatórios nunca vão).
  Map<String, bool> get _changes => {
        for (final a in _items ?? const <EmailAlert>[])
          if (emailAlertChoosable(a) && _draft.containsKey(a.kind) && _draft[a.kind] != a.enabled) a.kind: _draft[a.kind]!,
      };

  void _set(EmailAlert a, bool value) {
    setState(() {
      _notice = null;
      final next = {..._draft};
      if (value == a.enabled) {
        next.remove(a.kind);
      } else {
        next[a.kind] = value;
      }
      _draft = next;
    });
  }

  Future<void> _save() async {
    final changes = _changes;
    if (_saving || changes.isEmpty) return;
    setState(() {
      _saving = true;
      _problem = null;
      _notice = null;
    });
    try {
      final saved = await AppScope.of(context).callRecords((g, t) => g.updateEmailAlerts(t, changes));
      if (mounted) {
        setState(() {
          _items = saved;
          _draft = {};
          _notice = 'Avisos salvos.';
        });
      }
    } on RecordsException catch (e) {
      if (mounted) setState(() => _problem = _saveProblem(e.failure));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static String _saveProblem(RecordsFailure f) => switch (f) {
        RecordsFailure.alertMandatory || RecordsFailure.network || RecordsFailure.sessionExpired => f.message,
        _ => 'Não foi possível salvar agora. Nada foi alterado.',
      };

  void _undo() => setState(() {
        _draft = {};
        _notice = null;
        _problem = null;
      });

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final email = AppScope.of(context).email ?? '';
    final hasEmail = RegExp(r'\S+@\S+').hasMatch(email);
    final items = _items;
    final loadError = _loadError;
    final problem = _problem;
    final notice = _notice;
    final changed = _changes.isNotEmpty;
    return Scaffold(
      body: PageBody(children: [
        const PageIntro('Alertas por e-mail', 'Escolha o que você quer receber por e-mail.'),
        const H2('Quero receber por e-mail'),
        const Muted('O e-mail só avisa; o comprovante oficial e os seus registros continuam no portal.', top: 4),
        if (hasEmail)
          Muted('Os avisos vão para $email.', top: 4)
        else
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: StatusBadge(
                'Você não recebe avisos porque não há e-mail no seu cadastro. Peça ao RH para incluir o seu e-mail.',
                tone: BadgeTone.pending,
                icon: Lucide.circleAlert),
          ),
        const SizedBox(height: 16),
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Semantics(liveRegion: true, child: StatusBadge(problem, tone: BadgeTone.pending, icon: Lucide.circleAlert)),
          ),
        if (notice != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Semantics(liveRegion: true, child: StatusBadge(notice, tone: BadgeTone.ok, icon: Lucide.circleCheck)),
          ),
        if (_loading)
          const Note('Buscando os seus avisos.')
        else if (loadError != null) ...[
          StatusBadge(loadError.message, tone: BadgeTone.pending, icon: Lucide.circleAlert),
          SecondaryButton('Tentar de novo', onPressed: _load),
        ] else if (items != null) ...[
          for (final g in groupEmailAlerts(items)) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: Semantics(
                header: true,
                child: Text(g.title.toUpperCase(), style: cdfText(12, weight: 700, color: c.sub, spacing: .6)),
              ),
            ),
            Surface(
              margin: const EdgeInsets.only(bottom: 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (i, a) in g.items.indexed) ...[
                  if (i > 0) Divider(color: c.line, height: 20),
                  _AlertRow(
                    alert: a,
                    value: _draft[a.kind] ?? a.enabled,
                    onChanged: _saving ? null : (v) => _set(a, v),
                  ),
                ],
              ]),
            ),
          ],
          if (changed) SecondaryButton('Desfazer', top: 4, onPressed: _saving ? null : _undo),
          PrimaryButton(_saving ? 'Salvando…' : 'Salvar avisos', top: changed ? 12 : 4, onPressed: changed && !_saving ? _save : null),
        ],
        TextAction('Voltar', onPressed: () => Navigator.of(context).maybePop()),
      ]),
    );
  }
}

class _AlertRow extends StatelessWidget {
  const _AlertRow({required this.alert, required this.value, required this.onChanged});
  final EmailAlert alert;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final hint = emailAlertHint(alert.kind);
    return MergeSemantics(
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(alert.label, style: cdfText(14, weight: 650, color: c.ink)),
              if (hint != null) ...[
                const SizedBox(height: 3),
                Text(hint, style: cdfText(12, color: c.sub, height: 1.4)),
              ],
            ]),
          ),
        ),
        const SizedBox(width: 12),
        Switch(key: ValueKey('alert-${alert.kind}'), value: value, onChanged: onChanged),
      ]),
    );
  }
}
