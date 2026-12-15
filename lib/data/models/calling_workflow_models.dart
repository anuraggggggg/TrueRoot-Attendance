import 'package:trueroot_attendance/data/models/calling_analytics_models.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';

enum CallMatchStatus {
  pending('PENDING'),
  matched('MATCHED'),
  ambiguous('AMBIGUOUS'),
  unmatched('UNMATCHED');

  const CallMatchStatus(this.wireValue);
  final String wireValue;

  static CallMatchStatus parse(String? raw) {
    final normalized = raw?.trim().toUpperCase() ?? '';
    switch (normalized) {
      case 'MATCHED':
      case 'AUTO_MATCHED':
      case 'LINKED':
      case 'UNIQUE':
        return CallMatchStatus.matched;
      case 'AMBIGUOUS':
      case 'MULTIPLE':
      case 'NEEDS_SELECTION':
        return CallMatchStatus.ambiguous;
      case 'UNMATCHED':
      case 'UNKNOWN':
      case 'NO_MATCH':
      case 'NONE':
        return CallMatchStatus.unmatched;
      default:
        return CallMatchStatus.pending;
    }
  }
}

enum PostCallUpdateState {
  none('NONE'),
  pending('PENDING'),
  updated('UPDATED'),
  skipped('SKIPPED');

  const PostCallUpdateState(this.wireValue);
  final String wireValue;

  static PostCallUpdateState parse(String? raw) {
    final normalized = raw?.trim().toUpperCase() ?? '';
    switch (normalized) {
      case 'PENDING':
      case 'REQUIRED':
        return PostCallUpdateState.pending;
      case 'UPDATED':
      case 'COMPLETED':
        return PostCallUpdateState.updated;
      case 'SKIPPED':
        return PostCallUpdateState.skipped;
      default:
        return PostCallUpdateState.none;
    }
  }
}

/// Live Calling Master status/outcome option returned by
/// `GET /mobile/calling/config`.
class CallingMasterStatusOption {
  const CallingMasterStatusOption({
    required this.id,
    required this.label,
    this.code,
    this.isBusinessOutcome = true,
    this.isRejection = false,
    this.allowForUnanswered = true,
    this.requiresFollowUp = false,
  });

  final String id;
  final String label;
  final String? code;
  final bool isBusinessOutcome;
  final bool isRejection;
  final bool allowForUnanswered;
  final bool requiresFollowUp;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'label': label,
      if (code != null) 'code': code,
      'isBusinessOutcome': isBusinessOutcome,
      'isRejection': isRejection,
      'allowForUnanswered': allowForUnanswered,
      'requiresFollowUp': requiresFollowUp,
    };
  }

  factory CallingMasterStatusOption.fromJson(Map<String, dynamic> json) {
    final id = _readFirstString(json, const ['id', 'statusId', 'status_id']) ?? '';
    final label =
        _readFirstString(json, const ['label', 'name', 'title', 'statusName']) ??
        id;
    final code = _readFirstString(json, const ['code', 'key', 'slug', 'type']);
    final normalizedCode = (code ?? label).toUpperCase();

    final isRejection =
        json['isRejection'] == true ||
        json['impliesRejection'] == true ||
        normalizedCode.contains('REJECT') ||
        normalizedCode.contains('NOT_INTERESTED') ||
        normalizedCode.contains('DISQUALIFIED');

    final isBusinessOutcome = json['isBusinessOutcome'] != null
        ? json['isBusinessOutcome'] == true
        : !(normalizedCode.contains('NO_OUTCOME') ||
              normalizedCode.contains('ATTEMPT') ||
              normalizedCode.contains('UNANSWERED') ||
              normalizedCode.contains('NO_ANSWER') ||
              normalizedCode.contains('CALLBACK'));

    final allowForUnanswered = json['allowForUnanswered'] != null
        ? json['allowForUnanswered'] == true
        : !isRejection;

    return CallingMasterStatusOption(
      id: id,
      label: label,
      code: code,
      isBusinessOutcome: isBusinessOutcome,
      isRejection: isRejection,
      allowForUnanswered: allowForUnanswered,
      requiresFollowUp: json['requiresFollowUp'] == true,
    );
  }
}

