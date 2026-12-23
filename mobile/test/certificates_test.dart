import 'dart:convert';
import 'dart:typed_data';

import 'package:casa_futuro_colaborador/features/records/certificate_kinds.dart';
import 'package:casa_futuro_colaborador/features/records/certificate_models.dart';
import 'package:casa_futuro_colaborador/integration/device/photo_metadata.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes/fake_records_server.dart';
import 'fakes/real_app.dart';
import 'support.dart';

/// Documento enviado pelo próprio colaborador. Dados 100% fictícios.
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
  final button = find.widgetWithText(FilledButton, 'Enviar documento');
  await t.ensureVisible(button);
  await t.pumpAndSettle();
  await t.tap(button);
  await settleSimulated(t);
}

/// Escolhe o motivo na lista (que rola).
Future<void> chooseKind(WidgetTester t, String label) async {
  await tapFinder(t, find.byKey(const ValueKey('certificate-kind')));
  await t.scrollUntilVisible(find.text(label).last, 120, scrollable: find.byType(Scrollable).last);
  await t.pumpAndSettle();
  await t.tap(find.text(label).last);
  await t.pumpAndSettle();
}

/// Digita a hora no seletor do aparelho.
Future<void> pickHour(WidgetTester t, String action, String hour, String minute) async {
  await tapText(t, action);
  await t.tap(find.byIcon(Icons.keyboard_outlined));
  await t.pumpAndSettle();
  final fields = find.descendant(of: find.byType(TimePickerDialog), matching: find.byType(TextField));
  await t.enterText(fields.first, hour);
  await t.enterText(fields.last, minute);
  await t.tap(find.text('OK'));
  await t.pumpAndSettle();
}

