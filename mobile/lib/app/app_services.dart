import 'dart:async';

import 'package:flutter/widgets.dart';

import '../demo/demo_backend.dart';
import '../demo/demo_registration.dart';
import '../features/management/management_controller.dart';
import '../features/management/management_models.dart';
import '../features/punch/lunch_return_controller.dart';
import '../features/punch/punch_controller.dart';
import '../features/attempts/attempt_models.dart' show AttemptGateway;
import '../features/attempts/attempt_trail.dart';
import '../features/attempts/unfinished_controller.dart';
import '../features/presence/presence_controller.dart';
import '../features/presence/presence_models.dart';
import '../features/punch/punch_models.dart' show LinkAttendance, PunchFailure;
import '../features/records/certificate_models.dart';
import '../features/records/records_models.dart';
import '../features/punch/punch_registration.dart';
import '../features/registration/registration_controller.dart';
import '../features/session/device_login.dart';
import '../features/session/session_models.dart';
import '../features/streak/streak_models.dart';
import 'local_preferences.dart';

/// "Meu ponto" (bater ponto) ou "Gestão" (decidir pedidos).
enum AppMode { ponto, management }

/// Sessão do app em dois modos EXPLÍCITOS (nunca há troca silenciosa):
/// - real: [auth] presente → conta do backend (login, nome, empresa);
/// - demonstração: sessão simulada, não autentica.
/// Em ambos, detecções, áreas e solicitações continuam SIMULADAS (o backend
/// ainda não tem essas rotas) e a tela avisa isso no modo real.
class AppServices extends ChangeNotifier {
  AppServices({DateTime Function()? now, bool signedIn = false, this.auth, this.google, PunchDeps? punch, AttemptGateway? attempts, RecordsGateway? records, this.certificatePicker, this.portalUrl, this.openUrl, this.openAuthenticator, LocalPreferences? preferences, ({GeofenceDevice device, PresenceGateway gateway})? presence, ManagementGateway? management, ({BiometricKey key, DeviceKeyGateway gateway})? deviceKey})
      : _now = now,
        _prefs = preferences ?? MemoryPreferences(),
        records = auth != null ? records : null,
        // ignore: prefer_initializing_formals
        _demoSignedIn = signedIn,
        punch = auth != null && punch != null ? PunchController(punch, preferences: preferences) : null,
        presence = auth != null && presence != null ? PresenceController(device: presence.device, gateway: presence.gateway) : null,
        management = auth != null && management != null ? ManagementController(management) : null {
    deviceLogin = auth != null && deviceKey != null
        ? DeviceLoginController(key: deviceKey.key, gateway: deviceKey.gateway, preferences: _prefs)
        : null;
    deviceLogin?.addListener(notifyListeners);
    final trail = this.punch == null || attempts == null
        ? null
        : AttemptTrail(gateway: attempts, preferences: _prefs, owner: _attemptOwner, linkId: () => links.length == 1 ? links.first.employmentLinkId : null, now: punch!.now);
    unfinished = trail == null ? null : UnfinishedController(trail);
    _backend = DemoBackend(now: now)..addListener(notifyListeners);
    if (unfinished != null) registration.addListener(_watchRegistration);
    final p = this.punch;
    lunchReturn = p == null ? null : LunchReturnController(punch: p, records: callRecords, onSent: adjustmentSent);
    this.punch?.addListener(_watchPunch);
    this.presence?.addListener(notifyListeners);
    this.management?.addListener(notifyListeners);
  }

  /// Gestão (dono, administrador, RH, gestor): fila de pedidos de ajuste.
  /// Só no modo real e com o adaptador do servidor.
  final ManagementController? management;

  /// O acesso escolhido bate ponto pelo app ("Meu ponto").
  bool get hasPonto => !realMode || (_membership?.isEmployee ?? false);

  /// O acesso escolhido gere pessoas: mostra a "Gestão".
  bool get canManage => realMode && management != null && (_membership?.canManage ?? false);

  /// A Gestão exige verificação em duas etapas na conta.
  bool get managementLocked => !twoFactorOn;

