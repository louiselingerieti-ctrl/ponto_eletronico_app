import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../app/shell.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../punch/punch_models.dart';
import '../punch/punch_widgets.dart' show punchRoleIcon;
import 'history_calendar.dart';
import 'history_model.dart';
import 'link_picker.dart';
import 'month_calendar.dart';
import 'receipt_page.dart';
import 'records_models.dart';

/// Histórico REAL do colaborador: os pontos do servidor (app e tablet), com
/// a situação de cada um e o que as solicitações aprovadas decidiram, em
/// janelas de 14 dias (o servidor aceita até 31 por consulta). Cada ponto que
/// vale abre o comprovante.
class RealHistoryPage extends StatefulWidget {
  const RealHistoryPage({super.key});

  @override
  State<RealHistoryPage> createState() => _RealHistoryPageState();
}

class _RealHistoryPageState extends State<RealHistoryPage> {
  static const _window = 14;

  String? _linkId;
  Object? _attendance;
  String? _from;
  final _punches = <OwnPunch>[];
  final _included = <IncludedEffect>[];
  final _disregarded = <DisregardedEffect>[];
  bool _loading = false;
  int _gen = 0;
  RecordsFailure? _error;

  /// Segunda visualização: o mês em calendário. Busca o mês inteiro (até hoje)
  /// à parte da lista, que segue em janelas de 14 dias.
  bool _calendar = false;
  String? _month;
  String? _selected;
  final _mPunches = <OwnPunch>[];
  final _mIncluded = <IncludedEffect>[];
  final _mDisregarded = <DisregardedEffect>[];
  bool _mLoading = false;
  bool _mLoaded = false;
  int _mGen = 0;
  RecordsFailure? _mError;