/// Effective Calling Master configuration retrieved from
/// `GET /mobile/calling/config`.
class CallingMasterConfig {
  const CallingMasterConfig({
    this.postCallUpdateMandatory = false,
    this.allowExplicitSkip = true,
    this.statuses = const <CallingMasterStatusOption>[],
    this.permissions,
    this.fetchedAt,
  });

  final bool postCallUpdateMandatory;
  final bool allowExplicitSkip;
  final List<CallingMasterStatusOption> statuses;
  final CallingPermissions? permissions;
  final DateTime? fetchedAt;

  Map<String, dynamic> toJson() {
    return {
      'postCallUpdateMandatory': postCallUpdateMandatory,
      'allowExplicitSkip': allowExplicitSkip,
      'statuses': statuses.map((s) => s.toJson()).toList(growable: false),
      if (fetchedAt != null) 'fetchedAt': fetchedAt!.toUtc().toIso8601String(),
    };
  }

  factory CallingMasterConfig.fromJson(Map<String, dynamic> json) {
    final rawStatuses =
        json['statuses'] ??
        json['masterStatuses'] ??
        json['leadStatuses'] ??
        json['callStatuses'] ??
        json['outcomes'] ??
        json['dispositions'];

    final statuses = rawStatuses is List
        ? rawStatuses
              .whereType<Map>()
              .map(
                (item) => CallingMasterStatusOption.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .where((s) => s.id.isNotEmpty)
              .toList(growable: false)
        : const <CallingMasterStatusOption>[];

    final allowSkipRaw = json['allowExplicitSkip'] ?? json['allowSkip'];
    final parsedPermissions = CallingPermissions.fromPayload(json);

    return CallingMasterConfig(
      postCallUpdateMandatory: json['postCallUpdateMandatory'] == true,
      allowExplicitSkip: allowSkipRaw != false,
      statuses: statuses,
      permissions: parsedPermissions.hasExplicitSource ? parsedPermissions : null,
      fetchedAt: DateTime.tryParse(
        json['fetchedAt']?.toString() ?? '',
      )?.toUtc(),
    );
  }

  factory CallingMasterConfig.fromApiResponse(Object? body) {
    final root = body is Map
        ? Map<String, dynamic>.from(body)
        : const <String, dynamic>{};
    final data = root['data'] is Map
        ? Map<String, dynamic>.from(root['data'] as Map)
        : root['config'] is Map
        ? Map<String, dynamic>.from(root['config'] as Map)
        : root;

    final parsed = CallingMasterConfig.fromJson(data);
    final rootPermissions = CallingPermissions.fromPayload(root);
    final mergedPermissions = rootPermissions.hasExplicitSource
        ? (parsed.permissions?.merge(rootPermissions) ?? rootPermissions)
        : parsed.permissions;
    return CallingMasterConfig(
      postCallUpdateMandatory: parsed.postCallUpdateMandatory,
      allowExplicitSkip: parsed.allowExplicitSkip,
      statuses: parsed.statuses,
      permissions: mergedPermissions,
      fetchedAt: parsed.fetchedAt ?? DateTime.now().toUtc(),
    );
  }
}

/// Existing CRM follow-up attached to a matched lead that can be marked
/// completed via `completedFollowUpId` in `POST /mobile/calling/calls/{id}/update`.
class CallingFollowUpSummary {
  const CallingFollowUpSummary({
    required this.id,
    required this.title,
    this.dueAt,
    this.status,
  });

  final String id;
  final String title;
  final DateTime? dueAt;
  final String? status;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      if (dueAt != null) 'dueAt': dueAt!.toUtc().toIso8601String(),
      if (status != null) 'status': status,
    };
  }

  factory CallingFollowUpSummary.fromJson(Map<String, dynamic> json) {
    return CallingFollowUpSummary(
      id:
          _readFirstString(json, const ['id', 'followUpId', 'follow_up_id']) ??
          '',
      title:
          _readFirstString(json, const ['title', 'note', 'subject', 'label']) ??
          'Scheduled Follow-up',
      dueAt: DateTime.tryParse(
        json['dueAt']?.toString() ?? json['scheduledAt']?.toString() ?? '',
      )?.toUtc(),
      status: _readFirstString(json, const ['status']),
    );
  }
}