Future<void> tapFinder(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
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
    expect(certificatePeriod('2026-12-21', '2026-12-21', (startsAt: '09:00', endsAt: '11:30')), '21/12/2026, das 09:00 às 11:30 · 2h30');
    expect([for (final u in ['09:45', '11:00', '10:05']) certificateHoursText((startsAt: '09:00', endsAt: u))], ['45min', '2h', '1h05']);
  });

  testWidgets('servidor sem a rota: o envio não aparece e as correções seguem iguais', (t) async {
    await open(t, certificates: null);
    expect(find.text('Enviar documento'), findsNothing);
    expect(find.text('Pedir correção'), findsOneWidget);
    expect(find.text('Nenhuma solicitação ainda'), findsOneWidget);
  });

  testWidgets('enviar: exige o arquivo, manda multipart com o período e avisa', (t) async {
    final (app, _) = await open(t);
    expect(app.records.requests.where((r) => r.url.path == '/v1/me/medical-certificates'), hasLength(1), reason: 'uma busca só ao abrir');
    await tapText(t, 'Enviar documento');
    await tapSend(t);
    expect(find.text('Inclua a foto ou o PDF do documento.'), findsOneWidget);
    expect(find.text('Escolha o motivo da ausência.'), findsOneWidget);
    await chooseKind(t, 'Atestado médico');
    expect(find.text('Escolha o motivo da ausência.'), findsNothing);
    await tapText(t, 'Tirar foto');
    expect(find.text('Foto do documento'), findsOneWidget);
    expect(find.text('Inclua a foto ou o PDF do documento.'), findsNothing);
    await t.enterText(find.byKey(const ValueKey('certificate-note')), 'Entrego o original na segunda.');
    await tapSend(t);

    final post = app.records.requests.lastWhere((r) => r.method == 'POST');
    expect(post.headers['content-type'], startsWith('multipart/form-data; boundary='));
    final body = latin1.decode(post.bodyBytes);
    expect(body, contains('name="startsOn"\r\n\r\n2026-11-11'));
    expect(body, contains('name="endsOn"\r\n\r\n2026-11-11'));
    expect(body, contains('name="employmentLinkId"\r\n\r\n${FakeRecordsServer.link}'));
    expect(body, contains('name="note"'));
    expect(body, isNot(contains('name="kind"')), reason: 'atestado sai igual para o servidor de antes');
    expect(body, contains('name="file"; filename="atestado.jpg"'));
    expect(find.text('Documento enviado. Você acompanha a decisão do RH aqui.'), findsOneWidget);
    expect(find.text('Em análise'), findsOneWidget);
    expect(find.text('Nenhuma solicitação ainda'), findsNothing);
  });

  testWidgets('câmera negada e dias repetidos: o erro aparece no lugar certo e nada se perde', (t) async {
    final (app, picker) = await open(t, setup: (r) => r.certificateError = (409, 'certificate_overlap'));
    await tapText(t, 'Enviar documento');
    await chooseKind(t, 'Atestado médico');
    picker.problem = CertificatePickProblem.cameraDenied;
    await tapText(t, 'Tirar foto');
    expect(find.textContaining('sem permissão para usar a câmera'), findsOneWidget);
    await tapText(t, 'Escolher PDF');
    expect(find.text('PDF do documento'), findsOneWidget);
    await tapSend(t);
    expect(find.text('Você já enviou um documento para estes dias. Para trocar, cancele o outro antes.'), findsOneWidget);
    expect(find.text('PDF do documento'), findsOneWidget);
    expect(app.records.certificates, isEmpty);
  });

  testWidgets('decididos: ajuste, recusa com motivo e enviar de novo', (t) async {
    await open(t, certificates: [
      FakeRecordsServer.certificate(1, status: 'approved', approvedStartsOn: '2026-11-10', approvedEndsOn: '2026-11-10', decisionNote: 'O papel vale só um dia.'),
      FakeRecordsServer.certificate(2, status: 'rejected', startsOn: '2026-10-13', endsOn: '2026-10-13', decisionNote: 'A foto ficou cortada.'),
    ]);
    expect(find.text('Aprovado com ajuste'), findsOneWidget);
    expect(find.text('10/11/2026 · 1 dia'), findsOneWidget);
    expect(find.text('O RH aprovou com ajuste. Você enviou 10/11/2026 a 11/11/2026 · 2 dias.'), findsOneWidget);
    expect(find.text('A foto ficou cortada.'), findsOneWidget);
    expect(find.text('Cancelar envio'), findsNothing);
    await tapText(t, 'Enviar de novo');
    expect(find.text('Tirar foto'), findsOneWidget);
  });

  testWidgets('outro motivo: pede o documento certo, avisa o prazo sem impedir e manda o motivo', (t) async {
    final (app, _) = await open(t, certificates: [
      FakeRecordsServer.certificate(3, kind: 'bereavement', status: 'rejected', startsOn: '2026-11-03', endsOn: '2026-11-05', decisionNote: 'Falta o verso.'),
    ]);
    // "Enviar de novo" já traz o motivo e as datas
    await tapText(t, 'Enviar de novo');
    expect(find.text('Certidão de óbito'), findsOneWidget);
    expect(find.text('03/11/2026'), findsOneWidget);
    expect(find.textContaining('A CLT garante até 2 dias seguidos', findRichText: true), findsOneWidget);
    expect(find.textContaining('Você pediu mais que isso', findRichText: true), findsOneWidget);
    await chooseKind(t, 'Casamento');
    expect(find.text('Certidão de casamento'), findsOneWidget);
    expect(find.textContaining('Você pediu mais que isso', findRichText: true), findsNothing);
    await tapText(t, 'Tirar foto');
    await tapSend(t);
    final body = latin1.decode(app.records.requests.lastWhere((r) => r.method == 'POST').bodyBytes);
    expect(body, contains('name="kind"\r\n\r\nmarriage'));
    expect(body, contains('name="endsOn"\r\n\r\n2026-11-05'));
  });

  testWidgets('motivo trocado pelo RH, servidor antigo e motivo que o app não conhece', (t) async {
    await open(t, certificates: [
      FakeRecordsServer.certificate(1, kind: 'bereavement', approvedKind: 'marriage', status: 'approved', approvedStartsOn: '2026-11-10', approvedEndsOn: '2026-11-11', decisionNote: 'A certidão é de casamento.'),
      FakeRecordsServer.certificate(2, kind: null, startsOn: '2026-10-13', endsOn: '2026-10-13'),
      FakeRecordsServer.certificate(3, kind: 'novo_motivo', startsOn: '2026-10-14', endsOn: '2026-10-14'),
    ]);
    expect(find.text('Casamento'), findsOneWidget);
    expect(find.text('Aprovado com ajuste'), findsOneWidget);
    expect(find.text('O RH aprovou com ajuste. Você enviou Falecimento de familiar.'), findsOneWidget);
    expect(find.text('Atestado médico'), findsOneWidget);
    expect(find.text('Documento'), findsOneWidget);
  });

  test('a licença-paternidade segue a data em que começa', () {
    expect([for (final d in ['2026-12-31', '2027-01-01', '2028-01-01']) CertificateKind.paternity.termFor(d)!.days], [5, 10, 15]);
    expect(CertificateKind.sickLeave.termFor('2026-12-31'), isNull);
  });

  test('óbito, casamento, paternidade e maternidade valem só por dia inteiro', () {
    expect([for (final k in CertificateKind.values) if (!k.allowsHours) k.wire], ['bereavement', 'marriage', 'paternity', 'maternity']);
  });

  testWidgets('algumas horas: exige as duas, em ordem, e manda o horário de um dia só', (t) async {
    final (app, _) = await open(t);
    await tapText(t, 'Enviar documento');
    expect(find.text('Algumas horas'), findsNothing, reason: 'só depois do motivo');
    await chooseKind(t, 'Atestado médico');
    await tapText(t, 'Algumas horas');
    expect(find.text('Atestado ou declaração de comparecimento'), findsOneWidget);
    expect(find.text('Último dia'), findsNothing);
    await tapText(t, 'Tirar foto');
    await tapSend(t);
    expect(find.text('Informe o dia, a hora de saída e a de volta.'), findsOneWidget);

    await pickHour(t, 'Escolher a hora de saída', '9', '00');
    await pickHour(t, 'Escolher a hora de volta', '8', '30');
    await tapSend(t);
    expect(find.text('A hora de volta precisa ser depois da de saída.'), findsOneWidget);
    expect(app.records.requests.where((r) => r.method == 'POST'), isEmpty);
    await pickHour(t, 'Trocar a hora de volta', '11', '30');
    expect(find.text('2h30. Use o horário escrito no documento e bata o ponto na saída e na volta.'), findsOneWidget);
    await tapSend(t);

    final body = latin1.decode(app.records.requests.lastWhere((r) => r.method == 'POST').bodyBytes);
    expect(body, contains('name="startsOn"\r\n\r\n2026-11-11'));
    expect(body, contains('name="endsOn"\r\n\r\n2026-11-11'));
    expect(body, contains('name="startsAt"\r\n\r\n09:00'));
    expect(body, contains('name="endsAt"\r\n\r\n11:30'));
  });

  testWidgets('trocar para um motivo de dia inteiro não manda as horas', (t) async {
    final (app, _) = await open(t, certificates: [
      FakeRecordsServer.certificate(1, status: 'rejected', startsOn: '2026-11-10', endsOn: '2026-11-10', hours: ('09:00', '11:30'), decisionNote: 'Falta o carimbo.'),
    ]);
    // "Enviar de novo" já traz o dia e as horas
    await tapText(t, 'Enviar de novo');
    expect(find.text('09:00'), findsOneWidget);
    expect(find.text('11:30'), findsOneWidget);
    await chooseKind(t, 'Casamento');
    expect(find.text('Algumas horas'), findsNothing);
    expect(find.text('Último dia'), findsOneWidget);
    await tapText(t, 'Tirar foto');
    await tapSend(t);
    final body = latin1.decode(app.records.requests.lastWhere((r) => r.method == 'POST').bodyBytes);
    expect(body, isNot(contains('name="startsAt"')));
  });

  testWidgets('horas aprovadas, ajustadas e abono cancelado na lista', (t) async {
    await open(t, certificates: [
      FakeRecordsServer.certificate(1, status: 'approved', startsOn: '2026-11-10', endsOn: '2026-11-10', approvedStartsOn: '2026-11-10', approvedEndsOn: '2026-11-10', hours: ('09:30', '11:00'), approvedHours: ('09:00', '11:40')),
      FakeRecordsServer.certificate(2, status: 'approved', startsOn: '2026-11-03', endsOn: '2026-11-03', approvedStartsOn: '2026-11-03', approvedEndsOn: '2026-11-03', hours: ('14:00', '15:00'), approvedHours: ('14:00', '15:00'), leaveCancelled: true),
    ]);
    expect(find.text('10/11/2026, das 09:00 às 11:40 · 2h40'), findsOneWidget);
    expect(find.text('O RH aprovou com ajuste. Você enviou 10/11/2026, das 09:30 às 11:00 · 1h30.'), findsOneWidget);
    expect(find.text('Horas abonadas: não são descontadas do seu banco.'), findsOneWidget);
    expect(find.text('Aprovado'), findsOneWidget);
    expect(find.text('Depois, o RH cancelou este abono. As horas voltaram a contar no seu ponto.'), findsOneWidget);
  });

  testWidgets('cancelar o envio e ver o arquivo (foto no app, PDF pelo portal)', (t) async {
    final (app, _) = await open(t, certificates: [FakeRecordsServer.certificate(1)]);
    await tapText(t, 'Ver arquivo');
    expect(find.bySemanticsLabel('Documento que você enviou'), findsOneWidget);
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

  testWidgets('capturas do envio de documento', (t) async {
    await open(t, certificates: [
      FakeRecordsServer.certificate(1),
      FakeRecordsServer.certificate(2, status: 'rejected', startsOn: '2026-10-13', endsOn: '2026-10-13', decisionNote: 'A foto ficou cortada. Envie de novo.'),
    ], setup: (r) => r.adjustments.add(FakeRecordsServer.adjustment(10)));
    await capture(t, 'documento-lista');
    await tapText(t, 'Enviar documento');
    await capture(t, 'documento-envio');
    await chooseKind(t, 'Falecimento de familiar');
    await capture(t, 'documento-motivo');
    await tapFinder(t, find.byKey(const ValueKey('certificate-kind')));
    await capture(t, 'documento-lista-motivos');
    await t.tap(find.text('Falecimento de familiar').last);
    await t.pumpAndSettle();
    await chooseKind(t, 'Consulta de filho de até 6 anos');
    await tapText(t, 'Algumas horas');
    await pickHour(t, 'Escolher a hora de saída', '9', '00');
    await capture(t, 'documento-horas');
  });
}
