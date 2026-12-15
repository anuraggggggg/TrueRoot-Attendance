import 'dart:async';
import 'dart:math' as math;

import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/api/calling_retry_policy.dart';
import 'package:trueroot_attendance/data/local/calling_local_store.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/repositories/calling_device_repository.dart';

typedef CallingBatchUploader =
    Future<CallingBatchSyncResponse> Function(
      CallingPartitionKey partition,
      List<CallingSyncEvent> events,
    );

class CallingSyncResult {
  const CallingSyncResult({
    required this.partition,
    required this.uploadedCount,
    required this.remainingCount,
    this.syncedRecords = const <CallingBatchSyncRecord>[],
  });

  final CallingPartitionKey partition;
  final int uploadedCount;
  final int remainingCount;
  final List<CallingBatchSyncRecord> syncedRecords;

  bool get allFlushed => remainingCount == 0;
}

/// Manages strictly partitioned offline calling event persistence, idempotent
/// `(externalId, revision)` batch synchronization (1..100 events/request), and
/// flush completion before logout or device handoff.
class CallingSyncRetryState {
  const CallingSyncRetryState({
    this.consecutiveFailures = 0,
    this.nextRetryAt,
    this.lastError,
  });

  final int consecutiveFailures;
  final DateTime? nextRetryAt;
  final ApiException? lastError;
}

class CallingSyncService {
  CallingSyncService({
    CallingLocalStore? localStore,
    CallingDeviceRepository? repository,
    CallingRetryPolicy? retryPolicy,
    this.batchUploader,
  }) : _localStore = localStore ?? CallingLocalStore(),
       _repository = repository ?? CallingDeviceRepository(),
       _retryPolicy = retryPolicy ?? const CallingRetryPolicy();

  static const int maxBatchSize = CallingDeviceRepository.maxBatchSize;

  final CallingLocalStore _localStore;
  final CallingDeviceRepository _repository;
  final CallingRetryPolicy _retryPolicy;
  final CallingBatchUploader? batchUploader;

  Future<CallingSyncResult>? _inFlightFlush;
  CallingPartitionKey? _inFlightPartition;
  final Map<CallingPartitionKey, CallingSyncRetryState> _retryStates = {};

  bool get isSyncInFlight => _inFlightFlush != null;

  CallingSyncRetryState retryStateFor(CallingPartitionKey partition) =>
      _retryStates[partition] ?? const CallingSyncRetryState();

  /// Persists a new or updated call locally with a stable `externalId` and
  /// monotonically increasing `revision` BEFORE any network sync attempt.
  ///
  /// Returns `null` if [startedAt] is not strictly after
  /// [registration.registeredAt].
  Future<CallingSyncEvent?> captureAndPersistCall({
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
  }) {
    return _localStore.upsertCapturedCall(
      registration: registration,
      nativeCallId: nativeCallId,
      direction: direction,
      startedAt: startedAt,
      phoneNumber: phoneNumber,
      simSlot: simSlot,
      connectionState: connectionState,
      timeZoneOffsetMinutes: timeZoneOffsetMinutes,
      durationSeconds: durationSeconds,
      origin: origin,
      queueEntryId: queueEntryId,
      recordingState: recordingState,
      metadata: metadata,
      externalIdOverride: externalIdOverride,
    );
  }

