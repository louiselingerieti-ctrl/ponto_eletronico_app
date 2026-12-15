import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/layout/cdf_layout.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'session_models.dart';

/// Segundo passo do login de conta com verificação em duas etapas: o código
/// de 6 dígitos do app autenticador ou um código de reserva. Mesmos textos do
/// portal (LoginPage.vue). Ligar é em Configurações
/// (TwoFactorSetupPage); desligar, só no portal.
class TwoFactorStep extends StatefulWidget {
  const TwoFactorStep({super.key, required this.mode});
  final TwoFactorMode mode;

  @override
  State<TwoFactorStep> createState() => _TwoFactorStepState();
}

class _TwoFactorStepState extends State<TwoFactorStep> {
  final _code = TextEditingController();

  bool get _totp => widget.mode == TwoFactorMode.totp;
  bool get _complete => _totp ? RegExp(r'^\d{6}$').hasMatch(_code.text.trim()) : _code.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    _code.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_complete) return;
    final s = AppScope.of(context);
    final ok = await s.verifyTwoFactor(_code.text);
    if (!ok && mounted) _code.clear();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final busy = s.authenticating;
    final failure = s.lastFailure;
    final c = context.cdf;
    final checked = s.twoFactorViaGoogle ? 'Conta Google conferida.' : 'Senha conferida.';
    return PageBody(children: [
      Padding(
        padding: EdgeInsets.only(top: CdfLayout.of(context).loginTop),
        child: PageIntro(
          _totp ? 'Digite o código do app' : 'Use um código de reserva',
          _totp
              ? '$checked Abra o app autenticador (ex.: Google Authenticator) e digite o código de 6 dígitos de Ponto.'
              : '$checked Digite um dos códigos de reserva que você guardou. Cada um funciona uma vez.',
        ),
      ),
      if (failure != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Semantics(
            liveRegion: true,
            child: StatusBadge(failure.message, tone: BadgeTone.pending, icon: Lucide.circleAlert),
          ),
        ),
      FieldLabel(_totp ? 'Código de 6 dígitos' : 'Código de reserva'),
      TextFormField(
        controller: _code,
        autofocus: true,
        enabled: !busy,
        keyboardType: _totp ? TextInputType.number : TextInputType.visiblePassword,
        autofillHints: _totp ? const [AutofillHints.oneTimeCode] : null,
        // Códigos de reserva diferenciam maiúsculas de minúsculas.
        textCapitalization: TextCapitalization.none,
        autocorrect: false,
        enableSuggestions: false,
        inputFormatters: _totp ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)] : null,
        textAlign: _totp ? TextAlign.center : TextAlign.start,
        style: cdfText(_totp ? 20 : 16, weight: _totp ? 700 : 400, color: c.ink, spacing: _totp ? 8 : null),
        decoration: cdfInput(context),
        onFieldSubmitted: (_) => _submit(),
      ),
      PrimaryButton(busy ? 'Conferindo…' : 'Entrar',
          top: CdfLayout.of(context).formButtonTop, onPressed: busy || !_complete ? null : _submit),
      TextAction(_totp ? 'Usar um código de reserva' : 'Usar o código do app',
            onPressed: busy ? null : () => s.useBackupCode(_totp)),
      TextAction('Voltar e entrar com outra conta', onPressed: busy ? null : s.cancelTwoFactor),
      const Note('Perdeu o celular e os códigos de reserva? Procure o RH para liberar o seu acesso.'),
    ]);
  }
}
