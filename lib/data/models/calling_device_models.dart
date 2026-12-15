import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/models/calling_workflow_models.dart';

enum CallDirection {
  incoming('INCOMING'),
  outgoing('OUTGOING');

  const CallDirection(this.wireValue);
  final String wireValue;

  static CallDirection parse(String? raw) {
    final normalized = raw?.trim().toUpperCase() ?? '';
    if (normalized == 'OUTGOING' || normalized == 'OUTBOUND') {
      return CallDirection.outgoing;
    }
    return CallDirection.incoming;
  }
}

enum CallOrigin {
  autoDialer('AUTO_DIALER'),
  crmManual('CRM_MANUAL'),
  unknown('UNKNOWN');

  const CallOrigin(this.wireValue);
  final String wireValue;

  static CallOrigin parse(String? raw) {
    final normalized = raw?.trim().toUpperCase() ?? '';
    if (normalized == 'AUTO_DIALER') {
      return CallOrigin.autoDialer;
    }
    if (normalized == 'CRM_MANUAL') {
      return CallOrigin.crmManual;
    }
    return CallOrigin.unknown;
  }
}

enum CallRecordingState {
  pendingUpload('PENDING_UPLOAD'),
  uploaded('UPLOADED'),
  unsupported('UNSUPPORTED'),
  unavailable('UNAVAILABLE'),
  none('NONE');

  const CallRecordingState(this.wireValue);
  final String wireValue;

  static CallRecordingState parse(String? raw) {
    final normalized = raw?.trim().toUpperCase() ?? '';
    for (final value in CallRecordingState.values) {
      if (value.wireValue == normalized) return value;
    }
    return CallRecordingState.unsupported;
  }
}

/// Formats [timestamp] as ISO 8601 with an explicit timezone offset
/// (for example `2026-12-12T10:01:00+05:30`).
String formatIso8601WithOffset(
  DateTime timestamp, {
  int? timeZoneOffsetMinutes,
}) {
  final offsetMinutes =
      timeZoneOffsetMinutes ??
      (timestamp.isUtc ? 0 : timestamp.timeZoneOffset.inMinutes);
  final shifted = timestamp.toUtc().add(Duration(minutes: offsetMinutes));

  final year = shifted.year.toString().padLeft(4, '0');
  final month = shifted.month.toString().padLeft(2, '0');
  final day = shifted.day.toString().padLeft(2, '0');
  final hour = shifted.hour.toString().padLeft(2, '0');
  final minute = shifted.minute.toString().padLeft(2, '0');
  final second = shifted.second.toString().padLeft(2, '0');

  final sign = offsetMinutes >= 0 ? '+' : '-';
  final absMinutes = offsetMinutes.abs();
  final offsetHours = (absMinutes ~/ 60).toString().padLeft(2, '0');
  final offsetMins = (absMinutes % 60).toString().padLeft(2, '0');

  return '$year-$month-${day}T$hour:$minute:$second$sign$offsetHours:$offsetMins';
}

/// Normalizes phone numbers captured from Android call logs, returning `null`
/// for withheld, restricted, unknown, or empty numbers.
String? normalizeCallingPhoneNumber(String? raw) {
  final trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final lower = trimmed.toLowerCase();
  if (trimmed == '-1' ||
      trimmed == '-2' ||
      trimmed == '-3' ||
      lower == 'unknown' ||
      lower == 'private' ||
      lower == 'private number' ||
      lower == 'withheld' ||
      lower == 'restricted' ||
      lower == 'anonymous' ||
      lower == 'unavailable') {
    return null;
  }
  return trimmed;
}

