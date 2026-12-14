import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../app/shell.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/layout/cdf_layout.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'session_models.dart';

/// "Esqueci minha senha": o servidor manda um link (1 hora, uso único) que
/// abre a página de redefinir senha do PORTAL. O app não tem tela de
/// redefinir. A resposta é a mesma exista ou não a conta.
class ForgotPasswordPage extends StatefulWidget {
  const ForgotPasswordPage({super.key, this.email = '', this.backLabel = 'Voltar para entrar'});

  /// O que já foi digitado no login.
  final String email;

  /// Texto do botão de voltar (no Perfil: "Voltar ao perfil").
  final String backLabel;

  @override
  State<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends State<ForgotPasswordPage> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email.trim());
  bool _tried = false;
  bool _busy = false;
  bool _sent = false;
  AuthFailure? _failure;

  static const sentMessage = 'Se houver uma conta com este e-mail, enviamos um link para criar uma '
      'senha nova. Ele vale por 1 hora. Abra o link (no celular ou no computador), crie a senha '
      'e volte aqui para entrar.';

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  static String? _validateEmail(String? v) {
    final t = (v ?? '').trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(t)) return 'Informe um e-mail válido.';
    return null;
  }

  Future<void> _submit() async {
    setState(() => _tried = true);
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    final services = AppScope.of(context);
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await services.requestPasswordReset(_email.text);
      if (mounted) setState(() => _sent = true);
    } on AuthException catch (e) {
      if (mounted) setState(() => _failure = e.failure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _back() => Navigator.of(context).maybePop();

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final l = CdfLayout.of(context);
    final failure = _failure;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          const BrandHeader(),
          Expanded(
            child: Form(
              key: _form,
              autovalidateMode: _tried ? AutovalidateMode.onUserInteraction : AutovalidateMode.disabled,
              child: PageBody(children: [
                Padding(
                  padding: EdgeInsets.only(top: l.loginTop / 2),
                  child: PageIntro(
                    'Recuperar seu acesso',
                    _sent
                        ? 'Confira sua caixa de entrada (e o spam).'
                        : 'Informe o e-mail da sua conta. Vamos enviar um link para você criar uma senha nova.',
                  ),
                ),
                if (_sent) ...[
                  Semantics(
                    liveRegion: true,
                    child: StatusBadge(sentMessage, tone: BadgeTone.ok, icon: Lucide.circleCheck),
                  ),
                  PrimaryButton(widget.backLabel, top: l.formButtonTop, onPressed: _back),
                ] else ...[
                  const FieldLabel('E-mail'),
                  TextFormField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.username],
                    textInputAction: TextInputAction.send,
                    style: cdfText(16, color: c.ink),
                    decoration: cdfInput(context, hint: 'voce@empresa.com.br'),
                    validator: _validateEmail,
                    enabled: !_busy,
                    onFieldSubmitted: (_) => _submit(),
                  ),
                  if (failure != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Semantics(
                        liveRegion: true,
                        child: StatusBadge(failure.message,
                            tone: BadgeTone.pending, icon: Lucide.circleAlert),
                      ),
                    ),
                  PrimaryButton(_busy ? 'Enviando…' : 'Enviar link',
                      top: l.formButtonTop, onPressed: _busy ? null : _submit),
                  TextAction(widget.backLabel, onPressed: _busy ? null : _back),
                ],
                const Note('Seu acesso é pessoal. Ninguém da equipe vai pedir sua senha.'),
              ]),
            ),
          ),
        ]),
      ),
      bottomNavigationBar: const DemoFooter(),
    );
  }
}
