import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/api/calling_retry_policy.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
import 'package:trueroot_attendance/data/local/calling_local_store.dart';
import 'package:trueroot_attendance/data/models/auto_dialer_models.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/models/calling_workflow_models.dart';
import 'package:trueroot_attendance/data/repositories/calling_device_repository.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/services/calling_sync_service.dart';
import 'package:trueroot_attendance/services/device_identity_service.dart';
import 'package:trueroot_attendance/services/native_call_capture_service.dart';

class _MemoryTokenStore extends AuthTokenStore {
  _MemoryTokenStore({this.accessToken, this.refreshToken});

  String? accessToken;
  String? refreshToken;
  bool cleared = false;

  @override
  Future<String?> getAccessToken() async => accessToken;

  @override
  Future<String?> getRefreshToken() async => refreshToken;

  @override
  Future<void> saveTokens({
    String? accessToken,
    String? refreshToken,
  }) async {
    if (accessToken != null) {
      this.accessToken = accessToken;
    }
    if (refreshToken != null) {
      this.refreshToken = refreshToken;
    }
    cleared = false;
  }

  @override
  Future<String?> getCookieHeader() async => null;

  @override
  Future<void> clear() async {
    accessToken = null;
    refreshToken = null;
    cleared = true;
  }
}

class _SpyCaptureGateway implements NativeCallCaptureGateway {
  final StreamController<NativeCallEvent> _controller =
      StreamController<NativeCallEvent>.broadcast();

  bool monitoringStarted = false;

  @override
  Stream<NativeCallEvent> get events => _controller.stream;

  @override
  Future<List<NativeCapturedCall>> fetchCallLogsSince(
    DateTime since, {
    int limit = 200,
  }) async => const [];

  @override
  Future<DeviceCallCapabilities> getCapabilities() async =>
      const DeviceCallCapabilities(
        hasReadPhoneState: true,
        hasReadCallLog: true,
        recordingSupported: true,
        activeSimCount: 1,
      );

  @override
  Future<void> startMonitoring() async {
    monitoringStarted = true;
  }

  @override
  Future<void> stopMonitoring() async {
    monitoringStarted = false;
  }
}

