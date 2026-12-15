import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/api/api_constants.dart';
import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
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
    String baseUrl = ApiConstants.baseUrl,
  }) : _tokenStore = tokenStore ?? AuthTokenStore(),
       _baseUrl = _validateHttpsBaseUrl(baseUrl),
       _apiClient =
           apiClient ??
           ApiClient(
             tokenStore: tokenStore,
             baseUrl: _validateHttpsBaseUrl(baseUrl),
           );

  static const int maxBatchSize = 100;

  final AuthTokenStore _tokenStore;
  final String _baseUrl;
  final ApiClient _apiClient;

  String get baseUrl => _baseUrl;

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

    await _ensureAuthenticatedToken();

    final response = await _apiClient.post(
      '/mobile/calling/devices/${Uri.encodeComponent(partition.deviceRegistrationId)}/calls',
      body: {
        'events': events.map((e) => e.toApiPayload()).toList(growable: false),
      },
      requiresAuth: true,
    );

    return CallingBatchSyncResponse.fromApiResponse(response.data);
  }

  /// Reads effective Calling Master configuration (`postCallUpdateMandatory`,
  /// live master status IDs, and skip policy) via `GET /mobile/calling/config`.
  Future<CallingMasterConfig> fetchConfig() async {
    await _ensureAuthenticatedToken();
    final response = await _apiClient.get(
      '/mobile/calling/config',
      headers: const {'Cache-Control': 'no-cache', 'Pragma': 'no-cache'},
      requiresAuth: true,
    );
    return CallingMasterConfig.fromApiResponse(response.data);
  }

  /// Fetches pending post-call updates/matches via `GET /mobile/calling/pending`
  /// for mandatory mode recovery on app restart/resume.
  Future<CallingPendingSummaryResponse> fetchPendingCalls() async {
    await _ensureAuthenticatedToken();
    final response = await _apiClient.get(
      '/mobile/calling/pending',
      headers: const {'Cache-Control': 'no-cache', 'Pragma': 'no-cache'},
      requiresAuth: true,
    );
    return CallingPendingSummaryResponse.fromApiResponse(response.data);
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
}
