import 'dart:convert';

import 'package:casa_futuro_colaborador/features/records/records_models.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_records_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:casa_futuro_colaborador/shared/widgets/person_avatar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fakes/fake_records_server.dart';
import 'fakes/real_app.dart';
import 'support.dart';

/// Foto de perfil: a foto da ficha (GET /v1/me/photo?employmentLinkId=),
/// só em memória. Sem foto, erro ou servidor sem a rota → iniciais.
void main() {
  setUpAll(loadAppFonts);

  const tenant = FakeRecordsServer.tenant;
  const link = FakeRecordsServer.link;
  const hint = 'Esta é a foto da sua ficha, usada para o reconhecimento facial. Para trocar, fale com o RH.';
  final png = base64Decode(FakeRecordsServer.pngBase64);
  Map<String, Object?> photoBody() => {'mime': 'image/png', 'dataBase64': FakeRecordsServer.pngBase64, 'updatedAt': '2026-11-10T12:00:00.000Z'};

  group('gateway', () {
    late FakeRecordsServer server;
    late BackendRecordsGateway gw;
    setUp(() {
      server = FakeRecordsServer();
      gw = BackendRecordsGateway(
          baseUrl: Uri.parse('https://api.exemplo.test'), store: MemorySessionStore()..value = server.cookie, client: server.client);
    });

    test('GET /v1/me/photo com o vínculo, cookie e X-Tenant-Id; devolve os bytes e o tipo', () async {
      server.photo = photoBody();
      final p = await gw.myPhoto(tenant, link);
      final req = server.requests.single;
      expect(req.method, 'GET');
      expect(req.url.path, '/v1/me/photo');
      expect(req.url.queryParameters, {'employmentLinkId': link});
      expect(req.headers['x-tenant-id'], tenant);
      expect(req.headers['cookie'], server.cookie);
      expect(p!.mime, 'image/png');
      expect(p.bytes, png);
    });

    test('sem foto (404 photo_not_found) → null', () async {
      expect(await gw.myPhoto(tenant, link), isNull);
    });

    test('servidor ainda sem a rota (404 genérico, sem código) → null', () async {
      server.photoRouteMissing = true;
      server.photo = photoBody();
      expect(await gw.myPhoto(tenant, link), isNull);
    });

    test('vínculo que não é da pessoa (404 employment_link_not_found) → null', () async {
      server.photo = photoBody();
      expect(await gw.myPhoto(tenant, FakeRecordsServer.id(999)), isNull);
    });

    test('resposta sem imagem válida → falha de servidor; sem rede → falha de rede', () async {
      server.photo = {'mime': 'image/png', 'dataBase64': 'não é base64!', 'updatedAt': '2026-11-10T12:00:00.000Z'};
      await expectLater(gw.myPhoto(tenant, link), throwsA(isA<RecordsException>().having((e) => e.failure, 'failure', RecordsFailure.server)));
      final offline = BackendRecordsGateway(
          baseUrl: Uri.parse('https://api.exemplo.test'),
          store: MemorySessionStore()..value = server.cookie,
          client: MockClient((_) async => throw http.ClientException('sem rede')));
      await expectLater(offline.myPhoto(tenant, link), throwsA(isA<RecordsException>().having((e) => e.failure, 'failure', RecordsFailure.network)));
    });
  });

  group('tela', () {
    Finder photoIn(Finder scope) => find.descendant(of: scope, matching: find.byType(Image));

    testWidgets('com foto: aparece no cabeçalho e no Perfil, com o aviso do RH', (t) async {
      final app = await pumpRealApp(t, setup: (_, _, records) => records.photo = photoBody());
      await t.pumpAndSettle();
      expect(photoIn(find.byKey(const ValueKey('avatar-header'))), findsOneWidget);
      await tapNav(t, 'Perfil');
      expect(photoIn(find.byKey(const ValueKey('avatar-profile'))), findsOneWidget);
      expect(find.text(hint), findsOneWidget);
      expect(app.services.photo!.bytes, png);
      // Busca uma vez por sessão (fica em memória).
      expect(app.records.photoGets, 1);
    });

    testWidgets('sem foto: iniciais, sem aviso e sem erro na tela', (t) async {
      await pumpRealApp(t);
      await t.pumpAndSettle();
      expect(photoIn(find.byKey(const ValueKey('avatar-header'))), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('avatar-header')), matching: find.byType(Text)), findsOneWidget);
      await tapNav(t, 'Perfil');
      expect(find.byType(PersonAvatar), findsNWidgets(2));
      expect(photoIn(find.byKey(const ValueKey('avatar-profile'))), findsNothing);
      expect(find.text(hint), findsNothing);
      expect(find.text(RecordsFailure.server.message), findsNothing);
    });

    testWidgets('servidor sem a rota ou fora do ar: iniciais, sem erro na tela', (t) async {
      await pumpRealApp(t, setup: (_, _, records) => records.photoRouteMissing = true);
      await t.pumpAndSettle();
      await tapNav(t, 'Perfil');
      expect(photoIn(find.byKey(const ValueKey('avatar-profile'))), findsNothing);
      expect(find.text(hint), findsNothing);
    });

    testWidgets('puxar para atualizar no Perfil busca a foto de novo (a ficha mudou)', (t) async {
      final app = await pumpRealApp(t);
      await t.pumpAndSettle();
      await tapNav(t, 'Perfil');
      expect(find.text(hint), findsNothing);
      app.records.photo = photoBody();
      await t.fling(find.text('Meu perfil').hitTestable(), const Offset(0, 400), 1500);
      await t.pumpAndSettle();
      expect(photoIn(find.byKey(const ValueKey('avatar-profile'))), findsOneWidget);
      expect(find.text(hint), findsOneWidget);
      expect(app.records.photoGets, 2);
    });

    testWidgets('sair esquece a foto', (t) async {
      final app = await pumpRealApp(t, setup: (_, _, records) => records.photo = photoBody());
      await t.pumpAndSettle();
      expect(app.services.photo, isNotNull);
      await app.services.signOut();
      await t.pumpAndSettle();
      expect(app.services.photo, isNull);
    });
  });
}
