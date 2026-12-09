import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'records_models.dart';

/// "000000012" (igual ao portal).
String nsrText(int nsr) => nsr.toString().padLeft(9, '0');

/// "123.456.789-09"
String formatCpf(String cpf) => cpf.length == 11
    ? '${cpf.substring(0, 3)}.${cpf.substring(3, 6)}.${cpf.substring(6, 9)}-${cpf.substring(9)}'
    : cpf;

/// "11.222.333/0001-81"
String formatCnpj(String cnpj) => cnpj.length == 14
    ? '${cnpj.substring(0, 2)}.${cnpj.substring(2, 5)}.${cnpj.substring(5, 8)}/${cnpj.substring(8, 12)}-${cnpj.substring(12)}'
    : cnpj;

const receiptNote = 'Comprovante emitido pelo sistema de ponto (REP-P), ainda sem assinatura digital.';

/// As linhas do comprovante, na ordem do portal (receipt.ts).
List<(String, String, bool)> receiptFields(PunchReceipt r) => [
      ('Empregador', r.employerName, false),
      ('CNPJ', r.employerCnpj == null ? 'CNPJ não cadastrado' : formatCnpj(r.employerCnpj!), false),
      ('Local de prestação do serviço', r.place, false),
      ('Trabalhador', r.employeeName, false),
      ('CPF', formatCpf(r.employeeCpf), false),
      ('Data e hora da marcação', r.markedAtLocal, false),
      ('Tipo', r.kind.label, false),
      ('Registrado por', r.fromTerminal ? 'Tablet (terminal de ponto)' : 'Aplicativo do colaborador', false),
      ('NSR', nsrText(r.nsr), true),
      ('Código hash (SHA-256)', r.hash, true),
    ];

/// Comprovante de Registro de Ponto do Trabalhador de UMA batida
/// (GET /v1/me/punches/{id}/receipt). O servidor monta os dados.
class ReceiptPage extends StatefulWidget {
  const ReceiptPage({super.key, required this.punchId});
  final String punchId;

  @override
  State<ReceiptPage> createState() => _ReceiptPageState();
}

class _ReceiptPageState extends State<ReceiptPage> {
  PunchReceipt? _receipt;
  RecordsFailure? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await AppScope.of(context).callRecords((g, t) => g.receipt(t, widget.punchId));
      if (mounted) setState(() => _receipt = r);
    } on RecordsException catch (e) {
      if (mounted) setState(() => _error = e.failure);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _copy(PunchReceipt r) async {
    final text = [r.title, for (final (label, value, _) in receiptFields(r)) '$label: $value', receiptNote].join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Comprovante copiado. Cole onde quiser guardar ou enviar.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final r = _receipt;
    final error = _error;
    return Scaffold(
      body: PageBody(children: [
        const PageIntro('Comprovante de Registro de Ponto do Trabalhador', receiptNote),
        if (_loading)
          const Note('Buscando o comprovante.')
        else if (error != null) ...[
          StatusBadge(error.message, tone: BadgeTone.pending, icon: Lucide.circleAlert),
          SecondaryButton('Tentar de novo', onPressed: _load),
        ] else if (r != null) ...[
          Surface(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (i, (label, value, mono)) in receiptFields(r).indexed) ...[
                if (i > 0) const SizedBox(height: 12),
                Text(label.toUpperCase(), style: cdfText(11, weight: 700, color: c.sub, spacing: .6)),
                const SizedBox(height: 2),
                SelectableText(value,
                    style: mono
                        ? TextStyle(fontFamily: 'monospace', fontSize: 14, color: c.ink, height: 1.4)
                        : cdfText(14, color: c.ink, height: 1.4)),
              ],
            ]),
          ),
          SecondaryButton('Copiar comprovante', top: 0, onPressed: () => _copy(r)),
        ],
        TextAction('Voltar', onPressed: () => Navigator.of(context).maybePop()),
      ]),
    );
  }
}
