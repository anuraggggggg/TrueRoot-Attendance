import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trueroot_attendance/data/models/auto_dialer_models.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/models/calling_workflow_models.dart';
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
  static const String _employeeConfigPrefix = 'trueroot_calling_config::';
  static const String _employeeDialerSessionPrefix =
      'trueroot_calling_dialer_session::';
  static const String _employeeDialerOfferPrefix =
      'trueroot_calling_dialer_offer::';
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

  Future<void> saveCallingConfig(
    String employeeId,
    CallingMasterConfig config,
  ) async {
    final trimmed = employeeId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _preferencesProvider();
    await prefs.setString(
      '$_employeeConfigPrefix${Uri.encodeComponent(trimmed)}',
      jsonEncode(config.toJson()),
    );
  }

  Future<CallingMasterConfig?> getCallingConfig(String employeeId) async {
    final trimmed = employeeId.trim();
    if (trimmed.isEmpty) return null;
    final prefs = await _preferencesProvider();
    final raw = prefs.getString(
      '$_employeeConfigPrefix${Uri.encodeComponent(trimmed)}',
    );
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return CallingMasterConfig.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  Future<void> saveAutoDialerSession(CallingAutoDialerSession session) async {
    final trimmed = session.employeeId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _preferencesProvider();
    await prefs.setString(
      '$_employeeDialerSessionPrefix${Uri.encodeComponent(trimmed)}',
      jsonEncode(session.toJson()),
    );
  }

  Future<CallingAutoDialerSession?> getAutoDialerSession(
    String employeeId,
  ) async {
    final trimmed = employeeId.trim();
    if (trimmed.isEmpty) return null;
    final prefs = await _preferencesProvider();
    final raw = prefs.getString(
      '$_employeeDialerSessionPrefix${Uri.encodeComponent(trimmed)}',
    );
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final session = CallingAutoDialerSession.fromJson(
        Map<String, dynamic>.from(decoded),
      );
      if (session.sessionId.isEmpty || session.employeeId != trimmed) {
        return null;
      }
      return session;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearAutoDialerSession(String employeeId) async {
    final trimmed = employeeId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _preferencesProvider();
    await prefs.remove(
      '$_employeeDialerSessionPrefix${Uri.encodeComponent(trimmed)}',
    );
  }

  Future<void> saveAutoDialerOffer(CallingDialerOffer offer) async {
    final trimmed = offer.employeeId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _preferencesProvider();
    await prefs.setString(
      '$_employeeDialerOfferPrefix${Uri.encodeComponent(trimmed)}',
      jsonEncode(offer.toJson()),
    );
  }

  Future<CallingDialerOffer?> getAutoDialerOffer(String employeeId) async {
    final trimmed = employeeId.trim();
    if (trimmed.isEmpty) return null;
    final prefs = await _preferencesProvider();
    final raw = prefs.getString(
      '$_employeeDialerOfferPrefix${Uri.encodeComponent(trimmed)}',
    );
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final offer = CallingDialerOffer.fromJson(
        Map<String, dynamic>.from(decoded),
      );
      if (offer.employeeId != trimmed) return null;
      return offer;
    } catch (_) {
      return null;
    }
  }

  Future<void> clearAutoDialerOffer(String employeeId) async {
    final trimmed = employeeId.trim();
    if (trimmed.isEmpty) return;
    final prefs = await _preferencesProvider();
    await prefs.remove(
      '$_employeeDialerOfferPrefix${Uri.encodeComponent(trimmed)}',
    );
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

    final existing = await getAllPartitionRecords(partition);
    final updated = <CallingSyncEvent>[
      for (final item in existing)
        if (item.externalId != event.externalId) item,
      event,
    ];
    await _writePartitionEvents(partition, updated);
  }

  /// Captures or updates a call record locally BEFORE any network sync attempt.
  ///
  /// - Enforces that [startedAt] is strictly after [registration.registeredAt];
  ///   returns `null` without persisting if the call occurred at or before
  ///   device registration.
  /// - Generates and persists a stable `externalId` and `revision = 1` for new
  ///   calls.
  /// - Preserves `externalId` and increments `revision` monotonically if an
  ///   existing call's metadata changed.
  Future<CallingSyncEvent?> upsertCapturedCall({
    required CallingDeviceRegistration registration,
    required String nativeCallId,
    required CallDirection direction,
    required DateTime startedAt,
    String? phoneNumber,
    int? simSlot,
    String connectionState = 'UNKNOWN',
    int? timeZoneOffsetMinutes,
    int? durationSeconds,
    CallOrigin origin = CallOrigin.unknown,
    String? queueEntryId,
    CallRecordingState recordingState = CallRecordingState.unsupported,
    Map<String, dynamic> metadata = const <String, dynamic>{},
    String? externalIdOverride,
  }) async {
    if (!startedAt.toUtc().isAfter(registration.registeredAt.toUtc())) {
      return null;
    }

    final partition = registration.partitionKey;
    final allRecords = await getAllPartitionRecords(partition);
    final normalizedPhone = normalizeCallingPhoneNumber(phoneNumber);
    final normalizedNativeId = nativeCallId.trim();

    CallingSyncEvent? existing;
    for (final record in allRecords) {
      if ((normalizedNativeId.isNotEmpty &&
              record.nativeCallId == normalizedNativeId) ||
          (externalIdOverride != null &&
              record.externalId == externalIdOverride)) {
        existing = record;
        break;
      }
    }

    if (existing == null) {
      final created = CallingSyncEvent(
        externalId:
            (externalIdOverride != null && externalIdOverride.trim().isNotEmpty)
            ? externalIdOverride.trim()
            : _uuid.v4(),
        revision: 1,
        employeeId: registration.employeeId,
        deviceRegistrationId: registration.deviceId,
        nativeCallId: normalizedNativeId.isEmpty ? null : normalizedNativeId,
        phoneNumber: normalizedPhone,
        direction: direction,
        simSlot: simSlot,
        connectionState: connectionState,
        startedAt: startedAt.toUtc(),
        timeZoneOffsetMinutes: timeZoneOffsetMinutes,
        durationSeconds: durationSeconds,
        origin: origin,
        queueEntryId: queueEntryId,
        recordingState: recordingState,
        pendingSync: true,
        metadata: metadata,
        createdAt: DateTime.now().toUtc(),
      );
      await _writePartitionEvents(partition, [...allRecords, created]);
      return created;
    }

    final resolvedOrigin =
        (existing.origin == CallOrigin.autoDialer &&
            origin == CallOrigin.unknown)
        ? existing.origin
        : origin;
    final resolvedQueueEntryId = queueEntryId ?? existing.queueEntryId;

    final changed =
        existing.phoneNumber != normalizedPhone ||
        existing.direction != direction ||
        existing.simSlot != simSlot ||
        existing.connectionState != connectionState ||
        existing.startedAt.toUtc() != startedAt.toUtc() ||
        existing.durationSeconds != durationSeconds ||
        existing.origin != resolvedOrigin ||
        existing.queueEntryId != resolvedQueueEntryId ||
        existing.recordingState != recordingState ||
        !_mapsEqual(existing.metadata, metadata);

    if (!changed) {
      return existing;
    }

    final next = existing.incrementRevision(
      phoneNumber: normalizedPhone,
      clearPhoneNumber: normalizedPhone == null,
      direction: direction,
      simSlot: simSlot,
      clearSimSlot: simSlot == null,
      connectionState: connectionState,
      startedAt: startedAt.toUtc(),
      timeZoneOffsetMinutes: timeZoneOffsetMinutes,
      durationSeconds: durationSeconds,
      clearDurationSeconds: durationSeconds == null,
      origin: resolvedOrigin,
      queueEntryId: resolvedQueueEntryId,
      recordingState: recordingState,
      metadata: metadata,
    );
    final updated = [
      for (final record in allRecords)
        if (record.externalId == existing.externalId) next else record,
    ];
    await _writePartitionEvents(partition, updated);
    return next;
  }

  /// Increments `revision` monotonically and persists updated metadata locally
  /// for an existing call in [partition] before triggering re-sync.
  Future<CallingSyncEvent> updateCallMetadata({
    required CallingPartitionKey partition,
    required String externalId,
    String? phoneNumber,
    bool clearPhoneNumber = false,
    int? simSlot,
    bool clearSimSlot = false,
    String? connectionState,
    int? durationSeconds,
    bool clearDurationSeconds = false,
    CallOrigin? origin,
    CallRecordingState? recordingState,
    Map<String, dynamic>? metadata,
  }) async {
    final allRecords = await getAllPartitionRecords(partition);
    final index = allRecords.indexWhere((r) => r.externalId == externalId);
    if (index < 0) {
      throw StateError(
        'Call record $externalId not found in partition ${partition.storageSuffix}.',
      );
    }

    final updatedRecord = allRecords[index].incrementRevision(
      phoneNumber: phoneNumber,
      clearPhoneNumber: clearPhoneNumber,
      simSlot: simSlot,
      clearSimSlot: clearSimSlot,
      connectionState: connectionState,
      durationSeconds: durationSeconds,
      clearDurationSeconds: clearDurationSeconds,
      origin: origin,
      recordingState: recordingState,
      metadata: metadata,
    );
    final updatedList = [...allRecords];
    updatedList[index] = updatedRecord;
    await _writePartitionEvents(partition, updatedList);
    return updatedRecord;
  }

  /// Returns all locally stored call records (synced and unsynced) strictly
  /// belonging to [partition].
  Future<List<CallingSyncEvent>> getAllPartitionRecords(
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
            (item) =>
                CallingSyncEvent.fromJson(Map<String, dynamic>.from(item)),
          )
          .where((event) => event.belongsTo(partition))
          .toList(growable: false);
    } catch (_) {
      return const <CallingSyncEvent>[];
    }
  }

  /// Returns only unsent/dirty events belonging strictly to [partition].
  /// Any event from another employee or device registration is never returned.
  Future<List<CallingSyncEvent>> getPendingEvents(
    CallingPartitionKey partition,
  ) async {
    final all = await getAllPartitionRecords(partition);
    return all.where((event) => event.needsSync).toList(growable: false);
  }

  /// Persists server `id`, acknowledged `revision`, and lead-match metadata
  /// returned from `POST /mobile/calling/devices/{id}/calls`.
  Future<void> applyBatchSyncRecords(
    CallingPartitionKey partition,
    List<CallingBatchSyncRecord> serverRecords,
  ) async {
    if (serverRecords.isEmpty) return;
    final byExternalId = <String, CallingBatchSyncRecord>{
      for (final record in serverRecords) record.externalId: record,
    };

    final existing = await getAllPartitionRecords(partition);
    final updated = <CallingSyncEvent>[];
    for (final item in existing) {
      final record = byExternalId[item.externalId];
      if (record == null) {
        updated.add(item);
        continue;
      }

      var nextMatchStatus = item.matchStatus;
      var nextMatchedLead = item.matchedLead;
      var nextUpdateState = item.postCallUpdateState;

      if (record.matchStatus != CallMatchStatus.pending) {
        nextMatchStatus = record.matchStatus;
      }
      if (record.matchedLead != null) {
        nextMatchedLead = record.matchedLead;
        nextMatchStatus = CallMatchStatus.matched;
        if (nextUpdateState == PostCallUpdateState.none &&
            record.postCallUpdateRequired) {
          nextUpdateState = PostCallUpdateState.pending;
        }
      } else if (record.matchStatus == CallMatchStatus.unmatched) {
        nextMatchedLead = null;
        nextUpdateState = PostCallUpdateState.none;
      }

      updated.add(
        item.markSynced(
          serverId: record.id,
          acknowledgedRevision: record.revision,
          matchStatus: nextMatchStatus,
          matchedLead: nextMatchedLead,
          postCallUpdateState: nextUpdateState,
        ),
      );
    }
    await _writePartitionEvents(partition, updated);
  }

  Future<void> updateCallWorkflowState(
    CallingPartitionKey partition, {
    String? externalId,
    String? serverCallId,
    CallMatchStatus? matchStatus,
    CallingLeadCandidate? matchedLead,
    bool clearMatchedLead = false,
    PostCallUpdateState? postCallUpdateState,
  }) async {
    final existing = await getAllPartitionRecords(partition);
    var changed = false;
    final updated = <CallingSyncEvent>[
      for (final item in existing)
        if ((externalId != null && item.externalId == externalId) ||
            (serverCallId != null && item.serverId == serverCallId))
          () {
            changed = true;
            return item.withWorkflowUpdate(
              matchStatus: matchStatus,
              matchedLead: matchedLead,
              clearMatchedLead: clearMatchedLead,
              postCallUpdateState: postCallUpdateState,
            );
          }()
        else
          item,
    ];
    if (changed) {
      await _writePartitionEvents(partition, updated);
    }
  }

  Future<void> removePendingEvents(
    CallingPartitionKey partition,
    Iterable<String> eventIds,
  ) async {
    final idsToRemove = eventIds.toSet();
    if (idsToRemove.isEmpty) return;
    final existing = await getAllPartitionRecords(partition);
    final remaining = existing
        .where((event) => !idsToRemove.contains(event.externalId))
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

  static bool _mapsEqual(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || a[key] != b[key]) return false;
    }
    return true;
  }
}
