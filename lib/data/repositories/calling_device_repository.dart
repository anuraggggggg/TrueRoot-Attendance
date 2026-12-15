import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/api/api_constants.dart';
import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/api/calling_retry_policy.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
import 'package:trueroot_attendance/data/models/auto_dialer_models.dart';
import 'package:trueroot_attendance/data/models/calling_analytics_models.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/models/calling_workflow_models.dart';

class CallingReleaseResult {
  const CallingReleaseResult({
    required this.deviceId,
    this.alreadyReleased = false,
  });

  final String deviceId;
  final bool alreadyReleased;
}

/// HTTPS + CRM Bearer-authenticated repository for Android calling device
/// registration, ownership conflict detection, idempotent batch call sync,
/// and logout release.
class CallingDeviceRepository {
  CallingDeviceRepository({
    ApiClient? apiClient,
    AuthTokenStore? tokenStore,
    CallingRetryPolicy? retryPolicy,
    String baseUrl = ApiConstants.baseUrl,
  }) : _tokenStore = tokenStore ?? AuthTokenStore(),
       _retryPolicy = retryPolicy ?? const CallingRetryPolicy(),
       _baseUrl = _validateHttpsBaseUrl(baseUrl),
       _apiClient =
           apiClient ??
           ApiClient(
             tokenStore: tokenStore,
             baseUrl: _validateHttpsBaseUrl(baseUrl),
           );

  static const int maxBatchSize = 100;

  final AuthTokenStore _tokenStore;
  final CallingRetryPolicy _retryPolicy;
  final String _baseUrl;
  final ApiClient _apiClient;

  String get baseUrl => _baseUrl;
  CallingRetryPolicy get retryPolicy => _retryPolicy;

