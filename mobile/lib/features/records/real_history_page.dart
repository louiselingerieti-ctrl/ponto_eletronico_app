import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_services.dart';
import '../../app/shell.dart';
import '../../shared/icons/lucide.dart';
import '../../shared/theme/tokens.dart';
import '../../shared/widgets/cdf_widgets.dart';
import '../punch/punch_models.dart';
import '../punch/punch_widgets.dart' show punchRoleIcon;
import '../streak/streak_models.dart' show Arrival;
import 'arrival_card.dart';
import 'history_calendar.dart';
import 'history_model.dart';
import 'hour_bank_model.dart';
import 'hour_bank_view.dart';
import 'link_picker.dart';
import 'month_calendar.dart';
import 'receipt_page.dart';
import 'records_models.dart';

/// Histórico REAL do colaborador, em duas visões (iguais ao portal):
/// - "Histórico": o mês em calendário com os pontos do servidor (app e
///   tablet), a situação de cada um e o que as solicitações aprovadas
///   decidiram; cada ponto que vale abre o comprovante;
/// - "Banco de horas": o saldo, o que aguarda aprovação e os dias que mexeram
///   no banco (GET /v1/me/hour-bank).
class RealHistoryPage extends StatefulWidget {
  const RealHistoryPage({super.key});

  @override
  State<RealHistoryPage> createState() => _RealHistoryPageState();
}

class _RealHistoryPageState extends State<RealHistoryPage> {
  String? _linkId;
  Object? _attendance;
  int _gen = 0;

  HistoryView _view = HistoryView.history;

  /// O mês em calendário (do dia 1 até o último dia ou hoje).
  String? _month;
  String? _selected;
  final _mPunches = <OwnPunch>[];
  final _mIncluded = <IncludedEffect>[];
  final _mDisregarded = <DisregardedEffect>[];
  /// As folgas do banco do mês, por dia (da Minha escala).
  Map<String, BankDayOff> _mBankOffs = const {};
  bool _mLoading = false;
  bool _mLoaded = false;
  int _mGen = 0;
  RecordsFailure? _mError;

  /// O banco de horas de todos os vínculos; a tela mostra o do vínculo escolhido.
  List<HourBankLink>? _bank;
  bool _bLoading = false;
  bool _bLoaded = false;
  int _bGen = 0;
  RecordsFailure? _bError;

  AppServices get _s => AppScope.of(context);

  /// "Banco de horas" no Mais: o menu pede e o Histórico abre nessa visão.
  ValueNotifier<bool>? _bankRequest;

  void _takeBankRequest() {
    final r = _bankRequest;
    if (r == null || !r.value || !mounted) return;
    r.value = false;
    _setView(HistoryView.bank);
  }

  /// O RH pode ter aprovado algo desde a última busca: ao voltar para a tela
  /// com o banco aberto, o saldo é buscado de novo.
  AppShellState? _shell;
  void _onAreaShown() {
    if (mounted && _shell?.tab == AppTab.history && _view == HistoryView.bank && !_bLoading) _loadBank();
  }

