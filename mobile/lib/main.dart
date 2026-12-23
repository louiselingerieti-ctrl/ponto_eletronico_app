import 'dart:async';

import 'package:flutter/material.dart';

import 'app/app.dart';
import 'app/app_services.dart';
import 'integration/backend/backend_attempt_gateway.dart';
import 'integration/backend/backend_auth_gateway.dart';
import 'features/punch/punch_controller.dart';
import 'integration/backend/backend_config.dart';
import 'integration/backend/backend_http.dart';
import 'integration/backend/backend_management_gateway.dart';
import 'integration/backend/backend_punch_gateway.dart';
import 'integration/backend/backend_presence_gateway.dart';
import 'integration/backend/backend_records_gateway.dart';
import 'integration/backend/session_store.dart';
import 'integration/device/android_biometric_key.dart';
import 'integration/device/android_geofence_device.dart';
import 'integration/device/portal_browser.dart';
import 'integration/device/camera_selfie.dart';
import 'integration/device/device_certificate_picker.dart';
import 'integration/device/geolocator_location_source.dart';
import 'integration/device/local_punch_reminders.dart';
import 'integration/device/secure_preferences.dart';
import 'integration/device/work_manager_refresh.dart';
import 'features/update/update_controller.dart';
import 'integration/google/google_id_token_source.dart';
import 'integration/update/android_update_installer.dart';
import 'integration/update/file_update_store.dart';
import 'integration/update/github_update_source.dart';

/// App do colaborador Casa do Futuro.
/// - Com --dart-define=API_BASE_URL=https://…: login REAL no backend
///   (Android). Sem isso: modo DEMONSTRAÇÃO.
/// - Com --dart-define=GOOGLE_SERVER_CLIENT_ID=… também: botão "Entrar com
///   Google" (só para conta já cadastrada pelo RH).
/// - No modo real, o PONTO é de verdade (+ Registrar): valida a localização
///   (uma leitura, só na hora) → foto → confirmação (tipo decidido pelo servidor), com
///   aviso no horário da escala.
/// - Histórico de detecções, áreas e solicitações continuam SIMULADOS nos
///   dois modos. O registro ainda não é ponto oficial para fins legais.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final base = BackendConfig.baseUrl;
  final googleClientId = BackendConfig.googleServerClientId;
  final store = SecureSessionStore();
  // Um cliente só para todo o servidor: a conexão segura aberta no login serve às demais telas.
  final client = backendHttpClient();
  final auth = base == null ? null : BackendAuthGateway(baseUrl: base, store: store, client: client);
  final punchGateway = base == null ? null : BackendPunchGateway(baseUrl: base, store: store, client: client);
  final services = AppServices(
    auth: auth,
    // Entrar com a digital: a chave fica no Android Keystore.
    deviceKey: auth == null ? null : (key: const AndroidBiometricKey(), gateway: auth),
    punch: punchGateway == null
        ? null
        : PunchDeps(
            gateway: punchGateway,
            location: const GeolocatorLocationSource(),
            camera: CameraSelfie(),
            reminders: LocalPunchReminders(),
            // Alarme em dia com o app fechado (Android).
            alarms: punchGateway,
            background: WorkManagerRefresh(),
          ),
    // Ponto começado e não terminado: as etapas ficam anotadas.
    attempts: base == null ? null : BackendAttemptGateway(baseUrl: base, store: store, client: client),
    google: googleClientId == null ? null : PluginGoogleIdTokenSource(serverClientId: googleClientId),
    records: base == null ? null : BackendRecordsGateway(baseUrl: base, store: store, client: client),
    certificatePicker: DeviceCertificatePicker(),
    portalUrl: BackendConfig.portalUrl,
    openUrl: PortalBrowser.open,
    openAuthenticator: PortalBrowser.openAuthenticator,
    // Gestão (dono, administrador, RH, gestor): decidir pedidos de ajuste.
    management: base == null ? null : BackendManagementGateway(baseUrl: base, store: store, client: client),
    preferences: SecurePreferences(),
    // Chegada ao local (Android): só liga com o aceite da pessoa, no Perfil.
    presence: base == null ? null : (device: const AndroidGeofenceDevice(), gateway: BackendPresenceGateway(baseUrl: base, store: store, client: client)),
  );
  // Atualização pela release oficial do repositório público do app (ver
  // README, "Atualização dentro do app"). Fora do Android não confere.
  final updates = UpdateController(
    source: GitHubUpdateSource(repo: 'louiselingerieti-ctrl/ponto_eletronico_app'),
    store: FileUpdateStore(AndroidUpdateInstaller.updatesDir),
    installer: const AndroidUpdateInstaller(),
  );
  runApp(CasaFuturoApp(services: services, updates: updates));
  unawaited(services.init());
  unawaited(updates.check());
}
