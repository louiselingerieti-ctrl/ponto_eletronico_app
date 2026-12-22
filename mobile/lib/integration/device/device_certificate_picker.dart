import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:image_picker/image_picker.dart' show ImagePicker, ImageSource;

import '../../features/records/certificate_models.dart';
import 'photo_metadata.dart';

/// O documento pela câmera, pela galeria ou por um PDF do aparelho.
///
/// - A foto sai reduzida (lado maior até 2400, a letra continua legível) e sem
///   os dados embutidos (localização, modelo do celular).
/// - A galeria e os arquivos abrem pelo seletor do próprio Android: o app só
///   recebe o que a pessoa escolheu e não pede permissão de armazenamento.
class DeviceCertificatePicker implements CertificatePicker {
  DeviceCertificatePicker({ImagePicker? picker}) : _picker = picker ?? ImagePicker();
  final ImagePicker _picker;

  static const _pdf = XTypeGroup(label: 'PDF', extensions: ['pdf'], mimeTypes: ['application/pdf'], uniformTypeIdentifiers: ['com.adobe.pdf']);

  @override
  Future<PickedCertificate?> takePhoto() => _photo(ImageSource.camera);

  @override
  Future<PickedCertificate?> choosePhoto() => _photo(ImageSource.gallery);

  Future<PickedCertificate?> _photo(ImageSource source) async {
    final XFile? photo;
    try {
      photo = await _picker.pickImage(source: source, maxWidth: 2400, maxHeight: 2400, imageQuality: 80, requestFullMetadata: false);
    } on PlatformException catch (e) {
      throw CertificatePickException(switch (e.code) {
        'camera_access_denied' => CertificatePickProblem.cameraDenied,
        'no_available_camera' => CertificatePickProblem.noCamera,
        _ => CertificatePickProblem.unreadable,
      });
    }
    if (photo == null) return null;
    return PickedCertificate(bytes: stripJpegMetadata(await _read(photo)), name: 'documento.jpg');
  }

  @override
  Future<PickedCertificate?> choosePdf() async {
    final XFile? file;
    try {
      file = await openFile(acceptedTypeGroups: const [_pdf]);
    } on PlatformException {
      throw const CertificatePickException(CertificatePickProblem.unreadable);
    }
    if (file == null) return null;
    final bytes = await _read(file);
    // "%PDF-": o nome do arquivo não garante o conteúdo (o servidor confere de novo).
    if (String.fromCharCodes(bytes.take(5)) != '%PDF-') throw const CertificatePickException(CertificatePickProblem.unreadable);
    return PickedCertificate(bytes: bytes, name: 'documento.pdf');
  }

  Future<Uint8List> _read(XFile file) async {
    final Uint8List bytes;
    try {
      // O tamanho antes de ler: um arquivo enorme não vai para a memória.
      if (await file.length() > maxCertificateBytes) throw const CertificatePickException(CertificatePickProblem.tooLarge);
      bytes = await file.readAsBytes();
    } on CertificatePickException {
      rethrow;
    } catch (_) {
      throw const CertificatePickException(CertificatePickProblem.unreadable);
    }
    if (bytes.isEmpty) throw const CertificatePickException(CertificatePickProblem.unreadable);
    return bytes;
  }
}
