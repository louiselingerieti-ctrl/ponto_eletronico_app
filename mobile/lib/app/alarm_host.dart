import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter/material.dart' show MaterialPageRoute;

import '../features/punch/alarm_page.dart';
import '../features/punch/punch_controller.dart';
import '../features/punch/stay_page.dart';

/// De quanto em quanto tempo o app, na frente, confere se um alarme toca.
const alarmForegroundCheck = Duration(seconds: 5);

/// Liga a TELA do alarme ao SOM, na raiz do app (acima do login e da conta):
///  - o alarme abriu o app: a tela abre na hora, sem esperar a conta carregar;
///  - abrir ou voltar ao app com o alarme tocando: a tela aparece;
///  - app na frente quando o alarme toca: confere a cada [alarmForegroundCheck].
/// Uma tela só por vez.
class AlarmHost extends StatefulWidget {
  const AlarmHost({
    super.key,
    required this.punch,
    required this.navigator,
    required this.child,
  });
  final PunchController? punch;
  final GlobalKey<NavigatorState> navigator;
  final Widget child;

  @override
  State<AlarmHost> createState() => _AlarmHostState();
}

class _AlarmHostState extends State<AlarmHost> with WidgetsBindingObserver {
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.punch?.addListener(_showIfAsked);
    _startPolling();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showIfAsked();
      widget.punch?.checkRinging();
    });
  }

  @override
  void didUpdateWidget(AlarmHost old) {
    super.didUpdateWidget(old);
    if (!identical(old.punch, widget.punch)) {
      old.punch?.removeListener(_showIfAsked);
      widget.punch?.addListener(_showIfAsked);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.punch?.removeListener(_showIfAsked);
    _poll?.cancel();
    super.dispose();
  }

  void _startPolling() {
    _poll?.cancel();
    if (widget.punch == null) return;
    _poll = Timer.periodic(
      alarmForegroundCheck,
      (_) => widget.punch?.checkRinging(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.punch?.checkRinging();
      _startPolling();
    } else if (state == AppLifecycleState.paused) {
      _poll?.cancel();
    }
  }

  Future<void> _showIfAsked() async {
    final p = widget.punch;
    if (p == null || p.alarmOnScreen) return;
    final nav = widget.navigator.currentState;
    if (nav == null) return; // o alarme fica guardado até o primeiro quadro
    final alarm = p.takeAlarm();
    if (alarm == null) return _showStay(p, nav);
    p.alarmOnScreen = true;
    try {
      await nav.push(
        MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => AlarmPage(controller: p, alarm: alarm),
        ),
      );
    } finally {
      p.alarmScreenClosed(alarm);
    }
    // "Vou ficar até mais tarde": a escolha abre depois que o alarme fecha.
    if (mounted) _showStay(p, nav);
  }

  void _showStay(PunchController p, NavigatorState nav) {
    final alarm = p.takeStay();
    if (alarm == null) return;
    unawaited(nav.push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => StayPage(controller: p, alarm: alarm))));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