  @override
  void dispose() {
    _shell?.areaShown.removeListener(_onAreaShown);
    _bankRequest?.removeListener(_takeBankRequest);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shell = context.findAncestorStateOfType<AppShellState>();
    if (!identical(shell, _shell)) {
      _shell?.areaShown.removeListener(_onAreaShown);
      _shell = shell?..areaShown.addListener(_onAreaShown);
    }
    final request = shell?.bankRequest;
    if (!identical(request, _bankRequest)) {
      _bankRequest?.removeListener(_takeBankRequest);
      _bankRequest = request?..addListener(_takeBankRequest);
      // Pedido feito antes do Histórico existir (primeira abertura).
      if (request?.value ?? false) WidgetsBinding.instance.addPostFrameCallback((_) => _takeBankRequest());
    }
    final link = _s.link;
    final attendance = _s.punch?.attendance;
    final today = attendance?.today;
    // Outro vínculo, ou o ponto de hoje foi recarregado (ex.: depois de
    // registrar): busca de novo o mês que está na tela.
    if (link != null && today != null && (link.employmentLinkId != _linkId || !identical(attendance, _attendance))) {
      _linkId = link.employmentLinkId;
      _attendance = attendance;
      _gen++;
      _sentSeen = -1;
      // Nova geração: a busca em andamento é descartada e a nova sempre sai.
      _mGen++;
      _mLoading = false;
      _mLoaded = false;
      _clearMonth();
      _selected ??= today;
      final month = _month ?? monthOf(today);
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadMonth(month));
      // O banco também volta a ser buscado (agora, se estiver na tela).
      _bGen++;
      _bLoading = false;
      _bLoaded = false;
      if (_view == HistoryView.bank) WidgetsBinding.instance.addPostFrameCallback((_) => _loadBank());
    }
    // Recarregado ou pedido de correção enviado: o aviso dos dias esquecidos
    // é buscado de novo (o dia pedido passa a "Correção pedida").
    if (_linkId != null && _s.adjustmentsSent != _sentSeen) {
      _sentSeen = _s.adjustmentsSent;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadGaps());
    }
  }

  ServerGaps? _server;

  /// Dias em que a chegada na área a tempo evitou o atraso, por dia.
  Map<String, Arrival> _arrivals = const {};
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
      setState(() {
        _server = score == null ? null : ServerGaps(from: score.month.from, to: score.month.to, occurrences: score.month.occurrences);
        _arrivals = {for (final a in score?.month.arrivals ?? const <Arrival>[]) a.date: a};
      });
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
    _mBankOffs = const {};
  }

  /// As folgas do banco do mês. Melhor esforço: sem a escala (servidor antigo
  /// ou falha), o histórico segue igual, só sem a folga.
  Future<void> _loadBankOffs(String linkId, String month, int gen) async {
    try {
      final schedule = await _s.callRecords((g, t) => g.mySchedule(t, linkId, month: month.substring(0, 7)));
      if (!mounted || gen != _mGen || schedule == null) return;
      setState(() => _mBankOffs = {for (final d in schedule.days) d.date: ?d.bankOff});
    } on Object {
      // Sem a escala: o dia fica como antes.
    }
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
    unawaited(_loadBankOffs(linkId, month, gen));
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

  void _setView(HistoryView view) {
    setState(() => _view = view);
    if (view == HistoryView.bank && !_bLoading) _loadBank();
  }

  /// Busca o banco de horas (todos os vínculos de uma vez). O que já estava
  /// na tela continua até a resposta chegar.
  Future<void> _loadBank() async {
    if (_linkId == null || !mounted) return;
    final gen = ++_bGen;
    setState(() {
      _bLoading = true;
      _bError = null;
    });
    try {
      final links = await _s.callRecords((g, t) => g.myHourBank(t));
      if (!mounted || gen != _bGen) return;
      setState(() {
        _bank = links ?? const [];
        _bLoaded = true;
      });
    } on RecordsException catch (e) {
      if (mounted && gen == _bGen) setState(() => _bError = e.failure);
    } finally {
      if (mounted && gen == _bGen) setState(() => _bLoading = false);
    }
  }

  void _goMonth(String month, String today) {
    // No mês atual, hoje já vem escolhido; nos outros, a pessoa toca no dia.
    _selected = month == monthOf(today) ? today : null;
    _loadMonth(month);
  }


  /// Puxar para atualizar: recarrega a conta e o ponto de hoje; com o ponto de
  /// hoje novo, o histórico é buscado de novo (didChangeDependencies).
  Future<String?> _refresh() => _s.refresh();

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
    } else {
      children.add(HistoryViewToggle(view: _view, onChanged: _setView));
      children.addAll(_view == HistoryView.bank ? _bankView(s.link!.employmentLinkId) : _calendarView(attendance.today));
    }
    children.add(const SizedBox(height: 4));
    return ColoredBox(color: c.bg, child: PageBody(onRefresh: _refresh, children: children));
  }

  /// O banco do vínculo escolhido; sem ele no servidor, a empresa não usa banco.
  List<Widget> _bankView(String linkId) {
    final error = _bError;
    if (error != null) {
      return [
        Note(error.message),
        TextAction('Tentar de novo', onPressed: _bLoading ? null : _loadBank),
      ];
    }
    if (!_bLoaded) return const [Padding(padding: EdgeInsets.only(top: 4), child: Note('Buscando o seu banco de horas.'))];
    return [HourBankView(link: _bank?.where((l) => l.employmentLinkId == linkId).firstOrNull)];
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
        bankDaysOff: {for (final MapEntry(key: date, value: off) in _mBankOffs.entries) if (off.full) date},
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
    final off = _mBankOffs[sel];
    final noPunch = day == null || day.entries.isEmpty;
    if (off != null) out.add(_BankOffCard(off: off, worked: !noPunch));
    final arrival = _arrivals[sel];
    if (arrival != null && !noPunch) out.add(ArrivalCard(arrival: arrival));
    if (noPunch) {
      if (gap == null && !(off?.full ?? false)) out.add(const Note('Nenhuma batida neste dia.'));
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

/// A folga do banco combinada com o RH ("Pagar horas"): o dia inteiro, ou a
/// entrada ou a saída em outro horário. Na folga trabalhada ([worked]) não diz
/// quantas horas usa: o banco segue as batidas.
class _BankOffCard extends StatelessWidget {
  const _BankOffCard({required this.off, required this.worked});
  final BankDayOff off;
  final bool worked;

  @override
  Widget build(BuildContext context) {
    final c = context.cdf;
    final uses = 'Usa ${formatMinutes(off.usesMinutes)} do seu banco de horas.';
    final (title, text) = switch (off.kind) {
      BankDayOffKind.full => ('Folga do banco', worked ? 'Combinada com o RH.' : 'Combinada com o RH. Não conta como falta. $uses'),
      BankDayOffKind.lateEntry => ('Entrada combinada às ${off.at}', 'Combinada com o RH. $uses'),
      BankDayOffKind.earlyExit => ('Saída combinada às ${off.at}', 'Combinada com o RH. $uses'),
    };
    return Container(
      key: const ValueKey('history-bank-off'),
      margin: const EdgeInsets.only(top: 6, bottom: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.paper, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(16)),
      child: MergeSemantics(
        child: Row(children: [
          Icon(Lucide.piggyBank, size: 22, color: c.success),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: cdfText(14, weight: 800, color: c.success)),
              Text(text, style: cdfText(13, color: c.ink, height: 1.4)),
            ]),
          ),
        ]),
      ),
    );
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