/// Visible CRM lead candidate returned by sync or
/// `POST /mobile/calling/calls/{id}/match`.
class CallingLeadCandidate {
  const CallingLeadCandidate({
    required this.leadId,
    required this.name,
    this.phone,
    this.projectOrProperty,
    this.stage,
    this.statusName,
    this.openFollowUps = const <CallingFollowUpSummary>[],
  });

  final String leadId;
  final String name;
  final String? phone;
  final String? projectOrProperty;
  final String? stage;
  final String? statusName;
  final List<CallingFollowUpSummary> openFollowUps;

  Map<String, dynamic> toJson() {
    return {
      'leadId': leadId,
      'name': name,
      if (phone != null) 'phone': phone,
      if (projectOrProperty != null) 'projectOrProperty': projectOrProperty,
      if (stage != null) 'stage': stage,
      if (statusName != null) 'statusName': statusName,
      if (openFollowUps.isNotEmpty)
        'openFollowUps': openFollowUps.map((f) => f.toJson()).toList(),
    };
  }

  factory CallingLeadCandidate.fromJson(Map<String, dynamic> json) {
    final rawFollowUps =
        json['openFollowUps'] ??
        json['followUps'] ??
        json['pendingFollowUps'];
    final followUps = rawFollowUps is List
        ? rawFollowUps
              .whereType<Map>()
              .map(
                (item) => CallingFollowUpSummary.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .where((f) => f.id.isNotEmpty)
              .toList(growable: false)
        : (json['pendingFollowUp'] is Map
              ? [
                  CallingFollowUpSummary.fromJson(
                    Map<String, dynamic>.from(json['pendingFollowUp'] as Map),
                  ),
                ].where((f) => f.id.isNotEmpty).toList(growable: false)
              : const <CallingFollowUpSummary>[]);

    return CallingLeadCandidate(
      leadId:
          _readFirstString(json, const ['leadId', 'lead_id', 'id']) ?? '',
      name:
          _readFirstString(json, const ['name', 'leadName', 'fullName']) ??
          'CRM Lead',
      phone: _readFirstString(json, const ['phone', 'mobile', 'phoneNumber']),
      projectOrProperty: _readFirstString(json, const [
        'projectOrProperty',
        'projectName',
        'propertyName',
        'project',
        'property',
      ]),
      stage: _readFirstString(json, const ['stage', 'leadStage']),
      statusName: _readFirstString(json, const [
        'statusName',
        'status',
        'currentStatus',
      ]),
      openFollowUps: followUps,
    );
  }
}

/// Response from `POST /mobile/calling/calls/{id}/match` (either fetching
/// ambiguous candidates with `{}` or confirming `{ "leadId": "..." }`).
class CallingMatchResponse {
  const CallingMatchResponse({
    required this.callId,
    required this.matchStatus,
    this.matchedLead,
    this.candidates = const <CallingLeadCandidate>[],
    this.postCallUpdateRequired = true,
  });

  final String callId;
  final CallMatchStatus matchStatus;
  final CallingLeadCandidate? matchedLead;
  final List<CallingLeadCandidate> candidates;
  final bool postCallUpdateRequired;

