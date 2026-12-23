/// Motivos de ausência que a pessoa comprova com documento, o papel de cada um
/// e o que a CLT garante (arts. 392 e 473; paternidade pela Lei 15.371/2026).
/// O prazo só informa: a convenção coletiva pode dar mais dias, então nunca
/// bloqueia. O portal tem a mesma lista em src/features/certificates/kinds.ts.
enum CertificateKind {
  sickLeave('sick_leave', health, 'Atestado médico', 'Atestado', 'A folha inteira, com a data e a assinatura legíveis.'),
  workAccident('work_accident', health, 'Acidente de trabalho', 'Atestado ou CAT', 'O atestado médico ou a CAT, com a data do acidente.'),
  bloodDonation('blood_donation', health, 'Doação de sangue', 'Declaração do hemocentro', 'A declaração com a data da doação.', LegalTerm('1 dia a cada 12 meses de trabalho', 1)),
  cancerScreening('cancer_screening', health, 'Exame preventivo de câncer', 'Comprovante do exame', 'O comprovante com a data do exame.', LegalTerm('até 3 dias a cada 12 meses', 3)),
  bereavement('bereavement', family, 'Falecimento de familiar', 'Certidão de óbito', 'Se a certidão ainda não saiu, vale a declaração de óbito.',
      LegalTerm('até 2 dias seguidos: cônjuge, pais, avós, filhos, netos, irmãos ou dependente', 2)),
  marriage('marriage', family, 'Casamento', 'Certidão de casamento', 'A certidão com a data do casamento.', LegalTerm('até 3 dias seguidos', 3)),
  // O prazo depende da data: ver termFor.
  paternity('paternity', family, 'Licença-paternidade', 'Certidão ou atestado',
      'Antes do parto, vale o atestado com a data provável. Depois, a certidão de nascimento ou o termo de guarda.'),
  maternity('maternity', family, 'Licença-maternidade', 'Atestado ou certidão', 'O atestado médico, a certidão de nascimento ou o termo de guarda.', LegalTerm('120 dias', 120)),
  childAppointment('child_appointment', family, 'Consulta de filho de até 6 anos', _companion, _companionHelp, LegalTerm('1 dia por ano', 1)),
  pregnancyAppointment('pregnancy_appointment', family, 'Consulta da esposa ou companheira grávida', _companion, _companionHelp, LegalTerm('o tempo necessário, em até 6 consultas ou exames')),
  courtAppearance('court_appearance', civic, 'Comparecimento à Justiça', 'Intimação ou declaração', 'A intimação ou a declaração de comparecimento.', LegalTerm('o tempo necessário')),
  entranceExam('entrance_exam', civic, 'Prova de vestibular', 'Comprovante da prova', 'A inscrição ou a declaração de presença, com a data da prova.', LegalTerm('os dias de prova')),
  voterRegistration('voter_registration', civic, 'Alistamento eleitoral', 'Comprovante do cartório', 'O comprovante do cartório eleitoral.', LegalTerm('até 2 dias', 2)),
  militaryService('military_service', civic, 'Serviço militar', 'Comprovante da junta', 'O comprovante da junta militar, com a data.', LegalTerm('o tempo necessário'));

  const CertificateKind(this.wire, this.group, this.label, this.document, this.help, [this._term]);

  static const health = 'Saúde';
  static const family = 'Família';
  static const civic = 'Justiça, estudo e cidadania';
  static const _companion = 'Declaração de acompanhante';
  static const _companionHelp = 'A declaração com o nome de quem acompanhou e a data.';

  /// O nome na API.
  final String wire;
  final String group;
  final String label;

  /// Nome do documento pedido, no campo do arquivo.
  final String document;
  final String help;
  final LegalTerm? _term;

  /// Só dia inteiro: a lei dá dias seguidos. Os demais motivos aceitam algumas
  /// horas (a mesma lista do servidor e do portal).
  bool get allowsHours => !const {bereavement, marriage, paternity, maternity}.contains(this);

  /// O papel pedido: quem foi ao médico e voltou costuma receber a declaração de comparecimento.
  String documentFor({required bool partial}) => partial && this == sickLeave ? 'Atestado ou declaração de comparecimento' : document;
  String helpFor({required bool partial}) => partial && this == sickLeave ? 'A folha inteira, com a data, a hora de entrada e a de saída legíveis.' : help;

  /// O que a CLT garante para uma ausência que começa em [startsOn]
  /// (AAAA-MM-DD); null = sem prazo na lei (vale o que o papel diz).
  LegalTerm? termFor(String startsOn) {
    if (this != paternity) return _term;
    if (startsOn.compareTo('2028-01-01') >= 0) return const LegalTerm('15 dias seguidos, pela regra que vale desde 01/01/2028', 15);
    if (startsOn.compareTo('2027-01-01') >= 0) return const LegalTerm('10 dias seguidos, pela regra nova de 01/01/2027', 10);
    return const LegalTerm('5 dias seguidos (10 dias a partir de 01/01/2027)', 5);
  }

  /// null = motivo que esta versão do app ainda não conhece.
  static CertificateKind? parse(String wire) {
    for (final k in values) {
      if (k.wire == wire) return k;
    }
    return null;
  }
}

/// O prazo da CLT: o texto e, quando há limite por evento, o número de dias.
class LegalTerm {
  const LegalTerm(this.text, [this.days]);
  final String text;
  final int? days;
}
