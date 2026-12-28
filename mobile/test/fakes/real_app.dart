import 'package:casa_futuro_colaborador/app/app.dart';
import 'package:casa_futuro_colaborador/app/app_services.dart';
import 'package:casa_futuro_colaborador/app/local_preferences.dart';
import 'package:casa_futuro_colaborador/features/attempts/attempt_models.dart' show AttemptGateway;
import 'package:casa_futuro_colaborador/features/management/management_models.dart';
import 'package:casa_futuro_colaborador/features/presence/presence_models.dart' show GeofenceDevice, PresenceGateway;
import 'package:casa_futuro_colaborador/features/punch/punch_controller.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_auth_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_punch_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/backend_records_gateway.dart';
import 'package:casa_futuro_colaborador/integration/backend/session_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:casa_futuro_colaborador/features/records/certificate_models.dart';

import '../backend_auth_gateway_test.dart' show FakeBackend;
import '../punch_flow_test.dart' show FakePunchServer, FakeLocation, FakeCamera, FakeReminders;
import '../support.dart';
import 'fake_records_server.dart';

/// App no modo REAL contra os servidores falsos, já com login feito.
class RealApp {
  RealApp(this.services, this.auth, this.punch, this.records, this.store);
  final AppServices services;
  final FakeBackend auth;
  final FakePunchServer punch;
  final FakeRecordsServer records;
  final MemorySessionStore store;
}

Future<RealApp> pumpRealApp(WidgetTester t,
    {void Function(FakeBackend, FakePunchServer, FakeRecordsServer)? setup, FakeLocation? location, FakeCamera? camera, CertificatePicker? certificatePicker, Uri? portalUrl, Future<bool> Function(Uri)? openUrl, Future<bool> Function(Uri)? openAuthenticator, ManagementGateway? management, AttemptGateway? attempts, ({GeofenceDevice device, PresenceGateway gateway})? presence, Size size = const Size(400, 1400), bool dark = false, LocalPreferences? preferences}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final base = Uri.parse('https://api.exemplo.test');
  final auth = FakeBackend();
  final punch = FakePunchServer();
  final records = FakeRecordsServer();
  setup?.call(auth, punch, records);
  final store = MemorySessionStore();
  final s = AppServices(
    now: () => demoNow,
    auth: BackendAuthGateway(baseUrl: base, store: store, client: auth.client),
    punch: PunchDeps(
      gateway: BackendPunchGateway(baseUrl: base, store: store, client: punch.client),
      location: location ?? FakeLocation(),
      camera: camera ?? FakeCamera(),
      reminders: FakeReminders(),
      now: () => punch.now,
    ),
    records: BackendRecordsGateway(baseUrl: base, store: store, client: records.client),
    certificatePicker: certificatePicker,
    portalUrl: portalUrl,
    openUrl: openUrl,
    openAuthenticator: openAuthenticator,
    management: management,
    attempts: attempts,
    presence: presence,
    preferences: preferences,
  );
  addTearDown(s.dispose);
  await t.pumpWidget(RepaintBoundary(key: rootKey, child: CasaFuturoApp(services: s, themeMode: dark ? ThemeMode.dark : ThemeMode.light)));
  await s.init();
  await t.pumpAndSettle();
  await t.enterText(find.byType(TextFormField).first, 'ana@casadofuturo.com.br');
  await t.enterText(find.byType(TextFormField).last, 'senha-correta-12');
  await tapText(t, 'Entrar');
  return RealApp(s, auth, punch, records, store);
}
