import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
import 'package:trueroot_attendance/data/local/calling_local_store.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/repositories/auth_repository.dart';
import 'package:trueroot_attendance/data/repositories/calling_device_repository.dart';
import 'package:trueroot_attendance/provider/auth_provider.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/screen/calling_device_handoff_screen.dart';
import 'package:trueroot_attendance/screen/company_call_logging_notice_screen.dart';
import 'package:trueroot_attendance/services/calling_sync_service.dart';
import 'package:trueroot_attendance/services/device_identity_service.dart';
import 'package:trueroot_attendance/services/permission_onboarding_service.dart';

class _InMemoryAuthTokenStore extends AuthTokenStore {
  _InMemoryAuthTokenStore({
    this.accessToken,
    this.refreshToken,
    this.user,
  });

  String? accessToken;
  String? refreshToken;
  Map<String, dynamic>? user;
  DateTime? loginUtc;
  String? role;
  String? boundEmployeeId;
  bool permissionsOnboarded = false;

  @override
  Future<String?> getAccessToken() async => accessToken;

  @override
  Future<String?> getRefreshToken() async => refreshToken;

  @override
  Future<void> saveTokens({String? accessToken, String? refreshToken}) async {
    if (accessToken != null && accessToken.isNotEmpty) {
      this.accessToken = accessToken;
    }
    if (refreshToken != null && refreshToken.isNotEmpty) {
      this.refreshToken = refreshToken;
    }
  }

  @override
  Future<void> saveSessionUser(Map<String, dynamic>? user) async {
    this.user = user;
  }

  @override
  Future<Map<String, dynamic>?> getSessionUser() async => user;

  @override
  Future<void> saveLoginTimestampUtc(DateTime utcTime) async {
    loginUtc = utcTime;
  }

  @override
  Future<DateTime?> getLoginTimestampUtc() async => loginUtc;

  @override
  Future<void> saveRole(String role) async {
    this.role = role;
  }

  @override
  Future<String?> getRole() async => role;

  @override
  Future<void> saveBoundEmployeeId(String employeeId) async {
    boundEmployeeId = employeeId;
  }

  @override
  Future<String?> getBoundEmployeeId() async => boundEmployeeId;

  @override
  Future<void> setPermissionsOnboarded(bool value) async {
    permissionsOnboarded = value;
  }

  @override
  Future<bool> isPermissionsOnboarded() async => permissionsOnboarded;

