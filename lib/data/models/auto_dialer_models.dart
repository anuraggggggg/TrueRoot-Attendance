import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/models/calling_workflow_models.dart';

enum CallingSessionState {
  active('ACTIVE'),
  paused('PAUSED'),
  completed('COMPLETED');

  const CallingSessionState(this.wireValue);
  final String wireValue;

  static CallingSessionState parse(String? raw) {
    final normalized = raw?.trim().toUpperCase() ?? '';
    switch (normalized) {
      case 'PAUSED':
        return CallingSessionState.paused;
      case 'COMPLETED':
      case 'ENDED':
      case 'CLOSED':
        return CallingSessionState.completed;
      default:
        return CallingSessionState.active;
    }
  }
}

/// Page of eligible assigned leads returned by
/// `GET /mobile/calling/eligible?statusId={id}&page=1`.
class CallingEligibleLeadsPage {
  const CallingEligibleLeadsPage({
    required this.statusId,
    required this.page,
    required this.leads,
    this.totalCount = 0,
    this.hasMore = false,
  });

  final String statusId;
  final int page;
  final List<CallingLeadCandidate> leads;
  final int totalCount;
  final bool hasMore;

  factory CallingEligibleLeadsPage.fromApiResponse(
    Object? body, {
    required String statusId,
    int fallbackPage = 1,
  }) {
    if (body is List) {
      final leads = body
          .whereType<Map>()
          .map(
            (item) =>
                CallingLeadCandidate.fromJson(Map<String, dynamic>.from(item)),
          )
          .where((l) => l.leadId.isNotEmpty)
          .toList(growable: false);
      return CallingEligibleLeadsPage(
        statusId: statusId,
        page: fallbackPage,
        leads: leads,
        totalCount: leads.length,
      );
    }

    final root = body is Map
        ? Map<String, dynamic>.from(body)
        : const <String, dynamic>{};
    final data = root['data'] is Map
        ? Map<String, dynamic>.from(root['data'] as Map)
        : root;

    final rawList =
        data['leads'] ??
        data['items'] ??
        data['eligible'] ??
        data['records'] ??
        root['data'];

    final leads = rawList is List
        ? rawList
              .whereType<Map>()
              .map(
                (item) => CallingLeadCandidate.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .where((l) => l.leadId.isNotEmpty)
              .toList(growable: false)
        : const <CallingLeadCandidate>[];

    final page =
        (data['page'] as num?)?.toInt() ??
        (root['page'] as num?)?.toInt() ??
        fallbackPage;
    final totalCount =
        (data['totalCount'] as num?)?.toInt() ??
        (data['total'] as num?)?.toInt() ??
        leads.length;
    final hasMore = data['hasMore'] == true || data['hasNext'] == true;

    return CallingEligibleLeadsPage(
      statusId: statusId,
      page: page,
      leads: leads,
      totalCount: totalCount,
      hasMore: hasMore,
    );
  }
}

/// Queue counts and session state returned by
/// `GET /mobile/calling/sessions/{id}/progress`.
class CallingSessionProgress {
  const CallingSessionProgress({
    required this.sessionId,
    required this.state,
    this.waitingCount = 0,
    this.offeredCount = 0,
    this.calledCount = 0,
    this.skippedCount = 0,
    this.ineligibleCount = 0,
  });

  final String sessionId;
  final CallingSessionState state;
  final int waitingCount;
  final int offeredCount;
  final int calledCount;
  final int skippedCount;
  final int ineligibleCount;

  bool get hasRemainingOffers => waitingCount > 0 || offeredCount > 0;
  bool get canDial => state == CallingSessionState.active && hasRemainingOffers;

  Map<String, dynamic> toJson() {
    return {
      'sessionId': sessionId,
      'state': state.wireValue,
      'WAITING': waitingCount,
      'OFFERED': offeredCount,
      'CALLED': calledCount,
      'SKIPPED': skippedCount,
      'INELIGIBLE': ineligibleCount,
    };
  }

