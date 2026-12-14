import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import '../features/session/change_password_page.dart';
import '../features/session/choose_access_page.dart';
import '../features/session/login_page.dart';
import '../features/session/suspended_page.dart';
import '../features/update/update_controller.dart';
import '../features/update/update_gate.dart';
import '../shared/theme/tokens.dart';
import 'alarm_host.dart';
import 'app_services.dart';
import 'shell.dart';

class CasaFuturoApp extends StatefulWidget {
  const CasaFuturoApp({
    super.key,
    required this.services,
    this.themeMode = ThemeMode.system,
    this.updates,
  });
  final AppServices services;
  final ThemeMode themeMode;

  /// Atualização do app (só no Android com o instalador); null = não confere.
  final UpdateController? updates;

  @override
  State<CasaFuturoApp> createState() => _CasaFuturoAppState();
}

class _CasaFuturoAppState extends State<CasaFuturoApp> {
  /// Navegador da raiz: a tela do alarme abre por cima de tudo (até do login).
  final _navigator = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    final services = widget.services;
    final themeMode = widget.themeMode;
    final updates = widget.updates;
    return AppScope(
      services: services,
      child: AlarmHost(
        punch: services.punch,
        navigator: _navigator,
        child: MaterialApp(
          navigatorKey: _navigator,
          title: 'Ponto Casa do Futuro',
          debugShowCheckedModeBanner: false,
          theme: cdfTheme(Brightness.light),
          darkTheme: cdfTheme(Brightness.dark),
          themeMode: themeMode,
          locale: const Locale('pt', 'BR'),
          supportedLocales: const [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          // Atualização obrigatória bloqueia TUDO (inclusive o login).
          builder: (context, child) => UpdateGate(
            controller: updates,
            child: child ?? const SizedBox.shrink(),
          ),
          home: const _Root(),
        ),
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
    return s.signedIn
        ? AppShell(key: ValueKey(s.generation))
        : const LoginPage();
  }
}
