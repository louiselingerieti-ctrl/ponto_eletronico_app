import 'package:flutter/foundation.dart' show immutable;

/// Conta autenticada (GET /v1/me). Vem do servidor; o app não inventa.
@immutable
class SessionUser {
  const SessionUser({
    required this.accountId,
    required this.email,
    required this.name,
    required this.mustChangePassword,
    required this.sessionExpiresAt,
    this.twoFactorEnabled = false,
  });

  final String accountId;
  final String email;
  final String name;
  final bool mustChangePassword;
  final DateTime sessionExpiresAt;

  /// Verificação em duas etapas ligada (código do app autenticador). A Gestão
  /// no app exige: dá para aprovar ajustes pelo celular.
  final bool twoFactorEnabled;

  String get firstName {
    final t = name.trim();
    if (t.isEmpty) return email.split('@').first;
    return t.split(RegExp(r'\s+')).first;
  }

  String get initials {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return email.isEmpty ? '?' : email[0].toUpperCase();
    final first = parts.first[0];
    final last = parts.length > 1 ? parts.last[0] : '';
    return (first + last).toUpperCase();
  }
}

/// Acesso a um grupo (GET /v1/me/memberships).
@immutable
class Membership {
  const Membership({
    required this.tenantId,
    required this.tenantSlug,
    required this.tenantName,
    required this.tenantActive,
    required this.membershipActive,
    required this.roles,
    this.tenantSuspended = false,
  });

  final String tenantId;
  final String tenantSlug;
  final String tenantName;
  final bool tenantActive;
  final bool membershipActive;
  final List<String> roles;

  /// A organização foi suspensa pela plataforma (tenantStatus suspended).
  final bool tenantSuspended;

  bool get usable => tenantActive && membershipActive;

  /// Bate ponto pelo app ("Meu ponto"): papel `employee`.
  bool get isEmployee => roles.contains('employee');

  static const managementRoles = {'tenant_owner', 'tenant_admin', 'hr', 'manager'};

  /// Gere pessoas (dono, administrador, RH ou gestor): vê a "Gestão" no app.
  /// O que pode fazer em cada pedido continua decidido pelo servidor.
  bool get canManage => roles.any(managementRoles.contains);

  /// O app serve a este acesso: bate ponto, gere, ou os dois.
  bool get usesApp => isEmployee || canManage;
}

/// Falhas de autenticação, já traduzidas para o que a tela precisa mostrar.
/// Nunca carregam senha, cookie ou corpo da resposta.
enum AuthFailure {
  invalidCredentials(
      'E-mail ou senha incorretos. Esqueceu a senha? Toque em Esqueci minha senha.'),
  accountInactive('Esta conta está desativada. Procure o RH.'),
  passwordChangeRequired(
      'Sua senha é temporária. Troque-a pelo portal da empresa antes de usar o app.'),
  noActiveAccess('Sua conta não tem um acesso ativo a uma empresa. Procure o RH.'),
  notEmployee('Este app é só para colaboradores. Para administrar, use o portal.'),
  sessionExpired('Sua sessão terminou. Entre novamente.'),
  rateLimited('Muitas tentativas. Aguarde um minuto e tente de novo.'),
  googleNoAccount(
      'Esta conta do Google não tem cadastro no sistema. Use o e-mail cadastrado pelo RH ou entre com e-mail e senha.'),
  googleNotLinked(
      'Não foi possível vincular esta conta do Google ao seu cadastro. Entre com e-mail e senha.'),
  googleUnavailable('Não foi possível entrar com o Google agora. Entre com e-mail e senha.'),
  googleNotConfigured(
      'O Google não liberou o login para este aplicativo. É um ajuste de configuração: avise quem administra o sistema e, por enquanto, entre com e-mail e senha.'),
  googleNotCompleted(
      'O login com Google não foi concluído. Se você escolheu uma conta e voltou para esta tela, o Google não liberou este aplicativo: entre com e-mail e senha e avise quem administra o sistema.'),
  googleTwoFactor('Esta conta usa verificação em duas etapas: entre com e-mail e senha.'),
  twoFactorInvalidCode('Código inválido. Confira e tente de novo.'),
  twoFactorTooManyAttempts('Muitas tentativas com código errado. Entre de novo com e-mail e senha.'),
  twoFactorExpired('O tempo para digitar o código acabou. Entre de novo com e-mail e senha.'),
  wrongPassword('Senha incorreta.'),
  twoFactorSetupFailed('Não foi possível ligar a verificação agora. Nada foi alterado.'),
  currentPasswordWrong('A senha temporária não confere.'),
  weakPassword('A nova senha precisa ter de 12 a 128 caracteres.'),
  passwordChangeUnavailable(
      'Não foi possível trocar a senha pelo app agora. Tente pelo portal da empresa.'),
  resetRateLimited('Muitas tentativas. Aguarde alguns minutos.'),
  resetUnavailable('O envio de e-mail não está disponível agora. Fale com o RH.'),
  resetFailed('Não foi possível enviar agora. Tente novamente em instantes.'),
  deviceKeyInvalid(
      'A entrada com a digital foi desligada neste celular. Entre com a senha. Depois você pode ativar a digital de novo.'),
  deviceKeyChallengeExpired('O pedido da digital venceu. Tente de novo.'),
  deviceKeyPasswordRequired('Confirme a senha para ativar a digital.'),
  deviceKeyWrongPassword('Senha incorreta.'),
  deviceKeyUnavailable('A entrada com a digital não está disponível agora. Use a senha.'),
  biometricChanged(
      'As digitais deste celular mudaram. Por segurança, entre com a senha. Depois você pode ativar a digital de novo.'),
  biometricLockout(
      'O Android travou o leitor depois de muitas tentativas. Use a senha ou tente de novo mais tarde.'),
  biometricFailed('Não foi possível usar a digital agora. Use a senha ou tente de novo.'),
  network('Sem conexão com o servidor. Verifique a internet e tente de novo.'),
  server('O servidor não respondeu como esperado. Tente de novo em instantes.');

