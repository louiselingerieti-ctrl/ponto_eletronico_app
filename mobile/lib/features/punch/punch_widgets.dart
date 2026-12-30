import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../app/shell.dart';
import '../../shared/format/dates_pt.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../records/hour_bank_model.dart' show formatPaid;
import '../streak/streak_models.dart' show StreakStatus;
import 'leave_early.dart';
import 'leave_page.dart';
import 'punch_controller.dart';
import 'punch_models.dart';
import 'punch_roles.dart';

/// Cartão "Seu ponto hoje" da tela inicial (só no modo real): a escala do dia,
/// os pontos já registrados e o atalho para o + Registrar.
class PunchTodayCard extends StatelessWidget {
  const PunchTodayCard({super.key, required this.controller});
  final PunchController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final a = controller.attendance;
        if (a == null) {
          return Surface(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const H2('Seu ponto hoje', size: 21),
              if (controller.loading)
                const Muted('Buscando sua jornada de hoje…', top: 6)
              else ...[
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: StatusBadge((controller.error ?? PunchFailure.server).message, tone: BadgeTone.pending, icon: Lucide.circleAlert),
                ),
                SecondaryButton('Tentar de novo', onPressed: controller.refresh),
              ],
            ]),
          );
        }
        if (a.links.isEmpty) {
          return const Surface(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              H2('Seu ponto hoje', size: 21),
              BodyText('Sua conta ainda não está ligada a um vínculo ativo, então não há ponto para registrar. Procure o RH.', top: 6),
            ]),
          );
        }
        return Column(children: [
          for (final link in a.links) _LinkCard(controller: controller, link: link, showCompany: a.links.length > 1),
          _RemindersRow(controller: controller),
        ]);
      },
    );
  }
}

class _LinkCard extends StatelessWidget {
  const _LinkCard({required this.controller, required this.link, required this.showCompany});
  final PunchController controller;
  final LinkAttendance link;
  final bool showCompany;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final today = link.today;
    final confirmed = link.punchesToday.where((p) => p.confirmed).toList()..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
    final bankOff = today?.bankOff;
    if (today != null && today.fullDayOff && confirmed.isEmpty) {
      return _BankDayOffCard(usesMinutes: bankOff!.usesMinutes, company: showCompany ? link.companyName : null, canPunch: link.canPunch);
    }
    final breaks = today == null || today.fullDayOff ? const <BreakPlan>[] : today.agreedBreaks;
    final roles = controller.rolesToday(link);
    final next = link.canPunch ? controller.nextPunch(link.employmentLinkId) : null;
    final lunch = breaks.isEmpty ? '' : ' · almoço ${breaks.first.startsAt} às ${breaks.first.endsAt}';
    return Surface(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(color: c.orangeSoft, borderRadius: BorderRadius.circular(16)),
            child: Icon(Lucide.clock, size: CdfSize.icon, color: c.orange),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              H2(showCompany ? link.companyName : 'Seu ponto hoje', size: 21),
              Muted(today == null ? 'Sem escala definida' : 'Escala de hoje: ${today.summary}$lunch', top: 3),
            ]),
          ),
        ]),
        if (bankOff != null && !bankOff.full)
          _SoftBox(
            key: const ValueKey('bank-agreed'),
            title: 'Combinado com o RH',
            text: 'Hoje você ${bankOff.kind == BankDayOffKind.lateEntry ? 'entra' : 'sai'} às ${bankOff.at}. Usa ${formatPaid(bankOff.usesMinutes)} do seu banco de horas.',
          ),
        if (confirmed.isEmpty)
          const BodyText('Nenhum ponto registrado hoje.', top: 14)
        else
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Column(children: [for (final p in confirmed.reversed) _PunchLine(p, role: roles[p.id])]),
          ),
        if (link.canPunch && link.noScheduleToday) const Muted(noScheduleBefore, top: 10),
        if (link.canPunch && link.exemptToday) const Muted(exemptBefore, top: 10),
        if (next != null && link.hasArea && controller.leaveOf(link.employmentLinkId)?.state != LeaveState.done) _NextPunch(role: next.role, planned: next.planned, leaving: next.leaving, fromExit: next.fromExit),
        if (!link.hasArea)
          const Muted('A empresa ainda não cadastrou a área de trabalho. Sem ela não é possível validar o local nem registrar o ponto. Procure o RH.', top: 10),
        if (link.canPunch)
          PrimaryButton(
            'Registrar ponto',
            onPressed: () => AppShell.of(context).goTab(AppTab.register),
          )
        else
          const Muted('A empresa está desativada no sistema. Procure o RH.', top: 10),
        LeaveButton(controller: controller, link: link),
      ]),
    );
  }
}

