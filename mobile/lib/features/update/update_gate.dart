import 'package:flutter/material.dart';

import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'update_controller.dart';
import 'update_models.dart';

/// Por cima de todo o app: atualização obrigatória → tela cheia que bloqueia
/// o uso; versão nova opcional → aviso dispensável no topo. Confere de novo
/// ao voltar ao primeiro plano.
class UpdateGate extends StatefulWidget {
  const UpdateGate({super.key, required this.controller, required this.child});
  final UpdateController? controller;
  final Widget child;

  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> {
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    if (c != null) _lifecycle = AppLifecycleListener(onResume: c.check);
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    if (c == null) return widget.child;
    return ListenableBuilder(
      listenable: c,
      builder: (context, child) {
        if (c.need == UpdateNeed.mandatory) return MandatoryUpdatePage(controller: c);
        if (!c.showOptional) return child!;
        return Column(children: [
          _OptionalUpdateBanner(controller: c),
          // O aviso já ocupa a faixa do sistema no topo.
          Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: child!)),
        ]);
      },
      child: widget.child,
    );
  }
}

/// Tela cheia: o app não pode ser usado nesta versão.
class MandatoryUpdatePage extends StatelessWidget {
  const MandatoryUpdatePage({super.key, required this.controller});
  final UpdateController controller;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final version = controller.manifest?.versionName;
    final error = controller.error;
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: PageBody(children: [
            const SizedBox(height: 24),
            Surface(
              child: Column(children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(color: c.orangeSoft, borderRadius: BorderRadius.circular(16)),
                  child: Icon(Lucide.cloudUpload, size: 28, color: c.ink),
                ),
                const SizedBox(height: 16),
                Text('Atualização obrigatória', textAlign: TextAlign.center, style: cdfText(24, weight: 800, color: c.ink)),
                const SizedBox(height: 8),
                Text(
                  'Esta versão do app não pode mais ser usada. Atualize${version == null ? '' : ' para a versão $version'} para continuar registrando o ponto.',
                  textAlign: TextAlign.center,
                  style: cdfText(15, color: c.sub, height: 1.5),
                ),
                const SizedBox(height: 12),
                Text('O Android vai perguntar se deseja instalar: toque em “Instalar”. Seus pontos continuam guardados no servidor.',
                    textAlign: TextAlign.center, style: cdfText(13, color: c.sub, height: 1.5)),
                if (error != null)
                  Semantics(
                    liveRegion: true,
                    child: Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(top: 16),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(10)),
                      child: Text(error, style: cdfText(13, color: c.danger, height: 1.5)),
                    ),
                  ),
                if (controller.busy)
                  const Padding(padding: EdgeInsets.only(top: 20), child: CircularProgressIndicator())
                else
                  PrimaryButton(error == null ? 'Atualizar agora' : 'Tentar de novo', onPressed: controller.update),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _OptionalUpdateBanner extends StatelessWidget {
  const _OptionalUpdateBanner({required this.controller});
  final UpdateController controller;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final version = controller.manifest?.versionName;
    final error = controller.error;
    return Material(
      color: c.orangeSoft,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Nova versão disponível${version == null ? '' : ' ($version)'}', style: cdfText(14, weight: 700, color: c.ink)),
                if (error != null) Text(error, style: cdfText(12, color: c.danger, height: 1.4)),
              ]),
            ),
            if (controller.busy)
              const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
            else
              TextButton(onPressed: controller.update, child: const Text('Atualizar')),
            // Sem tooltip: o aviso fica fora do Navigator (não há Overlay aqui).
            Semantics(
              button: true,
              label: 'Agora não',
              excludeSemantics: true,
              child: IconButton(key: const ValueKey('update-dismiss'), onPressed: controller.dismiss, icon: const Icon(Lucide.x, size: 18)),
            ),
          ]),
        ),
      ),
    );
  }
}