  /// Verificação em duas etapas ligada na conta.
  bool get twoFactorOn => _user?.twoFactorEnabled ?? false;

  /// Liga a verificação pelo app; null na demonstração.
  TwoFactorGateway? get twoFactorSetup => switch (auth) {
        final TwoFactorGateway g => g,
        _ => null,
      };

  /// Abre a chave (otpauth://) no app autenticador do celular. Sem um app
  /// autenticador (ou sem o canal nativo) devolve false.
  final Future<bool> Function(Uri uri)? openAuthenticator;

  AppMode _mode = AppMode.ponto;

  /// "Meu ponto" ou "Gestão". Quem só gere fica sempre na Gestão.
  AppMode get mode => !hasPonto && canManage ? AppMode.management : (canManage ? _mode : AppMode.ponto);

  void setMode(AppMode m) {
    if (_mode == m) return;
    _mode = m;
    notifyListeners();
    if (m == AppMode.management) _attachManagement();
  }

  /// Busca a fila (para o número no topo e a Gestão), se a conta pode.
  void _attachManagement() {
    final m = _membership;
    if (!canManage || managementLocked || m == null) return;
    unawaited(management?.attach(m.tenantId));
  }

  /// Endereço do portal (PORTAL_URL no build). Opcional: sem ele, vale o de
  /// produção ([defaultPortalUrl]).
  final Uri? portalUrl;

  /// Abre um endereço https no navegador do celular (canal nativo). Sem ele
  /// (testes, fora do Android) devolve false e a tela copia o link.
  final Future<bool> Function(Uri url)? openUrl;

  /// Portal desta instalação: o do build ou o de produção.
  Uri get portal => portalUrl ?? defaultPortalUrl;

  /// Endereço de uma página do portal.
  Uri portalPage(String path) {
    final p = Uri.parse(path);
    return portal.replace(path: '${portal.path}${p.path}', query: p.hasQuery ? p.query : null);
  }

  /// Abre uma página do portal; false quando não deu (a tela copia o link).
  Future<bool> openPortal(String path) async {
    final open = openUrl;
    return open == null ? false : open(portalPage(path));
  }

  /// Portal de produção: destino do link de "Esqueci minha senha" quando o
  /// build não traz PORTAL_URL (e dos botões do Perfil).
  static final defaultPortalUrl = Uri.parse('https://ponto.margemshop.com.br');

  /// Página do portal que o link do e-mail abre para criar a senha nova.
  Uri get passwordResetRedirect {
    final p = portalUrl ?? defaultPortalUrl;
    return p.replace(path: '${p.path}/redefinir-senha');
  }