  factory CallingSessionProgress.fromJson(
    Map<String, dynamic> json, {
    String fallbackSessionId = '',
  }) {
    final countsNode = json['counts'] is Map
        ? Map<String, dynamic>.from(json['counts'] as Map)
        : json['summary'] is Map
        ? Map<String, dynamic>.from(json['summary'] as Map)
        : const <String, dynamic>{};
    final merged = <String, dynamic>{...json, ...countsNode};

    final stateRaw = _readFirst(merged, const [
      'state',
      'sessionState',
      'status',
    ]);

    return CallingSessionProgress(
      sessionId:
          _readFirst(merged, const ['sessionId', 'id']) ?? fallbackSessionId,
      state: CallingSessionState.parse(stateRaw),
      waitingCount: _readInt(merged, const ['WAITING', 'waiting', 'waitingCount']),
      offeredCount: _readInt(merged, const ['OFFERED', 'offered', 'offeredCount']),
      calledCount: _readInt(merged, const ['CALLED', 'called', 'calledCount']),
      skippedCount: _readInt(merged, const ['SKIPPED', 'skipped', 'skippedCount']),
      ineligibleCount: _readInt(merged, const [
        'INELIGIBLE',
        'ineligible',
        'ineligibleCount',
      ]),
    );
  }

  factory CallingSessionProgress.fromApiResponse(
    Object? body, {
    required String fallbackSessionId,
  }) {
    final root = body is Map
        ? Map<String, dynamic>.from(body)
        : const <String, dynamic>{};
    final data = root['data'] is Map
        ? Map<String, dynamic>.from(root['data'] as Map)
        : root['progress'] is Map
        ? Map<String, dynamic>.from(root['progress'] as Map)
        : root;
    return CallingSessionProgress.fromJson(
      data,
      fallbackSessionId: fallbackSessionId,
    );
  }
}

/// Active Auto-Dialer session persisted across app pauses and restarts.
class CallingAutoDialerSession {
  const CallingAutoDialerSession({
    required this.sessionId,
    required this.statusId,
    required this.employeeId,
    required this.state,
    required this.startedAt,
    this.progress,
  });

  final String sessionId;
  final String statusId;
  final String employeeId;
  final CallingSessionState state;
  final DateTime startedAt;
  final CallingSessionProgress? progress;

  bool get isActive => state == CallingSessionState.active;

  CallingAutoDialerSession copyWith({
    CallingSessionState? state,
    CallingSessionProgress? progress,
  }) {
    return CallingAutoDialerSession(
      sessionId: sessionId,
      statusId: statusId,
      employeeId: employeeId,
      state: state ?? this.state,
      startedAt: startedAt,
      progress: progress ?? this.progress,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'sessionId': sessionId,
      'statusId': statusId,
      'employeeId': employeeId,
      'state': state.wireValue,
      'startedAt': startedAt.toUtc().toIso8601String(),
      if (progress != null) 'progress': progress!.toJson(),
    };
  }

  factory CallingAutoDialerSession.fromJson(Map<String, dynamic> json) {
    final sessionId =
        _readFirst(json, const ['sessionId', 'id', 'session_id']) ?? '';
    final statusId = _readFirst(json, const ['statusId', 'status_id']) ?? '';
    final employeeId =
        _readFirst(json, const ['employeeId', 'employee_id']) ?? '';
    final state = CallingSessionState.parse(
      _readFirst(json, const ['state', 'sessionState', 'status']),
    );
    final startedAt =
        DateTime.tryParse(json['startedAt']?.toString() ?? '')?.toUtc() ??
        DateTime.now().toUtc();
    final progress = json['progress'] is Map
        ? CallingSessionProgress.fromJson(
            Map<String, dynamic>.from(json['progress'] as Map),
            fallbackSessionId: sessionId,
          )
        : null;

    return CallingAutoDialerSession(
      sessionId: sessionId,
      statusId: statusId,
      employeeId: employeeId,
      state: state,
      startedAt: startedAt,
      progress: progress,
    );
  }