/// Strict composite partition key for all local/offline calling data.
///
/// Ensures offline events, cursors, and sync metadata are isolated by both
/// [employeeId] and server-issued [deviceRegistrationId].
class CallingPartitionKey {
  CallingPartitionKey({
    required String employeeId,
    required String deviceRegistrationId,
  }) : employeeId = employeeId.trim(),
       deviceRegistrationId = deviceRegistrationId.trim() {
    if (this.employeeId.isEmpty) {
      throw ArgumentError.value(
        employeeId,
        'employeeId',
        'Employee ID must not be empty for calling data partitioning.',
      );
    }
    if (this.deviceRegistrationId.isEmpty) {
      throw ArgumentError.value(
        deviceRegistrationId,
        'deviceRegistrationId',
        'Device registration ID must not be empty for calling data partitioning.',
      );
    }
  }

  final String employeeId;
  final String deviceRegistrationId;

  String get storageSuffix =>
      '${Uri.encodeComponent(employeeId)}::${Uri.encodeComponent(deviceRegistrationId)}';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is CallingPartitionKey &&
            other.employeeId == employeeId &&
            other.deviceRegistrationId == deviceRegistrationId;
  }

  @override
  int get hashCode => Object.hash(employeeId, deviceRegistrationId);

  @override
  String toString() =>
      'CallingPartitionKey(employeeId: $employeeId, deviceRegistrationId: $deviceRegistrationId)';
}

/// Persisted server registration for the Android calling integration.
class CallingDeviceRegistration {
  const CallingDeviceRegistration({
    required this.deviceId,
    required this.registeredAt,
    required this.installationId,
    required this.employeeId,
    this.acknowledgedCompanyCallLogging = true,
  });

  final String deviceId;
  final DateTime registeredAt;
  final String installationId;
  final String employeeId;
  final bool acknowledgedCompanyCallLogging;

  CallingPartitionKey get partitionKey => CallingPartitionKey(
    employeeId: employeeId,
    deviceRegistrationId: deviceId,
  );

  Map<String, dynamic> toJson() {
    return {
      'deviceId': deviceId,
      'registeredAt': registeredAt.toUtc().toIso8601String(),
      'installationId': installationId,
      'employeeId': employeeId,
      'acknowledgedCompanyCallLogging': acknowledgedCompanyCallLogging,
    };
  }

  factory CallingDeviceRegistration.fromJson(Map<String, dynamic> json) {
    final deviceId = _firstNonEmptyString(json, const [
      'deviceId',
      'device_id',
      'id',
    ]);
    final registeredAtRaw = _firstNonEmptyString(json, const [
      'registeredAt',
      'registered_at',
      'createdAt',
      'created_at',
    ]);
    final installationId =
        _firstNonEmptyString(json, const [
          'installationId',
          'installation_id',
        ]) ??
        '';
    final employeeId =
        _firstNonEmptyString(json, const ['employeeId', 'employee_id']) ?? '';

    if (deviceId == null || deviceId.isEmpty) {
      throw const FormatException('Missing deviceId in calling registration.');
    }
    final parsedDate = registeredAtRaw != null
        ? DateTime.tryParse(registeredAtRaw)?.toUtc()
        : null;
    if (parsedDate == null) {
      throw const FormatException(
        'Missing or invalid registeredAt in calling registration.',
      );
    }

    return CallingDeviceRegistration(
      deviceId: deviceId,
      registeredAt: parsedDate,
      installationId: installationId,
      employeeId: employeeId,
      acknowledgedCompanyCallLogging:
          json['acknowledgedCompanyCallLogging'] != false,
    );
  }

