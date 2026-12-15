import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/local/calling_local_store.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/repositories/calling_device_repository.dart';
import 'package:trueroot_attendance/services/calling_sync_service.dart';
import 'package:trueroot_attendance/services/permission_onboarding_service.dart';

enum CallingOnboardingStage {
  uninitialized,
  noticeRequired,
  permissionRequired,
  registering,
  registered,
  ownershipConflict,
  syncingAndReleasing,
  error,
}

class CallingLogoutHandoffResult {
  const CallingLogoutHandoffResult({
    this.releasedDeviceId,
    this.flushedEventsCount = 0,
    this.flushSucceeded = true,
    this.releaseSucceeded = true,
    this.errorMessage,
  });

  final String? releasedDeviceId;
  final int flushedEventsCount;
  final bool flushSucceeded;
  final bool releaseSucceeded;
  final String? errorMessage;

  bool get succeeded => flushSucceeded && releaseSucceeded;
}

/// Manages first-launch notice acknowledgment, installation UUID creation,
/// notice-gated Android phone/call-log permission requests, server device
/// registration, ownership conflict handoff, and logout flush + release.
class CallingProvider extends ChangeNotifier {
  CallingProvider({
    CallingLocalStore? localStore,
    CallingDeviceRepository? repository,
    CallingSyncService? syncService,
    PermissionOnboardingService? permissionService,
    bool Function()? isAndroidPlatform,
  }) : _localStore = localStore ?? CallingLocalStore(),
       _repository = repository ?? CallingDeviceRepository(),
       _syncService =
           syncService ??
           CallingSyncService(
             localStore: localStore,
             repository: repository,
           ),
       _permissionService =
           permissionService ?? PermissionOnboardingService.instance,
       _isAndroidPlatform = isAndroidPlatform ?? (() => Platform.isAndroid);

  final CallingLocalStore _localStore;
  final CallingDeviceRepository _repository;
  final CallingSyncService _syncService;
  final PermissionOnboardingService _permissionService;
  final bool Function() _isAndroidPlatform;

  CallingOnboardingStage _stage = CallingOnboardingStage.uninitialized;
  bool _noticeAcknowledged = false;
  String? _installationId;
  String? _currentEmployeeId;
  CallingDeviceRegistration? _activeRegistration;
  CallingOwnershipConflict? _ownershipConflict;
  PermissionStatus? _phonePermissionStatus;
  int _pendingEventCount = 0;
  String? _errorMessage;
  bool _isBusy = false;

  CallingOnboardingStage get stage => _stage;
  bool get noticeAcknowledged => _noticeAcknowledged;
  String? get installationId => _installationId;
  String? get currentEmployeeId => _currentEmployeeId;
  CallingDeviceRegistration? get activeRegistration => _activeRegistration;
  CallingOwnershipConflict? get ownershipConflict => _ownershipConflict;
  PermissionStatus? get phonePermissionStatus => _phonePermissionStatus;
  int get pendingEventCount => _pendingEventCount;
  String? get errorMessage => _errorMessage;
  bool get isBusy => _isBusy;

  bool get isAndroid => _isAndroidPlatform();
  bool get needsMandatoryNotice => !_noticeAcknowledged;
  bool get needsOwnershipHandoff => _ownershipConflict != null;
  bool get isRegisteredForCurrentEmployee =>
      _activeRegistration != null &&
      _currentEmployeeId != null &&
      _activeRegistration!.employeeId == _currentEmployeeId;

  CallingPartitionKey? get currentPartition => isRegisteredForCurrentEmployee
      ? _activeRegistration!.partitionKey
      : null;

