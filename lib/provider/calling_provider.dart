import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/api/calling_retry_policy.dart';
import 'package:trueroot_attendance/data/local/calling_local_store.dart';
import 'package:trueroot_attendance/data/models/auto_dialer_models.dart';
import 'package:trueroot_attendance/data/models/calling_analytics_models.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/models/calling_workflow_models.dart';
import 'package:trueroot_attendance/data/repositories/calling_device_repository.dart';
import 'package:trueroot_attendance/services/calling_sync_service.dart';
import 'package:trueroot_attendance/services/native_call_capture_service.dart';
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

enum CallingTargetEntity {
  config,
  device,
  call,
  session,
  queueEntry,
  history,
  performance,
  lead,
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
    NativeCallCaptureGateway? captureGateway,
    CrmDialerOriginTracker? dialerOriginTracker,
    bool Function()? isAndroidPlatform,
  }) : _localStore = localStore ?? CallingLocalStore(),
       _repository = repository ?? CallingDeviceRepository(),
       _syncService =
           syncService ??
           CallingSyncService(localStore: localStore, repository: repository),
       _permissionService =
           permissionService ?? PermissionOnboardingService.instance,
       _captureGateway =
           captureGateway ??
           MethodChannelNativeCallCaptureGateway(
             isAndroidPlatform: isAndroidPlatform,
           ),
       _dialerOriginTracker = dialerOriginTracker ?? CrmDialerOriginTracker(),
       _isAndroidPlatform = isAndroidPlatform ?? (() => Platform.isAndroid);

  final CallingLocalStore _localStore;
  final CallingDeviceRepository _repository;
  final CallingSyncService _syncService;
  final PermissionOnboardingService _permissionService;
  final NativeCallCaptureGateway _captureGateway;
  final CrmDialerOriginTracker _dialerOriginTracker;
  final bool Function() _isAndroidPlatform;

  StreamSubscription<NativeCallEvent>? _nativeEventsSubscription;
  bool _isMonitoringNativeCalls = false;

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
  CallingMasterConfig _masterConfig = const CallingMasterConfig();
  List<PendingPostCallItem> _pendingPostCallItems = const [];
  List<CallingSyncEvent> _callHistory = const [];

  List<CallingMasterStatusOption> _autoDialerStatuses = const [];
  CallingEligibleLeadsPage? _eligibleLeadsPage;
  CallingAutoDialerSession? _activeDialerSession;
  CallingDialerOffer? _activeDialerOffer;
  bool _autoDialerNeedsProgressReconciliation = false;

  CallingPermissions _sessionPermissions = CallingPermissions.allDenied;
  CallingHistoryFilter _historyFilter = const CallingHistoryFilter();
  List<RemoteCallHistoryItem> _remoteCallHistory = const [];
  int _remoteHistoryTotal = 0;
  bool _remoteHistoryHasMore = false;
  bool _isLoadingHistory = false;
  String? _historyErrorMessage;

  CallingPerformanceFilter _performanceFilter = const CallingPerformanceFilter();
  CallingPerformanceMetrics? _performanceMetrics;
  bool _isLoadingPerformance = false;
  String? _performanceErrorMessage;

  List<String> _lastValidationErrors = const [];
  int? _lastErrorStatusCode;
  bool _isHaltedByForbidden = false;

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
  CallingMasterConfig get masterConfig => _masterConfig;
  bool get postCallUpdateMandatory => _masterConfig.postCallUpdateMandatory;
  List<PendingPostCallItem> get pendingPostCallItems =>
      List.unmodifiable(_pendingPostCallItems);
  PendingPostCallItem? get nextPendingPostCallItem =>
      _pendingPostCallItems.isEmpty ? null : _pendingPostCallItems.first;
  bool get needsPostCallWorkflow => _pendingPostCallItems.isNotEmpty;
  bool get hasMandatoryPendingUpdates =>
      _masterConfig.postCallUpdateMandatory && _pendingPostCallItems.isNotEmpty;
  List<CallingSyncEvent> get callHistory => List.unmodifiable(_callHistory);

  List<CallingMasterStatusOption> get autoDialerStatuses =>
      List.unmodifiable(_autoDialerStatuses);
  CallingEligibleLeadsPage? get eligibleLeadsPage => _eligibleLeadsPage;
  CallingAutoDialerSession? get activeDialerSession => _activeDialerSession;
  CallingDialerOffer? get activeDialerOffer => _activeDialerOffer;
  CallingSessionProgress? get activeDialerProgress =>
      _activeDialerSession?.progress;
  bool get autoDialerNeedsProgressReconciliation =>
      _autoDialerNeedsProgressReconciliation;

  CallingPermissions get permissions =>
      _sessionPermissions.merge(_masterConfig.permissions);
  bool get canSyncCalls => permissions.canSyncCalls;
  bool get canViewCallHistory => permissions.canViewCallHistory;
  bool get canViewCallPerformance => permissions.canViewCallPerformance;
  bool get canPlayRecording => permissions.canPlayRecording;
  bool get canDownloadRecording => permissions.canDownloadRecording;
  bool get canDeleteRecording => permissions.canDeleteRecording;
  bool get canCreateLead => permissions.canCreateLead;

  CallingHistoryFilter get historyFilter => _historyFilter;
  List<RemoteCallHistoryItem> get remoteCallHistory =>
      List.unmodifiable(_remoteCallHistory);
  int get remoteHistoryTotal => _remoteHistoryTotal;
  bool get remoteHistoryHasMore => _remoteHistoryHasMore;
  bool get isLoadingHistory => _isLoadingHistory;
  String? get historyErrorMessage => _historyErrorMessage;

  CallingPerformanceFilter get performanceFilter => _performanceFilter;
  CallingPerformanceMetrics? get performanceMetrics => _performanceMetrics;
  bool get isLoadingPerformance => _isLoadingPerformance;
  String? get performanceErrorMessage => _performanceErrorMessage;

  List<String> get lastValidationErrors =>
      List.unmodifiable(_lastValidationErrors);
  int? get lastErrorStatusCode => _lastErrorStatusCode;
  bool get isHaltedByForbidden => _isHaltedByForbidden;
  CallingSyncRetryState get currentSyncRetryState {
    final partition = currentPartition;
    if (partition == null) return const CallingSyncRetryState();
    return _syncService.retryStateFor(partition);
  }

  bool get isAndroid => _isAndroidPlatform();
  bool get needsMandatoryNotice => !_noticeAcknowledged;
  bool get needsOwnershipHandoff => _ownershipConflict != null;
  bool get isRegisteredForCurrentEmployee =>
      _activeRegistration != null &&
      _currentEmployeeId != null &&
      _activeRegistration!.employeeId == _currentEmployeeId;

  CallingPartitionKey? get currentPartition =>
      isRegisteredForCurrentEmployee ? _activeRegistration!.partitionKey : null;

  /// Loads persisted installation state and employee-partitioned calling
  /// registration for [employeeId].
  Future<void> initializeForEmployee(
    String? employeeId, {
    bool autoRegisterIfReady = true,
  }) async {
    final trimmedEmployee = employeeId?.trim();
    _currentEmployeeId = (trimmedEmployee == null || trimmedEmployee.isEmpty)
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
      _pendingPostCallItems = const [];
      _callHistory = const [];
      _masterConfig = const CallingMasterConfig();
      _autoDialerStatuses = const [];
      _eligibleLeadsPage = null;
      _activeDialerSession = null;
      _activeDialerOffer = null;
      _autoDialerNeedsProgressReconciliation = false;
      _sessionPermissions = CallingPermissions.allDenied;
      _remoteCallHistory = const [];
      _remoteHistoryTotal = 0;
      _remoteHistoryHasMore = false;
      _historyErrorMessage = null;
      _performanceMetrics = null;
      _performanceErrorMessage = null;
      _stage = _noticeAcknowledged
          ? CallingOnboardingStage.uninitialized
          : CallingOnboardingStage.noticeRequired;
      notifyListeners();
      return;
    }

    final cachedConfig = await _localStore.getCallingConfig(_currentEmployeeId!);
    if (cachedConfig != null) {
      _masterConfig = cachedConfig;
    }
    _activeDialerSession = await _localStore.getAutoDialerSession(
      _currentEmployeeId!,
    );
    _activeDialerOffer = await _localStore.getAutoDialerOffer(
      _currentEmployeeId!,
    );

    // Strict partitioning: never adopt a registration owned by another employee.
    final employeeRegistration = await _localStore
        .getDeviceRegistrationForEmployee(_currentEmployeeId!);
    _activeRegistration = employeeRegistration;

    if (_activeRegistration != null) {
      _pendingEventCount = await _syncService.pendingCount(
        _activeRegistration!.partitionKey,
      );
      _callHistory = await _localStore.getAllPartitionRecords(
        _activeRegistration!.partitionKey,
      );
      _phonePermissionStatus = await _permissionService
          .checkPhoneAndCallLogPermission();
      _stage = CallingOnboardingStage.registered;
      notifyListeners();
      unawaited(startNativeCallCapture());
      await refreshCallingConfigAndPending();
      return;
    }

    _callHistory = const [];
    _pendingEventCount = 0;
    if (!_noticeAcknowledged || _installationId == null) {
      _stage = CallingOnboardingStage.noticeRequired;
      notifyListeners();
      await refreshCallingConfigAndPending();
      return;
    }

    _phonePermissionStatus = await _permissionService
        .checkPhoneAndCallLogPermission();
    if (_isAndroidPlatform() && !(_phonePermissionStatus?.isGranted ?? false)) {
      _stage = CallingOnboardingStage.permissionRequired;
      notifyListeners();
      await refreshCallingConfigAndPending();
      return;
    }

    if (autoRegisterIfReady) {
      await registerDevice();
    } else {
      _stage = CallingOnboardingStage.uninitialized;
      notifyListeners();
    }
    await refreshCallingConfigAndPending();
  }

  /// Fetches Calling Master configuration via `GET /mobile/calling/config`
  /// (at login and app resume) and, when `postCallUpdateMandatory` is true,
  /// recovers pending post-call items via `GET /mobile/calling/pending`.
  Future<void> refreshCallingConfigAndPending() async {
    final employeeId = _currentEmployeeId;
    if (employeeId == null || employeeId.isEmpty) return;

    try {
      final fetched = await _repository.fetchConfig(retryOnTransient: false);
      _masterConfig = fetched;
      _isHaltedByForbidden = false;
      await _localStore.saveCallingConfig(employeeId, fetched);
      if (canSyncCalls && isRegisteredForCurrentEmployee) {
        unawaited(startNativeCallCapture());
      } else if (!canSyncCalls) {
        await stopNativeCallCapture();
      }
    } on ApiException catch (error) {
      if (error.isForbidden) {
        await handleApiError(
          error,
          targetEntity: CallingTargetEntity.config,
          fromConfigEndpoint: true,
        );
        return;
      }
    } catch (_) {}

    if (_masterConfig.postCallUpdateMandatory) {
      try {
        final pendingResponse = await _repository.fetchPendingCalls(
          retryOnTransient: false,
        );
        if (pendingResponse.statuses.isNotEmpty &&
            _masterConfig.statuses.isEmpty) {
          _masterConfig = CallingMasterConfig(
            postCallUpdateMandatory: _masterConfig.postCallUpdateMandatory,
            allowExplicitSkip: _masterConfig.allowExplicitSkip,
            statuses: pendingResponse.statuses,
            permissions: _masterConfig.permissions,
            fetchedAt: _masterConfig.fetchedAt,
          );
          await _localStore.saveCallingConfig(employeeId, _masterConfig);
        }
        _mergePendingItems(pendingResponse.items, replaceAll: true);
      } on ApiException catch (error) {
        if (error.isForbidden) {
          await handleApiError(
            error,
            targetEntity: CallingTargetEntity.call,
          );
          return;
        }
      } catch (_) {}
    }

    notifyListeners();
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
  Future<CallingDeviceRegistration?>
  completeNoticePermissionsAndRegister() async {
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
      unawaited(startNativeCallCapture());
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
      await handleApiError(error, targetEntity: CallingTargetEntity.device);
      if (error.isConflict) {
        _stage = CallingOnboardingStage.ownershipConflict;
      } else {
        _stage = CallingOnboardingStage.error;
      }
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
      await handleApiError(
        error,
        targetEntity: CallingTargetEntity.device,
        deviceId: targetDeviceId,
      );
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

  /// Guards new CRM dialer offers when `postCallUpdateMandatory` is active
  /// and pending post-call updates remain unresolved.
  CallingDialerOfferResult requestCrmDialerOffer({
    required String phoneNumber,
    DateTime? initiatedAt,
  }) {
    if (hasMandatoryPendingUpdates) {
      return CallingDialerOfferResult.blocked(
        pendingCount: _pendingPostCallItems.length,
        message:
            'Complete ${_pendingPostCallItems.length} pending post-call update(s) before requesting another dialer offer.',
      );
    }
    registerCrmManualCallAttempt(phoneNumber, initiatedAt: initiatedAt);
    return const CallingDialerOfferResult.allowed();
  }

  /// Notes a CRM-initiated outgoing dial attempt. Never creates a call record
  /// on its own; only tags an actual captured outgoing call as `CRM_MANUAL`.
  void registerCrmManualCallAttempt(
    String phoneNumber, {
    DateTime? initiatedAt,
  }) {
    if (hasMandatoryPendingUpdates) {
      return;
    }
    _dialerOriginTracker.registerCrmManualCallAttempt(
      phoneNumber: phoneNumber,
      initiatedAt: initiatedAt,
    );
  }

  /// Fetches active master statuses via `GET /mobile/calling/statuses`.
  Future<List<CallingMasterStatusOption>> fetchAutoDialerStatuses() async {
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final statuses = await _repository.fetchStatuses();
      _autoDialerStatuses = statuses;
      return statuses;
    } on ApiException catch (error) {
      await handleApiError(error, targetEntity: CallingTargetEntity.session);
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Previews eligible assigned leads for [statusId] via
  /// `GET /mobile/calling/eligible?statusId={id}&page={page}`.
  Future<CallingEligibleLeadsPage> previewEligibleLeads({
    required String statusId,
    int page = 1,
  }) async {
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final result = await _repository.fetchEligibleLeads(
        statusId: statusId,
        page: page,
      );
      _eligibleLeadsPage = result;
      return result;
    } on ApiException catch (error) {
      await handleApiError(
        error,
        targetEntity: CallingTargetEntity.queueEntry,
        statusId: statusId,
      );
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Starts an Auto-Dialer session via `POST /mobile/calling/sessions` with
  /// `{ "statusId": statusId }` and persists `sessionId` across app pauses/restarts.
  Future<CallingAutoDialerSession> startAutoDialerSession({
    required String statusId,
  }) async {
    final employeeId = _currentEmployeeId;
    if (employeeId == null || employeeId.isEmpty) {
      throw StateError(
        'Employee must be signed in to start an Auto-Dialer session.',
      );
    }

    _isBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final session = await _repository.startAutoDialerSession(
        statusId: statusId,
        employeeId: employeeId,
      );
      _activeDialerSession = session;
      _autoDialerNeedsProgressReconciliation = false;
      await _localStore.saveAutoDialerSession(session);
      return session;
    } on ApiException catch (error) {
      await handleApiError(
        error,
        targetEntity: CallingTargetEntity.session,
        statusId: statusId,
      );
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Fetches the next Auto-Dialer lead offer via
  /// `GET /mobile/calling/sessions/{id}/next` and retains the nullable
  /// `queueEntryId` locally until a call is synchronized or explicitly skipped.
  Future<CallingNextOfferResponse> fetchNextAutoDialerOffer() async {
    final employeeId = _currentEmployeeId;
    final session = _activeDialerSession;
    if (employeeId == null || employeeId.isEmpty || session == null) {
      throw StateError('An active Auto-Dialer session is required.');
    }
    if (hasMandatoryPendingUpdates) {
      throw StateError(
        'Complete pending post-call updates before requesting another Auto-Dialer offer.',
      );
    }

    _isBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final response = await _repository.fetchNextAutoDialerOffer(
        sessionId: session.sessionId,
        employeeId: employeeId,
      );

      final nextSession = session.copyWith(
        state: response.sessionState,
        progress: response.progress ?? session.progress,
      );
      _activeDialerSession = nextSession;
      await _localStore.saveAutoDialerSession(nextSession);

      if (response.leadIneligible ||
          (response.offer != null && !response.offer!.eligible)) {
        _activeDialerOffer = null;
        await _localStore.clearAutoDialerOffer(employeeId);
        await refreshAutoDialerQueue();
      } else if (response.offer != null) {
        _activeDialerOffer = response.offer;
        await _localStore.saveAutoDialerOffer(response.offer!);
      }

      return response;
    } on ApiException catch (error) {
      if (_isIneligibilityError(error)) {
        _activeDialerOffer = null;
        await _localStore.clearAutoDialerOffer(employeeId);
        await refreshAutoDialerQueue();
      }
      await handleApiError(
        error,
        targetEntity: CallingTargetEntity.session,
        sessionId: session.sessionId,
        statusId: session.statusId,
      );
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  /// Explicitly skips the retained Auto-Dialer offer, releasing its retained
  /// `queueEntryId`, and refreshes queue progress.
  Future<void> skipCurrentAutoDialerOffer() async {
    final employeeId = _currentEmployeeId;
    if (employeeId != null && employeeId.isNotEmpty) {
      await _localStore.clearAutoDialerOffer(employeeId);
    }
    _activeDialerOffer = null;
    notifyListeners();

    if (_activeDialerSession != null) {
      try {
        await refreshAutoDialerProgress();
      } catch (_) {}
    }
  }

  /// Refreshes the eligible queue and session progress when a lead loses
  /// eligibility.
  Future<void> refreshAutoDialerQueue() async {
    final session = _activeDialerSession;
    if (session == null) return;
    try {
      _eligibleLeadsPage = await _repository.fetchEligibleLeads(
        statusId: session.statusId,
        page: 1,
      );
    } catch (_) {}
    try {
      await refreshAutoDialerProgress();
    } catch (_) {}
    notifyListeners();
  }

  /// Calls `GET /mobile/calling/sessions/{id}/progress` and updates session
  /// state (`ACTIVE`/`PAUSED`/`COMPLETED`) and counts.
  Future<CallingSessionProgress?> refreshAutoDialerProgress() async {
    final session = _activeDialerSession;
    if (session == null) return null;
    final progress = await _repository.fetchSessionProgress(
      sessionId: session.sessionId,
    );
    final updatedSession = session.copyWith(
      state: progress.state,
      progress: progress,
    );
    _activeDialerSession = updatedSession;
    await _localStore.saveAutoDialerSession(updatedSession);
    _autoDialerNeedsProgressReconciliation = false;
    notifyListeners();
    return progress;
  }

  /// Reconciles session progress via `GET /mobile/calling/sessions/{id}/progress`
  /// (required after any timeout) before deciding whether to dial.
  Future<CallingAutoDialerDecision> reconcileSessionBeforeDial() async {
    final employeeId = _currentEmployeeId;
    final session = _activeDialerSession;
    if (employeeId == null || employeeId.isEmpty || session == null) {
      return const CallingAutoDialerDecision(
        shouldDial: false,
        sessionState: CallingSessionState.completed,
        reason: 'No active Auto-Dialer session.',
      );
    }

    final previousIneligibleCount = session.progress?.ineligibleCount ?? 0;
    final progress = await refreshAutoDialerProgress();
    if (progress == null) {
      return CallingAutoDialerDecision(
        shouldDial: false,
        sessionState: session.state,
        reason: 'Unable to fetch session progress.',
      );
    }

    var queueRefreshed = false;
    if (progress.ineligibleCount > previousIneligibleCount) {
      try {
        _eligibleLeadsPage = await _repository.fetchEligibleLeads(
          statusId: session.statusId,
          page: 1,
        );
        queueRefreshed = true;
      } catch (_) {}
    }

    if (progress.state == CallingSessionState.completed) {
      _activeDialerOffer = null;
      await _localStore.clearAutoDialerOffer(employeeId);
      notifyListeners();
      return CallingAutoDialerDecision(
        shouldDial: false,
        sessionState: CallingSessionState.completed,
        progress: progress,
        queueRefreshed: queueRefreshed,
        reason: 'Auto-Dialer session is completed.',
      );
    }

    if (progress.state == CallingSessionState.paused) {
      return CallingAutoDialerDecision(
        shouldDial: false,
        sessionState: CallingSessionState.paused,
        progress: progress,
        queueRefreshed: queueRefreshed,
        reason: 'Auto-Dialer session is paused.',
      );
    }

    if (hasMandatoryPendingUpdates) {
      return CallingAutoDialerDecision(
        shouldDial: false,
        sessionState: progress.state,
        progress: progress,
        queueRefreshed: queueRefreshed,
        reason: 'Complete pending post-call updates before dialing.',
      );
    }

    if (_activeDialerOffer != null &&
        _activeDialerOffer!.eligible &&
        progress.offeredCount > 0) {
      return CallingAutoDialerDecision(
        shouldDial: true,
        sessionState: progress.state,
        progress: progress,
        offer: _activeDialerOffer,
        queueRefreshed: queueRefreshed,
      );
    }

    if (progress.waitingCount > 0) {
      final next = await fetchNextAutoDialerOffer();
      return CallingAutoDialerDecision(
        shouldDial: next.offer != null && next.offer!.eligible,
        sessionState: next.sessionState,
        progress: next.progress ?? progress,
        offer: next.offer,
        queueRefreshed: queueRefreshed || next.leadIneligible,
        reason: next.message,
      );
    }

    return CallingAutoDialerDecision(
      shouldDial: false,
      sessionState: progress.state,
      progress: progress,
      queueRefreshed: queueRefreshed,
      reason: 'No waiting or offered leads remaining in queue.',
    );
  }

  static bool _isIneligibilityError(ApiException error) {
    final body = error.body;
    if (body is Map) {
      final code = (body['code'] ?? body['errorCode'] ?? '')
          .toString()
          .toUpperCase();
      if (code.contains('INELIGIBLE') || code.contains('ELIGIBILITY')) {
        return true;
      }
    }
    final msg = error.message.toLowerCase();
    return msg.contains('ineligible') || msg.contains('eligibility');
  }

  /// Updates calling/lead RBAC permissions parsed from the authenticated session
  /// or an explicit [CallingPermissions] object.
  void updateSessionPermissions({
    Map<String, dynamic>? user,
    Object? rawSession,
    CallingPermissions? explicitPermissions,
  }) {
    final parsed =
        explicitPermissions ??
        CallingPermissions.fromPayload({
          if (rawSession is Map) ...Map<String, dynamic>.from(rawSession),
          'user': ?user,
        });
    _sessionPermissions = parsed;
    if (canSyncCalls && isRegisteredForCurrentEmployee) {
      unawaited(startNativeCallCapture());
    } else if (!canSyncCalls) {
      unawaited(stopNativeCallCapture());
    }
    notifyListeners();
  }

  /// Fetches server call history via `GET /calling/history` when permitted by
  /// `calling_history` page permission. All date-only filters are sent in IST.
  Future<CallingHistoryResponse?> fetchServerCallHistory({
    CallingHistoryFilter? filter,
    bool append = false,
  }) async {
    if (!canViewCallHistory) {
      _historyErrorMessage = 'Missing calling_history page permission.';
      _remoteCallHistory = const [];
      _remoteHistoryTotal = 0;
      _remoteHistoryHasMore = false;
      notifyListeners();
      return null;
    }

    final nextFilter = filter ?? _historyFilter;
    _historyFilter = nextFilter;
    _isLoadingHistory = true;
    _historyErrorMessage = null;
    notifyListeners();

    try {
      final response = await _repository.fetchCallHistory(filter: nextFilter);
      if (append && nextFilter.page > 1) {
        _remoteCallHistory = [..._remoteCallHistory, ...response.items];
      } else {
        _remoteCallHistory = response.items;
      }
      _remoteHistoryTotal = response.total;
      _remoteHistoryHasMore = response.hasMore;
      return response;
    } on ApiException catch (error) {
      await handleApiError(error, targetEntity: CallingTargetEntity.history);
      return null;
    } catch (error) {
      _historyErrorMessage = 'Failed to load call history: $error';
      return null;
    } finally {
      _isLoadingHistory = false;
      notifyListeners();
    }
  }

  /// Fetches hierarchy-scoped metrics via `GET /calling/performance` when
  /// permitted by `calling_performance` page permission. Date-only filters are
  /// formatted strictly in IST (`+05:30`).
  Future<CallingPerformanceMetrics?> fetchCallingPerformance({
    CallingPerformanceFilter? filter,
  }) async {
    if (!canViewCallPerformance) {
      _performanceErrorMessage = 'Missing calling_performance page permission.';
      _performanceMetrics = null;
      notifyListeners();
      return null;
    }

    final nextFilter = filter ?? _performanceFilter;
    _performanceFilter = nextFilter;
    _isLoadingPerformance = true;
    _performanceErrorMessage = null;
    notifyListeners();

    try {
      final metrics = await _repository.fetchCallingPerformance(
        filter: nextFilter,
      );
      _performanceMetrics = metrics;
      return metrics;
    } on ApiException catch (error) {
      await handleApiError(error, targetEntity: CallingTargetEntity.performance);
      return null;
    } catch (error) {
      _performanceErrorMessage = 'Failed to load calling performance: $error';
      return null;
    } finally {
      _isLoadingPerformance = false;
      notifyListeners();
    }
  }

  /// Resolves playback URL for a recorded call when `canPlayRecording` is true.
  String? getPlayableRecordingUrl(RemoteCallHistoryItem item) {
    if (!canPlayRecording || !item.hasRecording) return null;
    return item.recordingUrl;
  }

  /// Resolves download URL for a recorded call when `canDownloadRecording` is true.
  String? getDownloadableRecordingUrl(RemoteCallHistoryItem item) {
    if (!canDownloadRecording || !item.hasRecording) return null;
    return item.recordingUrl;
  }

  /// Deletes a call recording on the backend when `canDeleteRecording` is true.
  Future<bool> deleteCallRecording({required String callId}) async {
    if (!canDeleteRecording) {
      _historyErrorMessage = 'Missing permission to delete call recordings.';
      notifyListeners();
      return false;
    }
    try {
      await _repository.deleteCallRecording(callId: callId);
      _remoteCallHistory = _remoteCallHistory
          .map(
            (item) => item.callId == callId
                ? item.copyWith(
                    clearRecordingUrl: true,
                    recordingAvailable: false,
                    recordingState: CallRecordingState.none,
                  )
                : item,
          )
          .toList(growable: false);
      notifyListeners();
      return true;
    } on ApiException catch (error) {
      await handleApiError(
        error,
        targetEntity: CallingTargetEntity.call,
        callId: callId,
      );
      return false;
    }
  }

  /// Explicit lead creation from an unknown contact in history, gated behind
  /// the `leads` create permission (`canCreateLead`).
  Future<Map<String, dynamic>?> createLeadFromUnknownCall({
    required String phone,
    required String name,
    String? callId,
    String? notes,
  }) async {
    if (!canCreateLead) {
      _historyErrorMessage = 'Missing leads create permission.';
      notifyListeners();
      return null;
    }

    try {
      final created = await _repository.createLeadFromUnknownCall(
        phone: phone,
        name: name,
        callId: callId,
        notes: notes,
      );
      final data = created['data'] is Map
          ? Map<String, dynamic>.from(created['data'] as Map)
          : created;
      final createdLeadId =
          (data['id'] ?? data['leadId'] ?? created['id'])?.toString();
      if (callId != null &&
          createdLeadId != null &&
          createdLeadId.trim().isNotEmpty) {
        _remoteCallHistory = _remoteCallHistory
            .map(
              (item) => item.callId == callId
                  ? item.copyWith(leadId: createdLeadId, leadName: name.trim())
                  : item,
            )
            .toList(growable: false);
      }
      notifyListeners();
      return created;
    } on ApiException catch (error) {
      await handleApiError(
        error,
        targetEntity: CallingTargetEntity.lead,
        callId: callId,
      );
      return null;
    }
  }

  /// Starts listening to native Android call-state and call-log changes when
  /// registered, `calling_sync` create permission is granted, and phone permissions exist.
  Future<void> startNativeCallCapture() async {
    if (!canSyncCalls) return;
    if (!isRegisteredForCurrentEmployee || _isMonitoringNativeCalls) return;
    if (_isAndroidPlatform() && !(_phonePermissionStatus?.isGranted ?? false)) {
      return;
    }

    try {
      await _captureGateway.startMonitoring();
      _nativeEventsSubscription ??= _captureGateway.events.listen((event) {
        if (event.type == 'CALL_LOG_CHANGED' ||
            (event.type == 'CALL_STATE_CHANGED' &&
                event.connectionState == 'IDLE')) {
          unawaited(captureCallLogsAndSync());
        }
      });
      _isMonitoringNativeCalls = true;
    } catch (_) {
      // Ignore if native monitoring is unavailable on current platform/permissions.
    }
  }

  Future<void> stopNativeCallCapture() async {
    await _nativeEventsSubscription?.cancel();
    _nativeEventsSubscription = null;
    if (_isMonitoringNativeCalls) {
      _isMonitoringNativeCalls = false;
      try {
        await _captureGateway.stopMonitoring();
      } catch (_) {}
    }
  }

  /// Queries native Android call logs since the device `registeredAt` cutoff,
  /// persists new/changed records locally with `(externalId, revision)`, and
  /// runs batch sync via `POST /mobile/calling/devices/{id}/calls` using
  /// exponential backoff retries on network/5xx failures.
  Future<CallingSyncResult?> captureCallLogsAndSync({
    CallingRetryPolicy? retryPolicy,
    bool useBackoff = true,
  }) async {
    if (!canSyncCalls) {
      _errorMessage = 'Missing calling_sync create permission.';
      notifyListeners();
      return null;
    }
    final registration = _activeRegistration;
    final employeeId = _currentEmployeeId;
    if (registration == null ||
        employeeId == null ||
        registration.employeeId != employeeId) {
      return null;
    }

    final captured = await _captureGateway.fetchCallLogsSince(
      registration.registeredAt,
    );
    await ingestCapturedCalls(captured, syncNow: false);
    if (!useBackoff) {
      return flushPendingSync();
    }
    return flushPendingSyncWithBackoff(retryPolicy: retryPolicy);
  }

  /// Persists [calls] strictly after `registration.registeredAt` with stable
  /// `externalId` and monotonically increasing `revision`, then optionally syncs.
  Future<CallingSyncResult?> ingestCapturedCalls(
    List<NativeCapturedCall> calls, {
    bool syncNow = true,
  }) async {
    if (permissions.hasExplicitSource && !canSyncCalls) {
      _errorMessage = 'Missing calling_sync create permission.';
      notifyListeners();
      return null;
    }
    final registration = _activeRegistration;
    final employeeId = _currentEmployeeId;
    if (registration == null ||
        employeeId == null ||
        registration.employeeId != employeeId) {
      return null;
    }

    for (final call in calls) {
      if (!call.startedAt.toUtc().isAfter(registration.registeredAt.toUtc())) {
        continue;
      }

      CallOrigin origin = CallOrigin.unknown;
      String? queueEntryId;

      final offer = _activeDialerOffer;
      if (_matchesAutoDialerOffer(
        offer: offer,
        employeeId: employeeId,
        call: call,
      )) {
        origin = CallOrigin.autoDialer;
        queueEntryId = offer!.queueEntryId;
      } else {
        origin = _dialerOriginTracker.consumeOriginForCapturedCall(
          direction: call.direction,
          phoneNumber: call.phoneNumber,
          startedAt: call.startedAt,
        );
      }

      final recordingState = call.recordingSupported
          ? ((call.durationSeconds ?? 0) > 0 ||
                    call.connectionState == 'CONNECTED'
                ? CallRecordingState.pendingUpload
                : CallRecordingState.none)
          : CallRecordingState.unsupported;

      final persisted = await _syncService.captureAndPersistCall(
        registration: registration,
        nativeCallId: call.nativeCallId,
        direction: call.direction,
        startedAt: call.startedAt,
        phoneNumber: call.phoneNumber,
        simSlot: call.simSlot,
        connectionState: call.connectionState,
        timeZoneOffsetMinutes: call.timeZoneOffsetMinutes,
        durationSeconds: call.durationSeconds,
        origin: origin,
        queueEntryId: queueEntryId,
        recordingState: recordingState,
      );

      if (persisted != null &&
          origin == CallOrigin.autoDialer &&
          offer != null &&
          offer.linkedExternalId == null) {
        final linked = offer.copyWith(linkedExternalId: persisted.externalId);
        _activeDialerOffer = linked;
        await _localStore.saveAutoDialerOffer(linked);
      }
    }

    _pendingEventCount = await _syncService.pendingCount(
      registration.partitionKey,
    );
    _callHistory = await _localStore.getAllPartitionRecords(
      registration.partitionKey,
    );
    notifyListeners();

    if (!syncNow) {
      return null;
    }
    return flushPendingSync();
  }

  /// Updates metadata on an existing local call record, increments `revision`,
  /// persists locally BEFORE syncing, and triggers batch sync.
  Future<CallingSyncResult?> updateCallMetadataAndSync({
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
    bool syncNow = true,
  }) async {
    final registration = _activeRegistration;
    final employeeId = _currentEmployeeId;
    if (registration == null ||
        employeeId == null ||
        registration.employeeId != employeeId) {
      throw StateError('No active calling registration for current employee.');
    }

    await _syncService.updateMetadataAndMarkDirty(
      partition: registration.partitionKey,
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
    _pendingEventCount = await _syncService.pendingCount(
      registration.partitionKey,
    );
    _callHistory = await _localStore.getAllPartitionRecords(
      registration.partitionKey,
    );
    notifyListeners();

    if (!syncNow) return null;
    return flushPendingSync();
  }

  bool _matchesAutoDialerOffer({
    required CallingDialerOffer? offer,
    required String employeeId,
    required NativeCapturedCall call,
  }) {
    if (offer == null || !offer.eligible) return false;
    if (offer.employeeId != employeeId) return false;
    if (call.direction != CallDirection.outgoing) return false;
    if (!CrmDialerOriginTracker.numbersMatch(
      offer.phoneNumber,
      call.phoneNumber,
    )) {
      return false;
    }
    final diff = call.startedAt.toUtc().difference(offer.issuedAt.toUtc());
    return diff >= const Duration(seconds: -5) &&
        diff <= const Duration(minutes: 5);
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
  Future<CallingSyncResult?> flushPendingSync() =>
      _executeFlushInternal(useBackoff: false);

  /// Flushes pending call synchronization using exponential backoff retries on
  /// network/5xx failures while strictly preserving original event identity
  /// (`externalId`, `revision`, and `queueEntryId`).
  Future<CallingSyncResult?> flushPendingSyncWithBackoff({
    CallingRetryPolicy? retryPolicy,
  }) => _executeFlushInternal(useBackoff: true, retryPolicy: retryPolicy);

  Future<CallingSyncResult?> _executeFlushInternal({
    required bool useBackoff,
    CallingRetryPolicy? retryPolicy,
  }) async {
    if (permissions.hasExplicitSource && !canSyncCalls) {
      _errorMessage = 'Missing calling_sync create permission.';
      notifyListeners();
      return null;
    }
    final registration = _activeRegistration;
    final employeeId = _currentEmployeeId;
    if (registration == null ||
        employeeId == null ||
        registration.employeeId != employeeId) {
      return null;
    }

    try {
      final result = useBackoff
          ? await _syncService.flushWithBackoff(
              registration.partitionKey,
              registeredAtCutoff: registration.registeredAt,
              retryPolicy: retryPolicy,
            )
          : await _syncService.awaitInFlightAndFlush(
              registration.partitionKey,
              registeredAtCutoff: registration.registeredAt,
            );
      _pendingEventCount = result.remainingCount;
      _callHistory = await _localStore.getAllPartitionRecords(
        registration.partitionKey,
      );

      final offer = _activeDialerOffer;
      if (offer != null && offer.linkedExternalId != null) {
        final linkedRecord = _callHistory
            .where((e) => e.externalId == offer.linkedExternalId)
            .firstOrNull;
        if (linkedRecord != null && !linkedRecord.needsSync) {
          _activeDialerOffer = null;
          await _localStore.clearAutoDialerOffer(employeeId);
        }
      }

      await _handleSyncedMatchWorkflow(registration.partitionKey, result);
      notifyListeners();
      return result;
    } on ApiException catch (error) {
      await handleApiError(
        error,
        targetEntity: CallingTargetEntity.device,
        deviceId: registration.deviceId,
      );
      rethrow;
    }
  }

  Future<void> _handleSyncedMatchWorkflow(
    CallingPartitionKey partition,
    CallingSyncResult result,
  ) async {
    if (result.syncedRecords.isEmpty) return;
    final byExternalId = <String, CallingSyncEvent>{
      for (final item in _callHistory) item.externalId: item,
    };

    final newPending = <PendingPostCallItem>[];
    for (final record in result.syncedRecords) {
      final localEvent = byExternalId[record.externalId];
      if (localEvent == null || record.id.trim().isEmpty) continue;

      final stateUpper = localEvent.connectionState.trim().toUpperCase();
      final isDisconnected =
          stateUpper != 'RINGING' && stateUpper != 'OFFHOOK';
      if (!isDisconnected) continue;

      if (record.matchStatus == CallMatchStatus.ambiguous) {
        List<CallingLeadCandidate> candidates = record.candidates;
        CallingLeadCandidate? resolvedLead = record.matchedLead;
        var resolvedStatus = CallMatchStatus.ambiguous;

        try {
          final matchResponse = await _repository.fetchMatchCandidates(
            callId: record.id,
          );
          candidates = matchResponse.candidates;
          resolvedLead = matchResponse.matchedLead;
          resolvedStatus = matchResponse.matchStatus;
        } catch (_) {}

        if (resolvedStatus == CallMatchStatus.matched && resolvedLead != null) {
          await _localStore.updateCallWorkflowState(
            partition,
            externalId: localEvent.externalId,
            serverCallId: record.id,
            matchStatus: CallMatchStatus.matched,
            matchedLead: resolvedLead,
            postCallUpdateState: PostCallUpdateState.pending,
          );
          newPending.add(
            PendingPostCallItem(
              callId: record.id,
              externalId: localEvent.externalId,
              phoneNumber: localEvent.phoneNumber,
              direction: localEvent.direction,
              connectionState: localEvent.connectionState,
              startedAt: localEvent.startedAt,
              durationSeconds: localEvent.durationSeconds,
              matchStatus: CallMatchStatus.matched,
              matchedLead: resolvedLead,
              openFollowUps: resolvedLead.openFollowUps,
            ),
          );
        } else {
          newPending.add(
            PendingPostCallItem(
              callId: record.id,
              externalId: localEvent.externalId,
              phoneNumber: localEvent.phoneNumber,
              direction: localEvent.direction,
              connectionState: localEvent.connectionState,
              startedAt: localEvent.startedAt,
              durationSeconds: localEvent.durationSeconds,
              matchStatus: CallMatchStatus.ambiguous,
              candidates: candidates,
            ),
          );
        }
      } else if (record.matchStatus == CallMatchStatus.matched &&
          record.matchedLead != null &&
          localEvent.postCallUpdateState != PostCallUpdateState.updated &&
          localEvent.postCallUpdateState != PostCallUpdateState.skipped &&
          record.postCallUpdateRequired) {
        newPending.add(
          PendingPostCallItem(
            callId: record.id,
            externalId: localEvent.externalId,
            phoneNumber: localEvent.phoneNumber,
            direction: localEvent.direction,
            connectionState: localEvent.connectionState,
            startedAt: localEvent.startedAt,
            durationSeconds: localEvent.durationSeconds,
            matchStatus: CallMatchStatus.matched,
            matchedLead: record.matchedLead,
            openFollowUps: record.openFollowUps.isNotEmpty
                ? record.openFollowUps
                : record.matchedLead!.openFollowUps,
          ),
        );
      }
    }

    if (newPending.isNotEmpty) {
      _mergePendingItems(newPending, replaceAll: false);
      _callHistory = await _localStore.getAllPartitionRecords(partition);
    }
  }

  void _mergePendingItems(
    List<PendingPostCallItem> incoming, {
    required bool replaceAll,
  }) {
    if (replaceAll) {
      _pendingPostCallItems = List<PendingPostCallItem>.from(incoming);
      return;
    }
    final byCallId = <String, PendingPostCallItem>{
      for (final item in _pendingPostCallItems) item.callId: item,
    };
    for (final item in incoming) {
      byCallId[item.callId] = item;
    }
    _pendingPostCallItems = byCallId.values.toList(growable: false);
  }

  Future<CallingMatchResponse> fetchMatchCandidatesForCall(String callId) async {
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final response = await _repository.fetchMatchCandidates(callId: callId);
      final updated = <PendingPostCallItem>[];
      for (final item in _pendingPostCallItems) {
        if (item.callId == callId) {
          updated.add(
            item.copyWith(
              matchStatus: response.matchStatus,
              matchedLead: response.matchedLead,
              candidates: response.candidates,
            ),
          );
        } else {
          updated.add(item);
        }
      }
      _pendingPostCallItems = updated;
      return response;
    } on ApiException catch (error) {
      await handleApiError(
        error,
        targetEntity: CallingTargetEntity.call,
        callId: callId,
      );
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<CallingMatchResponse> selectLeadForAmbiguousCall({
    required String callId,
    required String leadId,
  }) async {
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final response = await _repository.confirmLeadMatch(
        callId: callId,
        leadId: leadId,
      );

      final updated = <PendingPostCallItem>[];
      CallingLeadCandidate? resolvedLead = response.matchedLead;
      for (final item in _pendingPostCallItems) {
        if (item.callId != callId) {
          updated.add(item);
          continue;
        }
        if (resolvedLead == null) {
          for (final candidate in item.candidates) {
            if (candidate.leadId == leadId) {
              resolvedLead = candidate;
              break;
            }
          }
        }
        resolvedLead ??= CallingLeadCandidate(
          leadId: leadId,
          name: 'CRM Lead',
        );
        updated.add(
          item.copyWith(
            matchStatus: CallMatchStatus.matched,
            matchedLead: resolvedLead,
            openFollowUps: resolvedLead.openFollowUps,
          ),
        );
      }
      _pendingPostCallItems = updated;

      final partition = currentPartition;
      if (partition != null && resolvedLead != null) {
        await _localStore.updateCallWorkflowState(
          partition,
          serverCallId: callId,
          matchStatus: CallMatchStatus.matched,
          matchedLead: resolvedLead,
          postCallUpdateState: PostCallUpdateState.pending,
        );
        _callHistory = await _localStore.getAllPartitionRecords(partition);
      }

      return response;
    } on ApiException catch (error) {
      await handleApiError(
        error,
        targetEntity: CallingTargetEntity.call,
        callId: callId,
      );
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> submitPostCallUpdate({
    required String callId,
    required PostCallUpdateRequest request,
  }) async {
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      await _repository.submitPostCallUpdate(
        callId: callId,
        request: request,
      );
      _pendingPostCallItems = _pendingPostCallItems
          .where((item) => item.callId != callId)
          .toList(growable: false);

      final partition = currentPartition;
      if (partition != null) {
        await _localStore.updateCallWorkflowState(
          partition,
          serverCallId: callId,
          postCallUpdateState: request.skipped
              ? PostCallUpdateState.skipped
              : PostCallUpdateState.updated,
        );
        _callHistory = await _localStore.getAllPartitionRecords(partition);
      }
    } on ApiException catch (error) {
      await handleApiError(
        error,
        targetEntity: CallingTargetEntity.call,
        callId: callId,
      );
      rethrow;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  bool dismissOptionalPendingItem(String callId) {
    if (_masterConfig.postCallUpdateMandatory) {
      return false;
    }
    _pendingPostCallItems = _pendingPostCallItems
        .where((item) => item.callId != callId)
        .toList(growable: false);
    notifyListeners();
    return true;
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
    await stopNativeCallCapture();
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
        registeredAtCutoff: registration.registeredAt,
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

  /// Standardized HTTP error reconciliation across all Trueroot calling APIs:
  /// - 400: surfaces validation errors without retrying invalid payloads
  /// - 401: logged/handled after ApiClient token refresh failure
  /// - 403: immediately halts operation and refreshes permissions & device state
  /// - 404: refreshes the targeted entity (device, call, session, or queueEntry)
  /// - 409: re-reads server state (`progress`, device registration, call) and
  ///   reconciles local state before continuing
  /// - Network/5xx: records retry/backoff state and marks progress recovery.
  Future<void> handleApiError(
    ApiException error, {
    required CallingTargetEntity targetEntity,
    String? deviceId,
    String? callId,
    String? sessionId,
    String? statusId,
    bool fromConfigEndpoint = false,
  }) async {
    _lastErrorStatusCode = error.statusCode;
    _errorMessage = error.message;
    if (targetEntity == CallingTargetEntity.history) {
      _historyErrorMessage = error.message;
    } else if (targetEntity == CallingTargetEntity.performance) {
      _performanceErrorMessage = error.message;
    }

    if (error.isBadRequest) {
      _lastValidationErrors = error.validationErrors;
      notifyListeners();
      return;
    }

    if (error.isUnauthorized) {
      await stopNativeCallCapture();
      notifyListeners();
      return;
    }

    if (error.isForbidden) {
      await _reconcileForbidden(
        targetEntity: targetEntity,
        deviceId: deviceId,
        fromConfigEndpoint: fromConfigEndpoint,
      );
      return;
    }

    if (error.isNotFound) {
      await _reconcileNotFoundEntity(
        targetEntity: targetEntity,
        deviceId: deviceId,
        callId: callId,
        sessionId: sessionId ?? _activeDialerSession?.sessionId,
        statusId: statusId ?? _activeDialerSession?.statusId,
      );
      return;
    }

    if (error.isConflict) {
      await _reconcileConflictEntity(
        targetEntity: targetEntity,
        deviceId: deviceId,
        callId: callId,
        sessionId: sessionId ?? _activeDialerSession?.sessionId,
        statusId: statusId ?? _activeDialerSession?.statusId,
      );
      return;
    }

    if (error.isRetryableNetworkOrServer && _activeDialerSession != null) {
      _autoDialerNeedsProgressReconciliation = true;
    }
    notifyListeners();
  }

  Future<void> _reconcileForbidden({
    required CallingTargetEntity targetEntity,
    String? deviceId,
    required bool fromConfigEndpoint,
  }) async {
    _isHaltedByForbidden = true;
    _isBusy = false;
    await stopNativeCallCapture();

    final employeeId = _currentEmployeeId;
    if (employeeId != null && employeeId.isNotEmpty) {
      _activeDialerOffer = null;
      await _localStore.clearAutoDialerOffer(employeeId);

      // Refresh user permissions unless the 403 originated from config itself.
      if (!fromConfigEndpoint) {
        try {
          final refreshedConfig = await _repository.fetchConfig();
          _masterConfig = refreshedConfig;
          await _localStore.saveCallingConfig(employeeId, refreshedConfig);
        } on ApiException catch (configError) {
          if (configError.isForbidden) {
            _sessionPermissions = CallingPermissions.allDenied;
            _masterConfig = CallingMasterConfig(
              postCallUpdateMandatory: _masterConfig.postCallUpdateMandatory,
              allowExplicitSkip: _masterConfig.allowExplicitSkip,
              statuses: _masterConfig.statuses,
              permissions: CallingPermissions.allDenied,
              fetchedAt: _masterConfig.fetchedAt,
            );
          }
        } catch (_) {}
      } else {
        _sessionPermissions = CallingPermissions.allDenied;
        _masterConfig = CallingMasterConfig(
          postCallUpdateMandatory: _masterConfig.postCallUpdateMandatory,
          allowExplicitSkip: _masterConfig.allowExplicitSkip,
          statuses: _masterConfig.statuses,
          permissions: CallingPermissions.allDenied,
          fetchedAt: _masterConfig.fetchedAt,
        );
      }

      // Refresh local/device registration state and halt sync/dialing if revoked.
      if (targetEntity == CallingTargetEntity.device || !canSyncCalls) {
        final targetId = (deviceId ?? _activeRegistration?.deviceId)?.trim();
        await _localStore.clearDeviceRegistration(
          employeeId: employeeId,
          deviceId: targetId,
        );
        _activeRegistration = null;
        _pendingEventCount = 0;
        _stage = CallingOnboardingStage.error;
      } else {
        _activeRegistration = await _localStore.getDeviceRegistrationForEmployee(
          employeeId,
        );
      }
    }

    notifyListeners();
  }

  Future<void> _reconcileNotFoundEntity({
    required CallingTargetEntity targetEntity,
    String? deviceId,
    String? callId,
    String? sessionId,
    String? statusId,
  }) async {
    final employeeId = _currentEmployeeId;
    switch (targetEntity) {
      case CallingTargetEntity.device:
        await stopNativeCallCapture();
        final staleId = (deviceId ?? _activeRegistration?.deviceId)?.trim();
        if (employeeId != null && employeeId.isNotEmpty) {
          await _localStore.clearDeviceRegistration(
            employeeId: employeeId,
            deviceId: staleId,
          );
        }
        _activeRegistration = null;
        _pendingEventCount = 0;
        _stage = _noticeAcknowledged
            ? CallingOnboardingStage.uninitialized
            : CallingOnboardingStage.noticeRequired;
        break;
      case CallingTargetEntity.call:
        if (callId != null && callId.isNotEmpty) {
          _pendingPostCallItems = _pendingPostCallItems
              .where((item) => item.callId != callId)
              .toList(growable: false);
          _remoteCallHistory = _remoteCallHistory
              .where((item) => item.callId != callId)
              .toList(growable: false);
        }
        try {
          final pending = await _repository.fetchPendingCalls();
          _mergePendingItems(pending.items, replaceAll: true);
        } catch (_) {}
        break;
      case CallingTargetEntity.session:
        _activeDialerSession = null;
        _activeDialerOffer = null;
        _autoDialerNeedsProgressReconciliation = false;
        if (employeeId != null && employeeId.isNotEmpty) {
          await _localStore.clearAutoDialerSession(employeeId);
          await _localStore.clearAutoDialerOffer(employeeId);
        }
        try {
          _autoDialerStatuses = await _repository.fetchStatuses();
        } catch (_) {}
        if (statusId != null && statusId.isNotEmpty) {
          try {
            _eligibleLeadsPage = await _repository.fetchEligibleLeads(
              statusId: statusId,
              page: 1,
            );
          } catch (_) {}
        }
        break;
      case CallingTargetEntity.queueEntry:
        _activeDialerOffer = null;
        if (employeeId != null && employeeId.isNotEmpty) {
          await _localStore.clearAutoDialerOffer(employeeId);
        }
        await refreshAutoDialerQueue();
        break;
      case CallingTargetEntity.config:
      case CallingTargetEntity.history:
      case CallingTargetEntity.performance:
      case CallingTargetEntity.lead:
        break;
    }
    notifyListeners();
  }

  Future<void> _reconcileConflictEntity({
    required CallingTargetEntity targetEntity,
    String? deviceId,
    String? callId,
    String? sessionId,
    String? statusId,
  }) async {
    final employeeId = _currentEmployeeId;
    switch (targetEntity) {
      case CallingTargetEntity.device:
        if (employeeId != null && employeeId.isNotEmpty) {
          _activeRegistration = await _localStore
              .getDeviceRegistrationForEmployee(employeeId);
          if (_activeRegistration == null) {
            _stage = CallingOnboardingStage.ownershipConflict;
          }
        }
        break;
      case CallingTargetEntity.session:
      case CallingTargetEntity.queueEntry:
        final activeSessionId = sessionId ?? _activeDialerSession?.sessionId;
        if (activeSessionId != null && activeSessionId.isNotEmpty) {
          try {
            final progress = await _repository.fetchSessionProgress(
              sessionId: activeSessionId,
            );
            final current = _activeDialerSession;
            if (current != null && current.sessionId == activeSessionId) {
              final updated = current.copyWith(
                state: progress.state,
                progress: progress,
              );
              _activeDialerSession = updated;
              await _localStore.saveAutoDialerSession(updated);
            }
            if (progress.offeredCount == 0 &&
                employeeId != null &&
                employeeId.isNotEmpty) {
              _activeDialerOffer = null;
              await _localStore.clearAutoDialerOffer(employeeId);
            }
            _autoDialerNeedsProgressReconciliation = false;
          } catch (_) {}
        }
        final activeStatusId = statusId ?? _activeDialerSession?.statusId;
        if (activeStatusId != null && activeStatusId.isNotEmpty) {
          try {
            _eligibleLeadsPage = await _repository.fetchEligibleLeads(
              statusId: activeStatusId,
              page: 1,
            );
          } catch (_) {}
        }
        break;
      case CallingTargetEntity.call:
        try {
          final pending = await _repository.fetchPendingCalls();
          _mergePendingItems(pending.items, replaceAll: true);
        } catch (_) {}
        if (canViewCallHistory) {
          try {
            final history = await _repository.fetchCallHistory(
              filter: _historyFilter,
            );
            _remoteCallHistory = history.items;
            _remoteHistoryTotal = history.total;
            _remoteHistoryHasMore = history.hasMore;
          } catch (_) {}
        }
        break;
      case CallingTargetEntity.config:
      case CallingTargetEntity.history:
      case CallingTargetEntity.performance:
      case CallingTargetEntity.lead:
        break;
    }
    notifyListeners();
  }

  /// Clears in-memory session-scoped calling state after forced logout without
  /// deleting or merging another employee's partitioned offline queue.
  void clearInMemorySession() {
    unawaited(stopNativeCallCapture());
    _dialerOriginTracker.clear();
    _currentEmployeeId = null;
    _activeRegistration = null;
    _ownershipConflict = null;
    _pendingEventCount = 0;
    _pendingPostCallItems = const [];
    _callHistory = const [];
    _masterConfig = const CallingMasterConfig();
    _autoDialerStatuses = const [];
    _eligibleLeadsPage = null;
    _activeDialerSession = null;
    _activeDialerOffer = null;
    _autoDialerNeedsProgressReconciliation = false;
    _sessionPermissions = CallingPermissions.allDenied;
    _remoteCallHistory = const [];
    _remoteHistoryTotal = 0;
    _remoteHistoryHasMore = false;
    _historyErrorMessage = null;
    _performanceMetrics = null;
    _performanceErrorMessage = null;
    _lastValidationErrors = const [];
    _lastErrorStatusCode = null;
    _isHaltedByForbidden = false;
    _errorMessage = null;
    _stage = _noticeAcknowledged
        ? CallingOnboardingStage.uninitialized
        : CallingOnboardingStage.noticeRequired;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(stopNativeCallCapture());
    super.dispose();
  }
}