  factory CallingDeviceRegistration.fromApiResponse(
    Object? body, {
    required String installationId,
    required String employeeId,
  }) {
    final map = _extractPayloadMap(body);
    final deviceId = _firstNonEmptyString(map, const [
      'deviceId',
      'device_id',
      'id',
    ]);
    if (deviceId == null || deviceId.isEmpty) {
      throw const ApiException(
        type: ApiExceptionType.badResponse,
        message: 'Device registration response did not include a deviceId.',
      );
    }

    final registeredAtRaw = _firstNonEmptyString(map, const [
      'registeredAt',
      'registered_at',
      'createdAt',
      'created_at',
    ]);
    final parsedRegisteredAt = registeredAtRaw != null
        ? DateTime.tryParse(registeredAtRaw)?.toUtc()
        : null;
    if (parsedRegisteredAt == null) {
      throw const ApiException(
        type: ApiExceptionType.badResponse,
        message: 'Device registration response did not include a valid registeredAt timestamp.',
      );
    }

    return CallingDeviceRegistration(
      deviceId: deviceId,
      registeredAt: parsedRegisteredAt,
      installationId:
          _firstNonEmptyString(map, const [
            'installationId',
            'installation_id',
          ]) ??
          installationId,
      employeeId:
          _firstNonEmptyString(map, const ['employeeId', 'employee_id']) ??
          employeeId,
      acknowledgedCompanyCallLogging:
          map['acknowledgedCompanyCallLogging'] != false,
    );
  }
}

/// Represents a device ownership conflict requiring release/handoff before
/// the current employee can register this installation.
class CallingOwnershipConflict {
  const CallingOwnershipConflict({
    required this.message,
    this.conflictingDeviceId,
    this.conflictingEmployeeId,
    this.conflictingEmployeeName,
    this.requiresRelease = true,
  });

  final String message;
  final String? conflictingDeviceId;
  final String? conflictingEmployeeId;
  final String? conflictingEmployeeName;
  final bool requiresRelease;

  factory CallingOwnershipConflict.fromApiError({
    required String message,
    Object? body,
  }) {
    final root = _extractPayloadMap(body);
    final conflictNode = root['conflict'] is Map
        ? Map<String, dynamic>.from(root['conflict'] as Map)
        : root['existingDevice'] is Map
        ? Map<String, dynamic>.from(root['existingDevice'] as Map)
        : root['activeRegistration'] is Map
        ? Map<String, dynamic>.from(root['activeRegistration'] as Map)
        : const <String, dynamic>{};

    final merged = <String, dynamic>{...root, ...conflictNode};

    return CallingOwnershipConflict(
      message: message.trim().isEmpty
          ? 'This device is currently registered to another employee and must be released before continuing.'
          : message.trim(),
      conflictingDeviceId: _firstNonEmptyString(merged, const [
        'conflictingDeviceId',
        'existingDeviceId',
        'activeDeviceId',
        'deviceId',
        'device_id',
        'registrationId',
      ]),
      conflictingEmployeeId: _firstNonEmptyString(merged, const [
        'ownerEmployeeId',
        'existingEmployeeId',
        'currentEmployeeId',
        'employeeId',
        'employee_id',
      ]),
      conflictingEmployeeName: _firstNonEmptyString(merged, const [
        'ownerName',
        'ownerEmployeeName',
        'existingEmployeeName',
        'currentEmployeeName',
        'employeeName',
      ]),
      requiresRelease: merged['requiresRelease'] != false,
    );
  }
}

/// Typed exception thrown when `POST /mobile/calling/devices` returns an
/// ownership conflict requiring device handoff/release.
class CallingOwnershipConflictException extends ApiException {
  CallingOwnershipConflictException({
    required this.conflict,
    super.statusCode = 409,
    super.body,
  }) : super(type: ApiExceptionType.badResponse, message: conflict.message);

  final CallingOwnershipConflict conflict;
}

/// Idempotent local/offline call snapshot partitioned by [employeeId] and
/// [deviceRegistrationId], carrying a stable [externalId] and monotonically
/// increasing [revision] starting at `1`.
class CallingSyncEvent {
  CallingSyncEvent({
    required this.externalId,
    required this.employeeId,
    required this.deviceRegistrationId,
    required this.direction,
    required this.startedAt,
    this.revision = 1,
    this.nativeCallId,
    String? phoneNumber,
    this.simSlot,
    this.connectionState = 'UNKNOWN',
    int? timeZoneOffsetMinutes,
    this.durationSeconds,
    this.origin = CallOrigin.unknown,
    this.queueEntryId,
    this.recordingState = CallRecordingState.unsupported,
    this.serverId,
    this.syncedRevision,
    this.pendingSync = true,
    this.matchStatus = CallMatchStatus.pending,
    this.matchedLead,
    this.postCallUpdateState = PostCallUpdateState.none,
    this.metadata = const <String, dynamic>{},
    this.createdAt,
  }) : assert(revision >= 1, 'revision must start at 1'),
       assert(
         durationSeconds == null || durationSeconds >= 0,
         'durationSeconds must be null or non-negative',
       ),
       phoneNumber = normalizeCallingPhoneNumber(phoneNumber),
       timeZoneOffsetMinutes =
           timeZoneOffsetMinutes ??
           (startedAt.isUtc ? 0 : startedAt.timeZoneOffset.inMinutes);

