import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../features/profile/email_alerts.dart' show EmailAlert;
import '../../features/punch/punch_models.dart' show BankDayOff, BreakPlan, DayKind, LocationVerdict, PunchKind;
import '../../features/records/certificate_kinds.dart';
import '../../features/records/certificate_models.dart';
import '../../features/records/hour_bank_model.dart';
import '../../features/records/records_models.dart';
import '../../features/schedule/month_schedule_models.dart';
import '../../features/streak/streak_models.dart';
import 'session_store.dart';

/// Rotas do PRÓPRIO colaborador no backend REAL, com a sessão por cookie do
/// login. Contrato (backend origin/main, docs/api-inventory.md):
/// - GET  /v1/me/punches?employmentLinkId&from&to        → {items: Punch[]}
/// - GET  /v1/me/attendance-effects?employmentLinkId&from&to
/// - GET  /v1/me/punches/{id}/receipt                    (404 receipt_not_available)
/// - GET  /v1/me/attendance-adjustments?employmentLinkId&limit&cursor
/// - POST /v1/me/attendance-adjustments                  → 201
/// - POST /v1/attendance-adjustments/{id}/cancel         → 200
/// - GET  /v1/me/medical-certificates?employmentLinkId&limit&cursor
/// - POST /v1/me/medical-certificates (multipart)        → 201
/// - POST /v1/me/medical-certificates/{id}/cancel        → 200
/// - GET  /v1/me/medical-certificates/{id}/file          → {mime, dataBase64}
/// - GET/PUT /v1/me/notification-preferences ({items})  (alertas por e-mail)
/// - GET  /v1/me/photo?employmentLinkId                  → {mime, dataBase64, updatedAt}
/// - GET  /v1/me/attendance-score?employmentLinkId       → {today, streak, month}
/// - GET  /v1/me/hour-bank                               → {links: [...]}
/// - GET  /v1/me/schedule?employmentLinkId&month          → {today, days, minutes, ...}
/// Todas levam `X-Tenant-Id`; as escritas, `Origin` igual à origem da API.
///
/// Nunca registra (log) cookie ou corpo de resposta.
class BackendRecordsGateway implements RecordsGateway {
  BackendRecordsGateway({required Uri baseUrl, required SessionStore store, http.Client? client, this.timeout = const Duration(seconds: 20)})
      : _base = baseUrl.replace(path: ''),
        // ignore: prefer_initializing_formals
        _store = store,
        _client = client ?? http.Client();

  final Uri _base;
  final SessionStore _store;
  final http.Client _client;
  final Duration timeout;

  Uri _u(String path, [Map<String, String>? query]) => _base.replace(path: path, queryParameters: query);

  Future<Map<String, String>> _headers(String tenantId, {bool write = false}) async {
    final cookie = await _store.read();
    if (cookie == null) throw const RecordsException(RecordsFailure.sessionExpired);
    return {
      'accept': 'application/json',
      'cookie': cookie,
      'x-tenant-id': tenantId,
      if (write) 'content-type': 'application/json',
      if (write) 'origin': _base.origin,
    };
  }

  Future<Map<String, Object?>> _get(String tenantId, String path, [Map<String, String>? query]) async {
    final headers = await _headers(tenantId);
    return _check(await _send(() => _client.get(_u(path, query), headers: headers)), 200);
  }

  Future<Map<String, Object?>> _post(String tenantId, String path, Object? body, int expected) async {
    final headers = await _headers(tenantId, write: true);
    return _check(await _send(() => _client.post(_u(path), headers: headers, body: body == null ? null : jsonEncode(body))), expected);
  }

  Future<http.Response> _send(Future<http.Response> Function() call, {Duration? limit}) async {
    try {
      return await call().timeout(limit ?? timeout);
    } on TimeoutException {
      throw const RecordsException(RecordsFailure.network);
    } on http.ClientException {
      throw const RecordsException(RecordsFailure.network);
    }
  }

  Map<String, Object?> _check(http.Response r, int expected) {
    if (r.statusCode != expected && !(expected == 201 && r.statusCode == 200)) throw RecordsException(_failure(r));
    try {
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      if (d is Map<String, Object?>) return d;
    } on FormatException {
      // cai no erro abaixo
    }
    throw const RecordsException(RecordsFailure.server);
  }

