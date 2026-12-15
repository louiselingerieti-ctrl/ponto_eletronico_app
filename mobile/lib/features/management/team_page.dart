import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../../shared/widgets/person_avatar.dart';
import '../records/history_model.dart' show clockSp;
import 'management_widgets.dart';
import 'team_models.dart';

/// Equipe hoje: primeiro quem precisa de atenção, depois as demais pessoas.
class TeamPage extends StatelessWidget {
  const TeamPage({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppScope.of(context).management!;
    final team = m.team;
    final error = m.teamError ?? (m.loaded ? null : m.error);
    final attention = team?.attention ?? const <TeamPerson>[];
    final others = team?.others ?? const <TeamPerson>[];
    return PageBody(
      onRefresh: () async {
        await m.load();
        return (m.error ?? m.teamError)?.message;
      },
      children: [
        PageIntro('Equipe hoje', team == null ? 'Quem está trabalhando agora' : '${longDate(team.date)} · atualizado às ${clockSp(team.asOf)}'),
        if (team?.holidayName case final h?) Padding(padding: const EdgeInsets.only(bottom: 12), child: BodyText('Hoje é feriado: $h.')),
        if (team == null)
          error != null ? ManagementProblem(message: error.message, onRetry: m.load) : const ManagementLoading('Buscando a equipe.')
        else ...[
          if (error != null)
            Padding(padding: const EdgeInsets.only(bottom: 12), child: ProblemNotice('Não deu para atualizar. ${error.message}', top: 0)),
          if (team.people.isEmpty)
            const Surface(child: BodyText('Ninguém com escala ou registro hoje.'))
          else ...[
            if (attention.isNotEmpty) ...[
              const H2('Precisa de atenção'),
              const SizedBox(height: 10),
              _People(key: const ValueKey('team-attention'), people: attention),
            ],
            if (others.isNotEmpty) ...[
              if (attention.isNotEmpty) ...[const H2('Demais pessoas'), const SizedBox(height: 10)],
              _People(key: const ValueKey('team-others'), people: others),
            ],
          ],
        ],
      ],
    );
  }
}

class _People extends StatelessWidget {
  const _People({super.key, required this.people});
  final List<TeamPerson> people;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    return Surface(
      child: Column(
        children: [
          for (final (i, p) in people.indexed) ...[if (i > 0) Divider(height: 1, color: c.line), _PersonRow(person: p)],
        ],
      ),
    );
  }
}

class _PersonRow extends StatelessWidget {
  const _PersonRow({required this.person});
  final TeamPerson person;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final (label, tone) = person.badge;
    final (bg, fg) = switch (tone) {
      TeamTone.ok => (c.successBg, c.success),
      TeamTone.neutral => (c.bg, c.sub),
      TeamTone.warn => (c.warnSoft, c.warn),
      TeamTone.danger => (c.dangerSoft, c.danger),
    };
    // Com letra grande, o selo vai para baixo e o nome usa a largura toda.
    final below = MediaQuery.textScalerOf(context).scale(10) > 12;
    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(label, textAlign: TextAlign.center, style: cdfText(11.5, weight: 700, color: fg)),
    );
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            ExcludeSemantics(child: PersonAvatar(initials: person.initials, size: 38)),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(person.name, style: cdfText(14, weight: 700, color: c.ink)),
                  const SizedBox(height: 2),
                  Text(person.detail, style: cdfText(12, color: c.sub, height: 1.35)),
                  if (below) ...[const SizedBox(height: 6), badge],
                ],
              ),
            ),
            if (!below) ...[const SizedBox(width: 8), ConstrainedBox(constraints: const BoxConstraints(maxWidth: 130), child: badge)],
          ],
        ),
      ),
    );
  }
}

/// "Equipe agora" no Painel: as contagens e o atalho para a lista.
class TeamSummary extends StatelessWidget {
  const TeamSummary({super.key, required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final m = AppScope.of(context).management!;
    final c = context.cdf;
    final t = m.team;
    if (t == null) {
      final e = m.teamError;
      return e != null ? ManagementProblem(message: e.message, onRetry: m.load) : const ManagementLoading('Buscando a equipe.');
    }
    final finished = t.count({TeamStatus.finished});
    final rows = [
      ('Trabalhando', t.count({TeamStatus.working}), c.success),
      ('No intervalo', t.count({TeamStatus.onBreak}), c.sub),
      if (finished > 0) ('Já encerrou', finished, c.sub),
      ('Chegou atrasado', t.lateCount, c.warn),
      // Vermelho só quando alguém já devia ter entrado.
      ('Ainda sem registro', t.count({TeamStatus.noRecordYet}), t.anyOverdue ? c.danger : c.sub),
      ('De folga ou afastado', t.count({TeamStatus.dayOff, TeamStatus.onLeave, TeamStatus.possibleDayOff}), c.line),
    ];
    return Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (label, n, dot) in rows)
            MergeSemantics(
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 11),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: c.line)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(label, style: cdfText(14, color: c.ink)),
                    ),
                    Text('$n', style: cdfText(16, weight: 750, color: c.ink)),
                  ],
                ),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const ValueKey('open-team'),
              onPressed: onOpen,
              style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(CdfSize.minTouch, CdfSize.minTouch)),
              child: Text('Ver a equipe', style: cdfText(13, weight: 700, color: c.orangeStrong)),
            ),
          ),
        ],
      ),
    );
  }
}