  final String externalId;
  final int revision;
  final String employeeId;
  final String deviceRegistrationId;
  final String? nativeCallId;
  final String? phoneNumber;
  final CallDirection direction;
  final int? simSlot;
  final String connectionState;
  final DateTime startedAt;
  final int timeZoneOffsetMinutes;

  /// `0` for measured zero duration, `null` when duration is unknown.
  final int? durationSeconds;
  final CallOrigin origin;
  final String? queueEntryId;
  final CallRecordingState recordingState;

  /// Server-assigned record ID returned in batch sync `records`.
  final String? serverId;

  /// Highest [revision] acknowledged by the server.
  final int? syncedRevision;

  final bool pendingSync;
  final CallMatchStatus matchStatus;
  final CallingLeadCandidate? matchedLead;
  final PostCallUpdateState postCallUpdateState;
  final Map<String, dynamic> metadata;
  final DateTime? createdAt;

  String get eventId => externalId;

  bool get needsSync =>
      pendingSync || syncedRevision == null || syncedRevision! < revision;

  bool belongsTo(CallingPartitionKey partition) {
    return employeeId.trim() == partition.employeeId &&
        deviceRegistrationId.trim() == partition.deviceRegistrationId;
  }

  /// Creates an updated snapshot with [revision] incremented by `1` and marked
  /// pending synchronization.
  CallingSyncEvent incrementRevision({
    String? phoneNumber,
    bool clearPhoneNumber = false,
    CallDirection? direction,
    int? simSlot,
    bool clearSimSlot = false,
    String? connectionState,
    DateTime? startedAt,
    int? timeZoneOffsetMinutes,
    int? durationSeconds,
    bool clearDurationSeconds = false,
    CallOrigin? origin,
    String? queueEntryId,
    CallRecordingState? recordingState,
    Map<String, dynamic>? metadata,
  }) {
    return CallingSyncEvent(
      externalId: externalId,
      revision: revision + 1,
      employeeId: employeeId,
      deviceRegistrationId: deviceRegistrationId,
      nativeCallId: nativeCallId,
      phoneNumber: clearPhoneNumber ? null : (phoneNumber ?? this.phoneNumber),
      direction: direction ?? this.direction,
      simSlot: clearSimSlot ? null : (simSlot ?? this.simSlot),
      connectionState: connectionState ?? this.connectionState,
      startedAt: startedAt ?? this.startedAt,
      timeZoneOffsetMinutes:
          timeZoneOffsetMinutes ?? this.timeZoneOffsetMinutes,
      durationSeconds: clearDurationSeconds
          ? null
          : (durationSeconds ?? this.durationSeconds),
      origin: origin ?? this.origin,
      queueEntryId: queueEntryId ?? this.queueEntryId,
      recordingState: recordingState ?? this.recordingState,
      serverId: serverId,
      syncedRevision: syncedRevision,
      pendingSync: true,
      matchStatus: matchStatus,
      matchedLead: matchedLead,
      postCallUpdateState: postCallUpdateState,
      metadata: metadata ?? this.metadata,
      createdAt: createdAt,
    );
  }

