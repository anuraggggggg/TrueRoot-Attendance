import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:uuid/uuid.dart';

/// Persists calling notice acknowledgment, local installation UUID, active
/// device registration, and strictly partitioned offline calling data.
class CallingLocalStore {
  CallingLocalStore({
    FlutterSecureStorage? secureStorage,
    bool useSecureStorage = true,
    Future<SharedPreferences> Function()? preferencesProvider,
    Uuid? uuid,
  }) : _secureStorage = useSecureStorage
           ? (secureStorage ?? const FlutterSecureStorage())
           : null,
       _preferencesProvider =
           preferencesProvider ?? SharedPreferences.getInstance,
       _uuid = uuid ?? const Uuid();

  static const String _noticeAcknowledgedKey =
      'trueroot_calling_notice_acknowledged';
  static const String _noticeAcknowledgedAtKey =
      'trueroot_calling_notice_acknowledged_at';
  static const String _installationIdKey = 'trueroot_calling_installation_id';
  static const String _activeRegistrationKey =
      'trueroot_calling_active_registration';
  static const String _employeeRegistrationPrefix =
      'trueroot_calling_registration::';
  static const String _partitionEventsPrefix = 'trueroot_calling_events::';
  static const String _partitionCursorPrefix = 'trueroot_calling_cursor::';

  final FlutterSecureStorage? _secureStorage;
  final Future<SharedPreferences> Function() _preferencesProvider;
  final Uuid _uuid;

  Future<bool> isCompanyCallLoggingAcknowledged() async {
    final prefs = await _preferencesProvider();
    return prefs.getBool(_noticeAcknowledgedKey) ?? false;
  }

