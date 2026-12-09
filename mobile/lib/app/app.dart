import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../features/session/change_password_page.dart';
import '../features/session/choose_access_page.dart';
import '../features/session/login_page.dart';
import '../features/session/suspended_page.dart';
import '../features/update/update_controller.dart';
import '../features/update/update_gate.dart';
import '../shared/theme/tokens.dart';
import 'app_services.dart';
import 'shell.dart';

class CasaFuturoApp extends StatelessWidget {
  const CasaFuturoApp({super.key, required this.services, this.themeMode = ThemeMode.system, this.updates});
  final AppServices services;
  final ThemeMode themeMode;

  /// Atualização do app (só no Android com o instalador); null = não confere.
  final UpdateController? updates;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      services: services,
      child: MaterialApp(
        title: 'Ponto Casa do Futuro',
        debugShowCheckedModeBanner: false,
        theme: cdfTheme(Brightness.light),
        darkTheme: cdfTheme(Brightness.dark),
        themeMode: themeMode,
        locale: const Locale('pt', 'BR'),
        supportedLocales: const [Locale('pt', 'BR')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // Atualização obrigatória bloqueia TUDO (inclusive o login).
        builder: (context, child) => UpdateGate(controller: updates, child: child ?? const SizedBox.shrink()),
        home: const _Root(),
      ),
    );
  }
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    if (s.restoring) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (s.suspended) return const SuspendedPage();
    if (s.needsPasswordChange) return const ChangePasswordPage();
    if (s.pendingChoices.isNotEmpty) return const ChooseAccessPage();
    // A chave muda a cada saída: nada da conta anterior sobrevive no shell.
    return s.signedIn ? AppShell(key: ValueKey(s.generation)) : const LoginPage();
  }
}