  CallingSyncEvent markSynced({
    required String? serverId,
    required int acknowledgedRevision,
    CallMatchStatus? matchStatus,
    CallingLeadCandidate? matchedLead,
    PostCallUpdateState? postCallUpdateState,
  }) {
    final resolvedServerId = (serverId != null && serverId.trim().isNotEmpty)
        ? serverId.trim()
        : this.serverId;
    final highestSynced =
        syncedRevision != null && syncedRevision! > acknowledgedRevision
        ? syncedRevision!
        : acknowledgedRevision;
    return CallingSyncEvent(
      externalId: externalId,
      revision: revision,
      employeeId: employeeId,
      deviceRegistrationId: deviceRegistrationId,
      nativeCallId: nativeCallId,
      phoneNumber: phoneNumber,
      direction: direction,
      simSlot: simSlot,
      connectionState: connectionState,
      startedAt: startedAt,
      timeZoneOffsetMinutes: timeZoneOffsetMinutes,
      durationSeconds: durationSeconds,
      origin: origin,
      queueEntryId: queueEntryId,
      recordingState: recordingState,
      serverId: resolvedServerId,
      syncedRevision: highestSynced,
      pendingSync: highestSynced < revision,
      matchStatus: matchStatus ?? this.matchStatus,
      matchedLead: matchedLead ?? this.matchedLead,
      postCallUpdateState: postCallUpdateState ?? this.postCallUpdateState,
      metadata: metadata,
      createdAt: createdAt,
    );
  }

  CallingSyncEvent withWorkflowUpdate({
    CallMatchStatus? matchStatus,
    CallingLeadCandidate? matchedLead,
    bool clearMatchedLead = false,
    PostCallUpdateState? postCallUpdateState,
  }) {
    return CallingSyncEvent(
      externalId: externalId,
      revision: revision,
      employeeId: employeeId,
      deviceRegistrationId: deviceRegistrationId,
      nativeCallId: nativeCallId,
      phoneNumber: phoneNumber,
      direction: direction,
      simSlot: simSlot,
      connectionState: connectionState,
      startedAt: startedAt,
      timeZoneOffsetMinutes: timeZoneOffsetMinutes,
      durationSeconds: durationSeconds,
      origin: origin,
      queueEntryId: queueEntryId,
      recordingState: recordingState,
      serverId: serverId,
      syncedRevision: syncedRevision,
      pendingSync: pendingSync,
      matchStatus: matchStatus ?? this.matchStatus,
      matchedLead: clearMatchedLead ? null : (matchedLead ?? this.matchedLead),
      postCallUpdateState: postCallUpdateState ?? this.postCallUpdateState,
      metadata: metadata,
      createdAt: createdAt,
    );
  }

  /// Complete event snapshot payload sent in `POST /mobile/calling/devices/{id}/calls`.
  Map<String, dynamic> toApiPayload() {
    final normalizedPhone = normalizeCallingPhoneNumber(phoneNumber);
    final sanitizedConnection = connectionState.trim().isEmpty
        ? 'UNKNOWN'
        : connectionState.trim();
    final sanitizedDuration = durationSeconds == null
        ? null
        : (durationSeconds! < 0 ? 0 : durationSeconds!);
    final sanitizedQueueEntryId = queueEntryId?.trim();

    return {
      'externalId': externalId.trim(),
      'revision': revision < 1 ? 1 : revision,
      'phoneNumber': normalizedPhone,
      'direction': direction.wireValue,
      'simSlot': simSlot,
      'connectionState': sanitizedConnection,
      'startedAt': formatIso8601WithOffset(
        startedAt,
        timeZoneOffsetMinutes: timeZoneOffsetMinutes,
      ),
      'durationSeconds': sanitizedDuration,
      'origin': origin.wireValue,
      if (sanitizedQueueEntryId != null && sanitizedQueueEntryId.isNotEmpty)
        'queueEntryId': sanitizedQueueEntryId,
      'recordingState': recordingState.wireValue,
      if (metadata.isNotEmpty) 'metadata': metadata,
    };
  }