/// O dia inteiro de folga do banco de horas, enquanto não há ponto hoje: no
/// lugar do "Seu ponto hoje". O ponto continua liberado pelo + Registrar.
class _BankDayOffCard extends StatelessWidget {
  const _BankDayOffCard({required this.usesMinutes, required this.company, required this.canPunch});
  final int usesMinutes;
  final String? company;
  final bool canPunch;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final score = AppScope.of(context).attendanceScore;
    final paused = score != null && score.status == StreakStatus.paused && score.current > 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Surface(
        key: const ValueKey('bank-day-off'),
        margin: EdgeInsets.only(bottom: paused ? 12 : 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(company == null ? 'Hoje' : 'Hoje · $company', style: cdfText(13, color: c.sub)),
          const SizedBox(height: 2),
          const H2('Folga do banco de horas', size: 25),
          const SizedBox(height: 6),
          Text('Usa ${formatPaid(usesMinutes)} do seu banco. O alarme não toca hoje.', style: cdfText(13, color: c.sub, height: 1.4)),
          if (canPunch) const _SoftBox(title: 'Vai trabalhar mesmo assim?', text: 'Pode registrar o ponto normalmente. O RH será avisado.'),
        ]),
      ),
      if (paused)
        Surface(
          key: const ValueKey('streak-paused'),
          child: MergeSemantics(
            child: Row(children: [
              ExcludeSemantics(
                child: Container(
                  constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(20)),
                  child: Text('${score.current}', style: cdfText(15, weight: 800, color: c.ink)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Ofensiva pausada', style: cdfText(14, weight: 700, color: c.ink)),
                  Text(score.current == 1 ? 'Seu dia fica guardado.' : 'Seus ${score.current} dias ficam guardados.', style: cdfText(13, color: c.sub, height: 1.4)),
                ]),
              ),
            ]),
          ),
        ),
    ]);
  }
}

/// Caixa neutra dentro do cartão: título em negrito e uma frase.
class _SoftBox extends StatelessWidget {
  const _SoftBox({super.key, required this.title, required this.text});
  final String title, text;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return MergeSemantics(
      child: Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: cdfText(14, weight: 700, color: c.ink)),
          Text(text, style: cdfText(13, color: c.sub, height: 1.45)),
        ]),
      ),
    );
  }
}

class _PunchLine extends StatelessWidget {
  const _PunchLine(this.punch, {this.role});
  final PunchRecord punch;
  final PunchRole? role;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    if (punch.gap case final gap?) return _gapLine(c, gap);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(punch.flagged ? Lucide.circleAlert : Lucide.check, size: 18, color: punch.flagged ? c.warn : c.success),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${role?.label ?? punch.kind.label} às ${DatesPt.hm(punch.recordedAt.toLocal())}${punch.fromTerminal ? ' · tablet' : ''}', style: cdfText(15, weight: 650, color: c.ink)),
            Text(punch.mockLocation ? '${punch.locationText} · localização simulada' : punch.locationText, style: cdfText(13, color: c.sub)),
          ]),
        ),
      ]),
    );
  }

  /// A volta que a pessoa contou ou a hora que ela confirmou com foto.
  Widget _gapLine(CdfColors c, PunchGap gap) {
    final what = role?.label ?? (gap == PunchGap.selfConfirmed ? punch.kind.label : 'Volta do almoço');
    final at = DatesPt.hm(punch.recordedAt.toLocal());
    final (icon, title, text) = switch (gap) {
      PunchGap.awaiting => (Lucide.hourglass, '$what às $at', 'Aguardando o RH'),
      PunchGap.approved => (Lucide.check, '$what às $at', 'Incluída por correção aprovada'),
      PunchGap.selfConfirmed => (Lucide.check, '$what às $at', 'Confirmada por você, com foto'),
      PunchGap.missing => (Lucide.circleAlert, what, 'Falta dizer a hora'),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 18, color: gap == PunchGap.approved || gap == PunchGap.selfConfirmed ? c.success : c.warn),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: cdfText(15, weight: 650, color: c.ink)),
            Text(text, style: cdfText(13, color: c.sub)),
          ]),
        ),
      ]),
    );
  }
}