  factory CallingMatchResponse.fromApiResponse(
    Object? body, {
    required String fallbackCallId,
  }) {
    final root = body is Map
        ? Map<String, dynamic>.from(body)
        : const <String, dynamic>{};
    final data = root['data'] is Map
        ? Map<String, dynamic>.from(root['data'] as Map)
        : root;

    final rawCandidates =
        data['candidates'] ?? data['leads'] ?? data['matches'];
    final candidates = rawCandidates is List
        ? rawCandidates
              .whereType<Map>()
              .map(
                (item) => CallingLeadCandidate.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .where((c) => c.leadId.isNotEmpty)
              .toList(growable: false)
        : const <CallingLeadCandidate>[];

    CallingLeadCandidate? matchedLead;
    if (data['matchedLead'] is Map) {
      matchedLead = CallingLeadCandidate.fromJson(
        Map<String, dynamic>.from(data['matchedLead'] as Map),
      );
    } else if (data['lead'] is Map) {
      matchedLead = CallingLeadCandidate.fromJson(
        Map<String, dynamic>.from(data['lead'] as Map),
      );
    } else {
      final leadId = _readFirstString(data, const ['leadId', 'lead_id']);
      if (leadId != null && leadId.isNotEmpty) {
        matchedLead = CallingLeadCandidate(
          leadId: leadId,
          name:
              _readFirstString(data, const ['leadName', 'name']) ?? 'CRM Lead',
          phone: _readFirstString(data, const ['phone', 'phoneNumber']),
        );
      }
    }
    if (matchedLead != null && matchedLead.leadId.isEmpty) {
      matchedLead = null;
    }

    final statusRaw = _readFirstString(data, const [
      'matchStatus',
      'leadMatchStatus',
      'status',
    ]);
    var matchStatus = CallMatchStatus.parse(statusRaw);
    if (matchStatus == CallMatchStatus.pending) {
      if (matchedLead != null) {
        matchStatus = CallMatchStatus.matched;
      } else if (candidates.isNotEmpty) {
        matchStatus = CallMatchStatus.ambiguous;
      } else {
        matchStatus = CallMatchStatus.unmatched;
      }
    }

    return CallingMatchResponse(
      callId:
          _readFirstString(data, const ['callId', 'id']) ?? fallbackCallId,
      matchStatus: matchStatus,
      matchedLead: matchedLead,
      candidates: candidates,
      postCallUpdateRequired: data['postCallUpdateRequired'] != false,
    );
  }
}

/// A synchronized call waiting for ambiguous lead selection and/or post-call
/// CRM update (from live sync or `GET /mobile/calling/pending`).
class PendingPostCallItem {
  const PendingPostCallItem({
    required this.callId,
    required this.direction,
    required this.startedAt,
    required this.matchStatus,
    this.externalId,
    this.phoneNumber,
    this.connectionState = 'UNKNOWN',
    this.durationSeconds,
    this.matchedLead,
    this.candidates = const <CallingLeadCandidate>[],
    this.openFollowUps = const <CallingFollowUpSummary>[],
    this.statuses = const <CallingMasterStatusOption>[],
  });

  final String callId;
  final String? externalId;
  final String? phoneNumber;
  final CallDirection direction;
  final String connectionState;
  final DateTime startedAt;
  final int? durationSeconds;
  final CallMatchStatus matchStatus;
  final CallingLeadCandidate? matchedLead;
  final List<CallingLeadCandidate> candidates;
  final List<CallingFollowUpSummary> openFollowUps;
  final List<CallingMasterStatusOption> statuses;

  bool get isUnansweredAttempt {
    final state = connectionState.trim().toUpperCase();
    return durationSeconds == 0 ||
        state == 'UNANSWERED' ||
        state == 'MISSED' ||
        state == 'REJECTED' ||
        state == 'BLOCKED' ||
        state == 'NO_ANSWER';
  }

  bool get isConnectedCall {
    final state = connectionState.trim().toUpperCase();
    return !isUnansweredAttempt &&
        (state == 'CONNECTED' || (durationSeconds ?? 0) > 0);
  }

  bool get needsCandidateSelection =>
      matchStatus == CallMatchStatus.ambiguous && matchedLead == null;

  bool get needsPostCallUpdate => matchedLead != null;

  List<CallingFollowUpSummary> get effectiveFollowUps =>
      openFollowUps.isNotEmpty
      ? openFollowUps
      : (matchedLead?.openFollowUps ?? const <CallingFollowUpSummary>[]);