  Map<String, dynamic> toJson() {
    return {
      'externalId': externalId,
      'revision': revision,
      'employeeId': employeeId,
      'deviceRegistrationId': deviceRegistrationId,
      if (nativeCallId != null) 'nativeCallId': nativeCallId,
      'phoneNumber': phoneNumber,
      'direction': direction.wireValue,
      'simSlot': simSlot,
      'connectionState': connectionState,
      'startedAt': startedAt.toUtc().toIso8601String(),
      'timeZoneOffsetMinutes': timeZoneOffsetMinutes,
      'durationSeconds': durationSeconds,
      'origin': origin.wireValue,
      if (queueEntryId != null && queueEntryId!.trim().isNotEmpty)
        'queueEntryId': queueEntryId!.trim(),
      'recordingState': recordingState.wireValue,
      if (serverId != null) 'serverId': serverId,
      if (syncedRevision != null) 'syncedRevision': syncedRevision,
      'pendingSync': pendingSync,
      'matchStatus': matchStatus.wireValue,
      if (matchedLead != null) 'matchedLead': matchedLead!.toJson(),
      'postCallUpdateState': postCallUpdateState.wireValue,
      'metadata': metadata,
      if (createdAt != null) 'createdAt': createdAt!.toUtc().toIso8601String(),
    };
  }

  factory CallingSyncEvent.fromJson(Map<String, dynamic> json) {
    final extId =
        _firstNonEmptyString(json, const ['externalId', 'eventId']) ?? '';
    final revRaw = (json['revision'] as num?)?.toInt() ?? 1;
    final startedRaw =
        json['startedAt']?.toString() ?? json['occurredAt']?.toString() ?? '';
    final parsedStartedAt =
        DateTime.tryParse(startedRaw)?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

    return CallingSyncEvent(
      externalId: extId,
      revision: revRaw < 1 ? 1 : revRaw,
      employeeId: json['employeeId']?.toString() ?? '',
      deviceRegistrationId: json['deviceRegistrationId']?.toString() ?? '',
      nativeCallId: json['nativeCallId']?.toString(),
      phoneNumber: json['phoneNumber']?.toString(),
      direction: CallDirection.parse(json['direction']?.toString()),
      simSlot: (json['simSlot'] as num?)?.toInt(),
      connectionState: json['connectionState']?.toString() ?? 'UNKNOWN',
      startedAt: parsedStartedAt,
      timeZoneOffsetMinutes:
          (json['timeZoneOffsetMinutes'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt(),
      origin: CallOrigin.parse(json['origin']?.toString()),
      queueEntryId: json['queueEntryId']?.toString(),
      recordingState: CallRecordingState.parse(
        json['recordingState']?.toString(),
      ),
      serverId: json['serverId']?.toString(),
      syncedRevision: (json['syncedRevision'] as num?)?.toInt(),
      pendingSync: json['pendingSync'] != false,
      matchStatus: CallMatchStatus.parse(json['matchStatus']?.toString()),
      matchedLead: json['matchedLead'] is Map
          ? CallingLeadCandidate.fromJson(
              Map<String, dynamic>.from(json['matchedLead'] as Map),
            )
          : null,
      postCallUpdateState: PostCallUpdateState.parse(
        json['postCallUpdateState']?.toString(),
      ),
      metadata: json['metadata'] is Map
          ? Map<String, dynamic>.from(json['metadata'] as Map)
          : const <String, dynamic>{},
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '')
          ?.toUtc(),
    );
  }
}

/// Server acknowledgment item returned inside `records` from
/// `POST /mobile/calling/devices/{id}/calls`.
class CallingBatchSyncRecord {
  const CallingBatchSyncRecord({
    required this.externalId,
    required this.id,
    required this.revision,
    this.matchStatus = CallMatchStatus.pending,
    this.matchedLead,
    this.candidates = const <CallingLeadCandidate>[],
    this.openFollowUps = const <CallingFollowUpSummary>[],
    this.postCallUpdateRequired = false,
  });

