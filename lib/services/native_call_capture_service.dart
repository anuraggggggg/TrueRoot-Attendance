import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';

/// Snapshot of a native Android call captured from `CallLog.Calls` / telephony.
class NativeCapturedCall {
  NativeCapturedCall({
    required this.nativeCallId,
    required this.direction,
    required this.startedAt,
    String? phoneNumber,
    this.simSlot,
    this.connectionState = 'UNKNOWN',
    int? timeZoneOffsetMinutes,
    this.durationSeconds,
    this.recordingSupported = false,
  }) : phoneNumber = normalizeCallingPhoneNumber(phoneNumber),
       timeZoneOffsetMinutes =
           timeZoneOffsetMinutes ??
           (startedAt.isUtc ? 0 : startedAt.timeZoneOffset.inMinutes);

  final String nativeCallId;
  final String? phoneNumber;
  final CallDirection direction;
  final int? simSlot;
  final String connectionState;
  final DateTime startedAt;
  final int timeZoneOffsetMinutes;
  final int? durationSeconds;
  final bool recordingSupported;

  factory NativeCapturedCall.fromMap(Map<dynamic, dynamic> map) {
    final startedAtMs = (map['startedAtEpochMs'] as num?)?.toInt() ?? 0;
    final startedAt = DateTime.fromMillisecondsSinceEpoch(
      startedAtMs,
      isUtc: true,
    );
    return NativeCapturedCall(
      nativeCallId: map['nativeCallId']?.toString() ?? '',
      phoneNumber: map['phoneNumber']?.toString(),
      direction: CallDirection.parse(map['direction']?.toString()),
      simSlot: (map['simSlot'] as num?)?.toInt(),
      connectionState: map['connectionState']?.toString() ?? 'UNKNOWN',
      startedAt: startedAt,
      timeZoneOffsetMinutes:
          (map['timeZoneOffsetMinutes'] as num?)?.toInt() ??
          DateTime.now().timeZoneOffset.inMinutes,
      durationSeconds: (map['durationSeconds'] as num?)?.toInt(),
      recordingSupported: map['recordingSupported'] == true,
    );
  }
}

/// Real-time Android call-state or call-log change notification.
class NativeCallEvent {
  const NativeCallEvent({
    required this.type,
    required this.timestamp,
    this.connectionState,
    this.measuredConnectedDurationSeconds,
  });

  final String type;
  final DateTime timestamp;
  final String? connectionState;
  final int? measuredConnectedDurationSeconds;

  factory NativeCallEvent.fromMap(Map<dynamic, dynamic> map) {
    final epochMs = (map['timestampEpochMs'] as num?)?.toInt();
    return NativeCallEvent(
      type: map['type']?.toString() ?? 'UNKNOWN',
      timestamp: epochMs != null
          ? DateTime.fromMillisecondsSinceEpoch(epochMs, isUtc: true)
          : DateTime.now().toUtc(),
      connectionState: map['connectionState']?.toString(),
      measuredConnectedDurationSeconds:
          (map['measuredConnectedDurationSeconds'] as num?)?.toInt(),
    );
  }
}

class DeviceCallCapabilities {
  const DeviceCallCapabilities({
    this.hasReadPhoneState = false,
    this.hasReadCallLog = false,
    this.recordingSupported = false,
    this.activeSimCount,
  });

  final bool hasReadPhoneState;
  final bool hasReadCallLog;
  final bool recordingSupported;
  final int? activeSimCount;

  factory DeviceCallCapabilities.fromMap(Map<dynamic, dynamic> map) {
    return DeviceCallCapabilities(
      hasReadPhoneState: map['hasReadPhoneState'] == true,
      hasReadCallLog: map['hasReadCallLog'] == true,
      recordingSupported: map['recordingSupported'] == true,
      activeSimCount: (map['activeSimCount'] as num?)?.toInt(),
    );
  }
}

/// Clean platform abstraction for Android call capture, designed to be swapped
/// or mocked during handset-level verification and automated testing.
abstract interface class NativeCallCaptureGateway {
  Future<List<NativeCapturedCall>> fetchCallLogsSince(
    DateTime since, {
    int limit = 200,
  });

  Future<void> startMonitoring();

  Future<void> stopMonitoring();

  Future<DeviceCallCapabilities> getCapabilities();

  Stream<NativeCallEvent> get events;
}