  /// Loads persisted installation state and employee-partitioned calling
  /// registration for [employeeId].
  Future<void> initializeForEmployee(
    String? employeeId, {
    bool autoRegisterIfReady = true,
  }) async {
    final trimmedEmployee = employeeId?.trim();
    _currentEmployeeId =
        (trimmedEmployee == null || trimmedEmployee.isEmpty)
        ? null
        : trimmedEmployee;
    _errorMessage = null;
    _ownershipConflict = null;

    _noticeAcknowledged = await _localStore.isCompanyCallLoggingAcknowledged();
    _installationId = _noticeAcknowledged
        ? await _localStore.getInstallationId()
        : null;

    if (_currentEmployeeId == null) {
      _activeRegistration = null;
      _pendingEventCount = 0;
      _stage = _noticeAcknowledged
          ? CallingOnboardingStage.uninitialized
          : CallingOnboardingStage.noticeRequired;
      notifyListeners();
      return;
    }

    // Strict partitioning: never adopt a registration owned by another employee.
    final employeeRegistration = await _localStore
        .getDeviceRegistrationForEmployee(_currentEmployeeId!);
    _activeRegistration = employeeRegistration;

    if (_activeRegistration != null) {
      _pendingEventCount = await _syncService.pendingCount(
        _activeRegistration!.partitionKey,
      );
      _phonePermissionStatus = await _permissionService
          .checkPhoneAndCallLogPermission();
      _stage = CallingOnboardingStage.registered;
      notifyListeners();
      return;
    }

    _pendingEventCount = 0;
    if (!_noticeAcknowledged || _installationId == null) {
      _stage = CallingOnboardingStage.noticeRequired;
      notifyListeners();
      return;
    }

    _phonePermissionStatus = await _permissionService
        .checkPhoneAndCallLogPermission();
    if (_isAndroidPlatform() && !(_phonePermissionStatus?.isGranted ?? false)) {
      _stage = CallingOnboardingStage.permissionRequired;
      notifyListeners();
      return;
    }

    if (autoRegisterIfReady) {
      await registerDevice();
    } else {
      _stage = CallingOnboardingStage.uninitialized;
      notifyListeners();
    }
  }

  /// Step 1 of first-launch calling flow:
  /// User acknowledges the mandatory company-phone call-logging notice,
  /// which generates and persists the local installation UUID.
  Future<String> acknowledgeCompanyCallLoggingNotice() async {
    _errorMessage = null;
    final id = await _localStore
        .acknowledgeCompanyCallLoggingAndEnsureInstallationId();
    _noticeAcknowledged = true;
    _installationId = id;
    _phonePermissionStatus = await _permissionService
        .checkPhoneAndCallLogPermission();
    _stage =
        _isAndroidPlatform() && !(_phonePermissionStatus?.isGranted ?? false)
        ? CallingOnboardingStage.permissionRequired
        : CallingOnboardingStage.uninitialized;
    notifyListeners();
    return id;
  }

  /// Step 2 of first-launch calling flow:
  /// Requests Android phone and call-log permissions ONLY after the mandatory
  /// notice has been acknowledged and installation UUID persisted.
  Future<PermissionStatus> requestPhoneAndCallLogPermissions() async {
    _errorMessage = null;
    final status = await _permissionService.requestPhoneAndCallLogPermissions(
      callingLocalStore: _localStore,
    );
    _phonePermissionStatus = status;
    notifyListeners();
    return status;
  }

  /// Complete onboarding helper: ensures notice acknowledged -> requests Android
  /// phone/call-log permissions -> registers device via HTTPS + CRM bearer token.
  Future<CallingDeviceRegistration?> completeNoticePermissionsAndRegister() async {
    if (!_noticeAcknowledged || _installationId == null) {
      throw StateError(
        'Cannot complete calling setup before acknowledging the mandatory company-phone call-logging notice.',
      );
    }

    await requestPhoneAndCallLogPermissions();
    return registerDevice();
  }