  static RecordsFailure _failure(http.Response r) {
    String? code;
    try {
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      if (d is Map && d['error'] is Map) code = (d['error'] as Map)['code'] as String?;
    } catch (_) {
      // sem corpo legível
    }
    if (r.statusCode == 401) return RecordsFailure.sessionExpired;
    return switch (code) {
      'tenant_suspended' => RecordsFailure.tenantSuspended,
      'employment_link_not_found' => RecordsFailure.noLink,
      'receipt_not_available' => RecordsFailure.receiptNotAvailable,
      'adjustment_pending_conflict' => RecordsFailure.pendingConflict,
      'invalid_work_date' => RecordsFailure.invalidWorkDate,
      'work_date_outside_employment' => RecordsFailure.outsideEmployment,
      'adjustment_time_required' => RecordsFailure.timeRequired,
      'invalid_clock_time' => RecordsFailure.invalidClock,
      'adjustment_in_future' => RecordsFailure.inFuture,
      'adjustment_punch_not_found' => RecordsFailure.punchNotFound,
      'adjustment_duplicate_item' => RecordsFailure.duplicateItem,
      'adjustment_punch_already_disregarded' => RecordsFailure.alreadyDisregarded,
      'adjustment_already_closed' => RecordsFailure.alreadyClosed,
      'company_inactive' => RecordsFailure.companyInactive,
      'certificate_file_too_large' || 'payload_too_large' => RecordsFailure.certificateFileTooLarge,
      'invalid_certificate_file' || 'certificate_file_required' => RecordsFailure.certificateFileInvalid,
      'too_many_pending_certificates' => RecordsFailure.certificateTooManyPending,
      'certificate_overlap' => RecordsFailure.certificateOverlap,
      'leave_overlap' => RecordsFailure.certificateLeaveOverlap,
      'leave_before_admission' || 'leave_after_termination' => RecordsFailure.certificateOutsideEmployment,
      'certificate_period_too_long' => RecordsFailure.certificatePeriodTooLong,
      'invalid_hours' => RecordsFailure.certificateHoursInvalid,
      'hour_leave_overlap' => RecordsFailure.certificateHoursOverlap,
      'kind_needs_full_days' || 'hours_need_single_day' => RecordsFailure.certificateNeedsFullDays,
      'certificate_already_closed' => RecordsFailure.certificateClosed,
      'medical_certificate_not_found' || 'certificate_file_not_found' => RecordsFailure.certificateNotFound,
      'notification_kind_mandatory' => RecordsFailure.alertMandatory,
      _ => RecordsFailure.server,
    };
  }

  // ------------------------------------------------------------- leituras

  @override
  Future<List<OwnPunch>> punches(String tenantId, String employmentLinkId, {required String from, required String to}) async {
    final j = await _get(tenantId, '/v1/me/punches', {'employmentLinkId': employmentLinkId, 'from': from, 'to': to});
    return [for (final raw in _list(j['items'])) _punch(raw)];
  }

  @override
  Future<AttendanceEffects> effects(String tenantId, String employmentLinkId, {required String from, required String to}) async {
    final j = await _get(tenantId, '/v1/me/attendance-effects', {'employmentLinkId': employmentLinkId, 'from': from, 'to': to});
    return AttendanceEffects(
      included: [
        for (final raw in _list(j['included']).map(_map))
          IncludedEffect(
            itemId: raw['itemId'] is String ? raw['itemId'] as String : null,
            adjustmentId: _str(raw, 'adjustmentId'),
            workDate: _str(raw, 'workDate'),
            at: _date(raw['at']),
            reason: _str(raw, 'reason'),
            decidedByName: _str(raw, 'decidedByName'),
            selfConfirmed: raw['selfConfirmed'] == true,
          )
      ],
      disregarded: [
        for (final raw in _list(j['disregarded']).map(_map))
          DisregardedEffect(
            punchId: _str(raw, 'punchId'),
            workDate: _str(raw, 'workDate'),
            reason: _str(raw, 'reason'),
            decidedByName: _str(raw, 'decidedByName'),
          )
      ],
    );
  }

