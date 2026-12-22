import 'dart:convert';
import 'dart:typed_data';

import 'package:casa_futuro_colaborador/features/records/certificate_models.dart';
import 'package:casa_futuro_colaborador/integration/device/photo_metadata.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_records_server.dart';
import 'fakes/real_app.dart';
import 'support.dart';

/// Atestado enviado pelo próprio colaborador. Dados 100% fictícios.
class FakePicker implements CertificatePicker {
  CertificatePickProblem? problem;
  PickedCertificate? next = PickedCertificate(bytes: base64Decode(FakeRecordsServer.pngBase64), name: 'atestado.jpg');

  Future<PickedCertificate?> _pick() async {
    final p = problem;
    if (p != null) throw CertificatePickException(p);
    return next;
  }

  @override
  Future<PickedCertificate?> takePhoto() => _pick();
  @override
  Future<PickedCertificate?> choosePhoto() => _pick();
  @override
  Future<PickedCertificate?> choosePdf() async => PickedCertificate(bytes: Uint8List.fromList(utf8.encode('%PDF-1.4')), name: 'atestado.pdf');
}

/// O botão laranja do formulário (o título da tela tem o mesmo texto).
Future<void> tapSend(WidgetTester t) async {
  final button = find.widgetWithText(FilledButton, 'Enviar atestado');
  await t.ensureVisible(button);
  await t.pumpAndSettle();
  await t.tap(button);
  await settleSimulated(t);
}