/// Default Android `MethodChannel` / `EventChannel` implementation backed by
/// `CallingCapturePlugin.kt`.
class MethodChannelNativeCallCaptureGateway
    implements NativeCallCaptureGateway {
  MethodChannelNativeCallCaptureGateway({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
    bool Function()? isAndroidPlatform,
  }) : _methodChannel =
           methodChannel ??
           const MethodChannel('com.truerootrealty.attendance/calling_capture'),
       _eventChannel =
           eventChannel ??
           const EventChannel('com.truerootrealty.attendance/calling_events'),
       _isAndroidPlatform = isAndroidPlatform ?? (() => Platform.isAndroid);

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final bool Function() _isAndroidPlatform;

  Stream<NativeCallEvent>? _broadcastEvents;

  @override
  Future<List<NativeCapturedCall>> fetchCallLogsSince(
    DateTime since, {
    int limit = 200,
  }) async {
    if (!_isAndroidPlatform()) return const <NativeCapturedCall>[];
    final raw = await _methodChannel.invokeMethod<List<dynamic>>(
      'fetchCallLogsSince',
      {
        'sinceEpochMs': since.toUtc().millisecondsSinceEpoch,
        'limit': limit,
      },
    );
    if (raw == null) return const <NativeCapturedCall>[];
    return raw
        .whereType<Map>()
        .map(NativeCapturedCall.fromMap)
        .toList(growable: false);
  }

  @override
  Future<void> startMonitoring() async {
    if (!_isAndroidPlatform()) return;
    await _methodChannel.invokeMethod<bool>('startMonitoring');
  }

  @override
  Future<void> stopMonitoring() async {
    if (!_isAndroidPlatform()) return;
    await _methodChannel.invokeMethod<bool>('stopMonitoring');
  }

  @override
  Future<DeviceCallCapabilities> getCapabilities() async {
    if (!_isAndroidPlatform()) {
      return const DeviceCallCapabilities();
    }
    final raw = await _methodChannel.invokeMapMethod<dynamic, dynamic>(
      'getDeviceCallCapabilities',
    );
    if (raw == null) return const DeviceCallCapabilities();
    return DeviceCallCapabilities.fromMap(raw);
  }

  @override
  Stream<NativeCallEvent> get events {
    if (!_isAndroidPlatform()) {
      return const Stream<NativeCallEvent>.empty();
    }
    return _broadcastEvents ??= _eventChannel
        .receiveBroadcastStream()
        .where((event) => event is Map)
        .map((event) => NativeCallEvent.fromMap(event as Map<dynamic, dynamic>))
        .asBroadcastStream();
  }
}

class _CrmDialAttempt {
  const _CrmDialAttempt({
    required this.normalizedDigits,
    required this.initiatedAt,
  });

  final String normalizedDigits;
  final DateTime initiatedAt;
}

/// Tracks outgoing dial attempts initiated from within the CRM UI so that
/// actual captured outgoing calls can be tagged `CRM_MANUAL`.
///
/// Recording a dialer attempt NEVER creates or syncs a call record on its own.
class CrmDialerOriginTracker {
  CrmDialerOriginTracker({
    this.matchWindow = const Duration(minutes: 2),
  });

  final Duration matchWindow;
  final List<_CrmDialAttempt> _pendingAttempts = <_CrmDialAttempt>[];

  int get pendingAttemptCount => _pendingAttempts.length;

  /// Notes that the user tapped to initiate an outgoing call from inside CRM.
  /// Does not create a call event unless Android later records an actual call.
  void registerCrmManualCallAttempt({
    required String phoneNumber,
    DateTime? initiatedAt,
  }) {
    final digits = _normalizeDigits(phoneNumber);
    if (digits.isEmpty) return;
    final now = (initiatedAt ?? DateTime.now()).toUtc();
    _pruneExpired(now);
    _pendingAttempts.add(
      _CrmDialAttempt(normalizedDigits: digits, initiatedAt: now),
    );
  }

  /// Resolves [CallOrigin] for a real captured call, returning
  /// [CallOrigin.crmManual] only for outgoing calls matching a recent CRM
  /// dial attempt, and [CallOrigin.unknown] for all other calls.
  CallOrigin consumeOriginForCapturedCall({
    required CallDirection direction,
    required String? phoneNumber,
    required DateTime startedAt,
  }) {
    if (direction != CallDirection.outgoing) {
      return CallOrigin.unknown;
    }
    final digits = _normalizeDigits(phoneNumber);
    if (digits.isEmpty) {
      return CallOrigin.unknown;
    }

    final callTime = startedAt.toUtc();
    _pruneExpired(callTime);

    for (var i = 0; i < _pendingAttempts.length; i++) {
      final attempt = _pendingAttempts[i];
      final diff = callTime.difference(attempt.initiatedAt);
      if (diff >= const Duration(seconds: -5) &&
          diff <= matchWindow &&
          numbersMatch(attempt.normalizedDigits, digits)) {
        _pendingAttempts.removeAt(i);
        return CallOrigin.crmManual;
      }
    }

    return CallOrigin.unknown;
  }

  void clear() => _pendingAttempts.clear();

  void _pruneExpired(DateTime referenceUtc) {
    _pendingAttempts.removeWhere(
      (attempt) => referenceUtc.difference(attempt.initiatedAt) > matchWindow,
    );
  }

  static String normalizeDigits(String? phoneNumber) {
    if (phoneNumber == null) return '';
    return phoneNumber.replaceAll(RegExp(r'[^0-9]'), '');
  }

  static bool numbersMatch(String? a, String? b) {
    final digitsA = normalizeDigits(a);
    final digitsB = normalizeDigits(b);
    if (digitsA.isEmpty || digitsB.isEmpty) return false;
    if (digitsA == digitsB) return true;
    if (digitsA.length >= 10 && digitsB.length >= 10) {
      return digitsA.substring(digitsA.length - 10) ==
          digitsB.substring(digitsB.length - 10);
    }
    return false;
  }

  static String _normalizeDigits(String? phoneNumber) =>
      normalizeDigits(phoneNumber);
}