  @override
  Future<PunchReceipt> receipt(String tenantId, String punchId) async {
    final j = await _get(tenantId, '/v1/me/punches/${Uri.encodeComponent(punchId)}/receipt');
    final employer = _map(j['employer']);
    final employee = _map(j['employee']);
    final nsr = j['nsr'];
    if (nsr is! int || j['signed'] is! bool) throw const RecordsException(RecordsFailure.server);
    final cnpj = employer['cnpj'];
    return PunchReceipt(
      punchId: _str(j, 'punchId'),
      title: _str(j, 'title'),
      employerName: _str(employer, 'name'),
      employerCnpj: cnpj is String ? cnpj : null,
      place: _str(j, 'place'),
      employeeName: _str(employee, 'name'),
      employeeCpf: _str(employee, 'cpf'),
      markedAtLocal: _str(j, 'markedAtLocal'),
      kind: PunchKind.parse(j['kind']),
      nsr: nsr,
      hash: _str(j, 'hash'),
      fromTerminal: j['collector'] == 'terminal',
      signed: j['signed'] as bool,
    );
  }

  @override
  Future<AdjustmentPage> adjustments(String tenantId, String employmentLinkId, {String? cursor}) async {
    final j = await _get(tenantId, '/v1/me/attendance-adjustments', {
      'employmentLinkId': employmentLinkId,
      'limit': '50',
      'cursor': ?cursor,
    });
    final page = j['page'];
    final next = page is Map ? page['nextCursor'] : null;
    return AdjustmentPage(items: [for (final raw in _list(j['items'])) _adjustment(raw)], nextCursor: next is String ? next : null);
  }

  // -------------------------------------------------------------- escritas

  @override
  Future<Adjustment> createAdjustment(String tenantId,
      {required String employmentLinkId, required String workDate, required String reason, required List<AdjustmentItemInput> items}) async {
    final j = await _post(
        tenantId,
        '/v1/me/attendance-adjustments',
        {
          'employmentLinkId': employmentLinkId,
          'workDate': workDate,
          'reason': reason,
          'items': [for (final i in items) i.toJson()],
        },
        201);
    return _adjustment(j);
  }

  @override
  Future<Adjustment> cancelAdjustment(String tenantId, String adjustmentId) async =>
      _adjustment(await _post(tenantId, '/v1/attendance-adjustments/${Uri.encodeComponent(adjustmentId)}/cancel', null, 200));

  // ------------------------------------------------------------- documentos

  static const _certificatesPath = '/v1/me/medical-certificates';

  /// O envio leva o arquivo: numa rede fraca demora mais que as outras rotas.
  static const _uploadLimit = Duration(seconds: 90);

  /// Servidor antigo, sem a rota: 404 genérico (sem código) → null.
  @override
  Future<CertificatePage?> certificates(String tenantId, String employmentLinkId, {String? cursor}) async {
    final headers = await _headers(tenantId);
    final r = await _send(() => _client.get(_u(_certificatesPath, {'employmentLinkId': employmentLinkId, 'limit': '20', 'cursor': ?cursor}), headers: headers));
    if (r.statusCode == 404 && _failure(r) == RecordsFailure.server) return null;
    final j = _check(r, 200);
    final page = j['page'];
    final next = page is Map ? page['nextCursor'] : null;
    return CertificatePage(items: [for (final raw in _list(j['items'])) _certificate(raw)], nextCursor: next is String ? next : null);
  }

  @override
  Future<Certificate> sendCertificate(String tenantId,
      {required String employmentLinkId, required CertificateKind kind, required PickedCertificate file, required String startsOn, required String endsOn, CertificateHours? hours, String? note}) async {
    // O content-type (com o separador) é do próprio multipart.
    final headers = await _headers(tenantId, write: true)..remove('content-type');
    final request = http.MultipartRequest('POST', _u(_certificatesPath))
      ..headers.addAll(headers)
      ..fields.addAll({
        'employmentLinkId': employmentLinkId,
        // Sem o motivo, o servidor entende atestado médico: assim ele também sai
        // para um servidor que ainda não conhece os outros motivos.
        if (kind != CertificateKind.sickLeave) 'kind': kind.wire,
        'startsOn': startsOn, 'endsOn': endsOn,
        if (hours != null) ...{'startsAt': hours.startsAt, 'endsAt': hours.endsAt},
        'note': ?note,
      })
      ..files.add(http.MultipartFile.fromBytes('file', file.bytes, filename: file.name));
    return _certificate(_check(await _send(() async => http.Response.fromStream(await _client.send(request)), limit: _uploadLimit), 201));
  }

  @override
  Future<Certificate> cancelCertificate(String tenantId, String certificateId) async =>
      _certificate(await _post(tenantId, '$_certificatesPath/${Uri.encodeComponent(certificateId)}/cancel', null, 200));

