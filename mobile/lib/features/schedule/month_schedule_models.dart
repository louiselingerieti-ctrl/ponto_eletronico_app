import 'package:flutter/foundation.dart' show immutable;

import '../punch/punch_models.dart' show BankDayOff, BankDayOffKind, BreakPlan, DayKind;

/// A escala do mês da própria pessoa (GET /v1/me/schedule): só leitura. Quem
/// decide o horário de cada dia e faz os totais é o servidor.

/// O horário de sempre, quando o RH montou um dia de trabalho diferente dele.
/// Sem horário = normalmente é folga.
@immutable
class UsualShift {
  const UsualShift({this.startsAt, this.endsAt});
  final String? startsAt;
  final String? endsAt;

  String get text => startsAt == null || endsAt == null
      ? 'Diferente de sempre: normalmente é folga neste dia.'
      : 'Diferente do seu horário de sempre, que é $startsAt às $endsAt.';
}

@immutable
class MonthDay {
  const MonthDay({
    required this.date,
    required this.kind,
    this.startsAt,
    this.endsAt,
    this.breaks = const [],
    this.breakMinutes = 0,
    this.minutes = 0,
    this.leaveKind,
    this.holiday,
    this.bankOff,
    this.floatingPending = false,
    this.usual,
  });

  /// Dia civil AAAA-MM-DD.
  final String date;
  final DayKind kind;

  /// O horário da escala (HH:MM).
  final String? startsAt;
  final String? endsAt;
  final List<BreakPlan> breaks;
  final int breakMinutes;

  /// Minutos de trabalho pela escala, sem o intervalo.
  final int minutes;

  /// Afastamento que cobre o dia (código do servidor) e nome do feriado.
  final String? leaveKind;
  final String? holiday;
  final BankDayOff? bankOff;

  /// Semana sem a folga móvel definida: este dia ainda pode virar folga.
  final bool floatingPending;
  final UsualShift? usual;

  bool get onLeave => leaveKind != null;
  bool get bankDayOff => bankOff?.kind == BankDayOffKind.full;

  /// Em férias, feriado ou folga do banco a pessoa não é esperada.
  bool get works => kind == DayKind.work && startsAt != null && endsAt != null && !onLeave && holiday == null && !bankDayOff;

  /// Férias aparecem com o nome; os outros afastamentos, sem o motivo: a
  /// tela pode estar à vista de outras pessoas.
  String get leaveLabel => leaveKind == 'vacation' ? 'Férias' : 'Afastamento';

  /// A entrada e a saída combinadas com o RH na folga do banco, ou as da escala.
  String? get start => bankOff?.kind == BankDayOffKind.lateEntry ? bankOff!.at : startsAt;
  String? get end => bankOff?.kind == BankDayOffKind.earlyExit ? bankOff!.at : endsAt;
  int get workMinutes => works ? minutes - (bankOff?.usesMinutes ?? 0) : 0;

  bool get endsNextDay => works && end!.compareTo(start!) < 0;

  /// O título do dia: "08:00 às 17:00", "Folga", "Feriado"…
  String get title => works
      ? '$start às $end'
      : onLeave
          ? leaveLabel
          : bankDayOff
              ? 'Folga do banco'
              : holiday != null
                  ? 'Feriado'
                  : switch (kind) {
                      DayKind.off || DayKind.work => 'Folga',
                      DayKind.exempt => 'Sem registro de ponto',
                      DayKind.unassigned => 'Sem escala definida',
                      DayKind.outside => 'Sem escala neste dia',
                    };

  /// O que cabe embaixo do número do dia no calendário.
  String get short => works
      ? start!
      : onLeave
          ? (leaveKind == 'vacation' ? 'Férias' : 'Afast.')
          : bankDayOff
              ? 'Folga'
              : holiday != null
                  ? 'Feriado'
                  : kind == DayKind.off || kind == DayKind.work
                      ? 'Folga'
                      : '–';

  /// Dia livre (verde no calendário).
  bool get free => !works && (onLeave || bankDayOff || holiday != null || kind == DayKind.off || kind == DayKind.work);

  /// A explicação do dia sem trabalho.
  String? get freeText => works
      ? null
      : onLeave
          ? 'Você está afastado do trabalho neste dia.'
          : bankDayOff
              ? 'Você não trabalha neste dia. Usa horas do seu banco.'
              : holiday ?? (free ? 'Você não trabalha neste dia.' : null);
}

@immutable
class MonthSchedule {
  const MonthSchedule({required this.month, required this.today, required this.days, required this.minutes, required this.workDays, required this.daysOff, required this.undefinedWeeks});

  /// AAAA-MM.
  final String month;
  final String today;
  final List<MonthDay> days;
  final int minutes;
  final int workDays;
  final int daysOff;

  /// Semanas em que o RH ainda vai escolher a folga.
  final int undefinedWeeks;
}