  factory CallingAutoDialerSession.fromApiResponse(
    Object? body, {
    required String statusId,
    required String employeeId,
  }) {
    final root = body is Map
        ? Map<String, dynamic>.from(body)
        : const <String, dynamic>{};
    final data = root['data'] is Map
        ? Map<String, dynamic>.from(root['data'] as Map)
        : root['session'] is Map
        ? Map<String, dynamic>.from(root['session'] as Map)
        : root;

    final sessionId =
        _readFirst(data, const ['sessionId', 'id', 'session_id']) ?? '';
    final state = CallingSessionState.parse(
      _readFirst(data, const ['state', 'sessionState', 'status']),
    );
    final startedAt =
        DateTime.tryParse(
          data['startedAt']?.toString() ?? data['createdAt']?.toString() ?? '',
        )?.toUtc() ??
        DateTime.now().toUtc();
    final progress = data['progress'] is Map
        ? CallingSessionProgress.fromJson(
            Map<String, dynamic>.from(data['progress'] as Map),
            fallbackSessionId: sessionId,
          )
        : null;

    return CallingAutoDialerSession(
      sessionId: sessionId,
      statusId: _readFirst(data, const ['statusId', 'status_id']) ?? statusId,
      employeeId:
          _readFirst(data, const ['employeeId', 'employee_id']) ?? employeeId,
      state: state,
      startedAt: startedAt,
      progress: progress,
    );
  }
}

/// An issued Auto-Dialer lead offer from
/// `GET /mobile/calling/sessions/{id}/next`.
///
/// Retains its nullable [queueEntryId] locally until a matching outgoing call
/// is synchronized or the offer is explicitly skipped.
class CallingDialerOffer {
  CallingDialerOffer({
    required this.sessionId,
    required this.employeeId,
    required this.lead,
    required this.issuedAt,
    this.queueEntryId,
    String? phoneNumber,
    this.eligible = true,
    this.ineligibleReason,
    this.linkedExternalId,
  }) : phoneNumber = normalizeCallingPhoneNumber(phoneNumber ?? lead.phone);

  final String? queueEntryId;
  final String sessionId;
  final String employeeId;
  final CallingLeadCandidate lead;
  final String? phoneNumber;
  final DateTime issuedAt;
  final bool eligible;
  final String? ineligibleReason;

  /// Populated once an outgoing call matches locally, retaining `queueEntryId`
  /// on both the offer and `CallingSyncEvent` across retries until synced.
  final String? linkedExternalId;

  CallingDialerOffer copyWith({
    String? linkedExternalId,
    bool? eligible,
    String? ineligibleReason,
  }) {
    return CallingDialerOffer(
      queueEntryId: queueEntryId,
      sessionId: sessionId,
      employeeId: employeeId,
      lead: lead,
      phoneNumber: phoneNumber,
      issuedAt: issuedAt,
      eligible: eligible ?? this.eligible,
      ineligibleReason: ineligibleReason ?? this.ineligibleReason,
      linkedExternalId: linkedExternalId ?? this.linkedExternalId,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'queueEntryId': queueEntryId,
      'sessionId': sessionId,
      'employeeId': employeeId,
      'lead': lead.toJson(),
      'phoneNumber': phoneNumber,
      'issuedAt': issuedAt.toUtc().toIso8601String(),
      'eligible': eligible,
      if (ineligibleReason != null) 'ineligibleReason': ineligibleReason,
      if (linkedExternalId != null) 'linkedExternalId': linkedExternalId,
    };
  }

  factory CallingDialerOffer.fromJson(Map<String, dynamic> json) {
    final leadMap = json['lead'] is Map
        ? Map<String, dynamic>.from(json['lead'] as Map)
        : json;
    return CallingDialerOffer(
      queueEntryId: _readFirst(json, const ['queueEntryId', 'queue_entry_id']),
      sessionId: _readFirst(json, const ['sessionId', 'session_id']) ?? '',
      employeeId: _readFirst(json, const ['employeeId', 'employee_id']) ?? '',
      lead: CallingLeadCandidate.fromJson(leadMap),
      phoneNumber: _readFirst(json, const ['phoneNumber', 'phone']),
      issuedAt:
          DateTime.tryParse(json['issuedAt']?.toString() ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      eligible: json['eligible'] != false && json['ineligible'] != true,
      ineligibleReason: _readFirst(json, const ['ineligibleReason', 'reason']),
      linkedExternalId: json['linkedExternalId']?.toString(),
    );
  }
}

class CallingNextOfferResponse {
  const CallingNextOfferResponse({
    this.offer,
    this.sessionState = CallingSessionState.active,
    this.progress,
    this.leadIneligible = false,
    this.message,
  });