CallingSyncEvent _sampleEvent({
  required String externalId,
  required String employeeId,
  required String deviceId,
  int revision = 1,
  String? queueEntryId,
  CallOrigin origin = CallOrigin.unknown,
}) {
  return CallingSyncEvent(
    externalId: externalId,
    revision: revision,
    employeeId: employeeId,
    deviceRegistrationId: deviceId,
    phoneNumber: '+919800011223',
    direction: CallDirection.outgoing,
    simSlot: 0,
    connectionState: 'CONNECTED',
    startedAt: DateTime.utc(2026, 12, 16, 6, 0),
    timeZoneOffsetMinutes: 330,
    durationSeconds: 45,
    origin: origin,
    queueEntryId: queueEntryId,
    recordingState: CallRecordingState.pendingUpload,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    DeviceIdentityService.instance.setTestIdentity(
      const DeviceIdentity(
        deviceId: 'hw-dev-err',
        platform: 'ANDROID',
        deviceName: 'Pixel Error Test',
        deviceModel: 'Pixel',
        osVersion: 'Android 14',
        appVersion: '1.0.0',
      ),
    );
  });

  group('Standardized Calling API Error Handling & Backoff Retries', () {
    test(
      'HTTP 400 surfaces structured validation errors, sanitizes payload, and never retries invalid payloads',
      () async {
        final tokenStore = _MemoryTokenStore(accessToken: 'jwt-400');
        final store = CallingLocalStore(useSecureStorage: false);
        final installId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();
        final reg = CallingDeviceRegistration(
          deviceId: 'dev-400',
          registeredAt: DateTime.utc(2026, 12, 16, 1, 0),
          installationId: installId,
          employeeId: 'emp-400',
        );
        await store.saveDeviceRegistration(reg);

        var postCallsCount = 0;
        final mockClient = MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/config')) {
            return http.Response(
              jsonEncode({
                'postCallUpdateMandatory': false,
                'permissions': {
                  'calling_sync': {'create': true},
                },
              }),
              200,
            );
          }
          if (request.method == 'POST' &&
              request.url.path.endsWith('/mobile/calling/devices/dev-400/calls')) {
            postCallsCount++;
            return http.Response(
              jsonEncode({
                'message': 'Validation failed',
                'errors': [
                  {'field': 'phoneNumber', 'message': 'must be valid E.164'},
                  {'field': 'startedAt', 'message': 'offset missing'},
                ],
              }),
              400,
            );
          }
          return http.Response('{}', 200);
        });

        final fastPolicy = CallingRetryPolicy(
          maxRetries: 3,
          initialDelay: const Duration(milliseconds: 5),
          delay: (_) async {},
        );
        final apiClient = ApiClient(
          baseUrl: 'https://crm.trueroot.test/api',
          tokenStore: tokenStore,
          httpClient: mockClient,
        );
        final repository = CallingDeviceRepository(
          apiClient: apiClient,
          tokenStore: tokenStore,
          retryPolicy: fastPolicy,
          baseUrl: 'https://crm.trueroot.test/api',
        );
        final provider = CallingProvider(
          localStore: store,
          repository: repository,
          syncService: CallingSyncService(
            localStore: store,
            repository: repository,
            retryPolicy: fastPolicy,
          ),
          isAndroidPlatform: () => false,
        );

        await provider.initializeForEmployee('emp-400');

        // Also check pre-send payload sanitization of zero duration / blank phone.
        final sanitizedPayload = CallingSyncEvent(
          externalId: ' ext-clean-1 ',
          revision: 1,
          employeeId: 'emp-400',
          deviceRegistrationId: 'dev-400',
          phoneNumber: '   ',
          direction: CallDirection.incoming,
          connectionState: '   ',
          startedAt: DateTime.utc(2026, 12, 16, 4, 0),
          timeZoneOffsetMinutes: 330,
          durationSeconds: 0,
          queueEntryId: '   ',
        ).toApiPayload();
        expect(sanitizedPayload['externalId'], 'ext-clean-1');
        expect(sanitizedPayload['phoneNumber'], isNull);
        expect(sanitizedPayload['connectionState'], 'UNKNOWN');
        expect(sanitizedPayload['durationSeconds'], 0);
        expect(sanitizedPayload.containsKey('queueEntryId'), isFalse);

        await provider.enqueueCallEvent(
          _sampleEvent(
            externalId: 'ext-400-1',
            employeeId: 'emp-400',
            deviceId: 'dev-400',
          ),
        );

        await expectLater(
          () => provider.flushPendingSyncWithBackoff(retryPolicy: fastPolicy),
          throwsA(
            isA<ApiException>()
                .having((e) => e.isBadRequest, 'isBadRequest', isTrue)
                .having(
                  (e) => e.validationErrors,
                  'validationErrors',
                  ['phoneNumber: must be valid E.164', 'startedAt: offset missing'],
                ),
          ),
        );

        // Strictly zero blind retries on 400.
        expect(postCallsCount, 1);
        expect(provider.lastErrorStatusCode, 400);
        expect(provider.lastValidationErrors, [
          'phoneNumber: must be valid E.164',
          'startedAt: offset missing',
        ]);
        expect(provider.currentSyncRetryState.consecutiveFailures, 0);
      },
    );

    test(
      'HTTP 401 triggers single-flight silent token refresh and replays concurrent calling requests',
      () async {
        final tokenStore = _MemoryTokenStore(
          accessToken: 'expired-jwt',
          refreshToken: 'refresh-tok-1',
        );

        var refreshCount = 0;
        final configAuthHeaders = <String?>[];
        final statusesAuthHeaders = <String?>[];

        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/auth/refresh')) {
            refreshCount++;
            await Future<void>.delayed(const Duration(milliseconds: 10));
            return http.Response(
              jsonEncode({
                'accessToken': 'fresh-jwt',
                'refreshToken': 'refresh-tok-2',
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/mobile/calling/config')) {
            configAuthHeaders.add(request.headers['authorization'] ?? request.headers['Authorization']);
            if ((request.headers['authorization'] ?? request.headers['Authorization']) ==
                'Bearer expired-jwt') {
              return http.Response(jsonEncode({'message': 'Expired'}), 401);
            }
            return http.Response(
              jsonEncode({'postCallUpdateMandatory': true}),
              200,
            );
          }
          if (request.url.path.endsWith('/mobile/calling/statuses')) {
            statusesAuthHeaders.add(request.headers['authorization'] ?? request.headers['Authorization']);
            if ((request.headers['authorization'] ?? request.headers['Authorization']) ==
                'Bearer expired-jwt') {
              return http.Response(jsonEncode({'message': 'Expired'}), 401);
            }
            return http.Response(
              jsonEncode({
                'statuses': [
                  {'id': 'st-1', 'name': 'Callback'},
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        });

        final apiClient = ApiClient(
          baseUrl: 'https://crm.trueroot.test/api',
          tokenStore: tokenStore,
          httpClient: mockClient,
        );
        final repository = CallingDeviceRepository(
          apiClient: apiClient,
          tokenStore: tokenStore,
          baseUrl: 'https://crm.trueroot.test/api',
        );

        final results = await Future.wait([
          repository.fetchConfig(),
          repository.fetchStatuses(),
        ]);

        final config = results[0] as CallingMasterConfig;
        final statuses = results[1] as List<CallingMasterStatusOption>;

        expect(refreshCount, 1);
        expect(config.postCallUpdateMandatory, isTrue);
        expect(statuses.single.id, 'st-1');
        expect(tokenStore.accessToken, 'fresh-jwt');
        expect(tokenStore.refreshToken, 'refresh-tok-2');
        expect(configAuthHeaders, ['Bearer expired-jwt', 'Bearer fresh-jwt']);
        expect(statusesAuthHeaders, ['Bearer expired-jwt', 'Bearer fresh-jwt']);
      },
    );

    test(
      'HTTP 403 immediately halts calling operations, refreshes user permissions and device registration, and updates access state',
      () async {
        final tokenStore = _MemoryTokenStore(accessToken: 'jwt-403');
        final store = CallingLocalStore(useSecureStorage: false);
        final installId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();
        final reg = CallingDeviceRegistration(
          deviceId: 'dev-403',
          registeredAt: DateTime.utc(2026, 12, 16, 1, 0),
          installationId: installId,
          employeeId: 'emp-403',
        );
        await store.saveDeviceRegistration(reg);

        var configFetchCount = 0;
        final captureGateway = _SpyCaptureGateway();

        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/mobile/calling/config')) {
            configFetchCount++;
            if (configFetchCount == 1) {
              return http.Response(
                jsonEncode({
                  'permissions': {
                    'calling_sync': {'create': true},
                    'calling_history': {'view': true},
                    'calling_performance': {'view': true},
                  },
                }),
                200,
              );
            }
            // Updated server permissions after 403 revoke calling_sync & calling_history.
            return http.Response(
              jsonEncode({
                'permissions': {
                  'calling_sync': {'create': false},
                  'calling_history': {'view': false},
                  'calling_performance': {'view': true},
                },
              }),
              200,
            );
          }
          if (request.method == 'POST' &&
              request.url.path.endsWith('/mobile/calling/devices/dev-403/calls')) {
            return http.Response(
              jsonEncode({'message': 'Device calling access revoked'}),
              403,
            );
          }
          return http.Response('{}', 200);
        });

        final apiClient = ApiClient(
          baseUrl: 'https://crm.trueroot.test/api',
          tokenStore: tokenStore,
          httpClient: mockClient,
        );
        final repository = CallingDeviceRepository(
          apiClient: apiClient,
          tokenStore: tokenStore,
          retryPolicy: const CallingRetryPolicy(maxRetries: 2, maxReadRetries: 0),
          baseUrl: 'https://crm.trueroot.test/api',
        );
        final provider = CallingProvider(
          localStore: store,
          repository: repository,
          syncService: CallingSyncService(
            localStore: store,
            repository: repository,
          ),
          captureGateway: captureGateway,
          isAndroidPlatform: () => false,
        );

        await provider.initializeForEmployee('emp-403');
        expect(provider.canSyncCalls, isTrue);
        expect(provider.canViewCallHistory, isTrue);
        expect(captureGateway.monitoringStarted, isTrue);

        await provider.enqueueCallEvent(
          _sampleEvent(
            externalId: 'ext-403',
            employeeId: 'emp-403',
            deviceId: 'dev-403',
          ),
        );

        await expectLater(
          () => provider.flushPendingSync(),
          throwsA(isA<ApiException>().having((e) => e.isForbidden, 'isForbidden', isTrue)),
        );

        // Immediately halted & refreshed permissions + device registration.
        expect(configFetchCount, 2);
        expect(provider.isHaltedByForbidden, isTrue);
        expect(captureGateway.monitoringStarted, isFalse);
        expect(provider.canSyncCalls, isFalse);
        expect(provider.canViewCallHistory, isFalse);
        expect(provider.canViewCallPerformance, isTrue);
        expect(provider.activeRegistration, isNull);
        expect(
          await store.getDeviceRegistrationForEmployee('emp-403'),
          isNull,
        );
      },
    );

    test(
      'HTTP 404 refreshes targeted entities (device, call, session, queueEntry) before continuing',
      () async {
        final tokenStore = _MemoryTokenStore(accessToken: 'jwt-404');
        final store = CallingLocalStore(useSecureStorage: false);
        final installId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();
        final reg = CallingDeviceRegistration(
          deviceId: 'dev-stale-404',
          registeredAt: DateTime.utc(2026, 12, 16, 1, 0),
          installationId: installId,
          employeeId: 'emp-404',
        );
        await store.saveDeviceRegistration(reg);

        var pendingFetches = 0;
        var statusesFetches = 0;
        var eligibleFetches = 0;
        var progressFetches = 0;

        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/mobile/calling/config')) {
            return http.Response(
              jsonEncode({
                'postCallUpdateMandatory': true,
                'permissions': {
                  'calling_sync': {'create': true},
                },
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/mobile/calling/pending')) {
            pendingFetches++;
            // Pending recovery returns only existing calls (missing-call-1 purged).
            return http.Response(
              jsonEncode({'items': []}),
              200,
            );
          }
          if (request.url.path.endsWith('/mobile/calling/statuses')) {
            statusesFetches++;
            return http.Response(
              jsonEncode({
                'statuses': [
                  {'id': 'st-new', 'name': 'New'},
                ],
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/mobile/calling/eligible')) {
            eligibleFetches++;
            return http.Response(
              jsonEncode({
                'items': [],
                'total': 0,
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/mobile/calling/sessions')) {
            return http.Response(
              jsonEncode({'sessionId': 'sess-404', 'state': 'ACTIVE'}),
              201,
            );
          }
          if (request.url.path.endsWith('/mobile/calling/sessions/sess-404/next')) {
            return http.Response(jsonEncode({'message': 'Session expired'}), 404);
          }
          if (request.url.path.endsWith('/mobile/calling/sessions/sess-404/progress')) {
            progressFetches++;
            return http.Response(jsonEncode({'message': 'Queue entry missing'}), 404);
          }
          if (request.url.path.endsWith('/mobile/calling/calls/call-missing-404/update')) {
            return http.Response(jsonEncode({'message': 'Call missing'}), 404);
          }
          if (request.url.path.endsWith('/mobile/calling/devices/dev-stale-404/calls')) {
            return http.Response(jsonEncode({'message': 'Device missing'}), 404);
          }
          return http.Response('{}', 200);
        });

        final apiClient = ApiClient(
          baseUrl: 'https://crm.trueroot.test/api',
          tokenStore: tokenStore,
          httpClient: mockClient,
        );
        final repository = CallingDeviceRepository(
          apiClient: apiClient,
          tokenStore: tokenStore,
          retryPolicy: const CallingRetryPolicy(maxRetries: 2, maxReadRetries: 0),
          baseUrl: 'https://crm.trueroot.test/api',
        );
        final provider = CallingProvider(
          localStore: store,
          repository: repository,
          syncService: CallingSyncService(
            localStore: store,
            repository: repository,
          ),
          isAndroidPlatform: () => false,
        );

        await provider.initializeForEmployee('emp-404');

        // 4a. Session 404 -> clears stale session + offer and refreshes statuses + eligible leads.
        await provider.startAutoDialerSession(statusId: 'st-new');
        expect(provider.activeDialerSession?.sessionId, 'sess-404');

        await expectLater(
          () => provider.fetchNextAutoDialerOffer(),
          throwsA(isA<ApiException>().having((e) => e.isNotFound, 'isNotFound', isTrue)),
        );
        expect(provider.activeDialerSession, isNull);
        expect(statusesFetches, greaterThanOrEqualTo(1));
        expect(eligibleFetches, greaterThanOrEqualTo(1));

        // 4b. Queue entry / progress 404 via direct handleApiError -> clears offer + refreshes queue.
        await store.saveAutoDialerOffer(
          CallingDialerOffer(
            sessionId: 'sess-404',
            employeeId: 'emp-404',
            lead: const CallingLeadCandidate(
              leadId: 'lead-1',
              name: 'Stale Lead',
              phone: '+919999999999',
            ),
            queueEntryId: 'qe-gone',
            issuedAt: DateTime.utc(2026, 12, 16, 4, 0),
          ),
        );
        await provider.handleApiError(
          const ApiException(
            type: ApiExceptionType.notFound,
            statusCode: 404,
            message: 'Queue entry missing',
          ),
          targetEntity: CallingTargetEntity.queueEntry,
          sessionId: 'sess-404',
          statusId: 'st-new',
        );
        expect(provider.activeDialerOffer, isNull);
        expect(await store.getAutoDialerOffer('emp-404'), isNull);

        // 4c. Call 404 -> refreshes pending calls & removes missing call.
        await expectLater(
          () => provider.submitPostCallUpdate(
            callId: 'call-missing-404',
            request: const PostCallUpdateRequest(
              leadId: 'lead-1',
              statusId: 'st-new',
            ),
          ),
          throwsA(isA<ApiException>().having((e) => e.isNotFound, 'isNotFound', isTrue)),
        );
        expect(pendingFetches, greaterThanOrEqualTo(2));

        // 4d. Device 404 -> clears stale device registration locally.
        await provider.enqueueCallEvent(
          _sampleEvent(
            externalId: 'ext-dev-404',
            employeeId: 'emp-404',
            deviceId: 'dev-stale-404',
          ),
        );
        await expectLater(
          () => provider.flushPendingSync(),
          throwsA(isA<ApiException>().having((e) => e.isNotFound, 'isNotFound', isTrue)),
        );
        expect(provider.activeRegistration, isNull);
        expect(
          await store.getDeviceRegistrationForEmployee('emp-404'),
          isNull,
        );
        expect(progressFetches, 0);
      },
    );

    test(
      'HTTP 409 conflict re-reads progress/call state from server and reconciles local state',
      () async {
        final tokenStore = _MemoryTokenStore(accessToken: 'jwt-409');
        final store = CallingLocalStore(useSecureStorage: false);
        final installId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();
        await store.saveDeviceRegistration(
          CallingDeviceRegistration(
            deviceId: 'dev-409',
            registeredAt: DateTime.utc(2026, 12, 16, 1, 0),
            installationId: installId,
            employeeId: 'emp-409',
          ),
        );

        var progressReReads = 0;
        var pendingReReads = 0;

        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/mobile/calling/config')) {
            return http.Response(
              jsonEncode({'postCallUpdateMandatory': true}),
              200,
            );
          }
          if (request.url.path.endsWith('/mobile/calling/pending')) {
            pendingReReads++;
            return http.Response(
              jsonEncode({'items': []}),
              200,
            );
          }
          if (request.url.path.endsWith('/mobile/calling/sessions')) {
            return http.Response(
              jsonEncode({'sessionId': 'sess-409', 'state': 'ACTIVE'}),
              201,
            );
          }
          if (request.url.path.endsWith('/mobile/calling/sessions/sess-409/next')) {
            return http.Response(jsonEncode({'message': 'Queue conflict'}), 409);
          }
          if (request.url.path.endsWith('/mobile/calling/sessions/sess-409/progress')) {
            progressReReads++;
            return http.Response(
              jsonEncode({
                'sessionId': 'sess-409',
                'state': 'PAUSED',
                'WAITING': 0,
                'OFFERED': 0,
                'CALLED': 3,
                'SKIPPED': 1,
                'INELIGIBLE': 2,
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/mobile/calling/eligible')) {
            return http.Response(jsonEncode({'items': [], 'total': 0}), 200);
          }
          if (request.url.path.endsWith('/mobile/calling/calls/call-409/update')) {
            return http.Response(jsonEncode({'message': 'Already updated'}), 409);
          }
          return http.Response('{}', 200);
        });

        final apiClient = ApiClient(
          baseUrl: 'https://crm.trueroot.test/api',
          tokenStore: tokenStore,
          httpClient: mockClient,
        );
        final repository = CallingDeviceRepository(
          apiClient: apiClient,
          tokenStore: tokenStore,
          retryPolicy: const CallingRetryPolicy(maxRetries: 2, maxReadRetries: 0),
          baseUrl: 'https://crm.trueroot.test/api',
        );
        final provider = CallingProvider(
          localStore: store,
          repository: repository,
          syncService: CallingSyncService(
            localStore: store,
            repository: repository,
          ),
          isAndroidPlatform: () => false,
        );

        await provider.initializeForEmployee('emp-409');
        await provider.startAutoDialerSession(statusId: 'st-409');

        await expectLater(
          () => provider.fetchNextAutoDialerOffer(),
          throwsA(isA<ApiException>().having((e) => e.isConflict, 'isConflict', isTrue)),
        );

        // Progress re-read and local session state reconciled to PAUSED with counts.
        expect(progressReReads, 1);
        expect(provider.activeDialerSession?.state, CallingSessionState.paused);
        expect(provider.activeDialerSession?.progress?.calledCount, 3);
        expect(provider.activeDialerSession?.progress?.ineligibleCount, 2);
        expect(provider.activeDialerOffer, isNull);

        // Call 409 conflict re-reads /pending and reconciles local call queue.
        await expectLater(
          () => provider.submitPostCallUpdate(
            callId: 'call-409',
            request: const PostCallUpdateRequest(
              leadId: 'lead-1',
              statusId: 'st-409',
            ),
          ),
          throwsA(isA<ApiException>().having((e) => e.isConflict, 'isConflict', isTrue)),
        );
        expect(pendingReReads, greaterThanOrEqualTo(2));
      },
    );

    test(
      'network and 5xx failures use exponential backoff retries while preserving exact externalId, revision, and queueEntryId',
      () async {
        final tokenStore = _MemoryTokenStore(accessToken: 'jwt-5xx');
        final store = CallingLocalStore(useSecureStorage: false);
        final installId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();
        final reg = CallingDeviceRegistration(
          deviceId: 'dev-5xx',
          registeredAt: DateTime.utc(2026, 12, 16, 1, 0),
          installationId: installId,
          employeeId: 'emp-5xx',
        );
        await store.saveDeviceRegistration(reg);

        var attempts = 0;
        final sentEventsPerAttempt = <Map<String, dynamic>>[];

        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/mobile/calling/config')) {
            return http.Response(
              jsonEncode({
                'permissions': {
                  'calling_sync': {'create': true},
                },
              }),
              200,
            );
          }
          if (request.method == 'POST' &&
              request.url.path.endsWith('/mobile/calling/devices/dev-5xx/calls')) {
            attempts++;
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final eventPayload = (body['events'] as List).single as Map<String, dynamic>;
            sentEventsPerAttempt.add(Map<String, dynamic>.from(eventPayload));

            if (attempts == 1) {
              return http.Response(jsonEncode({'message': 'Bad gateway'}), 502);
            }
            if (attempts == 2) {
              throw TimeoutException('Network stall');
            }
            return http.Response(
              jsonEncode({
                'records': [
                  {
                    'externalId': eventPayload['externalId'],
                    'id': 'srv-5xx-1',
                    'revision': eventPayload['revision'],
                    'matchStatus': 'UNMATCHED',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        });

        final recordedBackoffs = <Duration>[];
        final backoffPolicy = CallingRetryPolicy(
          maxRetries: 3,
          initialDelay: const Duration(milliseconds: 100),
          backoffMultiplier: 2.0,
          delay: (duration) async => recordedBackoffs.add(duration),
        );

        final apiClient = ApiClient(
          baseUrl: 'https://crm.trueroot.test/api',
          tokenStore: tokenStore,
          httpClient: mockClient,
        );
        final repository = CallingDeviceRepository(
          apiClient: apiClient,
          tokenStore: tokenStore,
          retryPolicy: backoffPolicy,
          baseUrl: 'https://crm.trueroot.test/api',
        );
        final provider = CallingProvider(
          localStore: store,
          repository: repository,
          syncService: CallingSyncService(
            localStore: store,
            repository: repository,
            retryPolicy: backoffPolicy,
          ),
          isAndroidPlatform: () => false,
        );

        await provider.initializeForEmployee('emp-5xx');
        await provider.enqueueCallEvent(
          _sampleEvent(
            externalId: 'ext-backoff-99',
            revision: 1,
            employeeId: 'emp-5xx',
            deviceId: 'dev-5xx',
            origin: CallOrigin.autoDialer,
            queueEntryId: 'qe-backoff-77',
          ),
        );

        final result = await provider.flushPendingSyncWithBackoff(
          retryPolicy: backoffPolicy,
        );

        expect(result, isNotNull);
        expect(result!.uploadedCount, 1);
        expect(result.remainingCount, 0);
        expect(attempts, 3);
        expect(recordedBackoffs, const [
          Duration(milliseconds: 100),
          Duration(milliseconds: 200),
        ]);
        expect(sentEventsPerAttempt, hasLength(3));
        for (final payload in sentEventsPerAttempt) {
          expect(payload['externalId'], 'ext-backoff-99');
          expect(payload['revision'], 1);
          expect(payload['queueEntryId'], 'qe-backoff-77');
          expect(payload['origin'], 'AUTO_DIALER');
        }
      },
    );
  });
}