/// Voltou da tela do Android sem liberar. Em apps instalados fora da loja, o
/// Android 15+ pode barrar com "Configuração restrita".
const overAppsHelp = 'Ainda não liberado. Se o Android mostrar "Configuração restrita", abra Configurações › Apps › Ponto Casa do Futuro, '
    'toque nos três pontinhos, em "Permitir configurações restritas", e tente de novo.';

const beforeSilencedText = 'O aviso de 5 minutos antes está desligado, silencioso ou sem vibrar nas notificações do Android.';

/// Avisos do ponto: o celular lembra 5 min antes e toca um ALARME na hora e
/// 10 min depois de cada marcação da escala (o último só se ainda não bateu).
class _RemindersRow extends StatelessWidget {
  const _RemindersRow({required this.controller});
  final PunchController controller;

  @override
  Widget build(BuildContext context) {
    if (controller.remindersOn) {
      final n = controller.scheduledReminders;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Note(n == 0
            ? 'Avisos do ponto: ativados. Não há horário de escala nos próximos dias.'
            : 'Avisos do ponto: ativados. O celular lembra 5 minutos antes e toca um alarme na hora e 10 minutos depois se você esquecer '
                '($n ${n == 1 ? 'aviso agendado' : 'avisos agendados'}).'),
        if (controller.beforeSilenced) ...[
          const Note('$beforeSilencedText O alarme da hora continua.'),
          TextAction('Ligar o aviso de 5 minutos', onPressed: controller.fixBefore),
        ],
        if (!controller.remindersOnTime) ...[
          const Note('Sem a permissão de alarmes, o aviso pode atrasar alguns minutos.'),
          TextAction('Permitir alarmes na hora certa', onPressed: controller.enableOnTime),
        ],
        if (!controller.alarmFullScreen) ...[
          const Note('Sem a permissão de tela cheia, o alarme aparece só como uma faixa no alto da tela.'),
          TextAction('Permitir alarme em tela cheia', onPressed: controller.enableFullScreen),
        ],
        if (!controller.alarmOverApps) ...[
          Note(controller.overAppsRefused
              ? overAppsHelp
              : 'Com o celular em uso, o aviso do alarme some e o som continua. Permita que a tela do alarme abra por cima dos outros apps para poder desligar: na lista do Android, toque em Ponto Casa do Futuro e ligue.'),
          TextAction('Permitir alarme por cima de outros apps', onPressed: controller.enableOverApps),
        ],
      ]);
    }
    return Surface(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const H2('Avisos do ponto'),
        const BodyText(
            'O celular lembra 5 minutos antes e toca um alarme na hora e 10 minutos depois se você esquecer de bater o ponto. '
            'O aviso só lembra: quem registra o ponto é você.',
            top: 4),
        const BodyText('Depois, o celular pede para permitir alarmes: é para o aviso chegar na hora certa.', top: 6),
        SecondaryButton('Ativar avisos', onPressed: controller.enableReminders),
      ]),
    );
  }
}

/// "Próxima batida": o que o próximo ponto vai ser (ex.: Saída para o almoço)
/// e o horário previsto na escala, para a pessoa não confundir o almoço com
/// o fim do expediente.
class _NextPunch extends StatelessWidget {
  const _NextPunch({required this.role, required this.planned, required this.leaving, required this.fromExit});
  final PunchRole role;
  final String? planned;

  /// [planned] é a hora que a pessoa avisou, e não a da escala.
  final bool leaving;

  /// [planned] conta da saída real para o intervalo, e não da escala.
  final bool fromExit;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return MergeSemantics(
      child: Container(
        key: const ValueKey('next-punch'),
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: c.orangeSoft, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Icon(punchRoleIcon(role), size: 18, color: c.orangeStrong),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Próxima batida: ${role.label}', style: cdfText(14, weight: 700, color: c.orangeStrong)),
              if (planned != null)
                Text(
                  leaving
                      ? 'Você avisou que sai às $planned'
                      : fromExit
                          ? 'Previsto $planned, contado da sua saída'
                          : 'Previsto $planned pela sua escala',
                  style: cdfText(12, color: c.orangeStrong),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Ícone de cada papel: talheres para a saída para o almoço/intervalo.
IconData punchRoleIcon(PunchRole role) => role.isBreakOut ? Lucide.utensils : (role.isEntry ? Lucide.logIn : Lucide.logOut);