  final CallingDialerOffer? offer;
  final CallingSessionState sessionState;
  final CallingSessionProgress? progress;
  final bool leadIneligible;
  final String? message;

  factory CallingNextOfferResponse.fromApiResponse(
    Object? body, {
    required String sessionId,
    required String employeeId,
  }) {
    final root = body is Map
        ? Map<String, dynamic>.from(body)
        : const <String, dynamic>{};
    final data = root['data'] is Map
        ? Map<String, dynamic>.from(root['data'] as Map)
        : root;

    final sessionState = CallingSessionState.parse(
      _readFirst(data, const ['sessionState', 'state']),
    );
    final progress = data['progress'] is Map
        ? CallingSessionProgress.fromJson(
            Map<String, dynamic>.from(data['progress'] as Map),
            fallbackSessionId: sessionId,
          )
        : null;

    final offerNode = data['offer'] is Map
        ? Map<String, dynamic>.from(data['offer'] as Map)
        : data;
    final hasQueueEntryKey = offerNode.containsKey('queueEntryId') ||
        offerNode.containsKey('queue_entry_id');
    final leadNode = offerNode['lead'] is Map
        ? Map<String, dynamic>.from(offerNode['lead'] as Map)
        : (offerNode.containsKey('leadId') || offerNode.containsKey('id'))
        ? offerNode
        : null;

    final lead = leadNode != null ? CallingLeadCandidate.fromJson(leadNode) : null;
    final validLead = lead != null && lead.leadId.isNotEmpty ? lead : null;

    final eligibleFlag =
        offerNode['eligible'] != false &&
        offerNode['ineligible'] != true &&
        (_readFirst(offerNode, const ['eligibilityStatus', 'offerStatus'])
                ?.toUpperCase() !=
            'INELIGIBLE');

    final offer = (validLead != null || hasQueueEntryKey) && validLead != null
        ? CallingDialerOffer(
            queueEntryId: _readFirst(offerNode, const [
              'queueEntryId',
              'queue_entry_id',
            ]),
            sessionId:
                _readFirst(offerNode, const ['sessionId', 'session_id']) ??
                sessionId,
            employeeId: employeeId,
            lead: validLead,
            phoneNumber: _readFirst(offerNode, const [
              'phoneNumber',
              'phone',
              'dialNumber',
            ]),
            issuedAt:
                DateTime.tryParse(
                  offerNode['issuedAt']?.toString() ??
                      offerNode['offeredAt']?.toString() ??
                      '',
                )?.toUtc() ??
                DateTime.now().toUtc(),
            eligible: eligibleFlag,
            ineligibleReason: _readFirst(offerNode, const [
              'ineligibleReason',
              'reason',
            ]),
          )
        : null;

    final leadIneligible =
        data['leadIneligible'] == true || (offer != null && !offer.eligible);

    return CallingNextOfferResponse(
      offer: offer,
      sessionState: sessionState,
      progress: progress,
      leadIneligible: leadIneligible,
      message: _readFirst(data, const ['message']),
    );
  }
}

/// Decision produced after reconciling Auto-Dialer session progress (e.g.,
/// following a timeout) before deciding whether to dial.
class CallingAutoDialerDecision {
  const CallingAutoDialerDecision({
    required this.shouldDial,
    required this.sessionState,
    this.progress,
    this.offer,
    this.queueRefreshed = false,
    this.reason,
  });

  final bool shouldDial;
  final CallingSessionState sessionState;
  final CallingSessionProgress? progress;
  final CallingDialerOffer? offer;
  final bool queueRefreshed;
  final String? reason;
}

String? _readFirst(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = map[key]?.toString().trim();
    if (value != null && value.isNotEmpty) {
      return value;
    }
  }
  return null;
}

int _readInt(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final raw = map[key];
    if (raw is num) return raw.toInt();
    if (raw is String) {
      final parsed = int.tryParse(raw.trim());
      if (parsed != null) return parsed;
    }
  }
  return 0;
}