  @override
  Future<CertificateFile> certificateFile(String tenantId, String certificateId) async {
    final headers = await _headers(tenantId);
    final j = _check(await _send(() => _client.get(_u('$_certificatesPath/${Uri.encodeComponent(certificateId)}/file'), headers: headers), limit: _uploadLimit), 200);
    try {
      return CertificateFile(bytes: base64Decode(_str(j, 'dataBase64')), mime: _str(j, 'mime'));
    } on FormatException {
      throw const RecordsException(RecordsFailure.server);
    }
  }

  // ---------------------------------------------------- alertas por e-mail

  static const _alertsPath = '/v1/me/notification-preferences';

  @override
  Future<List<EmailAlert>> emailAlerts(String tenantId) async => _alerts(await _get(tenantId, _alertsPath));

  @override
  Future<List<EmailAlert>> updateEmailAlerts(String tenantId, Map<String, bool> changes) async {
    final headers = await _headers(tenantId, write: true);
    final body = jsonEncode({
      'items': [for (final e in changes.entries) {'kind': e.key, 'enabled': e.value}]
    });
    return _alerts(_check(await _send(() => _client.put(_u(_alertsPath), headers: headers, body: body)), 200));
  }

  static List<EmailAlert> _alerts(Map<String, Object?> j) => [
        for (final raw in _list(j['items']).map(_map))
          if (raw['mandatory'] is bool && raw['enabled'] is bool)
            EmailAlert(
              kind: _str(raw, 'kind'),
              label: _str(raw, 'label'),
              audience: _str(raw, 'audience'),
              mandatory: raw['mandatory'] as bool,
              enabled: raw['enabled'] as bool,
            )
          else
            throw const RecordsException(RecordsFailure.server),
      ];

  // ------------------------------------------------------------ minha foto

  /// Qualquer 404 vira "sem foto": photo_not_found, vínculo que não é da
  /// pessoa e o 404 genérico do servidor que ainda não tem a rota.
  @override
  Future<ProfilePhoto?> myPhoto(String tenantId, String employmentLinkId) async {
    final headers = await _headers(tenantId);
    final r = await _send(() => _client.get(_u('/v1/me/photo', {'employmentLinkId': employmentLinkId}), headers: headers));
    if (r.statusCode == 404) return null;
    final j = _check(r, 200);
    try {
      final bytes = base64Decode(_str(j, 'dataBase64'));
      if (bytes.isEmpty) throw const RecordsException(RecordsFailure.server);
      return ProfilePhoto(bytes: bytes, mime: _str(j, 'mime'));
    } on FormatException {
      throw const RecordsException(RecordsFailure.server);
    }
  }

  /// Servidor antigo, sem a rota: 404 genérico (sem código) → null, o sol
  /// não aparece. Vínculo que não é da pessoa (404 com código) é falha.
  @override
  Future<AttendanceScore?> myAttendanceScore(String tenantId, String employmentLinkId) async {
    final headers = await _headers(tenantId);
    final r = await _send(() => _client.get(_u('/v1/me/attendance-score', {'employmentLinkId': employmentLinkId}), headers: headers));
    if (r.statusCode == 404 && _failure(r) == RecordsFailure.server) return null;
    return _score(_check(r, 200));
  }

  /// Servidor antigo, sem a rota: 404 genérico (sem código) → null.
  @override
  Future<List<HourBankLink>?> myHourBank(String tenantId) async {
    final headers = await _headers(tenantId);
    final r = await _send(() => _client.get(_u('/v1/me/hour-bank'), headers: headers));
    if (r.statusCode == 404 && _failure(r) == RecordsFailure.server) return null;
    final j = _check(r, 200);
    return [for (final raw in _list(j['links'])) _bankLink(_map(raw))];
  }

  /// Servidor antigo, sem a rota: 404 genérico (sem código) → null.
  @override
  Future<MonthSchedule?> mySchedule(String tenantId, String employmentLinkId, {required String month}) async {
    final headers = await _headers(tenantId);
    final r = await _send(() => _client.get(_u('/v1/me/schedule', {'employmentLinkId': employmentLinkId, 'month': month}), headers: headers));
    if (r.statusCode == 404 && _failure(r) == RecordsFailure.server) return null;
    final j = _check(r, 200);
    return MonthSchedule(
      month: _str(j, 'month'),
      today: _str(j, 'today'),
      days: [for (final raw in _list(j['days'])) _monthDay(_map(raw))],
      minutes: _int(j, 'minutes'),
      workDays: _int(j, 'workDays'),
      daysOff: _int(j, 'daysOff'),
      undefinedWeeks: _int(j, 'undefinedWeeks'),
    );
  }

