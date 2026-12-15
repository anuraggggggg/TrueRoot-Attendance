import 'package:trueroot_attendance/data/api/api_exception.dart';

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
        message:
            'Device registration response did not include a valid registeredAt timestamp.',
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
  }) : super(
         type: ApiExceptionType.badResponse,
         message: conflict.message,
       );

  final CallingOwnershipConflict conflict;
}

/// Offline/pending calling sync event partitioned by [employeeId] and
/// [deviceRegistrationId].
class CallingSyncEvent {
  const CallingSyncEvent({
    required this.eventId,
    required this.employeeId,
    required this.deviceRegistrationId,
    required this.phoneNumber,
    required this.direction,
    required this.occurredAt,
    required this.durationSeconds,
    this.metadata = const <String, dynamic>{},
    this.createdAt,
  });

  final String eventId;
  final String employeeId;
  final String deviceRegistrationId;
  final String phoneNumber;
  final String direction;
  final DateTime occurredAt;
  final int durationSeconds;
  final Map<String, dynamic> metadata;
  final DateTime? createdAt;

  bool belongsTo(CallingPartitionKey partition) {
    return employeeId.trim() == partition.employeeId &&
        deviceRegistrationId.trim() == partition.deviceRegistrationId;
  }

  Map<String, dynamic> toJson() {
    return {
      'eventId': eventId,
      'employeeId': employeeId,
      'deviceRegistrationId': deviceRegistrationId,
      'phoneNumber': phoneNumber,
      'direction': direction,
      'occurredAt': occurredAt.toUtc().toIso8601String(),
      'durationSeconds': durationSeconds,
      'metadata': metadata,
      if (createdAt != null) 'createdAt': createdAt!.toUtc().toIso8601String(),
    };
  }

  factory CallingSyncEvent.fromJson(Map<String, dynamic> json) {
    return CallingSyncEvent(
      eventId: json['eventId']?.toString() ?? '',
      employeeId: json['employeeId']?.toString() ?? '',
      deviceRegistrationId: json['deviceRegistrationId']?.toString() ?? '',
      phoneNumber: json['phoneNumber']?.toString() ?? '',
      direction: json['direction']?.toString() ?? 'OUTBOUND',
      occurredAt:
          DateTime.tryParse(json['occurredAt']?.toString() ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      durationSeconds: (json['durationSeconds'] as num?)?.toInt() ?? 0,
      metadata: json['metadata'] is Map
          ? Map<String, dynamic>.from(json['metadata'] as Map)
          : const <String, dynamic>{},
      createdAt: DateTime.tryParse(
        json['createdAt']?.toString() ?? '',
      )?.toUtc(),
    );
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
