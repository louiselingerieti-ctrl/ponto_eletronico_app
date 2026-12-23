import 'package:flutter/foundation.dart' show immutable;

/// Alertas por e-mail da própria pessoa (GET/PUT /v1/me/notification-preferences,
/// com X-Tenant-Id). Textos, grupos e filtro iguais aos do portal
/// (src/features/notifications/api.ts e pages/EmailAlertsPage.vue).

/// Um tipo de aviso. O código fica como texto: tipo novo no servidor não
/// quebra a tela (cai em "Outros").
@immutable
class EmailAlert {
  const EmailAlert({required this.kind, required this.label, required this.audience, required this.mandatory, required this.enabled});
  final String kind;
  final String label;

  /// employee, hr ou account.
  final String audience;
  final bool mandatory;
  final bool enabled;
}

/// Só o que a própria pessoa pode escolher: sem os avisos do RH e sem os
/// obrigatórios (não desligáveis), como a página do portal.
bool emailAlertChoosable(EmailAlert a) => !a.mandatory && a.audience != 'hr';

/// Uma frase curta do que é cada aviso (KIND_HINT do portal).
const _hints = <String, String>{
  'punch.receipt': 'A confirmação das batidas registradas: uma por batida ou um resumo no fim do dia, conforme a empresa.',
  'punch.unfinished': 'Quando você começa a bater o ponto no app ou no portal e não termina. Sai 10 minutos depois, se não houver ponto.',
  'punch.code_used': 'Quando alguém bate o ponto com o seu código no tablet. Se não foi você, avise o RH.',
  'punch.late_sync': 'Quando uma batida feita no tablet chega ao sistema bem depois do horário em que foi feita.',
  'attendance.missed_entry': 'Quando passa o horário de entrada e ainda não há batida.',
  'attendance.missing_exit': 'Quando o dia fica sem a batida de saída.',
  'attendance.short_break': 'Quando o intervalo de descanso no meio do dia fica menor que o mínimo.',
  'attendance.short_rest': 'Quando o descanso entre um dia de trabalho e o outro fica menor que 11 horas.',
  'attendance.long_day': 'Quando o dia passa de 10 horas de trabalho.',
  'adjustment.requested': 'Quando chega um pedido de ajuste do ponto para decidir.',
  'adjustment.decided': 'Quando um pedido de ajuste é aprovado ou recusado.',
  'hour_bank.expiring': 'Quando um crédito do banco de horas vence nos próximos 30 dias.',
  'hour_bank.expired': 'Quando um crédito venceu e virou hora extra a pagar.',
  'hour_bank.monthly': 'Todo dia 1º: o saldo e as horas do mês anterior.',
  'hour_bank.team_expiring': 'Todo dia 1º: quem da equipe tem crédito vencendo no mês.',
  'account.welcome': 'Quando o acesso ao portal é criado, com o caminho para criar a senha.',
  'security.password_changed': 'Quando a senha da conta é trocada.',
  'security.two_factor_released': 'Quando o RH desliga a verificação em duas etapas da conta, a pedido da pessoa.',
  'security.email_changed': 'Quando o e-mail do cadastro é trocado.',
  'security.new_login': 'Quando alguém entra na conta por um aparelho novo.',
  'face.enabled': 'Quando o reconhecimento facial passa a valer.',
  'face.removed': 'Quando o reconhecimento facial é removido.',
  'schedule.changed': 'Quando a escala de trabalho é atribuída, trocada ou cancelada.',
  'leave.registered': 'Quando um afastamento ou férias é registrado, alterado ou cancelado.',
  'employment.terminated': 'Quando o vínculo termina, com a orientação para pedir os documentos ao RH.',
  'digest.daily': 'Todo dia, no horário escolhido: faltas, atrasos e tablets sem contato.',
  'device.offline': 'Quando um tablet de ponto fica sem contato por muito tempo.',
};

String? emailAlertHint(String kind) => _hints[kind];

/// Grupos na ordem fixa do portal.
const _groups = <(String, List<String>)>[
  ('Batidas', ['punch.']),
  ('Jornada', ['attendance.']),
  ('Pedidos de ajuste', ['adjustment.']),
  ('Banco de horas', ['hour_bank.']),
  ('Conta e segurança', ['account.', 'security.', 'face.', 'employment.']),
  ('Escala e afastamentos', ['schedule.', 'leave.']),
  ('Resumos e tablets (para o RH)', ['digest.', 'device.']),
];

@immutable
class EmailAlertGroup {
  const EmailAlertGroup(this.title, this.items);
  final String title;
  final List<EmailAlert> items;
}

/// Os avisos que a pessoa escolhe, agrupados; grupo vazio some; tipo
/// desconhecido vai para "Outros".
List<EmailAlertGroup> groupEmailAlerts(Iterable<EmailAlert> items) {
  final buckets = [for (var i = 0; i <= _groups.length; i++) <EmailAlert>[]];
  for (final a in items.where(emailAlertChoosable)) {
    final i = _groups.indexWhere((g) => g.$2.any(a.kind.startsWith));
    buckets[i == -1 ? _groups.length : i].add(a);
  }
  return [
    for (var i = 0; i <= _groups.length; i++)
      if (buckets[i].isNotEmpty) EmailAlertGroup(i == _groups.length ? 'Outros' : _groups[i].$1, List.unmodifiable(buckets[i])),
  ];
}