  // ------------------------------------------------------------- conversão

  static MonthDay _monthDay(Map<String, Object?> d) {
    String? text(Object? v) => v is String ? v : null;
    final leave = d['leave'], holiday = d['holiday'], floating = d['floating'], usual = d['usual'];
    final kind = switch (d['kind']) {
      'work' => DayKind.work,
      'off' => DayKind.off,
      'exempt' => DayKind.exempt,
      'outside' => DayKind.outside,
      _ => DayKind.unassigned,
    };
    return MonthDay(
      date: _str(d, 'date'),
      kind: kind,
      startsAt: text(d['startsAt']),
      endsAt: text(d['endsAt']),
      breaks: [
        for (final b in _list(d['breaks']).map(_map)) BreakPlan(startsAt: _str(b, 'startsAt'), endsAt: _str(b, 'endsAt')),
      ],
      breakMinutes: _int(d, 'breakMinutes'),
      minutes: _int(d, 'minutes'),
      leaveKind: leave is Map ? text(leave['kind']) ?? '' : null,
      holiday: holiday is Map ? text(holiday['name']) ?? 'Feriado' : null,
      bankOff: kind == DayKind.work && leave == null && holiday == null ? BankDayOff.parse(d['bankOff']) : null,
      floatingPending: floating is Map && floating['state'] == 'pending',
      usual: usual is Map ? UsualShift(startsAt: text(usual['startsAt']), endsAt: text(usual['endsAt'])) : null,
    );
  }

  static HourBankLink _bankLink(Map<String, Object?> m) {
    final expiring = m['expiring'];
    final payments = m['payments'];
    return HourBankLink(
      employmentLinkId: _str(m, 'employmentLinkId'),
      companyName: _str(m, 'companyName'),
      configured: m['configured'] == true,
      asOf: _str(m, 'asOf'),
      balanceMinutes: _int(m, 'balanceMinutes'),
      pendingMinutes: _int(m, 'pendingMinutes'),
      days: [for (final raw in _list(m['days'])) _bankDay(_map(raw))],
      // Servidor sem o campo: nada vencendo.
      expiring: [
        if (expiring is List)
          for (final raw in expiring) BankExpiring(expiresOn: _str(_map(raw), 'expiresOn'), minutes: _int(_map(raw), 'minutes'))
      ],
      // Servidor sem o campo: nenhuma hora paga.
      payments: [
        if (payments is List)
          for (final raw in payments.map(_map))
            BankPayment(paidOn: _str(raw, 'paidOn'), minutes: _int(raw, 'minutes'), expiredMin: _int(raw, 'expiredMin'), bankMin: _int(raw, 'bankMin')),
      ],
    );
  }

  static BankDay _bankDay(Map<String, Object?> d) {
    final reason = d['reason'];
    final absence = d['absenceMin'];
    return BankDay(
      date: _str(d, 'date'),
      balanceMin: _int(d, 'balanceMin'),
      pendingMin: _int(d, 'pendingMin'),
      approvedMin: _int(d, 'approvedMin'),
      rejectedMin: _int(d, 'rejectedMin'),
      status: OvertimeStatus.parse(d['status']),
      reason: reason is String && reason.trim().isNotEmpty ? reason : null,
      // Servidor antigo, sem o campo: sem falta.
      absenceMin: absence is num ? absence.round() : 0,
      bankOff: BankOff.parse(d['bankOff']),
    );
  }