  const AuthFailure(this.message);
  final String message;
}

final class AuthException implements Exception {
  const AuthException(this.failure);
  final AuthFailure failure;
  @override
  String toString() => 'AuthException(${failure.name})';
}


/// A senha conferiu, mas a conta tem verificação em duas etapas: falta o
/// código do app autenticador (ou um código de reserva). Ainda não há sessão.
final class TwoFactorRequired implements Exception {
  const TwoFactorRequired();
  @override
  String toString() => 'TwoFactorRequired';
}
/// Porta de autenticação. Implementações:
/// - `BackendAuthGateway` (lib/integration): backend real, sessão por cookie
///   (provisório até o backend aceitar token para o app — D-AUTH-1);
/// - nenhuma no modo demonstração (sessão simulada em AppServices).
abstract interface class AuthGateway {
  /// Entra com e-mail e senha. A senha não é guardada em lugar nenhum.
  Future<SessionUser> signIn(String email, String password);

  /// Conclui o login com verificação em duas etapas: código de 6 dígitos do
  /// app autenticador. Só vale depois de [signIn] lançar [TwoFactorRequired].
  Future<SessionUser> verifyTotp(String code);

  /// O mesmo, com um código de reserva (cada um vale uma vez).
  Future<SessionUser> verifyBackupCode(String code);

  /// Entra com o ID token que o Google emitiu no aparelho. O servidor confere
  /// a assinatura e só aceita conta JÁ cadastrada (não cria conta).
  Future<SessionUser> signInWithGoogleIdToken(String idToken);

  /// Retoma a sessão guardada no aparelho, se ainda válida no servidor.
  Future<SessionUser?> restore();

  Future<List<Membership>> memberships();

  /// Troca a própria senha (ex.: senha temporária no primeiro acesso).
  /// Encerra as outras sessões da conta. Devolve a conta atualizada.
  Future<SessionUser> changePassword(String currentPassword, String newPassword);

  /// "Esqueci minha senha": pede ao servidor o e-mail com o link (1 hora,
  /// uso único) para a página [redirectTo] do portal. O servidor responde
  /// igual exista ou não a conta. Falhas: network, resetRateLimited,
  /// resetUnavailable, resetFailed.
  Future<void> requestPasswordReset(String email, {required Uri redirectTo});

  /// Encerra a sessão no servidor (quando possível) e apaga do aparelho.
  Future<void> signOut();
}

/// Porta para a identidade do Google no aparelho. Implementação real em
/// lib/integration/google (plugin google_sign_in); nos testes, um falso.
abstract interface class GoogleIdTokenSource {
  /// Abre o seletor de contas do Google e devolve o ID token.
  /// null = o Android informou "cancelado": a pessoa desistiu OU o Google
  /// recusou o app por configuração (o Android não diferencia os dois).
  /// Recusa reconhecível → AuthException(googleNotConfigured); outras falhas
  /// → AuthException(googleUnavailable).
  Future<String?> idToken();

  /// Esquece a conta escolhida, para o seletor aparecer de novo na próxima vez.
  Future<void> signOut();
}

/// Ligar a verificação em duas etapas pelo app.
abstract interface class TwoFactorGateway {
  /// Confere a senha e gera a chave e os códigos de reserva. A verificação só
  /// liga depois de [confirmTwoFactor].
  Future<TwoFactorSetup> enableTwoFactor(String password);

  /// Primeiro código do app autenticador: liga a verificação. O servidor
  /// encerra todas as sessões e abre uma nova para este aparelho.
  Future<void> confirmTwoFactor(String code);
}

/// Segredo da conta: fica só em memória, enquanto a tela está aberta.
class TwoFactorSetup {
  const TwoFactorSetup({required this.totpUri, required this.backupCodes});

  /// otpauth://totp/… (abre no app autenticador).
  final Uri totpUri;
  final List<String> backupCodes;

  /// A chave para digitar no app autenticador.
  String get secret => totpUri.queryParameters['secret'] ?? '';
}

/// Qual código o passo da verificação em duas etapas pede.
enum TwoFactorMode { totp, backup }