  AppServices get _s => AppScope.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final link = _s.link;
    final attendance = _s.punch?.attendance;
    final today = attendance?.today;
    // Outro vínculo, ou o ponto de hoje foi recarregado (ex.: depois de
    // registrar): busca de novo a partir de hoje.
    if (link != null && today != null && (link.employmentLinkId != _linkId || !identical(attendance, _attendance))) {
      _linkId = link.employmentLinkId;
      _attendance = attendance;
      _punches.clear();
      _included.clear();
      _disregarded.clear();
      _from = null;
      // Nova geração: a busca em andamento (ex.: "Ver dias anteriores") é
      // descartada e a de hoje sempre sai.
      _gen++;
      _loading = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadWindow(today));
      _sentSeen = -1;
      // O calendário também volta a buscar o mês que está na tela.
      _mGen++;
      _mLoading = false;
      _mLoaded = false;
      _clearMonth();
      if (_calendar) {
        final month = _month ?? monthOf(today);
        WidgetsBinding.instance.addPostFrameCallback((_) => _loadMonth(month));
      }
    }
    // Recarregado ou pedido de correção enviado: o aviso dos dias esquecidos
    // é buscado de novo (o dia pedido passa a "Correção pedida").
    if (_linkId != null && _s.adjustmentsSent != _sentSeen) {
      _sentSeen = _s.adjustmentsSent;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadGaps());
    }
  }

  ServerGaps? _server;
  Set<String> _requested = const {};
  int _sentSeen = -1;

  /// O que o servidor apurou de esquecido no mês e os dias com pedido de
  /// correção aguardando. Melhor esforço: sem isso, o histórico segue igual e
  /// só a batida sem par é avisada.
  Future<void> _loadGaps() async {
    final linkId = _linkId;
    if (linkId == null || !mounted) return;
    final gen = _gen;
    try {
      final score = await _s.callRecords((g, t) => g.myAttendanceScore(t, linkId));
      if (!mounted || gen != _gen) return;
      setState(() => _server = score == null ? null : ServerGaps(from: score.month.from, to: score.month.to, occurrences: score.month.occurrences));
    } on Object {
      // Servidor sem a rota ou falha: fica sem o que o servidor apurou.
    }
    try {
      final page = await _s.callRecords((g, t) => g.adjustments(t, linkId));
      if (!mounted || gen != _gen) return;
      setState(() => _requested = {for (final a in page.items) if (a.status == AdjustmentStatus.pending) a.workDate});
    } on Object {
      // Sem a lista: o aviso continua chamando para corrigir.
    }
  }

  void _clearMonth() {
    _mPunches.clear();
    _mIncluded.clear();
    _mDisregarded.clear();
  }

  /// Busca o mês inteiro, do dia 1 até o último dia ou hoje (o servidor aceita até 31 dias).
  Future<void> _loadMonth(String month) async {
    final linkId = _linkId;
    final today = _s.punch?.attendance?.today;
    if (linkId == null || today == null) return;
    final gen = ++_mGen;
    final last = monthLast(month);
    final to = last.compareTo(today) > 0 ? today : last;
    setState(() {
      _month = month;
      _mLoading = true;
      _mLoaded = false;
      _mError = null;
      _clearMonth();
    });
    try {
      final (punches, effects) = await _s.callRecords((g, t) async {
        final r = await Future.wait<Object>([g.punches(t, linkId, from: month, to: to), g.effects(t, linkId, from: month, to: to)]);
        return (r[0] as List<OwnPunch>, r[1] as AttendanceEffects);
      });
      if (!mounted || gen != _mGen) return;
      setState(() {
        _mPunches.addAll(punches);
        _mIncluded.addAll(effects.included);
        _mDisregarded.addAll(effects.disregarded);
        _mLoaded = true;
      });
    } on RecordsException catch (e) {
      if (mounted && gen == _mGen) setState(() => _mError = e.failure);
    } finally {
      if (mounted && gen == _mGen) setState(() => _mLoading = false);
    }
  }

  void _setView(bool calendar) {
    final today = _s.punch?.attendance?.today;
    setState(() => _calendar = calendar);
    if (calendar && today != null && !_mLoaded && !_mLoading) {
      _selected ??= today;
      _loadMonth(_month ?? monthOf(today));
    }
  }

  void _goMonth(String month, String today) {
    // No mês atual, hoje já vem escolhido; nos outros, a pessoa toca no dia.
    _selected = month == monthOf(today) ? today : null;
    _loadMonth(month);
  }

  /// Busca [to - 13, to] e junta ao que já está na tela.
  Future<void> _loadWindow(String to) async {
    final linkId = _linkId;
    if (linkId == null || _loading) return;
    final gen = _gen;
    final from = addDays(to, -(_window - 1));
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final (punches, effects) = await _s.callRecords((g, t) async {
        // Future.wait: a falha de uma das duas não fica sem tratamento.
        final r = await Future.wait<Object>([g.punches(t, linkId, from: from, to: to), g.effects(t, linkId, from: from, to: to)]);
        return (r[0] as List<OwnPunch>, r[1] as AttendanceEffects);
      });
      if (!mounted || gen != _gen) return;
      setState(() {
        _punches.addAll(punches);
        _included.addAll(effects.included);
        _disregarded.addAll(effects.disregarded);
        _from = from;
      });
    } on RecordsException catch (e) {
      if (mounted && gen == _gen) setState(() => _error = e.failure);
    } finally {
      if (mounted && gen == _gen) setState(() => _loading = false);
    }
  }

  /// Puxar para atualizar: recarrega a conta e o ponto de hoje; com o ponto de
  /// hoje novo, o histórico é buscado de novo (didChangeDependencies).
  Future<String?> _refresh() => _s.refresh();

  void _retry() {
    final today = _s.punch?.attendance?.today;
    if (today == null) return;
    final from = _from;
    _loadWindow(from == null ? today : addDays(from, -1));
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.cdf;
    final attendance = s.punch?.attendance;
    final children = <Widget>[
      const PageIntro('Meu histórico', 'Seus pontos no app e no tablet, com a situação de cada um'),
      const LinkPicker(),
    ];
    if (attendance == null) {
      children.add(Note(s.punch?.error?.message ?? 'Buscando os seus dados.'));
    } else if (s.link == null) {
      children.add(Note(RecordsFailure.noLink.message));
    } else if (_calendar) {
      children.add(HistoryViewToggle(calendar: true, onChanged: _setView));
      children.addAll(_calendarView(attendance.today));
    } else {
      children.add(HistoryViewToggle(calendar: false, onChanged: _setView));
      final days = buildHistory(_punches, AttendanceEffects(included: _included, disregarded: _disregarded),
          today: attendance.today, live: s.punch?.rolesToday(s.link!) ?? const {}, server: _server, requested: _requested, from: _from);
      if (_from != null && days.isEmpty) children.add(const Note('Nenhum ponto nestes dias.'));
      for (final (i, day) in days.indexed) {
        children.add(SectionTitle(day.date == attendance.today ? 'Hoje · ${shortDay(day.date)}' : shortDay(day.date),
            after: i == 0 ? SectionAfter.intro : SectionAfter.flow));
        final gap = day.gap;
        if (gap != null) children.add(_GapCard(date: day.date, gap: gap, requested: day.requested));
        for (final e in day.entries) {
          children.add(_EntryRow(entry: e));
        }
      }
      final error = _error;
      if (error != null) {
        children.addAll([
          const SizedBox(height: 12),
          StatusBadge(error.message, tone: BadgeTone.pending, icon: Lucide.circleAlert),
          SecondaryButton('Tentar de novo', onPressed: _loading ? null : _retry),
        ]);
      } else if (_loading) {
        children.add(const Padding(padding: EdgeInsets.only(top: 16), child: Note('Buscando os seus pontos.')));
      } else if (_from != null) {
        children.add(SecondaryButton('Ver dias anteriores', onPressed: () => _loadWindow(addDays(_from!, -1))));
      }
      if (_from != null) {
        children.add(Note('Mostrando desde ${shortDay(_from!)}. Horários de Brasília. A batida original nunca é apagada: a corrigida continua aqui, com a situação.'));
      }
    }
    children.add(const SizedBox(height: 4));
    return ColoredBox(color: c.bg, child: PageBody(onRefresh: _refresh, children: children));
  }

  /// O mês em calendário e, abaixo, as batidas do dia tocado (com o aviso de
  /// correção, igual à lista).
  List<Widget> _calendarView(String today) {
    final s = _s;
    final month = _month ?? monthOf(today);
    final days = {
      for (final d in buildHistory(_mPunches, AttendanceEffects(included: _mIncluded, disregarded: _mDisregarded),
          today: today, live: s.punch?.rolesToday(s.link!) ?? const {}, server: _server, requested: _requested, from: month))
        d.date: d,
    };
    final out = <Widget>[
      MonthCalendar(
        month: month,
        today: today,
        days: _mLoaded ? days : const {},
        selected: _selected,
        onSelect: (d) => setState(() => _selected = d),
        onPrev: _mLoading ? null : () => _goMonth(addMonths(month, -1), today),
        onNext: _mLoading || month.compareTo(monthOf(today)) >= 0 ? null : () => _goMonth(addMonths(month, 1), today),
      ),
    ];
    final error = _mError;
    if (error != null) {
      return out
        ..addAll([
          const SizedBox(height: 12),
          StatusBadge(error.message, tone: BadgeTone.pending, icon: Lucide.circleAlert),
          SecondaryButton('Tentar de novo', onPressed: () => _loadMonth(month)),
        ]);
    }
    if (_mLoading || !_mLoaded) return out..add(const Padding(padding: EdgeInsets.only(top: 16), child: Note('Buscando os seus pontos do mês.')));
    final sel = _selected;
    if (sel == null || sel.substring(0, 7) != month.substring(0, 7)) {
      return out..add(const Padding(padding: EdgeInsets.only(top: 16), child: Note('Toque num dia para ver as batidas.')));
    }
    final day = days[sel];
    out.add(SectionTitle(sel == today ? 'Hoje · ${shortDay(sel)}' : shortDay(sel), action: day == null || day.entries.isEmpty ? null : Text(daySummary(day), style: cdfText(13, weight: 700, color: context.cdf.sub))));
    final gap = day?.gap;
    if (gap != null) out.add(_GapCard(date: sel, gap: gap, requested: day!.requested));
    if (day == null || day.entries.isEmpty) {
      if (gap == null) out.add(const Note('Nenhuma batida neste dia.'));
    } else {
      for (final e in day.entries) {
        out.add(_EntryRow(entry: e));
      }
    }
    out.add(const Note('Horários de Brasília. A batida original nunca é apagada: a corrigida continua aqui, com a situação.'));
    return out;
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry});
  final HistoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final receipt = e.receiptPunchId;
    final lines = [e.origin, if (e.nsr != null) 'NSR ${nsrText(e.nsr!)}', ?e.note].join('\n');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      EventRow(
        icon: e.kind == null
            ? Lucide.plus
            : e.role != null
                ? punchRoleIcon(e.role!)
                : (e.kind == PunchKind.entry ? Lucide.logIn : Lucide.logOut),
        title: e.title,
        area: lines,
        time: e.time,
        badge: StatusBadge(e.situation,
            tone: e.ok ? BadgeTone.ok : BadgeTone.pending, small: true, icon: e.ok ? Lucide.check : Lucide.circleAlert),
      ),
      if (receipt != null)
        TextAction('Ver comprovante',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReceiptPage(punchId: receipt)))),
    ]);
  }
}