  static AttendanceScore _score(Map<String, Object?> j) {
    final streak = _map(j['streak']);
    final month = _map(j['month']);
    final parts = month['parts'];
    final score = month['score'];
    final occurrences = <Occurrence>[];
    for (final raw in _list(month['occurrences'])) {
      final o = _occurrence(_map(raw));
      if (o != null) occurrences.add(o);
    }
    return AttendanceScore(
      today: _str(j, 'today'),
      current: _int(streak, 'current'),
      best: _int(streak, 'best'),
      status: StreakStatus.parse(streak['status']),
      recent: [for (final raw in _list(streak['recent'])) _streakDay(_map(raw))],
      month: MonthScore(
        from: _str(month, 'from'),
        to: _str(month, 'to'),
        score: score is num ? score.round() : null,
        tier: ScoreTier.parse(month['tier']),
        parts: parts is Map<String, Object?>
            ? ScoreParts(onTime: _num(parts, 'onTime'), presence: _num(parts, 'presence'), complete: _num(parts, 'complete'))
            : null,
        scheduledDays: _int(month, 'scheduledDays'),
        presentDays: _int(month, 'presentDays'),
        absences: _int(month, 'absences'),
        onTimeDays: _int(month, 'onTimeDays'),
        completeDays: _int(month, 'completeDays'),
        justifiedDays: switch (month['justifiedDays']) { final num v => v.round(), _ => 0 },
        achievements: [for (final a in _list(month['achievements'])) if (a is String) a],
        occurrences: occurrences,
        rule: _scoreRule(month['rule']),
        manualLoss: switch (month['manualLoss']) { final num v => v.toDouble(), _ => 0 },
        deductions: [
          for (final raw in _list(month['deductions'] ?? const <Object?>[]))
            if (_map(raw) case final d) PointDeduction(date: _str(d, 'date'), name: _str(d, 'name'), points: _num(d, 'points'), note: _str(d, 'note')),
        ],
        arrivals: [
          for (final raw in _list(month['arrivals'] ?? const <Object?>[]))
            if (_map(raw) case final a)
              if (DateTime.tryParse('${a['locatedAt']}') case final at?) Arrival(date: _str(a, 'date'), locatedAt: at.toUtc()),
        ],
      ),
    );
  }

  /// Servidor antigo, sem a regra: a padrão.
  static ScoreRule _scoreRule(Object? raw) {
    if (raw is! Map<String, Object?>) return const ScoreRule();
    final points = raw['points'];
    return ScoreRule(
      manualMax: _num(raw, 'manualMax'),
      points: points is Map<String, Object?>
          ? {
              for (final e in points.entries)
                ?OccurrenceKind.parse(e.key): _num(points, e.key),
            }
          : null,
    );
  }

  static StreakDay _streakDay(Map<String, Object?> d) => StreakDay(_str(d, 'date'), StreakDayState.parse(d['state']));

  /// Tipo desconhecido (servidor mais novo) fica de fora.
  static Occurrence? _occurrence(Map<String, Object?> o) {
    final kind = OccurrenceKind.parse(o['kind']);
    if (kind == null) return null;
    final lateMin = o['lateMin'];
    return Occurrence(date: _str(o, 'date'), kind: kind, excused: o['excused'] == true, lateMin: lateMin is num ? lateMin.round() : null, points: switch (o['points']) { final num v => v.toDouble(), _ => null });
  }

  static int _int(Map<String, Object?> m, String key) {
    final v = m[key];
    return v is num ? v.round() : throw const RecordsException(RecordsFailure.server);
  }

  static double _num(Map<String, Object?> m, String key) {
    final v = m[key];
    return v is num ? v.toDouble() : throw const RecordsException(RecordsFailure.server);
  }

  static OwnPunch _punch(Object? raw) {
    final m = _map(raw);
    final review = m['review'];
    final nsr = m['nsr'];
    final distance = m['distanceM'];
    return OwnPunch(
      id: _str(m, 'id'),
      kind: PunchKind.parse(m['kind']),
      recordedAt: _date(m['recordedAt']),
      workDate: _str(m, 'workDate'),
      confirmed: m['status'] == 'confirmed',
      fromTerminal: m['source'] == 'terminal',
      byCode: m['identificationMethod'] == 'code',
      verdict: switch (m['locationStatus']) {
        'inside' => LocationVerdict.inside,
        'outside' => LocationVerdict.outside,
        'no_area' => LocationVerdict.noArea,
        _ => LocationVerdict.unavailable,
      },
      areaName: m['areaName'] is String ? m['areaName'] as String : null,
      distanceM: distance is int ? distance : null,
      mockLocation: m['mockLocation'] == true,
      notThePerson: review is Map && review['status'] == 'not_the_person',
      nsr: nsr is int ? nsr : null,
    );
  }