void main() {
  setUpAll(loadAppFonts);

  Future<(RealApp, FakePicker)> open(WidgetTester t, {List<Map<String, Object?>>? certificates = const [], void Function(FakeRecordsServer)? setup}) async {
    final picker = FakePicker();
    final app = await pumpRealApp(t, certificatePicker: picker, setup: (_, _, r) {
      r.certificates = certificates == null ? null : [...certificates];
      setup?.call(r);
    });
    await tapNav(t, 'Solicitações');
    return (app, picker);
  }

  test('período igual ao do portal', () {
    expect(certificatePeriod('2026-12-21', '2026-12-21'), '21/12/2026 · 1 dia');
    expect(certificatePeriod('2026-12-21', '2027-01-02'), '21/12/2026 a 02/01/2027 · 13 dias');
  });

  testWidgets('servidor sem a rota: o envio não aparece e as correções seguem iguais', (t) async {
    await open(t, certificates: null);
    expect(find.text('Enviar atestado'), findsNothing);
    expect(find.text('Pedir correção'), findsOneWidget);
    expect(find.text('Nenhuma solicitação ainda'), findsOneWidget);
  });

  testWidgets('enviar: exige o arquivo, manda multipart com o período e avisa', (t) async {
    final (app, _) = await open(t);
    expect(app.records.requests.where((r) => r.url.path == '/v1/me/medical-certificates'), hasLength(1), reason: 'uma busca só ao abrir');
    await tapText(t, 'Enviar atestado');
    await tapSend(t);
    expect(find.text('Inclua a foto ou o PDF do atestado.'), findsOneWidget);
    await tapText(t, 'Tirar foto');
    expect(find.text('Foto do atestado'), findsOneWidget);
    expect(find.text('Inclua a foto ou o PDF do atestado.'), findsNothing);
    await t.enterText(find.byKey(const ValueKey('certificate-note')), 'Entrego o original na segunda.');
    await tapSend(t);

    final post = app.records.requests.lastWhere((r) => r.method == 'POST');
    expect(post.headers['content-type'], startsWith('multipart/form-data; boundary='));
    final body = latin1.decode(post.bodyBytes);
    expect(body, contains('name="startsOn"\r\n\r\n2026-11-11'));
    expect(body, contains('name="endsOn"\r\n\r\n2026-11-11'));
    expect(body, contains('name="employmentLinkId"\r\n\r\n${FakeRecordsServer.link}'));
    expect(body, contains('name="note"'));
    expect(body, contains('name="file"; filename="atestado.jpg"'));
    expect(find.text('Atestado enviado. Você acompanha a decisão do RH aqui.'), findsOneWidget);
    expect(find.text('Em análise'), findsOneWidget);
    expect(find.text('Nenhuma solicitação ainda'), findsNothing);
  });

  testWidgets('câmera negada e dias repetidos: o erro aparece no lugar certo e nada se perde', (t) async {
    final (app, picker) = await open(t, setup: (r) => r.certificateError = (409, 'certificate_overlap'));
    await tapText(t, 'Enviar atestado');
    picker.problem = CertificatePickProblem.cameraDenied;
    await tapText(t, 'Tirar foto');
    expect(find.textContaining('sem permissão para usar a câmera'), findsOneWidget);
    await tapText(t, 'Escolher PDF');
    expect(find.text('PDF do atestado'), findsOneWidget);
    await tapSend(t);
    expect(find.text('Você já enviou um atestado para estes dias. Para trocar, cancele o outro antes.'), findsOneWidget);
    expect(find.text('PDF do atestado'), findsOneWidget);
    expect(app.records.certificates, isEmpty);
  });

  testWidgets('decididos: ajuste, recusa com motivo e enviar de novo', (t) async {
    await open(t, certificates: [
      FakeRecordsServer.certificate(1, status: 'approved', approvedStartsOn: '2026-11-10', approvedEndsOn: '2026-11-10', decisionNote: 'O papel vale só um dia.'),
      FakeRecordsServer.certificate(2, status: 'rejected', startsOn: '2026-10-13', endsOn: '2026-10-13', decisionNote: 'A foto ficou cortada.'),
    ]);
    expect(find.text('Aprovado com ajuste'), findsOneWidget);
    expect(find.text('10/11/2026 · 1 dia'), findsOneWidget);
    expect(find.text('O RH ajustou as datas. Você enviou 10/11/2026 a 11/11/2026 · 2 dias.'), findsOneWidget);
    expect(find.text('A foto ficou cortada.'), findsOneWidget);
    expect(find.text('Cancelar envio'), findsNothing);
    await tapText(t, 'Enviar de novo');
    expect(find.text('Tirar foto'), findsOneWidget);
  });

  testWidgets('cancelar o envio e ver o arquivo (foto no app, PDF pelo portal)', (t) async {
    final (app, _) = await open(t, certificates: [FakeRecordsServer.certificate(1)]);
    await tapText(t, 'Ver arquivo');
    expect(find.bySemanticsLabel('Atestado que você enviou'), findsOneWidget);
    await tapText(t, 'Voltar');
    app.records.certificateFile = {'mime': 'application/pdf', 'dataBase64': base64Encode(utf8.encode('%PDF-1.4'))};
    await tapText(t, 'Ver arquivo');
    await tapText(t, 'Abrir o portal');
    expect(find.textContaining('/minhas-solicitacoes'), findsOneWidget, reason: 'sem navegador, mostra o endereço');
    await tapText(t, 'Voltar');
    await tapText(t, 'Cancelar envio');
    expect(app.records.certificatesCancelled, [FakeRecordsServer.id(1)]);
    expect(find.text('Envio cancelado. O arquivo foi apagado.'), findsOneWidget);
    expect(find.text('Ver arquivo'), findsNothing);
  });

  group('dados embutidos na foto', () {
    List<int> segment(int marker, List<int> data) => [0xFF, marker, (data.length + 2) >> 8, (data.length + 2) & 0xFF, ...data];
    List<int> exif(int orientation) => [
          ...ascii.encode('Exif'), 0, 0, 0x49, 0x49, 0x2A, 0, 8, 0, 0, 0, // little-endian
          1, 0, 0x12, 0x01, 3, 0, 1, 0, 0, 0, orientation, 0, 0, 0, 0, 0, 0, 0,
          ...ascii.encode('GPS-SECRETO'),
        ];
    const image = [0xFF, 0xDA, 0, 2, 1, 2, 3, 0xFF, 0xD9];

    test('localização e comentário saem; a imagem e a orientação ficam', () {
      final jpeg = Uint8List.fromList([0xFF, 0xD8, ...segment(0xE0, [1]), ...segment(0xE1, exif(6)), ...segment(0xFE, ascii.encode('nota')), ...segment(0xDB, [7]), ...image]);
      final out = stripJpegMetadata(jpeg);
      final text = latin1.decode(out);
      expect(text, isNot(contains('GPS-SECRETO')));
      expect(text, isNot(contains('nota')));
      expect(out.sublist(out.length - image.length), image);
      // Limpar de novo lê a orientação que ficou: o EXIF mínimo é válido.
      expect(stripJpegMetadata(out), out);
      expect(out.sublist(0, 4), [0xFF, 0xD8, 0xFF, 0xE1]);
      expect(out[31], 6);
    });

    test('o que não é JPEG, ou está cortado, volta como veio', () {
      final png = base64Decode(FakeRecordsServer.pngBase64);
      expect(stripJpegMetadata(png), png);
      final cut = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE1, 0x40, 0x00, 1, 2]);
      expect(stripJpegMetadata(cut), cut);
    });
  });

  testWidgets('capturas do atestado', (t) async {
    await open(t, certificates: [
      FakeRecordsServer.certificate(1),
      FakeRecordsServer.certificate(2, status: 'rejected', startsOn: '2026-10-13', endsOn: '2026-10-13', decisionNote: 'A foto ficou cortada. Envie de novo.'),
    ], setup: (r) => r.adjustments.add(FakeRecordsServer.adjustment(10)));
    await capture(t, 'atestado-lista');
    await tapText(t, 'Enviar atestado');
    await capture(t, 'atestado-envio');
  });
}
