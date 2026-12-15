import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/layout/cdf_layout.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../../shared/widgets/person_avatar.dart';
import '../more/menu_widgets.dart';
import 'device_login.dart';
import 'session_models.dart';

/// Login de quem ativou a digital neste celular.
class DeviceLoginView extends StatelessWidget {
  const DeviceLoginView({
    super.key,
    required this.saved,
    required this.busy,
    required this.failure,
    required this.onDigital,
    required this.onPassword,
    required this.onOtherAccount,
  });
  final DeviceLogin saved;
  final bool busy;
  final AuthFailure? failure;
  final VoidCallback onDigital, onPassword, onOtherAccount;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final f = failure;
    return PageBody(children: [
      Padding(
        padding: EdgeInsets.only(top: CdfLayout.of(context).loginTop),
        child: const PageIntro('Seu dia.\nSeu espaço.', 'Acompanhe sua presença na Casa do Futuro.', big: true),
      ),
      Surface(
        margin: EdgeInsets.zero,
        child: Row(children: [
          ExcludeSemantics(child: PersonAvatar(initials: saved.initials, size: 52)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(saved.name, style: cdfText(17, weight: 650, color: c.ink)),
              const SizedBox(height: 2),
              Text(saved.email, style: cdfText(13, color: c.sub)),
            ]),
          ),
        ]),
      ),
      if (f != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Semantics(liveRegion: true, child: StatusBadge(f.message, tone: BadgeTone.pending, icon: Lucide.circleAlert)),
        ),
      _DigitalButton(busy ? 'Entrando…' : 'Entrar com a digital', onPressed: busy ? null : onDigital),
      SecondaryButton('Entrar com a senha', top: 12, onPressed: busy ? null : onPassword),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: TextButton(
          onPressed: busy ? null : onOtherAccount,
          style: TextButton.styleFrom(foregroundColor: c.ink, minimumSize: const Size.fromHeight(CdfSize.minTouch)),
          child: Text('Não é você? Trocar de conta',
              textAlign: TextAlign.center, style: cdfText(13, color: c.ink, decoration: TextDecoration.underline)),
        ),
      ),
    ]);
  }
}

/// Botão principal com o ícone da digital.
class _DigitalButton extends StatelessWidget {
  const _DigitalButton(this.label, {required this.onPressed});
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: SizedBox(
        width: double.infinity,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: c.orange,
            foregroundColor: c.onOrange,
            disabledBackgroundColor: c.orange.withValues(alpha: .5),
            disabledForegroundColor: c.onOrange.withValues(alpha: .5),
            minimumSize: const Size.fromHeight(CdfSize.minTouch),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(CdfSize.radiusButton)),
            textStyle: cdfText(14, weight: 700),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Lucide.fingerprint, size: 20),
            const SizedBox(width: 10),
            Flexible(child: Text(label, textAlign: TextAlign.center)),
          ]),
        ),
      ),
    );
  }
}

/// A digital deixou de valer neste celular: por que, acima dos campos.
class DigitalEndedNotice extends StatelessWidget {
  const DigitalEndedNotice(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: c.warnSoft, borderRadius: BorderRadius.circular(CdfSize.radiusButton)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Lucide.circleAlert, size: 20, color: c.warn),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: cdfText(14, weight: 500, color: c.warn, height: 1.45))),
        ]),
      ),
    );
  }
}

/// Convite para ativar, uma vez por conta, depois de entrar com a senha.
Future<void> showDeviceLoginInvite(BuildContext context) async {
  final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  final messenger = ScaffoldMessenger.of(context);
  final activated = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    backgroundColor: context.cdf.paper,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    sheetAnimationStyle: reduce
        ? AnimationStyle.noAnimation
        : const AnimationStyle(duration: Duration(milliseconds: 220), reverseDuration: Duration(milliseconds: 180)),
    builder: (_) => const _InviteSheet(),
  );
  if (activated == true) messenger.showSnackBar(const SnackBar(content: Text('Digital ativada neste celular.')));
}

class _InviteSheet extends StatefulWidget {
  const _InviteSheet();

