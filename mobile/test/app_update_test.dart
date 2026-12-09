import 'dart:convert';
import 'dart:io';

import 'package:casa_futuro_colaborador/app/app.dart';
import 'package:casa_futuro_colaborador/app/app_services.dart';
import 'package:casa_futuro_colaborador/features/update/update_controller.dart';
import 'package:casa_futuro_colaborador/features/update/update_models.dart';
import 'package:casa_futuro_colaborador/integration/update/file_update_store.dart';
import 'package:casa_futuro_colaborador/integration/update/github_update_source.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support.dart';

/// Atualização dentro do app (mesmo mecanismo do tablet) com
/// `minVersionCode`: abaixo dele o app fica bloqueado até atualizar.
void main() {
  final apk = Uri.parse('https://github.com/x/y/releases/download/v0.6.3/ponto-colaborador-0.6.3.apk');
  final sha = 'a' * 64;
  UpdateManifest manifest({int code = 30, int? min}) =>
      UpdateManifest(versionCode: code, versionName: '0.6.3', apkUrl: apk, sha256: sha, sizeBytes: 10, minVersionCode: min);

  group('versões e decisão', () {
    test('lê o update.json; minVersionCode é opcional; fora do formato → null', () {
      Uri? asset(String n) => n == 'app.apk' ? apk : null;
      final base = {'versionCode': 30, 'versionName': '0.6.3', 'apk': 'app.apk', 'sha256': sha, 'sizeBytes': 10};
      expect(UpdateManifest.fromJson(base, asset)!.minVersionCode, isNull);
      expect(UpdateManifest.fromJson({...base, 'minVersionCode': 28}, asset)!.minVersionCode, 28);
      expect(UpdateManifest.fromJson({...base, 'minVersionCode': '28'}, asset), isNull);
      expect(UpdateManifest.fromJson({...base, 'sha256': 'XYZ'}, asset), isNull);
      expect(UpdateManifest.fromJson({...base, 'apk': 'outro.apk'}, asset), isNull);
      expect(UpdateManifest.fromJson({...base, 'versionCode': 0}, asset), isNull);
      expect(UpdateManifest.fromJson('x', asset), isNull);
    });

    test('nenhuma, opcional ou obrigatória', () {
      expect(decideUpdate(30, null), UpdateNeed.none);
      expect(decideUpdate(30, manifest(code: 30)), UpdateNeed.none);
      expect(decideUpdate(31, manifest(code: 30, min: 40)), UpdateNeed.none);
      expect(decideUpdate(29, manifest(code: 30)), UpdateNeed.optional);
      expect(decideUpdate(29, manifest(code: 30, min: 29)), UpdateNeed.optional);
      expect(decideUpdate(28, manifest(code: 30, min: 29)), UpdateNeed.mandatory);
      expect(decideUpdate(9, manifest(code: 30, min: 10)), UpdateNeed.mandatory);
    });
  });

  group('controlador', () {
    late FakeSource source;
    late FakeStore store;
    late FakeInstaller installer;
    late DateTime now;
    late UpdateController c;
    setUp(() {
      source = FakeSource();
      store = FakeStore();
      installer = FakeInstaller();
      now = DateTime(2026, 12, 9, 8);
      c = UpdateController(source: source, store: store, installer: installer, now: () => now);
    });

    test('sem rede na checagem: não bloqueia e tenta de novo depois', () async {
      source.error = true;
      await c.check();
      expect(c.need, UpdateNeed.none);
      source.error = false;
      source.manifest = manifest(min: 30);
      await c.check();
      expect(c.need, UpdateNeed.mandatory);
    });

    test('no máximo 1x a cada 6 h; obrigatória confere sempre', () async {
      source.manifest = manifest();
      await c.check();
      expect(c.need, UpdateNeed.optional);
      await c.check();
      expect(source.calls, 1);
      now = now.add(const Duration(hours: 6));
      await c.check();
      expect(source.calls, 2);
      source.manifest = manifest(min: 30);
      now = now.add(const Duration(hours: 6));
      await c.check();
      expect(c.need, UpdateNeed.mandatory);
      await c.check();
      await c.check();
      expect(source.calls, 5);
    });

    test('fora do Android (sem versionCode) não confere', () async {
      installer.code = null;
      source.manifest = manifest(min: 30);
      await c.check();
      expect(source.calls, 0);
      expect(c.need, UpdateNeed.none);
    });

    test('baixou e conferiu: abre o instalador com o APK', () async {
      source.manifest = manifest(min: 30);
      await c.check();
      await c.update();
      expect(installer.installed, ['/updates/30.apk']);
      expect(c.error, isNull);
    });

    test('SHA-256 divergente: recusa instalar e explica', () async {
      source.manifest = manifest(min: 30);
      store.result = DownloadResult.hashMismatch;
      await c.check();
      await c.update();
      expect(installer.installed, isEmpty);
      expect(c.error, contains('não confere'));
    });

    test('sem permissão de instalar: abre a configuração do Android', () async {
      source.manifest = manifest();
      installer.allowed = false;
      await c.check();
      await c.update();
      expect(installer.settingsOpened, 1);
      expect(installer.installed, isEmpty);
      expect(c.error, contains('Instalar apps desconhecidos'));
    });

    test('aviso opcional some ao dispensar', () async {
      source.manifest = manifest();
      await c.check();
      expect(c.showOptional, isTrue);
      c.dismiss();
      expect(c.showOptional, isFalse);
    });
  });

  group('adaptadores', () {
    test('GitHub: release oficial + update.json; APK precisa ser https; sem release → null', () async {
      final requests = <Uri>[];
      var json = {'versionCode': 30, 'versionName': '0.6.3', 'apk': 'app.apk', 'sha256': sha, 'sizeBytes': 10, 'minVersionCode': 29};
      var status = 200;
      final client = MockClient((r) async {
        requests.add(r.url);
        if (status != 200) return http.Response('', status);
        if (r.url.path.endsWith('/releases/latest')) {
          return http.Response(
              jsonEncode({
                'assets': [
                  {'name': 'update.json', 'browser_download_url': 'https://dl.test/update.json'},
                  {'name': 'app.apk', 'browser_download_url': 'https://dl.test/app.apk'},
                ]
              }),
              200);
        }
        return http.Response(jsonEncode(json), 200);
      });
      final s = GitHubUpdateSource(repo: 'dono/app', apiBase: 'https://api.test', client: client);
      final m = await s.latest();
      expect(requests.first.toString(), 'https://api.test/repos/dono/app/releases/latest');
      expect(m!.apkUrl.toString(), 'https://dl.test/app.apk');
      expect(m.minVersionCode, 29);
      status = 404;
      expect(await s.latest(), isNull);
      status = 500;
      await expectLater(s.latest(), throwsA(anything));
      status = 200;
      json = {...json, 'sizeBytes': -1};
      expect(await s.latest(), isNull);
    });

    test('download confere tamanho e SHA-256; divergente é apagado e não fica para instalar', () async {
      final dir = Directory.systemTemp.createTempSync('upd');
      addTearDown(() => dir.deleteSync(recursive: true));
      final body = utf8.encode('apk-sintetico');
      final good = sha256.convert(body).toString();
      final client = MockClient((_) async => http.Response.bytes(body, 200));
      final store = FileUpdateStore(() async => dir.path, client: client);
      UpdateManifest m(String hash, int size) => UpdateManifest(versionCode: 30, versionName: '0.6.3', apkUrl: apk, sha256: hash, sizeBytes: size);

      expect(await store.fetch(m('b' * 64, body.length)), DownloadResult.hashMismatch);
      expect(dir.listSync(), isEmpty);
      expect(await store.fetch(m(good, body.length - 1)), DownloadResult.tooLarge);
      expect(dir.listSync(), isEmpty);
      expect(await store.fetch(m(good, body.length)), DownloadResult.ok);
      expect(File(store.pathOf(m(good, body.length))).readAsBytesSync(), body);
    });
  });

  group('tela', () {
    setUpAll(loadAppFonts);

    Future<UpdateController> pump(WidgetTester t, UpdateManifest m, {FakeStore? store, FakeInstaller? installer}) async {
      t.view.physicalSize = const Size(400, 860);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final c = UpdateController(source: FakeSource()..manifest = m, store: store ?? FakeStore(), installer: installer ?? FakeInstaller());
      final s = AppServices(now: () => demoNow, signedIn: true);
      addTearDown(s.dispose);
      addTearDown(c.dispose);
      await t.pumpWidget(CasaFuturoApp(services: s, themeMode: ThemeMode.light, updates: c));
      await t.runAsync(c.check);
      await t.pumpAndSettle();
      return c;
    }

    testWidgets('obrigatória: tela cheia bloqueia o app; Atualizar agora; erro e tentar de novo', (t) async {
      final store = FakeStore()..result = DownloadResult.failed;
      final installer = FakeInstaller();
      await pump(t, manifest(min: 30), store: store, installer: installer);
      expect(find.text('Atualização obrigatória'), findsOneWidget);
      // O app por trás não aparece: nem menu nem Registrar.
      expect(find.text('Registrar'), findsNothing);
      expect(find.text('Perfil'), findsNothing);
      await t.tap(find.text('Atualizar agora'));
      await t.pumpAndSettle();
      expect(find.textContaining('Não foi possível baixar'), findsOneWidget);
      store.result = DownloadResult.ok;
      await t.tap(find.text('Tentar de novo'));
      await t.pumpAndSettle();
      expect(installer.installed, ['/updates/30.apk']);
      expect(find.text('Atualização obrigatória'), findsOneWidget);
    });

    testWidgets('opcional: aviso dispensável por cima do app, que continua usável', (t) async {
      await pump(t, manifest());
      expect(find.text('Atualização obrigatória'), findsNothing);
      expect(find.text('Nova versão disponível (0.6.3)'), findsOneWidget);
      expect(find.text('Atualizar'), findsOneWidget);
      expect(find.text('Perfil'), findsWidgets);
      await t.tap(find.byKey(const ValueKey('update-dismiss')));
      await t.pumpAndSettle();
      expect(find.text('Nova versão disponível (0.6.3)'), findsNothing);
    });
  });
}

class FakeSource implements UpdateSource {
  UpdateManifest? manifest;
  bool error = false;
  int calls = 0;
  @override
  Future<UpdateManifest?> latest() async {
    calls++;
    if (error) throw const SocketException('sem rede');
    return manifest;
  }
}

class FakeStore implements UpdateStore {
  DownloadResult result = DownloadResult.ok;
  @override
  Future<DownloadResult> fetch(UpdateManifest m) async => result;
  @override
  String pathOf(UpdateManifest m) => '/updates/${m.versionCode}.apk';
}

class FakeInstaller implements UpdateInstaller {
  int? code = 28;
  bool allowed = true;
  int settingsOpened = 0;
  final installed = <String>[];
  @override
  Future<int?> installedVersionCode() async => code;
  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<void> openPermissionSettings() async => settingsOpened++;
  @override
  Future<void> install(String path) async => installed.add(path);
}