  /// "Esqueci minha senha". No modo real pede o e-mail ao servidor (lança
  /// [AuthException]); na demonstração só simula o envio.
  Future<void> requestPasswordReset(String email) async {
    final a = auth;
    if (a == null) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return;
    }
    await a.requestPasswordReset(email, redirectTo: passwordResetRedirect);
  }

  /// Histórico, comprovantes e solicitações do servidor. Só no modo real.
  final RecordsGateway? records;

  /// Câmera, galeria e arquivos para o documento. null = o envio não aparece.
  final CertificatePicker? certificatePicker;

  /// Vínculos (empresa/estabelecimento) da pessoa, vindos de /v1/me/attendance.
  List<LinkAttendance> get links => punch?.attendance?.links ?? const [];

  String? _linkId;

  /// O vínculo escolhido (o primeiro, se a pessoa não escolheu outro).
  LinkAttendance? get link {
    final ls = links;
    if (ls.isEmpty) return null;
    return ls.where((l) => l.employmentLinkId == _linkId).firstOrNull ?? ls.first;
  }

  void chooseLink(String employmentLinkId) {
    _linkId = employmentLinkId;
    notifyListeners();
    unawaited(_loadPhoto());
    unawaited(_loadScore());
    _attachPresence();
  }

  /// Foto da ficha (a do reconhecimento facial) para o avatar. Só em
  /// memória durante a sessão; null = mostrar as iniciais.
  ProfilePhoto? get photo => _photo;
  ProfilePhoto? _photo;

  /// Organização e vínculo da foto já buscada (ou em busca).
  String? _photoKey;

  /// Busca a foto do vínculo atual uma vez por sessão; [force] busca de
  /// novo (puxar para atualizar). Sem foto, servidor sem a rota ou qualquer
  /// falha: nada na tela, ficam as iniciais (falha numa nova busca mantém a
  /// foto que já estava na tela).
  Future<void> _loadPhoto({bool force = false}) async {
    final g = records;
    final m = _membership;
    final l = link;
    if (g == null || m == null || l == null) return;
    final key = '${m.tenantId}/${l.employmentLinkId}';
    if (!force && key == _photoKey) return;
    if (key != _photoKey) _photo = null;
    _photoKey = key;
    final gen = generation;
    try {
      final p = await g.myPhoto(m.tenantId, l.employmentLinkId);
      if (gen != generation || _photoKey != key) return;
      _photo = p;
    } catch (_) {
      return;
    }
    notifyListeners();
  }

  // ---- Ofensiva e assiduidade (só modo real) ----

  final LocalPreferences _prefs;

  /// Chave da escolha "desligar a ofensiva", por conta (o aparelho pode ser
  /// usado por mais de uma pessoa). Ligada por padrão.
  String? get _streakKey {
    final u = _user;
    return u == null ? null : 'cdf.streak.hidden.${u.accountId}';
  }

  bool _streakOn = true;

  /// A escolha guardada já foi lida: a busca da ofensiva espera por ela
  /// (desligada não busca nada).
  Future<void> _streakReady = Future<void>.value();

  /// A pessoa quer ver o sol e a assiduidade (Perfil → Ofensiva e assiduidade).
  bool get streakEnabled => _streakOn;

  AttendanceScore? _score;
  String? _scoreKey;

  /// A ofensiva e o score do mês do vínculo atual. null = desligada, ainda
  /// buscando, servidor sem a rota ou falha: nada aparece no Início.
  AttendanceScore? get attendanceScore => _streakOn ? _score : null;

  /// A pessoa já abriu "Como a nota é calculada" (por conta). Até abrir, o
  /// ícone ao lado da nota pisca de leve ao entrar na tela.
  String? get _scoreHelpKey {
    final u = _user;
    return u == null ? null : 'cdf.scoreHelp.seen.${u.accountId}';
  }

  /// Começa como visto: sem a leitura guardada (ou se ela falhar) nada pisca.
  bool _scoreHelpSeen = true;
  bool get scoreHelpSeen => _scoreHelpSeen;

  Future<void> markScoreHelpSeen() async {
    if (_scoreHelpSeen) return;
    _scoreHelpSeen = true;
    notifyListeners();
    final key = _scoreHelpKey;
    if (key == null) return;
    try {
      await _prefs.write(key, '1');
    } catch (_) {
      // Melhor esforço: vale nesta sessão mesmo sem gravar.
    }
  }

  Future<void> _loadStreakPreference() async {
    final key = _streakKey;
    if (key == null) return;
    try {
      _streakOn = await _prefs.read(key) == null;
    } catch (_) {
      _streakOn = true;
    }
    final helpKey = _scoreHelpKey;
    try {
      _scoreHelpSeen = helpKey == null || await _prefs.read(helpKey) != null;
    } catch (_) {
      _scoreHelpSeen = true;
    }
    notifyListeners();
    unawaited(_loadScore());
  }

  /// Liga ou desliga só a tela. A apuração para o RH continua igual.
  Future<void> setStreakEnabled(bool on) async {
    _streakOn = on;
    notifyListeners();
    final key = _streakKey;
    if (key != null) {
      try {
        await _prefs.write(key, on ? null : '1');
      } catch (_) {
        // Melhor esforço: vale nesta sessão mesmo sem gravar.
      }
    }
    if (on) await _loadScore(force: true);
  }

  /// Busca a ofensiva do vínculo atual quando muda o vínculo, o dia ou os
  /// pontos de hoje (registrar acende o sol); [force] busca de novo (puxar
  /// para atualizar). Falha ou servidor sem a rota: mantém o que já estava.
  Future<void> _loadScore({bool force = false}) async {
    await _streakReady;
    final g = records;
    final m = _membership;
    final l = link;
    if (!_streakOn || g == null || m == null || l == null) return;
    final owner = '${m.tenantId}/${l.employmentLinkId}/';
    final key = '$owner${punch?.attendance?.today}/${l.punchesToday.map((p) => '${p.id}:${p.status}').join(',')}';
    if (!force && key == _scoreKey) return;
    final previous = _scoreKey;
    if (previous == null || !previous.startsWith(owner)) _score = null;
    _scoreKey = key;
    final gen = generation;
    try {
      final s = await g.myAttendanceScore(m.tenantId, l.employmentLinkId);
      if (gen != generation || _scoreKey != key) return;
      _score = s;
    } catch (_) {
      return;
    }
    notifyListeners();
  }

  /// Quantos pedidos de correção esta sessão já enviou. A lista de
  /// solicitações observa este número para se recarregar e avisar, venha
  /// o pedido dela mesma ou do "Relatar um problema" do Registrar.
  int get adjustmentsSent => _adjustmentsSent;
  int _adjustmentsSent = 0;
  void adjustmentSent() {
    _adjustmentsSent++;
    notifyListeners();
    unawaited(unfinished?.refresh());
  }

  /// Chama o servidor pela organização atual. Organização suspensa leva à
  /// tela própria; sessão encerrada tira a pessoa do app. Relança a falha
  /// para a tela mostrar o aviso.
  Future<T> callRecords<T>(Future<T> Function(RecordsGateway gateway, String tenantId) call) async {
    final g = records;
    final m = _membership;
    if (g == null) throw const RecordsException(RecordsFailure.server);
    if (m == null) throw const RecordsException(RecordsFailure.sessionExpired);
    try {
      return await call(g, m.tenantId);
    } on RecordsException catch (e) {
      if (e.failure == RecordsFailure.tenantSuspended) markSuspended();
      if (e.failure == RecordsFailure.sessionExpired) unawaited(_endSession(AuthFailure.sessionExpired));
      rethrow;
    }
  }

  /// O ponto de hoje mudou: as telas que dependem dos vínculos (histórico,
  /// solicitações) acompanham. Organização suspensa com o app aberto leva à
  /// tela própria.
  void _watchPunch() {
    if (punch?.error == PunchFailure.tenantSuspended) return markSuspended();
    notifyListeners();
    unawaited(_loadPhoto());
    unawaited(_loadScore());
    _attachPresence();
    _refreshUnfinished();
    unawaited(lunchReturn?.refresh());
  }

  /// Organizações suspensas que impedem o uso do app (tela "Acesso
  /// suspenso"). A sessão continua aberta só para a pessoa poder sair.
  List<String>? _suspended;
  bool get suspended => _suspended != null;
  List<String> get suspendedTenants => _suspended ?? const [];

  /// 403 tenant_suspended em qualquer chamada da organização atual.
  void markSuspended() {
    if (_suspended != null || !realMode) return;
    final m = _membership;
    _suspended = m == null ? const [] : [m.tenantName];
    notifyListeners();
  }

  /// Ponto REAL (localização + selfie). Só existe no modo real e quando o
  /// build trouxe os adaptadores do aparelho; na demonstração é null.
  final PunchController? punch;

  /// Chegada ao local (Android, modo real): o celular anota quando entra e sai
  /// da área de trabalho, com o aceite da pessoa. Só apoio ao RH na batida
  /// esquecida; não é marcação.
  final PresenceController? presence;

  /// Liga a chegada ao local ao vínculo e ao dia atuais (e às áreas dele).
  void _attachPresence() {
    final p = presence;
    final m = _membership;
    final l = link;
    final today = punch?.attendance?.today;
    if (p == null || m == null || l == null || today == null) return;
    unawaited(p.attach(tenantId: m.tenantId, employmentLinkId: l.employmentLinkId, areas: l.areas, today: today));
  }

  /// Ponto começado e não terminado: anota as etapas do + Registrar e lembra a
  /// pessoa no início. null na demonstração.
  late final UnfinishedController? unfinished;

  /// A volta do almoço que a pessoa esqueceu de bater. null na demonstração.
  late final LunchReturnController? lunchReturn;

  AttemptOwner? _attemptOwner() {
    final u = _user, m = _membership;
    return u == null || m == null || !m.isEmployee ? null : (accountId: u.accountId, tenantId: m.tenantId);
  }

  RegStep _lastRegStep = RegStep.idle;
  Object? _attemptsReadFor;

  /// Saiu do + Registrar ou gravou o ponto: confere se algo ficou pela metade.
  void _watchRegistration() {
    final step = registration.step;
    if (step == _lastRegStep) return;
    _lastRegStep = step;
    if (step == RegStep.idle || step == RegStep.done) unawaited(unfinished?.refresh());
  }

  /// A cada leitura nova da jornada, fora de um registro em andamento.
  void _refreshUnfinished() {
    final a = punch?.attendance;
    if (a == null || identical(a, _attemptsReadFor) || registration.step != RegStep.idle) return;
    _attemptsReadFor = a;
    unawaited(unfinished?.refresh());
  }

  /// + Registrar: localização → foto → confirmação (o tipo vem do servidor). Real com
  /// [punch]; simulado na demonstração; indisponível (porta null) no modo
  /// real sem os adaptadores do aparelho. Nunca mistura os dois.
  late final RegistrationController registration = RegistrationController(
    switch ((realMode, punch)) {
      (false, _) => DemoRegistrationPort(() => _backend),
      (true, final PunchController p?) => PunchRegistrationPort(p, now: p.now),
      (true, null) => null,
    },
    trail: unfinished?.trail,
  );

  final DateTime Function()? _now;
  final AuthGateway? auth;
  bool get realMode => auth != null;

  /// Identidade do Google no aparelho; só existe no modo real e quando o
  /// build informou o client ID.
  final GoogleIdTokenSource? google;
  bool get googleAvailable => realMode && google != null;

  late DemoBackend _backend;
  DemoBackend get backend => _backend;

  bool _demoSignedIn;
  SessionUser? _user;
  SessionUser? get user => _user;
  Membership? _membership;
  Membership? get membership => _membership;
  List<Membership> _choices = const [];

  /// Mais de um acesso ativo: a pessoa escolhe explicitamente.
  List<Membership> get pendingChoices => _membership == null ? _choices : const [];

  bool get signedIn => realMode ? (_user != null && _membership != null) : _demoSignedIn;

  bool _busy = false;
  bool get authenticating => _busy;

  bool _restoring = false;
  bool get restoring => _restoring;

  AuthFailure? _failure;
  AuthFailure? get lastFailure => _failure;

  /// Incrementa a cada saída: o shell é recriado e nada da conta anterior
  /// passa para a próxima pessoa.
  int generation = 0;

  // ---- Contexto mostrado nas telas ----

  String get fullName => realMode ? (_user?.name ?? '') : _backend.profile.fullName;
  String get firstName => realMode ? (_user?.firstName ?? '') : _backend.profile.firstName;
  String get initials => realMode ? (_user?.initials ?? '') : _backend.profile.initials;
  String get companyName => realMode ? (_membership?.tenantName ?? '') : _backend.profile.company;
  String? get email => _user?.email;

  // ---- Entrar com a digital (Android, modo real) ----

  /// Quem entra com a digital neste celular. null = demonstração ou build sem
  /// o adaptador.
  late final DeviceLoginController? deviceLogin;

  bool _deviceInvite = false;

  /// Convite para ativar a digital: uma vez por conta, logo depois de entrar
  /// de outro jeito. true = quem chamou mostra o convite agora.
  bool takeDeviceInvite() {
    final u = _user;
    if (!_deviceInvite || u == null) return false;
    _deviceInvite = false;
    unawaited(deviceLogin?.markInvited(u));
    return true;
  }

  static AuthFailure? _biometricFailure(BiometricException e) => switch (e.failure) {
        BiometricFailure.cancelled => null,
        BiometricFailure.changed => AuthFailure.biometricChanged,
        BiometricFailure.lockout => AuthFailure.biometricLockout,
        BiometricFailure.failed => AuthFailure.biometricFailed,
      };

  /// Entra com a digital. Cancelar não mostra aviso.
  Future<bool> signInWithDeviceKey() async {
    final d = deviceLogin;
    if (d == null || _busy) return false;
    _busy = true;
    _failure = null;
    notifyListeners();
    try {
      return await _afterAuth(await d.signIn(), invite: false);
    } on BiometricException catch (e) {
      _failure = _biometricFailure(e);
      return false;
    } on AuthException catch (e) {
      _failure = e.failure;
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Ativa a digital para a conta logada. Devolve o aviso a mostrar (null =
  /// ativou ou a pessoa desistiu).
  Future<String?> activateDeviceLogin(AskPassword askPassword) async {
    final d = deviceLogin;
    final u = _user;
    if (d == null || u == null) return null;
    try {
      await d.activate(u, askPassword: askPassword);
      return null;
    } on BiometricException catch (e) {
      return _biometricFailure(e)?.message;
    } on AuthException catch (e) {
      if (e.failure == AuthFailure.sessionExpired || e.failure == AuthFailure.accountInactive) {
        await _endSession(e.failure);
      }
      return e.failure.message;
    }
  }

  // ---- Ciclo da sessão ----

  /// Retoma a sessão guardada (modo real). Falha de rede não apaga a sessão.
  Future<void> init() async {
    final a = auth;
    if (a == null) return;
    _restoring = true;
    notifyListeners();
    try {
      await deviceLogin?.load();
      final u = await a.restore();
      if (u != null) await _afterAuth(u, invite: false);
    } on AuthException catch (e) {
      _failure = e.failure;
    } finally {
      _restoring = false;
      notifyListeners();
    }
  }

  /// Entra. Retorna true quando a pessoa pode seguir para o app.
  Future<bool> signIn({String email = '', String password = ''}) async {
    if (_busy) return false;
    _busy = true;
    _failure = null;
    notifyListeners();
    try {
      final a = auth;
      if (a == null) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        _demoSignedIn = true;
        return true;
      }
      final u = await a.signIn(email, password);
      return await _afterAuth(u);
    } on TwoFactorRequired {
      _twoFactorViaGoogle = false;
      _twoFactor = TwoFactorMode.totp;
      return false;
    } on AuthException catch (e) {
      _failure = e.failure;
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// O primeiro passo foi o Google (muda só o texto da tela do código).
  bool _twoFactorViaGoogle = false;
  bool get twoFactorViaGoogle => _twoFactorViaGoogle;

  /// Verificação em duas etapas: a senha ou o Google conferiu e falta o código. null =
  /// passo do e-mail e senha.
  TwoFactorMode? _twoFactor;
  TwoFactorMode? get twoFactorStep => _twoFactor;

  /// Alterna entre o código do app e um código de reserva.
  void useBackupCode(bool on) {
    if (_twoFactor == null) return;
    _twoFactor = on ? TwoFactorMode.backup : TwoFactorMode.totp;
    _failure = null;
    notifyListeners();
  }

  /// "Voltar e entrar com outra conta".
  void cancelTwoFactor() {
    _twoFactor = null;
    _failure = null;
    notifyListeners();
  }

  /// Confere o código. Código errado mantém o passo; tentativas demais ou
  /// passo vencido voltam ao e-mail e senha (o servidor descartou a senha).
  Future<bool> verifyTwoFactor(String code) async {
    final a = auth;
    final mode = _twoFactor;
    if (a == null || mode == null || _busy) return false;
    _busy = true;
    _failure = null;
    notifyListeners();
    try {
      final u = mode == TwoFactorMode.totp ? await a.verifyTotp(code) : await a.verifyBackupCode(code);
      _twoFactor = null;
      return await _afterAuth(u);
    } on AuthException catch (e) {
      _failure = e.failure;
      if (e.failure == AuthFailure.twoFactorTooManyAttempts || e.failure == AuthFailure.twoFactorExpired) {
        _twoFactor = null;
      }
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// Entra com a conta do Google do aparelho. Se o Google devolver
  /// "cancelado", a tela avisa que o login não foi concluído. Se a conta
  /// escolhida não puder entrar, ela é esquecida para a pessoa poder escolher
  /// outra.
  Future<bool> signInWithGoogle() async {
    final a = auth;
    final g = google;
    if (a == null || g == null || _busy) return false;
    _busy = true;
    _failure = null;
    notifyListeners();
    var entered = false;
    try {
      final token = await g.idToken();
      if (token == null) {
        // "Cancelado" pode ser desistência ou recusa do Google por
        // configuração; o aviso cobre os dois sem afirmar o que não se sabe.
        _failure = AuthFailure.googleNotCompleted;
        return false;
      }
      entered = await _afterAuth(await a.signInWithGoogleIdToken(token));
      return entered;
    } on TwoFactorRequired {
      _twoFactorViaGoogle = true;
      _twoFactor = TwoFactorMode.totp;
      return false;
    } on AuthException catch (e) {
      _failure = e.failure;
      return false;
    } finally {
      if (!entered && !needsPasswordChange) await _forgetGoogle();
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> _forgetGoogle() async {
    try {
      await google?.signOut();
    } catch (_) {
      // Melhor esforço: no pior caso o Google reaproveita a última conta.
    }
  }

  /// Conta autenticada com senha temporária: precisa criar a nova senha no
  /// app antes de seguir. A sessão continua aberta só para isso.
  SessionUser? _passwordChangeFor;
  bool get needsPasswordChange => _passwordChangeFor != null;
  String get passwordChangeFirstName => _passwordChangeFor?.firstName ?? '';

  Future<bool> changePassword(String current, String next) async {
    final a = auth;
    if (a == null || _passwordChangeFor == null || _busy) return false;
    _busy = true;
    _failure = null;
    notifyListeners();
    try {
      final u = await a.changePassword(current, next);
      _passwordChangeFor = null;
      if (u.mustChangePassword) {
        // O servidor não confirmou a troca: não entra.
        _failure = AuthFailure.passwordChangeUnavailable;
        await a.signOut();
        return false;
      }
      return await _afterAuth(u);
    } on AuthException catch (e) {
      _failure = e.failure;
      if (e.failure == AuthFailure.sessionExpired) _passwordChangeFor = null;
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// O app serve ao acesso: bate ponto, ou gere (com a Gestão disponível).
  bool _servedByApp(Membership m) => m.isEmployee || (m.canManage && management != null);

  /// Acessos ativos em organização suspensa pela plataforma.
  static List<String> _suspendedNames(List<Membership> all) =>
      [for (final m in all.where((m) => m.membershipActive && m.tenantSuspended)) m.tenantName];

  Future<bool> _afterAuth(SessionUser u, {bool invite = true}) async {
    final a = auth!;
    if (u.mustChangePassword) {
      _passwordChangeFor = u;
      return false;
    }
    final List<Membership> all;
    try {
      all = await a.memberships();
    } on AuthException catch (e) {
      await a.signOut();
      _failure = e.failure;
      return false;
    }
    final inviteToDigital = invite && (await deviceLogin?.shouldInvite(u) ?? false);
    final active = all.where((m) => m.usable).toList();
    final suspendedNow = _suspendedNames(all);
    if (active.isEmpty && suspendedNow.isNotEmpty) {
      // Como no portal: a pessoa vê o motivo e pode sair; nada foi apagado.
      _user = u;
      _suspended = suspendedNow;
      return false;
    }
    if (active.isEmpty) {
      await a.signOut();
      _failure = AuthFailure.noActiveAccess;
      return false;
    }
    // Entram os acessos que o app serve: bater ponto e/ou gerir.
    final ms = active.where(_servedByApp).toList();
    if (ms.isEmpty) {
      await a.signOut();
      _failure = AuthFailure.notEmployee;
      return false;
    }
    _user = u;
    _choices = ms;
    _membership = ms.length == 1 ? ms.single : null;
    final chosen = _membership;
    if (chosen != null && chosen.isEmployee) unawaited(punch?.load(chosen.tenantId, accountId: u.accountId));
    _attachManagement();
    _streakReady = _loadStreakPreference();
    _deviceInvite = inviteToDigital;
    return true;
  }

  bool _refreshing = false;

  /// "Puxar para atualizar": busca de novo no servidor a conta, o acesso e o
  /// ponto de hoje. Devolve o aviso a mostrar se não deu certo (null = ok).
  /// Falha de rede não mexe em nada; sessão encerrada ou acesso retirado no
  /// servidor tiram a pessoa do app, com o motivo na tela de login.
  /// Na demonstração não há o que buscar: as telas já mostram o estado atual.
  Future<String?> refresh() async {
    final a = auth;
    if (a == null) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      return null;
    }
    final current = _membership;
    if (_refreshing || _busy || current == null) return null;
    _refreshing = true;
    try {
      final u = await a.restore();
      if (u == null) return await _endSession(AuthFailure.sessionExpired);
      final all = await a.memberships();
      final ms = all.where((m) => m.usable && _servedByApp(m)).toList();
      final same = ms.where((m) => m.tenantId == current.tenantId).firstOrNull;
      if (same == null) {
        if (all.any((m) => m.tenantId == current.tenantId && m.membershipActive && m.tenantSuspended)) {
          markSuspended();
          return null;
        }
        return await _endSession(AuthFailure.noActiveAccess);
      }
      _user = u;
      _choices = ms;
      _membership = same;
      notifyListeners();
      if (canManage && !managementLocked) await management?.attach(same.tenantId, force: true);
      if (!same.isEmployee) return management?.error?.message;
      await punch?.refresh();
      // Não dependem um do outro: juntos, levam o tempo do mais demorado.
      await Future.wait([_loadPhoto(force: true), _loadScore(force: true), if (presence case final p?) p.refresh()]);
      final e = punch?.error;
      return e?.message;
    } on AuthException catch (e) {
      return switch (e.failure) {
        AuthFailure.sessionExpired || AuthFailure.accountInactive => await _endSession(e.failure),
        _ => e.failure.message,
      };
    } finally {
      _refreshing = false;
    }
  }

  /// Sai do app porque o servidor encerrou a sessão ou retirou o acesso.
  Future<String?> _endSession(AuthFailure why) async {
    await signOut();
    _failure = why;
    notifyListeners();
    return null;
  }

  void chooseMembership(Membership m) {
    if (!_choices.contains(m)) return;
    _membership = m;
    _mode = AppMode.ponto;
    management?.reset();
    if (m.isEmployee) unawaited(punch?.load(m.tenantId, accountId: _user?.accountId));
    _attachManagement();
    notifyListeners();
  }

  /// Sai: encerra a sessão no servidor quando possível, apaga do aparelho e
  /// descarta os dados da demonstração (ver BackendAuthGateway.signOut).
  Future<void> signOut() async {
    registration.discard();
    await auth?.signOut();
    await _forgetGoogle();
    await punch?.reset();
    await presence?.reset();
    management?.reset();
    unfinished?.reset();
    lunchReturn?.reset();
    _attemptsReadFor = null;
    _mode = AppMode.ponto;
    _backend
      ..removeListener(notifyListeners)
      ..dispose();
    _backend = DemoBackend(now: _now)..addListener(notifyListeners);
    _demoSignedIn = false;
    _user = null;
    _membership = null;
    _choices = const [];
    _passwordChangeFor = null;
    _failure = null;
    _suspended = null;
    _linkId = null;
    _photo = null;
    _photoKey = null;
    _score = null;
    _scoreKey = null;
    _scoreHelpSeen = true;
    _streakOn = true;
    _streakReady = Future<void>.value();
    _twoFactor = null;
    _deviceInvite = false;
    generation++;
    notifyListeners();
  }

  @override
  void dispose() {
    registration.dispose();
    punch?.dispose();
    management?.dispose();
    presence?.dispose();
    unfinished?.dispose();
    lunchReturn?.dispose();
    deviceLogin?.dispose();
    _backend.dispose();
    super.dispose();
  }
}

class AppScope extends InheritedNotifier<AppServices> {
  const AppScope({super.key, required AppServices services, required super.child})
      : super(notifier: services);

  static AppServices of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  static DemoBackend backendOf(BuildContext context) => of(context).backend;
}