/// Aviso do dia que passou com batida esquecida: o cartão inteiro abre o
/// pedido de correção já no dia. Com pedido aguardando o RH, fica neutro e
/// não abre outro.
class _GapCard extends StatelessWidget {
  const _GapCard({required this.date, required this.gap, required this.requested});
  final String date;
  final DayGap gap;
  final bool requested;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final fg = requested ? c.sub : c.warn;
    final body = Row(children: [
      Icon(requested ? Lucide.clock : Lucide.circleAlert, size: 22, color: fg),
      const SizedBox(width: 10),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(requested ? 'Correção pedida' : gap.title, style: cdfText(14, weight: 800, color: fg)),
          Text(requested ? 'Aguardando o RH responder.' : gap.text, style: cdfText(13, color: c.ink, height: 1.4)),
        ]),
      ),
      if (!requested) ...[
        const SizedBox(width: 8),
        Text('Corrigir ›', style: cdfText(13, weight: 800, color: c.warn)),
      ],
    ]);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: requested ? c.line : c.warn));
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: Material(
        key: ValueKey('gap-$date'),
        color: requested ? c.paper : c.warnSoft,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: requested
            ? Semantics(liveRegion: false, child: Padding(padding: const EdgeInsets.all(12), child: body))
            : Semantics(
                button: true,
                label: '${gap.title}. Pedir correção deste dia',
                excludeSemantics: true,
                child: InkWell(
                  onTap: () => AppShell.of(context).openNewRequest(workDate: date, hint: gap.missing),
                  child: Padding(padding: const EdgeInsets.all(12), child: body),
                ),
              ),
      ),
    );
  }
}