  Future<DateTime?> getNoticeAcknowledgedAt() async {
    final prefs = await _preferencesProvider();
    final raw = prefs.getString(_noticeAcknowledgedAtKey);
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw)?.toUtc();
  }

  /// Returns the persisted installation UUID only after the mandatory
  /// company-phone call-logging notice has been acknowledged.
  Future<String?> getInstallationId() async {
    final acknowledged = await isCompanyCallLoggingAcknowledged();
    if (!acknowledged) {
      return null;
    }

    if (_secureStorage != null) {
      try {
        final secure = await _secureStorage.read(key: _installationIdKey);
        if (secure != null && secure.trim().isNotEmpty) {
          return secure.trim();
        }
      } catch (_) {}
    }

    final prefs = await _preferencesProvider();
    final stored = prefs.getString(_installationIdKey)?.trim();
    if (stored != null && stored.isNotEmpty) {
      return stored;
    }
    return null;
  }

  /// Records mandatory notice acknowledgment and generates + persists a local
  /// installation UUID if one has not yet been created.
  Future<String> acknowledgeCompanyCallLoggingAndEnsureInstallationId({
    DateTime? acknowledgedAt,
  }) async {
    final prefs = await _preferencesProvider();
    final timestamp = (acknowledgedAt ?? DateTime.now()).toUtc();

    await prefs.setBool(_noticeAcknowledgedKey, true);
    if (!prefs.containsKey(_noticeAcknowledgedAtKey)) {
      await prefs.setString(
        _noticeAcknowledgedAtKey,
        timestamp.toIso8601String(),
      );
    }

    String? existing;
    if (_secureStorage != null) {
      try {
        final secure = await _secureStorage.read(key: _installationIdKey);
        if (secure != null && secure.trim().isNotEmpty) {
          existing = secure.trim();
        }
      } catch (_) {}
    }

    existing ??= prefs.getString(_installationIdKey)?.trim();
    if (existing != null && existing.isNotEmpty) {
      await prefs.setString(_installationIdKey, existing);
      return existing;
    }

    final created = _uuid.v4();
    if (_secureStorage != null) {
      try {
        await _secureStorage.write(key: _installationIdKey, value: created);
      } catch (_) {}
    }
    await prefs.setString(_installationIdKey, created);
    return created;
  }

  Future<void> saveDeviceRegistration(
    CallingDeviceRegistration registration,
  ) async {
    final prefs = await _preferencesProvider();
    final encoded = jsonEncode(registration.toJson());
    final employeeKey = _employeeRegistrationKey(registration.employeeId);
    await prefs.setString(employeeKey, encoded);
    await prefs.setString(_activeRegistrationKey, encoded);
  }

  Future<CallingDeviceRegistration?> getDeviceRegistrationForEmployee(
    String employeeId,
  ) async {
    final trimmed = employeeId.trim();
    if (trimmed.isEmpty) return null;
    final prefs = await _preferencesProvider();
    final raw = prefs.getString(_employeeRegistrationKey(trimmed));
    final parsed = _decodeRegistration(raw);
    if (parsed == null || parsed.employeeId != trimmed) {
      return null;
    }
    return parsed;
  }

  Future<CallingDeviceRegistration?> getActiveDeviceRegistration() async {
    final prefs = await _preferencesProvider();
    return _decodeRegistration(prefs.getString(_activeRegistrationKey));
  }

  Future<void> clearDeviceRegistration({
    String? employeeId,
    String? deviceId,
  }) async {
    final prefs = await _preferencesProvider();
    if (employeeId != null && employeeId.trim().isNotEmpty) {
      final key = _employeeRegistrationKey(employeeId.trim());
      final existing = _decodeRegistration(prefs.getString(key));
      if (existing != null &&
          (deviceId == null || existing.deviceId == deviceId.trim())) {
        await prefs.remove(key);
      }
    }

    final active = _decodeRegistration(prefs.getString(_activeRegistrationKey));
    if (active != null) {
      final empMatches =
          employeeId == null || active.employeeId == employeeId.trim();
      final devMatches = deviceId == null || active.deviceId == deviceId.trim();
      if (empMatches && devMatches) {
        await prefs.remove(_activeRegistrationKey);
      }
    }
  }

  /// Enqueues an offline calling event strictly inside the
  /// `(employeeId, deviceRegistrationId)` partition.
  Future<void> enqueueOfflineEvent({
    required CallingPartitionKey partition,
    required CallingSyncEvent event,
  }) async {
    if (!event.belongsTo(partition)) {
      throw ArgumentError(
        'Cannot store calling event (${event.employeeId}, ${event.deviceRegistrationId}) '
        'inside partition (${partition.employeeId}, ${partition.deviceRegistrationId}).',
      );
    }

    final existing = await getPendingEvents(partition);
    final updated = <CallingSyncEvent>[
      for (final item in existing)
        if (item.eventId != event.eventId) item,
      event,
    ];
    await _writePartitionEvents(partition, updated);
  }

  /// Returns only unsent events belonging strictly to [partition].
  /// Any event from another employee or device registration is never returned.
  Future<List<CallingSyncEvent>> getPendingEvents(
    CallingPartitionKey partition,
  ) async {
    final prefs = await _preferencesProvider();
    final raw = prefs.getString(_partitionEventsKey(partition));
    if (raw == null || raw.isEmpty) return const <CallingSyncEvent>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <CallingSyncEvent>[];
      return decoded
          .whereType<Map>()
          .map(
            (item) => CallingSyncEvent.fromJson(Map<String, dynamic>.from(item)),
          )
          .where((event) => event.belongsTo(partition))
          .toList(growable: false);
    } catch (_) {
      return const <CallingSyncEvent>[];
    }
  }

  Future<void> removePendingEvents(
    CallingPartitionKey partition,
    Iterable<String> eventIds,
  ) async {
    final idsToRemove = eventIds.toSet();
    if (idsToRemove.isEmpty) return;
    final existing = await getPendingEvents(partition);
    final remaining = existing
        .where((event) => !idsToRemove.contains(event.eventId))
        .toList(growable: false);
    await _writePartitionEvents(partition, remaining);
  }

  Future<void> clearPartitionData(CallingPartitionKey partition) async {
    final prefs = await _preferencesProvider();
    await prefs.remove(_partitionEventsKey(partition));
    await prefs.remove(_partitionCursorKey(partition));
  }

  Future<void> saveSyncCursor(
    CallingPartitionKey partition,
    String cursor,
  ) async {
    final prefs = await _preferencesProvider();
    await prefs.setString(_partitionCursorKey(partition), cursor);
  }

  Future<String?> getSyncCursor(CallingPartitionKey partition) async {
    final prefs = await _preferencesProvider();
    return prefs.getString(_partitionCursorKey(partition));
  }

  Future<int> purgePartitionsExcept(CallingPartitionKey activePartition) async {
    final prefs = await _preferencesProvider();
    final activeEventsKey = _partitionEventsKey(activePartition);
    final activeCursorKey = _partitionCursorKey(activePartition);
    var removed = 0;

    for (final key in prefs.getKeys().toList(growable: false)) {
      if (key.startsWith(_partitionEventsPrefix) && key != activeEventsKey) {
        await prefs.remove(key);
        removed++;
      } else if (key.startsWith(_partitionCursorPrefix) &&
          key != activeCursorKey) {
        await prefs.remove(key);
      }
    }
    return removed;
  }

  Future<List<CallingPartitionKey>> listPartitionsWithPendingEvents() async {
    final prefs = await _preferencesProvider();
    final partitions = <CallingPartitionKey>[];
    for (final key in prefs.getKeys()) {
      if (!key.startsWith(_partitionEventsPrefix)) continue;
      final suffix = key.substring(_partitionEventsPrefix.length);
      final parts = suffix.split('::');
      if (parts.length != 2) continue;
      final empId = Uri.decodeComponent(parts[0]);
      final devId = Uri.decodeComponent(parts[1]);
      if (empId.isEmpty || devId.isEmpty) continue;
      final partition = CallingPartitionKey(
        employeeId: empId,
        deviceRegistrationId: devId,
      );
      final events = await getPendingEvents(partition);
      if (events.isNotEmpty) {
        partitions.add(partition);
      }
    }
    return partitions;
  }

  Future<void> _writePartitionEvents(
    CallingPartitionKey partition,
    List<CallingSyncEvent> events,
  ) async {
    final prefs = await _preferencesProvider();
    final key = _partitionEventsKey(partition);
    if (events.isEmpty) {
      await prefs.remove(key);
      return;
    }
    await prefs.setString(
      key,
      jsonEncode(events.map((e) => e.toJson()).toList(growable: false)),
    );
  }

  CallingDeviceRegistration? _decodeRegistration(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return CallingDeviceRegistration.fromJson(
        Map<String, dynamic>.from(decoded),
      );
    } catch (_) {
      return null;
    }
  }

  String _employeeRegistrationKey(String employeeId) =>
      '$_employeeRegistrationPrefix${Uri.encodeComponent(employeeId)}';

  String _partitionEventsKey(CallingPartitionKey partition) =>
      '$_partitionEventsPrefix${partition.storageSuffix}';

  String _partitionCursorKey(CallingPartitionKey partition) =>
      '$_partitionCursorPrefix${partition.storageSuffix}';
}
