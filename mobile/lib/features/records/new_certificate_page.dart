import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import 'certificate_kinds.dart';
import 'certificate_models.dart';
import 'history_model.dart' show addDays;
import 'records_models.dart';

/// O próprio colaborador envia o documento que justifica a ausência: o motivo,
/// a foto (ou o PDF) e o período. O RH confere e, ao aprovar, o servidor lança
/// o afastamento. Devolve true ao enviar.
class NewCertificatePage extends StatefulWidget {
  const NewCertificatePage({super.key, required this.employmentLinkId, required this.today, this.again});
  final String employmentLinkId;

  /// Hoje (AAAA-MM-DD), pelo servidor.
  final String today;

  /// Envio recusado que a pessoa vai refazer: o motivo e as datas já vêm preenchidos.
  final Certificate? again;

  @override
  State<NewCertificatePage> createState() => _NewCertificatePageState();
}

class _NewCertificatePageState extends State<NewCertificatePage> {
  late CertificateKind? _kind = widget.again?.kind;
  late String _startsOn = widget.again?.startsOn ?? widget.today;
  late String _endsOn = widget.again?.endsOn ?? widget.today;
  PickedCertificate? _file;
  final _note = TextEditingController();
  String? _kindError;
  String? _fileError;
  String? _periodError;
  String? _problem;
  bool _picking = false;
  bool _sending = false;