  final String externalId;
  final String id;
  final int revision;
  final CallMatchStatus matchStatus;
  final CallingLeadCandidate? matchedLead;
  final List<CallingLeadCandidate> candidates;
  final List<CallingFollowUpSummary> openFollowUps;
  final bool postCallUpdateRequired;

  factory CallingBatchSyncRecord.fromJson(Map<String, dynamic> json) {
    final externalId =
        _firstNonEmptyString(json, const ['externalId', 'external_id']) ?? '';
    final id =
        _firstNonEmptyString(json, const ['id', 'callId', 'call_id']) ?? '';
    final revision = (json['revision'] as num?)?.toInt() ?? 1;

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
      final leadId = _firstNonEmptyString(json, const ['leadId', 'lead_id']);
      if (leadId != null && leadId.isNotEmpty) {
        matchedLead = CallingLeadCandidate(
          leadId: leadId,
          name:
              _firstNonEmptyString(json, const ['leadName', 'name']) ??
              'CRM Lead',
          phone: _firstNonEmptyString(json, const ['phone', 'phoneNumber']),
        );
      }
    }
    if (matchedLead != null && matchedLead.leadId.isEmpty) {
      matchedLead = null;
    }

    final rawCandidates = json['candidates'] ?? json['leads'];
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

    final rawFollowUps =
        json['openFollowUps'] ?? json['followUps'] ?? json['pendingFollowUps'];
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
        : const <CallingFollowUpSummary>[];

    var matchStatus = CallMatchStatus.parse(
      _firstNonEmptyString(json, const ['matchStatus', 'leadMatchStatus']),
    );
    if (matchStatus == CallMatchStatus.pending) {
      if (matchedLead != null) {
        matchStatus = CallMatchStatus.matched;
      } else if (candidates.isNotEmpty) {
        matchStatus = CallMatchStatus.ambiguous;
      }
    }

    final postCallUpdateRequired =
        json['postCallUpdateRequired'] == true ||
        json['requiresPostCallUpdate'] == true ||
        matchStatus == CallMatchStatus.matched ||
        matchStatus == CallMatchStatus.ambiguous;

    return CallingBatchSyncRecord(
      externalId: externalId,
      id: id,
      revision: revision < 1 ? 1 : revision,
      matchStatus: matchStatus,
      matchedLead: matchedLead,
      candidates: candidates,
      openFollowUps: followUps,
      postCallUpdateRequired: postCallUpdateRequired,
    );
  }
}

class CallingBatchSyncResponse {
  const CallingBatchSyncResponse({required this.records});

  final List<CallingBatchSyncRecord> records;

  factory CallingBatchSyncResponse.fromApiResponse(Object? body) {
    final root = body is Map
        ? Map<String, dynamic>.from(body)
        : const <String, dynamic>{};
    final container = root['data'] is Map
        ? Map<String, dynamic>.from(root['data'] as Map)
        : root;

    final rawRecords = container['records'] ?? root['records'];
    if (rawRecords is! List) {
      return const CallingBatchSyncResponse(
        records: <CallingBatchSyncRecord>[],
      );
    }

    final parsed = rawRecords
        .whereType<Map>()
        .map(
          (item) =>
              CallingBatchSyncRecord.fromJson(Map<String, dynamic>.from(item)),
        )
        .where((record) => record.externalId.isNotEmpty)
        .toList(growable: false);

    return CallingBatchSyncResponse(records: parsed);
  }
}

Map<String, dynamic> _extractPayloadMap(Object? body) {
  if (body is! Map) return const <String, dynamic>{};
  final root = Map<String, dynamic>.from(body);
  if (root['data'] is Map) {
    return Map<String, dynamic>.from(root['data'] as Map);
  }
  if (root['device'] is Map) {
    return Map<String, dynamic>.from(root['device'] as Map);
  }
  return root;
}

String? _firstNonEmptyString(Map<String, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final value = map[key]?.toString().trim();
    if (value != null && value.isNotEmpty) {
      return value;
    }
  }
  return null;
}