  static Adjustment _adjustment(Object? raw) {
    final m = _map(raw);
    final perms = m['permissions'];
    final decidedBy = m['decidedBy'];
    final decidedAt = m['decidedAt'];
    final note = m['decisionNote'];
    return Adjustment(
      id: _str(m, 'id'),
      workDate: _str(m, 'workDate'),
      items: [
        for (final i in m['items'] is List ? m['items'] as List : const <Object>[])
          AdjustmentItem(
            kind: _map(i)['kind'] == 'disregard' ? AdjustmentItemKind.disregard : AdjustmentItemKind.include,
            at: _date(_map(i)['at']),
            punchId: _map(i)['punchId'] is String ? _map(i)['punchId'] as String : null,
          )
      ],
      reason: _str(m, 'reason'),
      status: switch (m['status']) {
        'pending' => AdjustmentStatus.pending,
        'approved' => AdjustmentStatus.approved,
        'rejected' => AdjustmentStatus.rejected,
        'cancelled' => AdjustmentStatus.cancelled,
        _ => throw const RecordsException(RecordsFailure.server),
      },
      createdAt: _date(m['createdAt']),
      createdByName: _str(_map(m['createdBy']), 'name'),
      createdByEmployee: m['createdByEmployee'] == true,
      appliedDirectly: m['appliedDirectly'] == true,
      selfConfirmed: m['selfConfirmed'] == true,
      canCancel: perms is Map && perms['canCancel'] == true,
      requestedEntry: m['requestedEntry'] is String ? m['requestedEntry'] as String : null,
      requestedExit: m['requestedExit'] is String ? m['requestedExit'] as String : null,
      decisionNote: note is String ? note : null,
      decidedByName: decidedBy is Map && decidedBy['name'] is String ? decidedBy['name'] as String : null,
      decidedAt: decidedAt is String ? DateTime.tryParse(decidedAt)?.toUtc() : null,
      correctsAdjustmentId: m['correctsAdjustmentId'] is String ? m['correctsAdjustmentId'] as String : null,
      correctedByAdjustmentId: m['correctedByAdjustmentId'] is String ? m['correctedByAdjustmentId'] as String : null,
    );
  }

  static Certificate _certificate(Object? raw) {
    final m = _map(raw);
    final perms = m['permissions'];
    final decidedBy = m['decidedBy'];
    String? text(String key) => m[key] is String ? m[key] as String : null;
    // Servidor antigo não informa as horas: dias inteiros.
    CertificateHours? hours(String from, String until) => switch ((text(from), text(until))) {
          (final f?, final u?) => (startsAt: f, endsAt: u),
          _ => null,
        };
    return Certificate(
      id: _str(m, 'id'),
      // Servidor antigo não informa o motivo: só havia atestado médico.
      kind: CertificateKind.parse(text('kind') ?? CertificateKind.sickLeave.wire),
      approvedKind: switch (text('approvedKind')) { final k? => CertificateKind.parse(k), null => null },
      startsOn: _str(m, 'startsOn'),
      endsOn: _str(m, 'endsOn'),
      hours: hours('startsAt', 'endsAt'),
      approvedStartsOn: text('approvedStartsOn'),
      approvedEndsOn: text('approvedEndsOn'),
      approvedHours: hours('approvedStartsAt', 'approvedEndsAt'),
      status: switch (m['status']) {
        'pending' => CertificateStatus.pending,
        'approved' => CertificateStatus.approved,
        'rejected' => CertificateStatus.rejected,
        'cancelled' => CertificateStatus.cancelled,
        _ => throw const RecordsException(RecordsFailure.server),
      },
      createdAt: _date(m['createdAt']),
      hasFile: m['fileMime'] is String,
      canCancel: perms is Map && perms['canCancel'] == true,
      leaveCancelled: m['leaveCancelled'] == true,
      decisionNote: text('decisionNote'),
      decidedByName: decidedBy is Map && decidedBy['name'] is String ? decidedBy['name'] as String : null,
      decidedAt: m['decidedAt'] == null ? null : _date(m['decidedAt']),
    );
  }

  static List<Object?> _list(Object? v) => v is List ? v : throw const RecordsException(RecordsFailure.server);
  static Map<String, Object?> _map(Object? v) => v is Map<String, Object?> ? v : throw const RecordsException(RecordsFailure.server);
  static String _str(Map<String, Object?> m, String key) {
    final v = m[key];
    return v is String ? v : throw const RecordsException(RecordsFailure.server);
  }

  static DateTime _date(Object? v) {
    final d = v is String ? DateTime.tryParse(v) : null;
    return d?.toUtc() ?? (throw const RecordsException(RecordsFailure.server));
  }
}