  /// Calls `POST /mobile/calling/devices` with
  /// `{ "installationId": "<uuid>", "acknowledgedCompanyCallLogging": true }`
  /// and persists server `deviceId` and `registeredAt`.
  Future<CallingDeviceRegistration?> registerDevice() async {
    final employeeId = _currentEmployeeId;
    if (employeeId == null || employeeId.isEmpty) {
      _errorMessage = 'Please sign in before registering this device.';
      _stage = CallingOnboardingStage.error;
      notifyListeners();
      return null;
    }

    if (!_noticeAcknowledged ||
        _installationId == null ||
        _installationId!.isEmpty) {
      _stage = CallingOnboardingStage.noticeRequired;
      notifyListeners();
      return null;
    }

    _isBusy = true;
    _errorMessage = null;
    _ownershipConflict = null;
    _stage = CallingOnboardingStage.registering;
    notifyListeners();

    try {
      final registration = await _repository.registerDevice(
        installationId: _installationId!,
        employeeId: employeeId,
        acknowledgedCompanyCallLogging: true,
      );

      await _localStore.saveDeviceRegistration(registration);
      _activeRegistration = registration;
      _pendingEventCount = await _syncService.pendingCount(
        registration.partitionKey,
      );
      _stage = CallingOnboardingStage.registered;
      return registration;
    } on CallingOwnershipConflictException catch (conflictError) {
      final staleLocal = await _localStore.getActiveDeviceRegistration();
      final fallbackDeviceId =
          (staleLocal != null && staleLocal.employeeId != employeeId)
          ? staleLocal.deviceId
          : null;
      final conflict = conflictError.conflict;
      _ownershipConflict = CallingOwnershipConflict(
        message: conflict.message,
        conflictingDeviceId: conflict.conflictingDeviceId ?? fallbackDeviceId,
        conflictingEmployeeId:
            conflict.conflictingEmployeeId ??
            (staleLocal != null && staleLocal.employeeId != employeeId
                ? staleLocal.employeeId
                : null),
        conflictingEmployeeName: conflict.conflictingEmployeeName,
        requiresRelease: conflict.requiresRelease,
      );
      _stage = CallingOnboardingStage.ownershipConflict;
      _errorMessage = _ownershipConflict!.message;
      return null;
    } on ApiException catch (error) {
      _errorMessage = error.message;
      _stage = CallingOnboardingStage.error;
      return null;
    } catch (error) {
      _errorMessage = 'Failed to register calling device: $error';
      _stage = CallingOnboardingStage.error;
      return null;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Releases the conflicting device registration via
  /// `DELETE /mobile/calling/devices/{id}` and retries registration.
  Future<CallingDeviceRegistration?> releaseConflictAndRetryRegistration({
    String? deviceIdOverride,
  }) async {
    final targetDeviceId =
        (deviceIdOverride ?? _ownershipConflict?.conflictingDeviceId)?.trim();
    if (targetDeviceId == null || targetDeviceId.isEmpty) {
      return registerDevice();
    }

    _isBusy = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await _repository.releaseDevice(deviceId: targetDeviceId);
      await _localStore.clearDeviceRegistration(deviceId: targetDeviceId);
      _ownershipConflict = null;
      _isBusy = false;
      return await registerDevice();
    } on ApiException catch (error) {
      _errorMessage = error.message;
      _stage = CallingOnboardingStage.ownershipConflict;
      _isBusy = false;
      notifyListeners();
      return null;
    } catch (error) {
      _errorMessage = 'Failed to release conflicting device: $error';
      _stage = CallingOnboardingStage.ownershipConflict;
      _isBusy = false;
      notifyListeners();
      return null;
    }
  }

  /// Enqueues an offline calling event strictly partitioned under the current
  /// employee ID and active server device registration ID.
  Future<void> enqueueCallEvent(CallingSyncEvent event) async {
    final registration = _activeRegistration;
    final employeeId = _currentEmployeeId;
    if (registration == null ||
        employeeId == null ||
        registration.employeeId != employeeId) {
      throw StateError(
        'Cannot queue calling event without an active device registration for the signed-in employee.',
      );
    }

    await _syncService.enqueueEvent(registration: registration, event: event);
    _pendingEventCount = await _syncService.pendingCount(
      registration.partitionKey,
    );
    notifyListeners();
  }

  /// Flushes pending call synchronization strictly for the currently signed-in
  /// employee's active device registration.
  Future<CallingSyncResult?> flushPendingSync() async {
    final registration = _activeRegistration;
    final employeeId = _currentEmployeeId;
    if (registration == null ||
        employeeId == null ||
        registration.employeeId != employeeId) {
      return null;
    }

    final result = await _syncService.awaitInFlightAndFlush(
      registration.partitionKey,
    );
    _pendingEventCount = result.remainingCount;
    notifyListeners();
    return result;
  }

  /// Executed before logging out while signed in:
  /// 1. Flushes/finishes outstanding call synchronization for the current
  ///    `(employeeId, deviceId)` partition only.
  /// 2. Calls `DELETE /mobile/calling/devices/{id}` to release the registration.
  /// 3. Clears active registration locally while keeping any unsynced records
  ///    strictly partitioned (never leaked to another employee).
  Future<CallingLogoutHandoffResult> prepareLogoutHandoff({
    String? employeeIdOverride,
  }) async {
    final employeeId = (employeeIdOverride ?? _currentEmployeeId)?.trim();
    CallingDeviceRegistration? registration = _activeRegistration;

    if (registration == null && employeeId != null && employeeId.isNotEmpty) {
      registration = await _localStore.getDeviceRegistrationForEmployee(
        employeeId,
      );
    }
    if (registration == null && employeeId != null && employeeId.isNotEmpty) {
      final active = await _localStore.getActiveDeviceRegistration();
      if (active != null && active.employeeId == employeeId) {
        registration = active;
      }
    }

    if (registration == null ||
        (employeeId != null &&
            employeeId.isNotEmpty &&
            registration.employeeId != employeeId)) {
      return const CallingLogoutHandoffResult();
    }

    _isBusy = true;
    _stage = CallingOnboardingStage.syncingAndReleasing;
    _errorMessage = null;
    notifyListeners();

    var flushedCount = 0;
    try {
      final syncResult = await _syncService.awaitInFlightAndFlush(
        registration.partitionKey,
      );
      flushedCount = syncResult.uploadedCount;
      _pendingEventCount = syncResult.remainingCount;
    } catch (error) {
      _isBusy = false;
      _stage = CallingOnboardingStage.error;
      _errorMessage = 'Failed to flush pending call synchronization: $error';
      notifyListeners();
      return CallingLogoutHandoffResult(
        releasedDeviceId: registration.deviceId,
        flushedEventsCount: 0,
        flushSucceeded: false,
        releaseSucceeded: false,
        errorMessage: _errorMessage,
      );
    }

    try {
      await _repository.releaseDevice(deviceId: registration.deviceId);
      await _localStore.clearDeviceRegistration(
        employeeId: registration.employeeId,
        deviceId: registration.deviceId,
      );
      final releasedId = registration.deviceId;
      _activeRegistration = null;
      _ownershipConflict = null;
      _pendingEventCount = 0;
      _stage = CallingOnboardingStage.uninitialized;
      _isBusy = false;
      notifyListeners();
      return CallingLogoutHandoffResult(
        releasedDeviceId: releasedId,
        flushedEventsCount: flushedCount,
        flushSucceeded: true,
        releaseSucceeded: true,
      );
    } catch (error) {
      _isBusy = false;
      _stage = CallingOnboardingStage.error;
      _errorMessage = 'Failed to release calling device registration: $error';
      notifyListeners();
      return CallingLogoutHandoffResult(
        releasedDeviceId: registration.deviceId,
        flushedEventsCount: flushedCount,
        flushSucceeded: true,
        releaseSucceeded: false,
        errorMessage: _errorMessage,
      );
    }
  }

  /// Clears in-memory session-scoped calling state after forced logout without
  /// deleting or merging another employee's partitioned offline queue.
  void clearInMemorySession() {
    _currentEmployeeId = null;
    _activeRegistration = null;
    _ownershipConflict = null;
    _pendingEventCount = 0;
    _errorMessage = null;
    _stage = _noticeAcknowledged
        ? CallingOnboardingStage.uninitialized
        : CallingOnboardingStage.noticeRequired;
    notifyListeners();
  }
}