  @override
  State<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<_InviteSheet> {
  bool _busy = false;
  String? _error;

  Future<void> _activate() async {
    final s = AppScope.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await s.activateDeviceLogin(({required bool wrong}) => _askPassword(context, wrong: wrong));
    if (!mounted) return;
    if (s.deviceLogin?.enabledFor(s.user) ?? false) return Navigator.of(context).pop(true);
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final error = _error;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(22, 0, 22, 18 + MediaQuery.paddingOf(context).bottom),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(color: c.orangeSoft, borderRadius: BorderRadius.circular(22)),
          child: Icon(Lucide.fingerprint, size: 40, color: c.orangeStrong),
        ),
        const SizedBox(height: 16),
        Semantics(
          header: true,
          child: Text('Entrar com a digital neste celular?', style: cdfText(22, weight: 650, color: c.ink, height: 1.25, spacing: -.3)),
        ),
        const SizedBox(height: 8),
        Text('Da próxima vez, é só encostar o dedo, sem digitar a senha.', style: cdfText(15, color: c.sub, height: 1.45)),
        const SizedBox(height: 4),
        const _Point(Lucide.shieldCheck, 'A sua digital não sai do celular. O app não vê nem guarda.'),
        const _Point(Lucide.smartphone, 'Ative só se este celular for seu: qualquer digital cadastrada nele abre a sua conta.'),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Semantics(liveRegion: true, child: StatusBadge(error, tone: BadgeTone.pending, icon: Lucide.circleAlert)),
          ),
        PrimaryButton(_busy ? 'Ativando…' : 'Ativar a digital', top: 20, onPressed: _busy ? null : _activate),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(false),
            style: TextButton.styleFrom(
              foregroundColor: c.ink,
              minimumSize: const Size.fromHeight(CdfSize.minTouch),
              textStyle: cdfText(14, weight: 650),
            ),
            child: const Text('Agora não'),
          ),
        ),
      ]),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 20, color: c.success),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: cdfText(14, color: c.ink, height: 1.45))),
      ]),
    );
  }
}

/// Login antigo: ativar a digital pede a senha de novo.
Future<String?> _askPassword(BuildContext context, {required bool wrong}) async {
  if (!context.mounted) return null;
  return showDialog<String>(context: context, builder: (_) => _PasswordDialog(wrong: wrong));
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.wrong});
  final bool wrong;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _confirm() {
    if (_password.text.isNotEmpty) Navigator.of(context).pop(_password.text);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return AlertDialog(
      scrollable: true,
      title: Text('Confirme a sua senha', style: cdfText(18, weight: 650, color: c.ink)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Já faz um tempo que você entrou. Se você entra pelo Google, saia da conta, entre de novo e ative a digital.',
            style: cdfText(14, color: c.sub, height: 1.5)),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('device-login-password'),
          controller: _password,
          autofocus: true,
          obscureText: true,
          autofillHints: const [AutofillHints.password],
          style: cdfText(16, color: c.ink),
          decoration: cdfInput(context, hint: 'Sua senha').copyWith(errorText: widget.wrong ? 'Senha incorreta.' : null),
          onSubmitted: (_) => _confirm(),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancelar')),
        TextButton(onPressed: _confirm, child: const Text('Confirmar')),
      ],
    );
  }
}

/// Configurações → Conta e segurança: liga e desliga a digital neste celular.
class DeviceLoginRow extends StatefulWidget {
  const DeviceLoginRow({super.key});

  @override
  State<DeviceLoginRow> createState() => _DeviceLoginRowState();
}

class _DeviceLoginRowState extends State<DeviceLoginRow> {
  bool _busy = false;

  Future<void> _change(bool on) async {
    final s = AppScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    String? error;
    if (on) {
      // A pessoa pode ter acabado de cadastrar a digital no Android.
      await s.deviceLogin?.refreshStatus();
      if (!mounted) return;
      if (s.deviceLogin?.status == BiometricStatus.notEnrolled) {
        error = 'Cadastre uma digital nas configurações do Android e tente de novo.';
      } else {
        error = await s.activateDeviceLogin(({required bool wrong}) => _askPassword(context, wrong: wrong));
      }
    } else {
      await s.deviceLogin?.deactivate();
    }
    if (error != null) messenger.showSnackBar(SnackBar(content: Text(error)));
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final s = AppScope.of(context);
    final d = s.deviceLogin;
    final on = d?.enabledFor(s.user) ?? false;
    final text = on
        ? 'Ligada neste celular'
        : d?.status == BiometricStatus.notEnrolled
            ? 'Cadastre uma digital nas configurações do Android para usar'
            : 'Entre sem digitar a senha. Ative só se este celular for seu';
    return MergeSemantics(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(children: [
            const MenuIcon(Lucide.fingerprint),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Entrar com a digital', style: cdfText(15, weight: 700, color: c.ink)),
                const SizedBox(height: 2),
                Text(text, style: cdfText(12, color: c.sub, height: 1.35)),
              ]),
            ),
            const SizedBox(width: 12),
            Switch(key: const ValueKey('device-login-switch'), value: on, onChanged: _busy ? null : _change),
          ]),
        ),
      ),
    );
  }
}
