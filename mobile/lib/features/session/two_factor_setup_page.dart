import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'session_models.dart';

/// Ligar a verificação em duas etapas pelo celular: senha → chave no app
/// autenticador → código de 6 dígitos → códigos de reserva (mostrados uma
/// única vez). Desligar continua só no portal.
class TwoFactorSetupPage extends StatefulWidget {
  const TwoFactorSetupPage({super.key});

  /// Abre por cima do menu: trocar de área no meio perderia os códigos.
  static Future<void> open(BuildContext context) =>
      Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => const TwoFactorSetupPage()));

  @override
  State<TwoFactorSetupPage> createState() => _TwoFactorSetupPageState();
}

enum _Step { password, code, backup }

class _TwoFactorSetupPageState extends State<TwoFactorSetupPage> {
  _Step _step = _Step.password;
  final _password = TextEditingController();
  final _code = TextEditingController();
  TwoFactorSetup? _setup;
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(TwoFactorGateway g) action) async {
    final g = AppScope.of(context).twoFactorSetup;
    if (_busy || g == null) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      await action(g);
    } on AuthException catch (e) {
      if (mounted) setState(() => _problem = e.failure.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _start() async {
    if (_password.text.isEmpty) return setState(() => _problem = 'Digite a sua senha.');
    await _run((g) async {
      final setup = await g.enableTwoFactor(_password.text);
      _password.clear();
      if (mounted) {
        setState(() {
          _setup = setup;
          _step = _Step.code;
        });
      }
    });
  }

  Future<void> _confirm() async {
    if (!RegExp(r'^\d{6}$').hasMatch(_code.text)) {
      return setState(() => _problem = 'Digite os 6 números que aparecem no app autenticador.');
    }
    await _run((g) async {
      await g.confirmTwoFactor(_code.text);
      if (mounted) setState(() => _step = _Step.backup);
    });
    if (mounted && _step == _Step.code) _code.clear();
  }

  Future<void> _openAuthenticator() async {
    final open = AppScope.of(context).openAuthenticator;
    final ok = open != null && await open(_setup!.totpUri);
    if (!ok && mounted) {
      setState(() => _problem = 'Não encontramos um app autenticador neste celular. Instale o Google Authenticator pela loja de apps e tente de novo.');
    }
  }

  Future<void> _copy(String text, String done) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(done)));
    }
  }

  /// Só depois dos códigos guardados a conta é atualizada (a Gestão abre).
  void _finish() {
    final s = AppScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Verificação em duas etapas ligada.')));
    unawaited(s.refresh());
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Nos códigos de reserva, sair é só pelo botão: eles não voltam.
      canPop: _step != _Step.backup && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step == _Step.backup) {
          setState(() => _problem = 'Guarde os códigos e toque em “Já guardei os códigos”.');
        }
      },
      child: Scaffold(
        backgroundColor: context.cdf.bg,
        body: SafeArea(
          child: PageBody(
            // Cada passo começa do topo.
            key: ValueKey(_step),
            children: switch (_step) {
              _Step.password => _passwordStep(context),
              _Step.code => _codeStep(context),
              _Step.backup => _backupStep(context),
            },
          ),
        ),
      ),
    );
  }

  Widget _notice() => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Semantics(
      liveRegion: true,
      child: StatusBadge(_problem!, tone: BadgeTone.pending, icon: Lucide.circleAlert),
    ),
  );

  List<Widget> _passwordStep(BuildContext context) => [
    const PageIntro('Verificação em duas etapas', 'Passo 1 de 3: confirme a sua senha'),
    const BodyText('Depois de ligar, ao entrar com a senha o sistema também pede um código de 6 números do app autenticador.'),
    const SizedBox(height: 12),
    if (_problem != null) _notice(),
    const FieldLabel('Senha'),
    TextField(
      key: const ValueKey('setup-password'),
      controller: _password,
      obscureText: true,
      enabled: !_busy,
      autofillHints: const [AutofillHints.password],
      style: cdfText(16, color: context.cdf.ink),
      decoration: cdfInput(context),
      onSubmitted: (_) => _start(),
    ),
    PrimaryButton(_busy ? 'Conferindo…' : 'Continuar', onPressed: _busy ? null : _start),
    SecondaryButton('Agora não', top: 12, onPressed: _busy ? null : () => Navigator.of(context).maybePop()),
  ];

  List<Widget> _codeStep(BuildContext context) {
    final c = context.cdf;
    final secret = _setup!.secret;
    final grouped = RegExp('.{1,4}').allMatches(secret).map((m) => m.group(0)).join(' ');
    return [
      const PageIntro('Verificação em duas etapas', 'Passo 2 de 3: ligue ao app autenticador'),
      if (_problem != null) _notice(),
      Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const H2('Neste celular'),
            const Muted('Abre o app autenticador já com a conta Ponto. Confirme lá e volte para cá.', top: 4),
            PrimaryButton('Abrir no app autenticador', top: 12, onPressed: _busy ? null : _openAuthenticator),
            const Divider1(),
            const H2('Ou digite a chave no app'),
            const SizedBox(height: 6),
            Text(grouped, style: cdfText(15, weight: 700, color: c.ink, height: 1.5)),
            SecondaryButton('Copiar a chave', top: 10, onPressed: () => _copy(secret, 'Chave copiada. Cole no app autenticador.')),
          ],
        ),
      ),
      const FieldLabel('Código de 6 números que aparece no app'),
      TextField(
        key: const ValueKey('setup-code'),
        controller: _code,
        enabled: !_busy,
        keyboardType: TextInputType.number,
        autofillHints: const [AutofillHints.oneTimeCode],
        inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
        textAlign: TextAlign.center,
        style: cdfText(20, weight: 700, color: c.ink, spacing: 8),
        decoration: cdfInput(context),
        onSubmitted: (_) => _confirm(),
      ),
      PrimaryButton(_busy ? 'Conferindo…' : 'Ligar a verificação', onPressed: _busy ? null : _confirm),
      SecondaryButton('Cancelar', top: 12, onPressed: _busy ? null : () => Navigator.of(context).maybePop()),
    ];
  }

  List<Widget> _backupStep(BuildContext context) {
    final codes = _setup!.backupCodes;
    return [
      const PageIntro('Guarde os códigos de reserva', 'Passo 3 de 3: a verificação já está ligada'),
      const BodyText(
        'Se você perder o celular, cada um destes códigos serve para entrar uma vez. Eles não aparecem de novo: guarde em um lugar seguro, fora deste celular.',
      ),
      const SizedBox(height: 12),
      if (_problem != null) _notice(),
      Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final code in codes) Text(code, style: cdfText(16, weight: 700, color: context.cdf.ink, height: 1.7)),
            SecondaryButton('Copiar os códigos', top: 12, onPressed: () => _copy(codes.join('\n'), 'Códigos copiados.')),
          ],
        ),
      ),
      PrimaryButton('Já guardei os códigos', top: 0, onPressed: _finish),
    ];
  }
}
