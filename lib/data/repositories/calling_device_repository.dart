import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/api/api_constants.dart';
import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';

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
      return const CallingBatchSyncResponse(records: <CallingBatchSyncRecord>[]);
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