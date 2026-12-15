import 'dart:async';

import 'package:trueroot_attendance/data/local/calling_local_store.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/repositories/calling_device_repository.dart';

typedef CallingEventsUploader =
    Future<void> Function(
      CallingPartitionKey partition,
      List<CallingSyncEvent> events,
    );

class CallingSyncResult {
  const CallingSyncResult({
    required this.partition,
    required this.uploadedCount,
    required this.remainingCount,
  });

  final CallingPartitionKey partition;
  final int uploadedCount;
  final int remainingCount;

  bool get allFlushed => remainingCount == 0;
}

/// Manages strictly partitioned offline calling event queuing and flush/sync
/// completion before logout or device handoff.
class CallingSyncService {
  CallingSyncService({
    CallingLocalStore? localStore,
    CallingDeviceRepository? repository,
    this.eventsUploader,
  }) : _localStore = localStore ?? CallingLocalStore(),
       _repository = repository ?? CallingDeviceRepository();

  final CallingLocalStore _localStore;
  final CallingDeviceRepository _repository;
  final CallingEventsUploader? eventsUploader;

  Future<CallingSyncResult>? _inFlightFlush;
  CallingPartitionKey? _inFlightPartition;

  bool get isSyncInFlight => _inFlightFlush != null;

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
    await _localStore.enqueueOfflineEvent(partition: partition, event: event);
  }

  Future<int> pendingCount(CallingPartitionKey partition) async {
    final events = await _localStore.getPendingEvents(partition);
    return events.length;
  }

  /// Flushes all outstanding call synchronization for [partition] and awaits
  /// any in-flight sync before returning.
  ///
  /// Events belonging to any other employee ID or device registration ID are
  /// strictly ignored and never uploaded.
  Future<CallingSyncResult> flushAndFinish(
    CallingPartitionKey partition,
  ) async {
    if (_inFlightFlush != null) {
      try {
        await _inFlightFlush;
      } catch (_) {}
    }

    final future = _executeFlush(partition);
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
    CallingPartitionKey partition,
  ) async {
    final active = _inFlightFlush;
    if (active != null && _inFlightPartition == partition) {
      await active;
    }
    return flushAndFinish(partition);
  }

  Future<CallingSyncResult> _executeFlush(CallingPartitionKey partition) async {
    final pending = await _localStore.getPendingEvents(partition);
    final scopedEvents = pending
        .where((event) => event.belongsTo(partition))
        .toList(growable: false);

    if (scopedEvents.isEmpty) {
      return CallingSyncResult(
        partition: partition,
        uploadedCount: 0,
        remainingCount: 0,
      );
    }

    final uploader =
        eventsUploader ??
        (CallingPartitionKey key, List<CallingSyncEvent> batch) =>
            _repository.uploadCallEvents(partition: key, events: batch);

    await uploader(partition, scopedEvents);

    await _localStore.removePendingEvents(
      partition,
      scopedEvents.map((e) => e.eventId),
    );

    final remaining = await _localStore.getPendingEvents(partition);
    return CallingSyncResult(
      partition: partition,
      uploadedCount: scopedEvents.length,
      remainingCount: remaining.length,
    );
  }
}