  /// Increments `revision` locally and marks an existing call record dirty for
  /// re-sync after metadata changes (e.g., recording state or corrected duration).
  Future<CallingSyncEvent> updateMetadataAndMarkDirty({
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
  }) {
    return _localStore.updateCallMetadata(
      partition: partition,
      externalId: externalId,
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
  }

  Future<void> enqueueEvent({
    required CallingDeviceRegistration registration,
    required CallingSyncEvent event,
  }) async {
    final partition = registration.partitionKey;
    if (!event.belongsTo(partition)) {
      throw ArgumentError(
        'Calling event employeeId/deviceRegistrationId must match the active registration.',
      );
    }
    if (!event.startedAt.toUtc().isAfter(registration.registeredAt.toUtc())) {
      return;
    }
    await _localStore.enqueueOfflineEvent(partition: partition, event: event);
  }

  Future<int> pendingCount(CallingPartitionKey partition) async {
    final events = await _localStore.getPendingEvents(partition);
    return events.length;
  }

  /// Flushes all outstanding call synchronization for [partition] in batches of
  /// 1 to 100 events and awaits any in-flight sync before returning.
  ///
  /// Events belonging to any other employee ID or device registration ID are
  /// strictly ignored and never uploaded.
  Future<CallingSyncResult> flushAndFinish(
    CallingPartitionKey partition, {
    DateTime? registeredAtCutoff,
  }) async {
    if (_inFlightFlush != null) {
      try {
        await _inFlightFlush;
      } catch (_) {}
    }

    final future = _executeFlush(
      partition,
      registeredAtCutoff: registeredAtCutoff,
    );
    _inFlightFlush = future;
    _inFlightPartition = partition;
    try {
      return await future;
    } finally {
      if (identical(_inFlightFlush, future)) {
        _inFlightFlush = null;
        _inFlightPartition = null;
      }
    }
  }

  /// Waits for any currently running sync matching [partition] to finish, then
  /// flushes remaining queued events.
  Future<CallingSyncResult> awaitInFlightAndFlush(
    CallingPartitionKey partition, {
    DateTime? registeredAtCutoff,
  }) async {
    final active = _inFlightFlush;
    if (active != null && _inFlightPartition == partition) {
      await active;
    }
    return flushAndFinish(
      partition,
      registeredAtCutoff: registeredAtCutoff,
    );
  }

  Future<CallingSyncResult> _executeFlush(
    CallingPartitionKey partition, {
    DateTime? registeredAtCutoff,
    CallingRetryPolicy? retryPolicy,
    bool useExponentialBackoff = false,
    void Function(int retryAttempt, Duration delay, ApiException error)?
    onRetry,
  }) async {
    final pending = await _localStore.getPendingEvents(partition);
    final scopedEvents = pending
        .where((event) {
          if (!event.belongsTo(partition)) return false;
          if (registeredAtCutoff != null &&
              !event.startedAt.toUtc().isAfter(registeredAtCutoff.toUtc())) {
            return false;
          }
          return true;
        })
        .toList(growable: false);

    if (scopedEvents.isEmpty) {
      _retryStates.remove(partition);
      return CallingSyncResult(
        partition: partition,
        uploadedCount: 0,
        remainingCount: 0,
      );
    }

    final effectivePolicy = retryPolicy ?? _retryPolicy;
    final Future<CallingBatchSyncResponse> Function(
      CallingPartitionKey,
      List<CallingSyncEvent>,
    ) uploader =
        batchUploader ??
        (CallingPartitionKey key, List<CallingSyncEvent> batch) =>
            useExponentialBackoff
            ? _repository.syncCallEventsBatchWithRetry(
                partition: key,
                events: batch,
                retryPolicy: effectivePolicy,
                onRetry: onRetry,
              )
            : _repository.syncCallEventsBatch(partition: key, events: batch);

    final allSyncedRecords = <CallingBatchSyncRecord>[];
    var uploadedCount = 0;

    try {
      for (var start = 0; start < scopedEvents.length; start += maxBatchSize) {
        final end = math.min(start + maxBatchSize, scopedEvents.length);
        final batch = scopedEvents.sublist(start, end);
        final response = (useExponentialBackoff && batchUploader != null)
            ? await effectivePolicy.execute(
                () => uploader(partition, batch),
                onRetry: onRetry,
              )
            : await uploader(partition, batch);
        await _localStore.applyBatchSyncRecords(partition, response.records);
        allSyncedRecords.addAll(response.records);
        uploadedCount += response.records.length;
      }

      _retryStates.remove(partition);
      final remaining = await _localStore.getPendingEvents(partition);
      return CallingSyncResult(
        partition: partition,
        uploadedCount: uploadedCount,
        remainingCount: remaining.length,
        syncedRecords: allSyncedRecords,
      );
    } on ApiException catch (error) {
      if (effectivePolicy.shouldRetry(error)) {
        final previous = _retryStates[partition];
        final nextFailureCount = (previous?.consecutiveFailures ?? 0) + 1;
        final nextDelay = effectivePolicy.delayForAttempt(nextFailureCount);
        _retryStates[partition] = CallingSyncRetryState(
          consecutiveFailures: nextFailureCount,
          nextRetryAt: DateTime.now().toUtc().add(nextDelay),
          lastError: error,
        );
      } else {
        // Non-retryable 4xx (400 validation, 401/403 auth, 404, 409): halt backoff.
        _retryStates.remove(partition);
      }
      rethrow;
    }
  }

  /// Flushes pending calling events for [partition] using exponential backoff
  /// retries on transient network and 5xx failures while strictly preserving the
  /// persisted `externalId`, `revision`, and `queueEntryId` across retries.
  ///
  /// Does NOT retry HTTP 400 validation, 401/403 auth, 404 missing, or 409 conflict errors.
  Future<CallingSyncResult> flushWithBackoff(
    CallingPartitionKey partition, {
    DateTime? registeredAtCutoff,
    CallingRetryPolicy? retryPolicy,
    void Function(int retryAttempt, Duration delay, ApiException error)?
    onRetry,
  }) async {
    if (_inFlightFlush != null) {
      try {
        await _inFlightFlush;
      } catch (_) {}
    }

    final future = _executeFlush(
      partition,
      registeredAtCutoff: registeredAtCutoff,
      retryPolicy: retryPolicy,
      useExponentialBackoff: true,
      onRetry: onRetry,
    );
    _inFlightFlush = future;
    _inFlightPartition = partition;
    try {
      return await future;
    } finally {
      if (identical(_inFlightFlush, future)) {
        _inFlightFlush = null;
        _inFlightPartition = null;
      }
    }
  }
}
