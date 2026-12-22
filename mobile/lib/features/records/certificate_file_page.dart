import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'certificate_models.dart';
import 'records_models.dart';

/// O arquivo que a própria pessoa enviou. A foto abre aqui (com zoom); o PDF
/// abre pelo portal, porque o app não tem leitor de PDF nem grava o arquivo.
class CertificateFilePage extends StatefulWidget {
  const CertificateFilePage({super.key, required this.certificate});
  final Certificate certificate;

  @override
  State<CertificateFilePage> createState() => _CertificateFilePageState();
}

class _CertificateFilePageState extends State<CertificateFilePage> {
  CertificateFile? _file;
  RecordsFailure? _error;
  bool _portalFailed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final file = await AppScope.of(context).callRecords((g, t) => g.certificateFile(t, widget.certificate.id));
      if (mounted) setState(() => _file = file);
    } on RecordsException catch (e) {
      if (mounted) setState(() => _error = e.failure);
    }
  }

  Future<void> _openPortal() async {
    final opened = await AppScope.of(context).openPortal('/minhas-solicitacoes');
    if (mounted) setState(() => _portalFailed = !opened);
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    final error = _error;
    return Scaffold(
      body: PageBody(children: [
        PageIntro(widget.certificate.sentKindLabel, widget.certificate.sentPeriod),
        if (error != null) ...[
          StatusBadge(error.message, tone: BadgeTone.pending, icon: Lucide.circleAlert),
          SecondaryButton('Tentar de novo', onPressed: _load),
        ] else if (file == null)
          const Note('Abrindo o arquivo.')
        else if (file.isPdf) ...[
          const BodyText('Você enviou um PDF. Para ver o arquivo, abra Minhas solicitações no portal.'),
          SecondaryButton('Abrir o portal', onPressed: _openPortal),
          if (_portalFailed) Note('Não foi possível abrir o navegador. O endereço é ${AppScope.of(context).portalPage('/minhas-solicitacoes')}'),
        ] else
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: InteractiveViewer(
              maxScale: 5,
              child: Image.memory(file.bytes, fit: BoxFit.contain, semanticLabel: 'Documento que você enviou', errorBuilder: (_, _, _) => const Note('Não foi possível mostrar esta foto.')),
            ),
          ),
        SecondaryButton('Voltar', onPressed: () => Navigator.of(context).pop()),
      ]),
    );
  }
}