  PendingPostCallItem copyWith({
    CallMatchStatus? matchStatus,
    CallingLeadCandidate? matchedLead,
    List<CallingLeadCandidate>? candidates,
    List<CallingFollowUpSummary>? openFollowUps,
    List<CallingMasterStatusOption>? statuses,
  }) {
    return PendingPostCallItem(
      callId: callId,
      externalId: externalId,
      phoneNumber: phoneNumber,
      direction: direction,
      connectionState: connectionState,
      startedAt: startedAt,
      durationSeconds: durationSeconds,
      matchStatus: matchStatus ?? this.matchStatus,
      matchedLead: matchedLead ?? this.matchedLead,
      candidates: candidates ?? this.candidates,
      openFollowUps: openFollowUps ?? this.openFollowUps,
      statuses: statuses ?? this.statuses,
    );
  }

  factory PendingPostCallItem.fromJson(Map<String, dynamic> json) {
    final callId =
        _readFirstString(json, const ['callId', 'id', 'call_id']) ?? '';
    final externalId = _readFirstString(json, const [
      'externalId',
      'external_id',
    ]);
    final startedRaw =
        _readFirstString(json, const ['startedAt', 'started_at']) ?? '';
    final startedAt =
        DateTime.tryParse(startedRaw)?.toUtc() ?? DateTime.now().toUtc();

    final rawCandidates =
        json['candidates'] ?? json['leads'] ?? json['matches'];
    final candidates = rawCandidates is List
        ? rawCandidates
              .whereType<Map>()
              .map(
                (item) => CallingLeadCandidate.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .where((c) => c.leadId.isNotEmpty)
              .toList(growable: false)
        : const <CallingLeadCandidate>[];

    CallingLeadCandidate? matchedLead;
    if (json['matchedLead'] is Map) {
      matchedLead = CallingLeadCandidate.fromJson(
        Map<String, dynamic>.from(json['matchedLead'] as Map),
      );
    } else if (json['lead'] is Map) {
      matchedLead = CallingLeadCandidate.fromJson(
        Map<String, dynamic>.from(json['lead'] as Map),
      );
    } else {
      final leadId = _readFirstString(json, const ['leadId', 'lead_id']);
      if (leadId != null && leadId.isNotEmpty) {
        matchedLead = CallingLeadCandidate(
          leadId: leadId,
          name:
              _readFirstString(json, const ['leadName', 'name']) ?? 'CRM Lead',
          phone: _readFirstString(json, const ['phoneNumber', 'phone']),
        );
      }
    }
    if (matchedLead != null && matchedLead.leadId.isEmpty) {
      matchedLead = null;
    }

    final rawFollowUps =
        json['openFollowUps'] ??
        json['followUps'] ??
        json['pendingFollowUps'];
    final followUps = rawFollowUps is List
        ? rawFollowUps
              .whereType<Map>()
              .map(
                (item) => CallingFollowUpSummary.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .where((f) => f.id.isNotEmpty)
              .toList(growable: false)
        : (json['pendingFollowUp'] is Map
              ? [
                  CallingFollowUpSummary.fromJson(
                    Map<String, dynamic>.from(json['pendingFollowUp'] as Map),
                  ),
                ].where((f) => f.id.isNotEmpty).toList(growable: false)
              : const <CallingFollowUpSummary>[]);

    final rawStatuses = json['statuses'] ?? json['masterStatuses'];
    final statuses = rawStatuses is List
        ? rawStatuses
              .whereType<Map>()
              .map(
                (item) => CallingMasterStatusOption.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .where((s) => s.id.isNotEmpty)
              .toList(growable: false)
        : const <CallingMasterStatusOption>[];

    var matchStatus = CallMatchStatus.parse(
      _readFirstString(json, const ['matchStatus', 'leadMatchStatus']),
    );
    if (matchStatus == CallMatchStatus.pending) {
      if (matchedLead != null) {
        matchStatus = CallMatchStatus.matched;
      } else if (candidates.isNotEmpty) {
        matchStatus = CallMatchStatus.ambiguous;
      } else {
        matchStatus = CallMatchStatus.ambiguous;
      }
    }

    return PendingPostCallItem(
      callId: callId,
      externalId: externalId,
      phoneNumber: normalizeCallingPhoneNumber(
        _readFirstString(json, const ['phoneNumber', 'phone']),
      ),
      direction: CallDirection.parse(json['direction']?.toString()),
      connectionState: json['connectionState']?.toString() ?? 'UNKNOWN',
      startedAt: startedAt,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt(),
      matchStatus: matchStatus,
      matchedLead: matchedLead,
      candidates: candidates,
      openFollowUps: followUps,
      statuses: statuses,
    );
  }
}

class CallingPendingSummaryResponse {
  const CallingPendingSummaryResponse({
    required this.items,
    this.statuses = const <CallingMasterStatusOption>[],
  });

  final List<PendingPostCallItem> items;
  final List<CallingMasterStatusOption> statuses;

  factory CallingPendingSummaryResponse.fromApiResponse(Object? body) {
    if (body is List) {
      return CallingPendingSummaryResponse(
        items: body
            .whereType<Map>()
            .map(
              (item) =>
                  PendingPostCallItem.fromJson(Map<String, dynamic>.from(item)),
            )
            .where((item) => item.callId.isNotEmpty)
            .toList(growable: false),
      );
    }

    final root = body is Map
        ? Map<String, dynamic>.from(body)
        : const <String, dynamic>{};
    final data = root['data'] is Map
        ? Map<String, dynamic>.from(root['data'] as Map)
        : root;

    final rawList =
        data['items'] ??
        data['pending'] ??
        data['calls'] ??
        data['records'] ??
        root['data'];

    final items = rawList is List
        ? rawList
              .whereType<Map>()
              .map(
                (item) => PendingPostCallItem.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .where((item) => item.callId.isNotEmpty)
              .toList(growable: false)
        : const <PendingPostCallItem>[];

    final rawStatuses = data['statuses'] ?? root['statuses'];
    final statuses = rawStatuses is List
        ? rawStatuses
              .whereType<Map>()
              .map(
                (item) => CallingMasterStatusOption.fromJson(
                  Map<String, dynamic>.from(item),
                ),
              )
              .where((s) => s.id.isNotEmpty)
              .toList(growable: false)
        : const <CallingMasterStatusOption>[];

    return CallingPendingSummaryResponse(items: items, statuses: statuses);
  }
}

/// Request payload for `POST /mobile/calling/calls/{id}/update`.
class PostCallUpdateRequest {
  const PostCallUpdateRequest({
    required this.leadId,
    this.statusId,
    this.completedFollowUpId,
    this.notes,
    this.skipped = false,
    this.skipReason,
  }) : assert(
         skipped || (statusId != null && statusId != ''),
         'statusId is required unless recording an explicit skip.',
       );

  final String leadId;
  final String? statusId;
  final String? completedFollowUpId;
  final String? notes;
  final bool skipped;
  final String? skipReason;

  Map<String, dynamic> toJson() {
    return {
      'leadId': leadId,
      if (statusId != null && statusId!.trim().isNotEmpty)
        'statusId': statusId!.trim(),
      if (completedFollowUpId != null &&
          completedFollowUpId!.trim().isNotEmpty)
        'completedFollowUpId': completedFollowUpId!.trim(),
      if (notes != null && notes!.trim().isNotEmpty) 'notes': notes!.trim(),
      if (skipped) 'skipped': true,
      if (skipped && skipReason != null && skipReason!.trim().isNotEmpty)
        'skipReason': skipReason!.trim(),
    };
  }
}

/// Result of attempting to request a new CRM dialer offer.
class CallingDialerOfferResult {
  const CallingDialerOfferResult._({
    required this.allowed,
    this.blockingPendingCount = 0,
    this.message,
  });

  const CallingDialerOfferResult.allowed() : this._(allowed: true);

  const CallingDialerOfferResult.blocked({
    required int pendingCount,
    required String message,
  }) : this._(
         allowed: false,
         blockingPendingCount: pendingCount,
         message: message,
       );

  final bool allowed;
  final int blockingPendingCount;
  final String? message;
}

String? _readFirstString(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = map[key]?.toString().trim();
    if (value != null && value.isNotEmpty) {
      return value;
    }
  }
  return null;
}