  bool get _busy => _picking || _sending;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _pick(Future<PickedCertificate?> Function(CertificatePicker p) choose) async {
    final picker = AppScope.of(context).certificatePicker;
    if (_busy || picker == null) return;
    setState(() {
      _picking = true;
      _fileError = null;
    });
    try {
      final file = await choose(picker);
      if (mounted && file != null) setState(() => _file = file);
    } on CertificatePickException catch (e) {
      if (mounted) setState(() => _fileError = e.problem.message);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  /// O calendário não abre se a data do envio refeito estiver fora do ano mostrado.
  DateTime _within(DateTime d, DateTime first, DateTime last) => d.isBefore(first) ? first : (d.isAfter(last) ? last : d);

  DateTime _date(String d) => DateTime(int.parse(d.substring(0, 4)), int.parse(d.substring(5, 7)), int.parse(d.substring(8, 10)));

  Future<void> _pickDay({required bool start}) async {
    final first = _date(addDays(widget.today, -365));
    final last = _date(addDays(widget.today, 365));
    final picked = await showDatePicker(
      context: context,
      initialDate: _within(_date(start ? _startsOn : _endsOn), first, last),
      firstDate: first,
      lastDate: last,
      helpText: start ? 'Primeiro dia da ausência' : 'Último dia da ausência',
    );
    if (picked == null || !mounted) return;
    String two(int v) => v.toString().padLeft(2, '0');
    final day = '${picked.year}-${two(picked.month)}-${two(picked.day)}';
    setState(() {
      _periodError = null;
      if (start) {
        _startsOn = day;
        // O último dia nunca fica antes do primeiro.
        if (_endsOn.compareTo(day) < 0) _endsOn = day;
      } else {
        _endsOn = day;
      }
    });
  }

  Future<void> _send() async {
    final kind = _kind;
    final file = _file;
    if (_busy) return;
    setState(() {
      _problem = null;
      _kindError = kind == null ? 'Escolha o motivo da ausência.' : null;
      _fileError = file == null ? 'Inclua a foto ou o PDF do documento.' : null;
      _periodError = _endsOn.compareTo(_startsOn) < 0 ? 'O último dia não pode ser antes do primeiro.' : null;
    });
    if (kind == null || file == null || _periodError != null) return;
    setState(() => _sending = true);
    final note = _note.text.trim();
    try {
      await AppScope.of(context).callRecords((g, t) => g.sendCertificate(t,
          employmentLinkId: widget.employmentLinkId, kind: kind, file: file, startsOn: _startsOn, endsOn: _endsOn, note: note.isEmpty ? null : note));
      if (mounted) Navigator.of(context).pop(true);
    } on RecordsException catch (e) {
      if (!mounted) return;
      setState(() {
        switch (e.failure) {
          case RecordsFailure.certificateFileTooLarge || RecordsFailure.certificateFileInvalid:
            _fileError = e.failure.message;
          case RecordsFailure.certificateOverlap || RecordsFailure.certificateLeaveOverlap || RecordsFailure.certificateOutsideEmployment || RecordsFailure.certificatePeriodTooLong:
            _periodError = e.failure.message;
          case RecordsFailure.network:
            _problem = 'Não foi possível enviar agora. Nada foi perdido: confira a internet e toque em Enviar de novo.';
          default:
            _problem = e.failure.message;
        }
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _error(String text) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Semantics(liveRegion: true, child: Text(text, style: cdfText(13, color: context.cdf.danger, height: 1.4))),
      );

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final file = _file;
    final problem = _problem;
    final days = certificateDays(_startsOn, _endsOn);
    final term = _kind?.termFor(_startsOn);
    final aboveTerm = days > (term?.days ?? days);
    return PopScope(
      canPop: !_sending,
      child: Scaffold(
        body: PageBody(children: [
          const PageIntro('Enviar documento', 'O RH confere e, se aprovar, os dias deixam de contar como falta.'),
          if (problem != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Semantics(liveRegion: true, child: StatusBadge(problem, tone: BadgeTone.pending, icon: Lucide.circleAlert)),
            ),
          const FieldLabel('Motivo da ausência'),
          DropdownButtonFormField<CertificateKind>(
            key: const ValueKey('certificate-kind'),
            initialValue: _kind,
            isExpanded: true,
            menuMaxHeight: 420,
            icon: Icon(Lucide.chevronDown, size: CdfSize.icon, color: c.ink),
            style: cdfText(16, color: c.ink),
            dropdownColor: c.paper,
            decoration: cdfInput(context),
            hint: Text('Escolha o motivo', style: cdfText(16, color: c.sub)),
            items: [
              for (final (i, kind) in CertificateKind.values.indexed) ...[
                // O nome do grupo entra na lista, mas não dá para escolher.
                if (i == 0 || CertificateKind.values[i - 1].group != kind.group)
                  DropdownMenuItem(enabled: false, child: Text(kind.group, style: cdfText(13, weight: 700, color: c.sub))),
                DropdownMenuItem(value: kind, child: Text(kind.label, overflow: TextOverflow.ellipsis)),
              ],
            ],
            onChanged: _sending
                ? null
                : (v) => setState(() {
                      _kind = v;
                      _kindError = null;
                    }),
          ),
          if (_kindError case final e?) _error(e),
          FieldLabel(_kind?.document ?? 'Documento'),
          if (file != null)
            Surface(
              child: Row(children: [
                if (file.isPdf)
                  Icon(Lucide.fileText, size: 36, color: c.sub)
                else
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.memory(file.bytes, width: 64, height: 64, fit: BoxFit.cover, cacheWidth: 200, semanticLabel: 'Foto escolhida', errorBuilder: (_, _, _) => Icon(Lucide.fileText, size: 36, color: c.sub)),
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(file.isPdf ? 'PDF do documento' : 'Foto do documento', style: cdfText(14, weight: 700, color: c.ink)),
                    Text('Pronto para enviar', style: cdfText(12, color: c.sub)),
                  ]),
                ),
                TextAction('Trocar', onPressed: _busy ? null : () => setState(() => _file = null)),
              ]),
            )
          else ...[
            SecondaryButton('Tirar foto', top: 0, onPressed: _busy ? null : () => _pick((p) => p.takePhoto())),
            SecondaryButton('Escolher foto', top: 8, onPressed: _busy ? null : () => _pick((p) => p.choosePhoto())),
            SecondaryButton('Escolher PDF', top: 8, onPressed: _busy ? null : () => _pick((p) => p.choosePdf())),
            Note(_picking ? 'Preparando o arquivo.' : _kind?.help ?? 'Escolha o motivo para ver qual documento enviar.'),
          ],
          if (_fileError case final e?) _error(e),
          const FieldLabel('Primeiro dia'),
          Row(children: [
            Expanded(child: Text(civilBr(_startsOn), style: cdfText(16, weight: 600, color: c.ink))),
            TextAction('Trocar o primeiro dia', onPressed: _sending ? null : () => _pickDay(start: true)),
          ]),
          const FieldLabel('Último dia'),
          Row(children: [
            Expanded(child: Text(civilBr(_endsOn), style: cdfText(16, weight: 600, color: c.ink))),
            TextAction('Trocar o último dia', onPressed: _sending ? null : () => _pickDay(start: false)),
          ]),
          if (_periodError case final e?)
            _error(e)
          else if (days > 0)
            Text(days == 1 ? '1 dia.' : '$days dias corridos, contando o primeiro e o último.', style: cdfText(13, color: c.sub)),
          if (term != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Semantics(
                liveRegion: true,
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: 'A CLT garante ${term.text}.', style: cdfText(13, weight: 700, color: c.ink, height: 1.4)),
                  if (aboveTerm)
                    TextSpan(text: ' Você pediu mais que isso. Pode enviar: o RH confere se a convenção dá mais dias.', style: cdfText(13, color: c.warn, height: 1.4)),
                ])),
              ),
            ),
          const FieldLabel('Observação (opcional)'),
          TextFormField(
            key: const ValueKey('certificate-note'),
            controller: _note,
            minLines: 2,
            maxLines: 5,
            maxLength: 500,
            enabled: !_sending,
            style: cdfText(15, color: c.ink),
            decoration: cdfInput(context),
          ),
          const Note('Só o RH e a administração veem o arquivo e a observação. O seu gestor vê apenas que você está afastado.'),
          PrimaryButton(_sending ? 'Enviando…' : 'Enviar documento', onPressed: _busy ? null : _send),
          SecondaryButton('Cancelar', onPressed: _sending ? null : () => Navigator.of(context).pop(false)),
        ]),
      ),
    );
  }
}