  @override
  Future<void> clear() async {
    accessToken = null;
    refreshToken = null;
    user = null;
    loginUtc = null;
    role = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    DeviceIdentityService.instance.setTestIdentity(
      const DeviceIdentity(
        deviceId: 'test-hw-device-1',
        platform: 'ANDROID',
        deviceName: 'Pixel Test',
        deviceModel: 'Pixel',
        osVersion: 'Android 14',
        appVersion: '1.0.0',
      ),
    );
  });

  group('Transport & Auth', () {
    test('rejects non-HTTPS base URL for calling endpoints', () {
      expect(
        () => CallingDeviceRepository(
          baseUrl: 'http://crm.truerootrealty.com/api',
        ),
        throwsArgumentError,
      );
    });

    test('requires CRM bearer access token before calling requests', () async {
      final tokenStore = _InMemoryAuthTokenStore(accessToken: null);
      final mockClient = MockClient((_) async {
        fail('HTTP client should not be invoked without a bearer token');
      });
      final apiClient = ApiClient(
        httpClient: mockClient,
        tokenStore: tokenStore,
        baseUrl: 'https://crm.truerootrealty.com/api',
      );
      final repo = CallingDeviceRepository(
        apiClient: apiClient,
        tokenStore: tokenStore,
        baseUrl: 'https://crm.truerootrealty.com/api',
      );

      await expectLater(
        () => repo.registerDevice(
          installationId: '11111111-1111-4111-8111-111111111111',
          employeeId: 'emp-1',
        ),
        throwsA(
          isA<ApiException>().having(
            (e) => e.type,
            'type',
            ApiExceptionType.unauthorized,
          ),
        ),
      );
    });

    test('uses HTTPS and attaches CRM bearer token on POST and DELETE', () async {
      final tokenStore = _InMemoryAuthTokenStore(accessToken: 'crm-jwt-123');
      final capturedRequests = <http.Request>[];
      final mockClient = MockClient((request) async {
        capturedRequests.add(request);
        if (request.method == 'POST' &&
            request.url.path.endsWith('/mobile/calling/devices')) {
          return http.Response(
            jsonEncode({
              'deviceId': 'srv-dev-42',
              'registeredAt': '2026-12-15T18:00:00.000Z',
            }),
            201,
          );
        }
        if (request.method == 'DELETE' &&
            request.url.path.endsWith('/mobile/calling/devices/srv-dev-42')) {
          return http.Response('', 204);
        }
        return http.Response('Not found', 404);
      });

      final apiClient = ApiClient(
        httpClient: mockClient,
        tokenStore: tokenStore,
        baseUrl: 'https://crm.truerootrealty.com/api',
      );
      final repo = CallingDeviceRepository(
        apiClient: apiClient,
        tokenStore: tokenStore,
        baseUrl: 'https://crm.truerootrealty.com/api',
      );

      final reg = await repo.registerDevice(
        installationId: 'install-uuid-1',
        employeeId: 'emp-1',
        acknowledgedCompanyCallLogging: true,
      );

      expect(reg.deviceId, 'srv-dev-42');
      expect(
        reg.registeredAt,
        DateTime.parse('2026-12-15T18:00:00.000Z').toUtc(),
      );

      await repo.releaseDevice(deviceId: reg.deviceId);

      expect(capturedRequests, hasLength(2));
      for (final req in capturedRequests) {
        expect(req.url.scheme, 'https');
        expect(req.headers['authorization'], 'Bearer crm-jwt-123');
      }
      expect(
        jsonDecode(capturedRequests.first.body),
        equals({
          'installationId': 'install-uuid-1',
          'acknowledgedCompanyCallLogging': true,
        }),
      );
    });
  });

  group('Strict Data Partitioning', () {
    test(
      'partitions offline data by employeeId and deviceRegistrationId and never resubmits previous employee events under a new registration',
      () async {
        final store = CallingLocalStore(useSecureStorage: false);
        final emp1Partition = CallingPartitionKey(
          employeeId: 'emp-1',
          deviceRegistrationId: 'dev-1',
        );
        final emp2Partition = CallingPartitionKey(
          employeeId: 'emp-2',
          deviceRegistrationId: 'dev-2',
        );
        final emp1NewRegPartition = CallingPartitionKey(
          employeeId: 'emp-1',
          deviceRegistrationId: 'dev-3',
        );

        final emp1Event = CallingSyncEvent(
          eventId: 'evt-emp1-1',
          employeeId: 'emp-1',
          deviceRegistrationId: 'dev-1',
          phoneNumber: '+919999999999',
          direction: 'OUTBOUND',
          occurredAt: DateTime.utc(2026, 12, 15, 10, 0),
          durationSeconds: 45,
        );

        await store.enqueueOfflineEvent(
          partition: emp1Partition,
          event: emp1Event,
        );

        expect(
          () => store.enqueueOfflineEvent(
            partition: emp2Partition,
            event: emp1Event,
          ),
          throwsArgumentError,
        );

        final uploadedBatches =
            <(CallingPartitionKey, List<CallingSyncEvent>)>[];
        final syncService = CallingSyncService(
          localStore: store,
          eventsUploader: (partition, events) async {
            uploadedBatches.add((partition, events));
          },
        );

        final emp2Flush = await syncService.flushAndFinish(emp2Partition);
        expect(emp2Flush.uploadedCount, 0);
        expect(uploadedBatches, isEmpty);

        final emp1NewFlush = await syncService.flushAndFinish(
          emp1NewRegPartition,
        );
        expect(emp1NewFlush.uploadedCount, 0);
        expect(uploadedBatches, isEmpty);

        final stillPendingForEmp1OldReg = await store.getPendingEvents(
          emp1Partition,
        );
        expect(stillPendingForEmp1OldReg, hasLength(1));
        expect(stillPendingForEmp1OldReg.first.eventId, 'evt-emp1-1');
      },
    );
  });

  group('First Launch, Notice, Permissions & Registration', () {
    test(
      'refuses phone/call-log permissions and keeps installationId null until mandatory notice is acknowledged',
      () async {
        final store = CallingLocalStore(useSecureStorage: false);
        var permissionPromptCount = 0;
        final permissionService = PermissionOnboardingService(
          callingLocalStore: store,
          isAndroidPlatform: () => true,
          phonePermissionStatusReader: () async => PermissionStatus.denied,
          phonePermissionRequester: () async {
            permissionPromptCount++;
            return PermissionStatus.granted;
          },
        );

        expect(await store.isCompanyCallLoggingAcknowledged(), isFalse);
        expect(await store.getInstallationId(), isNull);

        await expectLater(
          () => permissionService.requestPhoneAndCallLogPermissions(),
          throwsStateError,
        );
        expect(permissionPromptCount, 0);

        final installationId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();
        expect(installationId, isNotEmpty);
        expect(await store.isCompanyCallLoggingAcknowledged(), isTrue);
        expect(await store.getInstallationId(), installationId);

        final status = await permissionService
            .requestPhoneAndCallLogPermissions();
        expect(status, PermissionStatus.granted);
        expect(permissionPromptCount, 1);

        final secondCallId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();
        expect(secondCallId, installationId);
      },
    );

    testWidgets(
      'CompanyCallLoggingNoticeScreen enforces notice acknowledgment before UUID, permission, and registration',
      (tester) async {
        final tokenStore = _InMemoryAuthTokenStore(accessToken: 'jwt-abc');
        final store = CallingLocalStore(useSecureStorage: false);
        var permissionRequested = false;
        var registrationPosted = false;

        final permissionService = PermissionOnboardingService(
          callingLocalStore: store,
          isAndroidPlatform: () => true,
          phonePermissionStatusReader: () async => PermissionStatus.denied,
          phonePermissionRequester: () async {
            permissionRequested = true;
            return PermissionStatus.granted;
          },
        );

        final mockClient = MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.path.endsWith('/mobile/calling/devices')) {
            registrationPosted = true;
            final payload = jsonDecode(request.body) as Map<String, dynamic>;
            expect(payload['acknowledgedCompanyCallLogging'], isTrue);
            expect((payload['installationId'] as String).isNotEmpty, isTrue);
            return http.Response(
              jsonEncode({
                'deviceId': 'dev-900',
                'registeredAt': '2026-12-15T18:10:00.000Z',
              }),
              201,
            );
          }
          return http.Response('Unexpected', 500);
        });

        final repo = CallingDeviceRepository(
          apiClient: ApiClient(
            httpClient: mockClient,
            tokenStore: tokenStore,
            baseUrl: 'https://crm.truerootrealty.com/api',
          ),
          tokenStore: tokenStore,
        );

        final provider = CallingProvider(
          localStore: store,
          repository: repo,
          permissionService: permissionService,
          isAndroidPlatform: () => true,
        );
        await provider.initializeForEmployee('emp-9');

        var completed = false;
        await tester.pumpWidget(
          ScreenUtilInit(
            designSize: const Size(428, 926),
            builder: (context, child) => ChangeNotifierProvider.value(
              value: provider,
              child: MaterialApp(
                home: CompanyCallLoggingNoticeScreen(
                  onCompleted: () => completed = true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(await store.getInstallationId(), isNull);
        expect(permissionRequested, isFalse);
        expect(registrationPosted, isFalse);

        await tester.tap(find.byType(Checkbox));
        await tester.pump();
        await tester.tap(find.text('Acknowledge & Continue'));
        await tester.pumpAndSettle();

        expect(completed, isTrue);
        expect(await store.isCompanyCallLoggingAcknowledged(), isTrue);
        expect(await store.getInstallationId(), isNotNull);
        expect(permissionRequested, isTrue);
        expect(registrationPosted, isTrue);
        expect(provider.activeRegistration?.deviceId, 'dev-900');
        expect(
          provider.activeRegistration?.registeredAt,
          DateTime.parse('2026-12-15T18:10:00.000Z').toUtc(),
        );
      },
    );
  });

  group('Ownership Conflict & Logout Handoff', () {
    testWidgets(
      'handles 409 ownership conflict as device handoff requiring release and re-registration',
      (tester) async {
        final tokenStore = _InMemoryAuthTokenStore(accessToken: 'jwt-emp2');
        final store = CallingLocalStore(useSecureStorage: false);
        final installationId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();

        var releaseCalled = false;
        var postAttempt = 0;

        final mockClient = MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.path.endsWith('/mobile/calling/devices')) {
            postAttempt++;
            if (postAttempt == 1) {
              return http.Response(
                jsonEncode({
                  'message': 'Device is currently registered to another employee.',
                  'code': 'DEVICE_OWNERSHIP_CONFLICT',
                  'conflictingDeviceId': 'old-dev-77',
                  'ownerEmployeeId': 'emp-1',
                  'ownerName': 'Previous Agent',
                  'requiresRelease': true,
                }),
                409,
              );
            }
            expect(releaseCalled, isTrue);
            return http.Response(
              jsonEncode({
                'deviceId': 'new-dev-88',
                'registeredAt': '2026-12-15T18:20:00.000Z',
              }),
              201,
            );
          }
          if (request.method == 'DELETE' &&
              request.url.path.endsWith('/mobile/calling/devices/old-dev-77')) {
            releaseCalled = true;
            return http.Response('', 204);
          }
          return http.Response('Unexpected', 500);
        });

        final repo = CallingDeviceRepository(
          apiClient: ApiClient(
            httpClient: mockClient,
            tokenStore: tokenStore,
            baseUrl: 'https://crm.truerootrealty.com/api',
          ),
          tokenStore: tokenStore,
        );
        final provider = CallingProvider(
          localStore: store,
          repository: repo,
          permissionService: PermissionOnboardingService(
            callingLocalStore: store,
            isAndroidPlatform: () => false,
          ),
          isAndroidPlatform: () => false,
        );

        await provider.initializeForEmployee('emp-2', autoRegisterIfReady: true);
        expect(provider.stage, CallingOnboardingStage.ownershipConflict);
        expect(provider.needsOwnershipHandoff, isTrue);
        expect(provider.ownershipConflict?.conflictingDeviceId, 'old-dev-77');
        expect(provider.ownershipConflict?.requiresRelease, isTrue);

        await tester.pumpWidget(
          ScreenUtilInit(
            designSize: const Size(428, 926),
            builder: (context, child) => ChangeNotifierProvider.value(
              value: provider,
              child: const MaterialApp(
                home: CallingDeviceHandoffScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Device Handoff Required'), findsOneWidget);
        expect(find.textContaining('Previous Agent'), findsOneWidget);

        await tester.ensureVisible(find.text('Release Device & Register'));
        await tester.tap(find.text('Release Device & Register'));
        await tester.pumpAndSettle();

        expect(releaseCalled, isTrue);
        expect(provider.stage, CallingOnboardingStage.registered);
        expect(provider.activeRegistration?.deviceId, 'new-dev-88');
        expect(provider.activeRegistration?.installationId, installationId);
      },
    );

    test(
      'flushes in-flight & queued call sync before DELETE /mobile/calling/devices/{id} and /auth/logout',
      () async {
        final tokenStore = _InMemoryAuthTokenStore(
          accessToken: 'jwt-active',
          refreshToken: 'refresh-active',
          user: {'id': 'user-1', 'employeeId': 'emp-1', 'role': 'telecaller'},
        );
        final store = CallingLocalStore(useSecureStorage: false);
        final installationId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();

        final registration = CallingDeviceRegistration(
          deviceId: 'dev-active-1',
          registeredAt: DateTime.utc(2026, 12, 15, 9, 0),
          installationId: installationId,
          employeeId: 'emp-1',
        );
        await store.saveDeviceRegistration(registration);

        final partition = registration.partitionKey;
        await store.enqueueOfflineEvent(
          partition: partition,
          event: CallingSyncEvent(
            eventId: 'evt-queued-1',
            employeeId: 'emp-1',
            deviceRegistrationId: 'dev-active-1',
            phoneNumber: '+919876543210',
            direction: 'INBOUND',
            occurredAt: DateTime.utc(2026, 12, 15, 11, 30),
            durationSeconds: 120,
          ),
        );
        await store.enqueueOfflineEvent(
          partition: CallingPartitionKey(
            employeeId: 'emp-other',
            deviceRegistrationId: 'dev-other',
          ),
          event: CallingSyncEvent(
            eventId: 'evt-other-emp',
            employeeId: 'emp-other',
            deviceRegistrationId: 'dev-other',
            phoneNumber: '+911111111111',
            direction: 'OUTBOUND',
            occurredAt: DateTime.utc(2026, 12, 14, 15, 0),
            durationSeconds: 10,
          ),
        );

        final callOrder = <String>[];
        final syncCompleter = Completer<void>();

        final mockClient = MockClient((request) async {
          expect(request.url.scheme, 'https');
          if (request.method == 'POST' &&
              request.url.path.endsWith('/auth/refresh')) {
            return http.Response(
              jsonEncode({
                'accessToken': 'jwt-active',
                'refreshToken': 'refresh-active',
                'user': {
                  'id': 'user-1',
                  'employeeId': 'emp-1',
                  'role': 'telecaller',
                },
              }),
              200,
            );
          }
          if (request.method == 'POST' &&
              request.url.path.endsWith('/mobile/calling/events')) {
            expect(request.headers['authorization'], 'Bearer jwt-active');
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final events = body['events'] as List<dynamic>;
            expect(events, hasLength(1));
            expect(events.first['eventId'], 'evt-queued-1');
            callOrder.add('sync:${events.first['eventId']}');
            await syncCompleter.future;
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          if (request.method == 'DELETE' &&
              request.url.path.endsWith('/mobile/calling/devices/dev-active-1')) {
            expect(request.headers['authorization'], 'Bearer jwt-active');
            callOrder.add('delete:dev-active-1');
            return http.Response('', 204);
          }
          if (request.method == 'POST' &&
              request.url.path.endsWith('/auth/logout')) {
            callOrder.add('auth:logout');
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          return http.Response(jsonEncode({'ok': true}), 200);
        });

        final apiClient = ApiClient(
          httpClient: mockClient,
          tokenStore: tokenStore,
          baseUrl: 'https://crm.truerootrealty.com/api',
        );
        final callingRepo = CallingDeviceRepository(
          apiClient: apiClient,
          tokenStore: tokenStore,
        );
        final callingProvider = CallingProvider(
          localStore: store,
          repository: callingRepo,
          permissionService: PermissionOnboardingService(
            callingLocalStore: store,
            isAndroidPlatform: () => false,
          ),
          isAndroidPlatform: () => false,
        );
        await callingProvider.initializeForEmployee('emp-1');

        final authRepo = AuthRepository(
          apiClient: apiClient,
          tokenStore: tokenStore,
        );
        final authProvider = AuthProvider(
          repository: authRepo,
          beforeLogoutHandoff: (employeeId) =>
              callingProvider.prepareLogoutHandoff(employeeIdOverride: employeeId),
        );
        await authProvider.loadSavedSession();
        expect(authProvider.isAuthenticated, isTrue);

        final logoutFuture = authProvider.logout();
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(callOrder, equals(['sync:evt-queued-1']));

        syncCompleter.complete();
        await logoutFuture;

        expect(
          callOrder,
          equals([
            'sync:evt-queued-1',
            'delete:dev-active-1',
            'auth:logout',
          ]),
        );
        expect(authProvider.isAuthenticated, isFalse);
        expect(callingProvider.activeRegistration, isNull);
        expect(await store.getPendingEvents(partition), isEmpty);
      },
    );

    test(
      'preserves partition isolation when logout flush fails and supports forced logout without cross-employee leak',
      () async {
        final tokenStore = _InMemoryAuthTokenStore(
          accessToken: 'jwt-emp1',
          refreshToken: 'ref-emp1',
          user: {'id': 'u1', 'employeeId': 'emp-1', 'role': 'telecaller'},
        );
        final store = CallingLocalStore(useSecureStorage: false);
        final installId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();

        final reg1 = CallingDeviceRegistration(
          deviceId: 'dev-emp1',
          registeredAt: DateTime.utc(2026, 12, 15, 8, 0),
          installationId: installId,
          employeeId: 'emp-1',
        );
        await store.saveDeviceRegistration(reg1);
        await store.enqueueOfflineEvent(
          partition: reg1.partitionKey,
          event: CallingSyncEvent(
            eventId: 'evt-offline-1',
            employeeId: 'emp-1',
            deviceRegistrationId: 'dev-emp1',
            phoneNumber: '+919876500000',
            direction: 'OUTBOUND',
            occurredAt: DateTime.utc(2026, 12, 15, 8, 30),
            durationSeconds: 30,
          ),
        );

        var deleteCalled = false;
        final mockClient = MockClient((request) async {
          if (request.url.path.endsWith('/auth/refresh')) {
            return http.Response(
              jsonEncode({
                'accessToken': 'jwt-emp1',
                'refreshToken': 'ref-emp1',
                'user': {'id': 'u1', 'employeeId': 'emp-1', 'role': 'telecaller'},
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/mobile/calling/events')) {
            return http.Response(
              jsonEncode({'message': 'Server unavailable'}),
              503,
            );
          }
          if (request.method == 'DELETE') {
            deleteCalled = true;
            return http.Response('', 204);
          }
          if (request.url.path.endsWith('/auth/logout')) {
            return http.Response(jsonEncode({'ok': true}), 200);
          }
          return http.Response(jsonEncode({'ok': true}), 200);
        });

        final apiClient = ApiClient(
          httpClient: mockClient,
          tokenStore: tokenStore,
        );
        final callingRepo = CallingDeviceRepository(
          apiClient: apiClient,
          tokenStore: tokenStore,
        );
        final callingProvider = CallingProvider(
          localStore: store,
          repository: callingRepo,
          permissionService: PermissionOnboardingService(
            callingLocalStore: store,
            isAndroidPlatform: () => false,
          ),
          isAndroidPlatform: () => false,
        );
        await callingProvider.initializeForEmployee('emp-1');

        final authProvider = AuthProvider(
          repository: AuthRepository(
            apiClient: apiClient,
            tokenStore: tokenStore,
          ),
          beforeLogoutHandoff: (employeeId) =>
              callingProvider.prepareLogoutHandoff(employeeIdOverride: employeeId),
        );
        await authProvider.loadSavedSession();

        final aborted = await authProvider.logout();
        expect(aborted, isNull);
        expect(authProvider.isAuthenticated, isTrue);
        expect(deleteCalled, isFalse);
        expect(authProvider.logoutError, isNotNull);

        await authProvider.logout(force: true);
        expect(authProvider.isAuthenticated, isFalse);

        expect(
          await store.getPendingEvents(
            CallingPartitionKey(
              employeeId: 'emp-2',
              deviceRegistrationId: 'dev-emp2',
            ),
          ),
          isEmpty,
        );
        expect(await store.getPendingEvents(reg1.partitionKey), hasLength(1));
      },
    );
  });
}