  static String _validateHttpsBaseUrl(String baseUrl) {
    final trimmed = baseUrl.trim();
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || parsed.scheme.toLowerCase() != 'https') {
      throw ArgumentError.value(
        baseUrl,
        'baseUrl',
        'Calling integration requires an HTTPS base URL.',
      );
    }
    return trimmed;
  }

  Future<void> _ensureAuthenticatedToken() async {
    final token = await _tokenStore.getAccessToken();
    if (token == null || token.trim().isEmpty) {
      throw const ApiException(
        type: ApiExceptionType.unauthorized,
        statusCode: 401,
        message: 'CRM bearer access token is required for calling requests.',
      );
    }
  }

  /// Registers this Android installation for calling integration:
  /// `POST /mobile/calling/devices`
  /// `{ "installationId": "<uuid>", "acknowledgedCompanyCallLogging": true }`
  Future<CallingDeviceRegistration> registerDevice({
    required String installationId,
    required String employeeId,
    bool acknowledgedCompanyCallLogging = true,
  }) async {
    final trimmedInstallationId = installationId.trim();
    final trimmedEmployeeId = employeeId.trim();
    if (trimmedInstallationId.isEmpty) {
      throw ArgumentError.value(
        installationId,
        'installationId',
        'installationId must not be empty.',
      );
    }
    if (trimmedEmployeeId.isEmpty) {
      throw ArgumentError.value(
        employeeId,
        'employeeId',
        'employeeId must not be empty.',
      );
    }
    if (!acknowledgedCompanyCallLogging) {
      throw StateError(
        'Cannot register calling device before company-phone call-logging notice is acknowledged.',
      );
    }

    await _ensureAuthenticatedToken();

    try {
      final response = await _apiClient.post(
        '/mobile/calling/devices',
        body: {
          'installationId': trimmedInstallationId,
          'acknowledgedCompanyCallLogging': true,
        },
        requiresAuth: true,
      );

      return CallingDeviceRegistration.fromApiResponse(
        response.data,
        installationId: trimmedInstallationId,
        employeeId: trimmedEmployeeId,
      );
    } on ApiException catch (error) {
      if (_isOwnershipConflict(error)) {
        throw CallingOwnershipConflictException(
          conflict: CallingOwnershipConflict.fromApiError(
            message: error.message,
            body: error.body,
          ),
          statusCode: error.statusCode,
          body: error.body,
        );
      }
      rethrow;
    }
  }

  /// Releases a calling device registration on logout or handoff:
  /// `DELETE /mobile/calling/devices/{id}`
  Future<CallingReleaseResult> releaseDevice({required String deviceId}) async {
    final trimmedId = deviceId.trim();
    if (trimmedId.isEmpty) {
      throw ArgumentError.value(
        deviceId,
        'deviceId',
        'deviceId must not be empty.',
      );
    }

    await _ensureAuthenticatedToken();

    try {
      await _apiClient.delete(
        '/mobile/calling/devices/${Uri.encodeComponent(trimmedId)}',
        requiresAuth: true,
      );
      return CallingReleaseResult(deviceId: trimmedId);
    } on ApiException catch (error) {
      if (error.statusCode == 404 || error.type == ApiExceptionType.notFound) {
        return CallingReleaseResult(deviceId: trimmedId, alreadyReleased: true);
      }
      rethrow;
    }
  }

  /// Uploads 1 to 100 complete call event snapshots via
  /// `POST /mobile/calling/devices/{id}/calls` with `{"events": [...]}` and
  /// parses the returned `records` mapping `externalId` to server `id` and
  /// `revision`.
  Future<CallingBatchSyncResponse> syncCallEventsBatch({
    required CallingPartitionKey partition,
    required List<CallingSyncEvent> events,
  }) async {
    if (events.isEmpty) {
      return const CallingBatchSyncResponse(
        records: <CallingBatchSyncRecord>[],
      );
    }
    if (events.length > maxBatchSize) {
      throw ArgumentError.value(
        events.length,
        'events',
        'A single batch sync request must contain at most $maxBatchSize events.',
      );
    }

    for (final event in events) {
      if (!event.belongsTo(partition)) {
        throw StateError(
          'Refusing to upload calling event ${event.externalId} from '
          '(${event.employeeId}, ${event.deviceRegistrationId}) under active '
          'partition (${partition.employeeId}, ${partition.deviceRegistrationId}).',
        );
      }
      if (event.externalId.trim().isEmpty || event.revision < 1) {
        throw StateError(
          'Call event must have a persisted externalId and revision >= 1 before sync.',
        );
      }
    }

    final payloadBody = {
      'events': events.map((e) => e.toApiPayload()).toList(growable: false),
    };
    final path =
        '/mobile/calling/devices/${Uri.encodeComponent(partition.deviceRegistrationId)}/calls';

    await _ensureAuthenticatedToken();

    final response = await _apiClient.post(
      path,
      body: payloadBody,
      requiresAuth: true,
    );

    return CallingBatchSyncResponse.fromApiResponse(response.data);
  }

  /// Retries idempotent batch sync with exponential backoff on network/5xx
  /// failures while strictly preserving identical `externalId`, `revision`, and
  /// `queueEntryId` values across every attempt. Never retries 4xx errors.
  Future<CallingBatchSyncResponse> syncCallEventsBatchWithRetry({
    required CallingPartitionKey partition,
    required List<CallingSyncEvent> events,
    CallingRetryPolicy? retryPolicy,
    void Function(int retryAttempt, Duration delay, ApiException error)?
    onRetry,
  }) async {
    if (events.isEmpty) {
      return const CallingBatchSyncResponse(
        records: <CallingBatchSyncRecord>[],
      );
    }
    if (events.length > maxBatchSize) {
      throw ArgumentError.value(
        events.length,
        'events',
        'A single batch sync request must contain at most $maxBatchSize events.',
      );
    }
    for (final event in events) {
      if (!event.belongsTo(partition)) {
        throw StateError(
          'Refusing to upload calling event ${event.externalId} from '
          '(${event.employeeId}, ${event.deviceRegistrationId}) under active '
          'partition (${partition.employeeId}, ${partition.deviceRegistrationId}).',
        );
      }
      if (event.externalId.trim().isEmpty || event.revision < 1) {
        throw StateError(
          'Call event must have a persisted externalId and revision >= 1 before sync.',
        );
      }
    }

    final immutablePayload = {
      'events': events.map((e) => e.toApiPayload()).toList(growable: false),
    };
    final path =
        '/mobile/calling/devices/${Uri.encodeComponent(partition.deviceRegistrationId)}/calls';
    final effectivePolicy = retryPolicy ?? _retryPolicy;

    return effectivePolicy.execute(
      () async {
        await _ensureAuthenticatedToken();
        final response = await _apiClient.post(
          path,
          body: immutablePayload,
          requiresAuth: true,
        );
        return CallingBatchSyncResponse.fromApiResponse(response.data);
      },
      onRetry: onRetry,
    );
  }

  /// Reads effective Calling Master configuration (`postCallUpdateMandatory`,
  /// live master status IDs, and skip policy) via `GET /mobile/calling/config`.
  Future<CallingMasterConfig> fetchConfig({bool retryOnTransient = true}) async {
    return _retryPolicy.execute(
      () async {
        await _ensureAuthenticatedToken();
        final response = await _apiClient.get(
          '/mobile/calling/config',
          headers: const {'Cache-Control': 'no-cache', 'Pragma': 'no-cache'},
          requiresAuth: true,
        );
        return CallingMasterConfig.fromApiResponse(response.data);
      },
      maxRetriesOverride: retryOnTransient ? _retryPolicy.maxReadRetries : 0,
    );
  }

  /// Fetches pending post-call updates/matches via `GET /mobile/calling/pending`
  /// for mandatory mode recovery on app restart/resume.
  Future<CallingPendingSummaryResponse> fetchPendingCalls({
    bool retryOnTransient = true,
  }) async {
    return _retryPolicy.execute(
      () async {
        await _ensureAuthenticatedToken();
        final response = await _apiClient.get(
          '/mobile/calling/pending',
          headers: const {'Cache-Control': 'no-cache', 'Pragma': 'no-cache'},
          requiresAuth: true,
        );
        return CallingPendingSummaryResponse.fromApiResponse(response.data);
      },
      maxRetriesOverride: retryOnTransient ? _retryPolicy.maxReadRetries : 0,
    );
  }

  /// Fetches visible candidate leads for an ambiguous call via
  /// `POST /mobile/calling/calls/{id}/match` with an empty body `{}`.
  Future<CallingMatchResponse> fetchMatchCandidates({
    required String callId,
  }) async {
    final trimmedId = callId.trim();
    if (trimmedId.isEmpty) {
      throw ArgumentError.value(callId, 'callId', 'callId must not be empty.');
    }
    return _retryPolicy.execute(
      () async {
        await _ensureAuthenticatedToken();
        final response = await _apiClient.post(
          '/mobile/calling/calls/${Uri.encodeComponent(trimmedId)}/match',
          body: const <String, dynamic>{},
          requiresAuth: true,
        );
        return CallingMatchResponse.fromApiResponse(
          response.data,
          fallbackCallId: trimmedId,
        );
      },
      maxRetriesOverride: _retryPolicy.maxReadRetries,
    );
  }

  /// Submits the employee's explicit lead selection for an ambiguous call via
  /// `POST /mobile/calling/calls/{id}/match` with `{ "leadId": "<selected_id>" }`.
  Future<CallingMatchResponse> confirmLeadMatch({
    required String callId,
    required String leadId,
  }) async {
    final trimmedCallId = callId.trim();
    final trimmedLeadId = leadId.trim();
    if (trimmedCallId.isEmpty) {
      throw ArgumentError.value(callId, 'callId', 'callId must not be empty.');
    }
    if (trimmedLeadId.isEmpty) {
      throw ArgumentError.value(leadId, 'leadId', 'leadId must not be empty.');
    }
    await _ensureAuthenticatedToken();
    final response = await _apiClient.post(
      '/mobile/calling/calls/${Uri.encodeComponent(trimmedCallId)}/match',
      body: {'leadId': trimmedLeadId},
      requiresAuth: true,
    );
    return CallingMatchResponse.fromApiResponse(
      response.data,
      fallbackCallId: trimmedCallId,
    );
  }

  /// Submits the post-call CRM status/follow-up update or explicit skip via
  /// `POST /mobile/calling/calls/{id}/update`.
  Future<void> submitPostCallUpdate({
    required String callId,
    required PostCallUpdateRequest request,
  }) async {
    final trimmedCallId = callId.trim();
    if (trimmedCallId.isEmpty) {
      throw ArgumentError.value(callId, 'callId', 'callId must not be empty.');
    }
    await _ensureAuthenticatedToken();
    await _apiClient.post(
      '/mobile/calling/calls/${Uri.encodeComponent(trimmedCallId)}/update',
      body: request.toJson(),
      requiresAuth: true,
    );
  }

  /// Fetches active master statuses via `GET /mobile/calling/statuses`.
  Future<List<CallingMasterStatusOption>> fetchStatuses() async {
    return _retryPolicy.execute(
      () async {
        await _ensureAuthenticatedToken();
        final response = await _apiClient.get(
          '/mobile/calling/statuses',
          headers: const {'Cache-Control': 'no-cache', 'Pragma': 'no-cache'},
          requiresAuth: true,
        );

        final raw = response.data;
        List<dynamic>? list;
        if (raw is List) {
          list = raw;
        } else if (raw is Map) {
          final map = Map<String, dynamic>.from(raw);
          final data = map['data'] is Map
              ? Map<String, dynamic>.from(map['data'] as Map)
              : map;
          final candidate =
              data['statuses'] ??
              data['items'] ??
              data['records'] ??
              map['data'];
          if (candidate is List) list = candidate;
        }
        if (list == null) return const <CallingMasterStatusOption>[];
        return list
            .whereType<Map>()
            .map(
              (item) => CallingMasterStatusOption.fromJson(
                Map<String, dynamic>.from(item),
              ),
            )
            .where((s) => s.id.isNotEmpty)
            .toList(growable: false);
      },
      maxRetriesOverride: _retryPolicy.maxReadRetries,
    );
  }

  /// Previews eligible assigned leads for [statusId] via
  /// `GET /mobile/calling/eligible?statusId={id}&page=1`.
  Future<CallingEligibleLeadsPage> fetchEligibleLeads({
    required String statusId,
    int page = 1,
  }) async {
    final trimmedStatusId = statusId.trim();
    if (trimmedStatusId.isEmpty) {
      throw ArgumentError.value(
        statusId,
        'statusId',
        'statusId must not be empty.',
      );
    }
    return _retryPolicy.execute(
      () async {
        await _ensureAuthenticatedToken();
        final response = await _apiClient.get(
          '/mobile/calling/eligible',
          queryParameters: {'statusId': trimmedStatusId, 'page': page},
          headers: const {'Cache-Control': 'no-cache', 'Pragma': 'no-cache'},
          requiresAuth: true,
        );
        return CallingEligibleLeadsPage.fromApiResponse(
          response.data,
          statusId: trimmedStatusId,
          fallbackPage: page,
        );
      },
      maxRetriesOverride: _retryPolicy.maxReadRetries,
    );
  }

  /// Starts a new Auto-Dialer session via `POST /mobile/calling/sessions`
  /// passing `{ "statusId": statusId }`.
  Future<CallingAutoDialerSession> startAutoDialerSession({
    required String statusId,
    required String employeeId,
  }) async {
    final trimmedStatusId = statusId.trim();
    if (trimmedStatusId.isEmpty) {
      throw ArgumentError.value(
        statusId,
        'statusId',
        'statusId must not be empty.',
      );
    }
    await _ensureAuthenticatedToken();
    final response = await _apiClient.post(
      '/mobile/calling/sessions',
      body: {'statusId': trimmedStatusId},
      requiresAuth: true,
    );
    return CallingAutoDialerSession.fromApiResponse(
      response.data,
      statusId: trimmedStatusId,
      employeeId: employeeId.trim(),
    );
  }

  /// Fetches the next Auto-Dialer lead offer via
  /// `GET /mobile/calling/sessions/{id}/next`.
  Future<CallingNextOfferResponse> fetchNextAutoDialerOffer({
    required String sessionId,
    required String employeeId,
  }) async {
    final trimmedId = sessionId.trim();
    if (trimmedId.isEmpty) {
      throw ArgumentError.value(
        sessionId,
        'sessionId',
        'sessionId must not be empty.',
      );
    }
    await _ensureAuthenticatedToken();
    final response = await _apiClient.get(
      '/mobile/calling/sessions/${Uri.encodeComponent(trimmedId)}/next',
      headers: const {'Cache-Control': 'no-cache', 'Pragma': 'no-cache'},
      requiresAuth: true,
    );
    return CallingNextOfferResponse.fromApiResponse(
      response.data,
      sessionId: trimmedId,
      employeeId: employeeId.trim(),
    );
  }

  /// Fetches Auto-Dialer session progress & counts (`WAITING`, `OFFERED`,
  /// `CALLED`, `SKIPPED`, `INELIGIBLE`, and state `ACTIVE` / `PAUSED` /
  /// `COMPLETED`) via `GET /mobile/calling/sessions/{id}/progress`.
  Future<CallingSessionProgress> fetchSessionProgress({
    required String sessionId,
  }) async {
    final trimmedId = sessionId.trim();
    if (trimmedId.isEmpty) {
      throw ArgumentError.value(
        sessionId,
        'sessionId',
        'sessionId must not be empty.',
      );
    }
    return _retryPolicy.execute(
      () async {
        await _ensureAuthenticatedToken();
        final response = await _apiClient.get(
          '/mobile/calling/sessions/${Uri.encodeComponent(trimmedId)}/progress',
          headers: const {'Cache-Control': 'no-cache', 'Pragma': 'no-cache'},
          requiresAuth: true,
        );
        return CallingSessionProgress.fromApiResponse(
          response.data,
          fallbackSessionId: trimmedId,
        );
      },
      maxRetriesOverride: _retryPolicy.maxReadRetries,
    );
  }

  static bool _isOwnershipConflict(ApiException error) {
    if (error.statusCode == 409) return true;

    final body = error.body;
    if (body is Map) {
      final code =
          (body['code'] ?? body['errorCode'] ?? body['error_code'] ?? '')
              .toString()
              .toUpperCase();
      if (code.contains('CONFLICT') ||
          code.contains('OWNERSHIP') ||
          code.contains('HANDOFF') ||
          code.contains('ALREADY_REGISTERED') ||
          code.contains('DEVICE_IN_USE')) {
        return true;
      }
      if (body['requiresRelease'] == true || body['handoffRequired'] == true) {
        return true;
      }
    }

    final normalizedMessage = error.message.toLowerCase();
    return normalizedMessage.contains('ownership conflict') ||
        normalizedMessage.contains('already registered to another') ||
        normalizedMessage.contains('assigned to another') ||
        normalizedMessage.contains('requires release');
  }

  /// Fetches server-scoped call history (`GET /calling/history`) with IST
  /// (`+05:30`) date-only filters and pagination.
  Future<CallingHistoryResponse> fetchCallHistory({
    CallingHistoryFilter filter = const CallingHistoryFilter(),
  }) async {
    return _retryPolicy.execute(
      () async {
        await _ensureAuthenticatedToken();
        final response = await _apiClient.get(
          '/calling/history',
          queryParameters: filter.toQueryParameters(),
          requiresAuth: true,
        );
        return CallingHistoryResponse.fromApiResponse(response.data);
      },
      maxRetriesOverride: _retryPolicy.maxReadRetries,
    );
  }

  /// Fetches hierarchy-scoped calling performance metrics
  /// (`GET /calling/performance`) with IST (`+05:30`) date-only filters.
  Future<CallingPerformanceMetrics> fetchCallingPerformance({
    CallingPerformanceFilter filter = const CallingPerformanceFilter(),
  }) async {
    return _retryPolicy.execute(
      () async {
        await _ensureAuthenticatedToken();
        final response = await _apiClient.get(
          '/calling/performance',
          queryParameters: filter.toQueryParameters(),
          requiresAuth: true,
        );
        return CallingPerformanceMetrics.fromApiResponse(response.data);
      },
      maxRetriesOverride: _retryPolicy.maxReadRetries,
    );
  }

  /// Deletes the server recording for [callId].
  Future<void> deleteCallRecording({required String callId}) async {
    final trimmedId = callId.trim();
    if (trimmedId.isEmpty) {
      throw ArgumentError.value(callId, 'callId', 'callId must not be empty.');
    }
    await _ensureAuthenticatedToken();
    final encodedId = Uri.encodeComponent(trimmedId);
    await _apiClient.delete(
      '/calling/calls/$encodedId/recording',
      requiresAuth: true,
    );
  }

  /// Explicit lead creation for unknown contacts in history (`POST /leads`).
  Future<Map<String, dynamic>> createLeadFromUnknownCall({
    required String phone,
    required String name,
    String? callId,
    String? notes,
  }) async {
    final trimmedPhone = phone.trim();
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Lead name must not be empty.');
    }
    if (trimmedPhone.isEmpty) {
      throw ArgumentError.value(
        phone,
        'phone',
        'Phone number must not be empty.',
      );
    }
    await _ensureAuthenticatedToken();
    final response = await _apiClient.post(
      '/leads',
      body: {
        'name': trimmedName,
        'phone': trimmedPhone,
        if (callId != null && callId.trim().isNotEmpty)
          'callId': callId.trim(),
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      },
      requiresAuth: true,
    );
    final payload = response.data;
    if (payload is Map) {
      return Map<String, dynamic>.from(payload);
    }
    return const <String, dynamic>{};
  }
}
