import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
import 'package:trueroot_attendance/data/local/calling_local_store.dart';
import 'package:trueroot_attendance/data/models/auto_dialer_models.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/repositories/calling_device_repository.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/screen/auto_dialer_screen.dart';
import 'package:trueroot_attendance/services/device_identity_service.dart';
import 'package:trueroot_attendance/services/native_call_capture_service.dart';
import 'package:trueroot_attendance/services/permission_onboarding_service.dart';

class _AutoDialerTokenStore extends AuthTokenStore {
  _AutoDialerTokenStore(this.token);
  final String token;

  @override
  Future<String?> getAccessToken() async => token;

  @override
  Future<String?> getRefreshToken() async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    DeviceIdentityService.instance.setTestIdentity(
      const DeviceIdentity(
        deviceId: 'hw-dev-dialer',
        platform: 'ANDROID',
        deviceName: 'Pixel Test',
        deviceModel: 'Pixel',
        osVersion: 'Android 14',
        appVersion: '1.0.0',
      ),
    );
  });

  group('Auto-Dialer Queue, Session Lifecycle & Offer Reconciliation', () {
    test(
      'persists sessionId and nullable queueEntryId across restarts, links matching outgoing call as AUTO_DIALER, and preserves queueEntryId and externalId across retries',
      () async {
        final tokenStore = _AutoDialerTokenStore('jwt-dialer');
        final store = CallingLocalStore(useSecureStorage: false);
        final installId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();

        final registration = CallingDeviceRegistration(
          deviceId: 'dev-ad-1',
          registeredAt: DateTime.utc(2026, 12, 16, 4, 0),
          installationId: installId,
          employeeId: 'emp-ad-1',
        );
        await store.saveDeviceRegistration(registration);

        final callBatchPayloads = <Map<String, dynamic>>[];
        var failFirstSync = true;

        final mockClient = MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/config')) {
            return http.Response(
              jsonEncode({'postCallUpdateMandatory': false}),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/statuses')) {
            return http.Response(
              jsonEncode({
                'statuses': [
                  {'id': 'st-new', 'label': 'New Leads'},
                  {'id': 'st-warm', 'label': 'Warm Leads'},
                ],
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/eligible')) {
            expect(request.url.queryParameters['statusId'], 'st-new');
            expect(request.url.queryParameters['page'], '1');
            return http.Response(
              jsonEncode({
                'page': 1,
                'totalCount': 2,
                'leads': [
                  {
                    'leadId': 'lead-101',
                    'name': 'Aarav Mehta',
                    'phone': '+91 98765 00101',
                  },
                  {
                    'leadId': 'lead-102',
                    'name': 'Neha Kapoor',
                    'phone': '+91 98765 00102',
                  },
                ],
              }),
              200,
            );
          }
          if (request.method == 'POST' &&
              request.url.path.endsWith('/mobile/calling/sessions')) {
            expect(
              jsonDecode(request.body),
              equals({'statusId': 'st-new'}),
            );
            return http.Response(
              jsonEncode({
                'sessionId': 'sess-900',
                'statusId': 'st-new',
                'state': 'ACTIVE',
              }),
              201,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/sessions/sess-900/next')) {
            return http.Response(
              jsonEncode({
                'sessionState': 'ACTIVE',
                'offer': {
                  'queueEntryId': 'qe-555',
                  'issuedAt': '2026-12-16T04:10:00Z',
                  'lead': {
                    'leadId': 'lead-101',
                    'name': 'Aarav Mehta',
                    'phone': '+919876500101',
                  },
                },
              }),
              200,
            );
          }
          if (request.method == 'POST' &&
              request.url.path.endsWith('/mobile/calling/devices/dev-ad-1/calls')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final events = (body['events'] as List)
                .cast<Map<String, dynamic>>();
            callBatchPayloads.addAll(events);
            if (failFirstSync) {
              failFirstSync = false;
              return http.Response(jsonEncode({'message': 'Lost response'}), 503);
            }
            return http.Response(
              jsonEncode({
                'records': [
                  for (final e in events)
                    {
                      'externalId': e['externalId'],
                      'id': 'srv-${e['externalId']}',
                      'revision': e['revision'],
                      'matchStatus': 'UNMATCHED',
                    },
                ],
              }),
              200,
            );
          }
          return http.Response('Unexpected ${request.url}', 500);
        });

        final apiClient = ApiClient(
          httpClient: mockClient,
          tokenStore: tokenStore,
        );
        final repo = CallingDeviceRepository(
          apiClient: apiClient,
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
        await provider.initializeForEmployee('emp-ad-1');

        final statuses = await provider.fetchAutoDialerStatuses();
        expect(statuses.map((s) => s.id), equals(['st-new', 'st-warm']));

        final eligible = await provider.previewEligibleLeads(
          statusId: 'st-new',
          page: 1,
        );
        expect(eligible.leads, hasLength(2));

        final session = await provider.startAutoDialerSession(
          statusId: 'st-new',
        );
        expect(session.sessionId, 'sess-900');

        final next = await provider.fetchNextAutoDialerOffer();
        expect(next.offer?.queueEntryId, 'qe-555');

        // Simulate app restart: new CallingProvider restores persisted sessionId & queueEntryId.
        final restartedProvider = CallingProvider(
          localStore: store,
          repository: repo,
          permissionService: PermissionOnboardingService(
            callingLocalStore: store,
            isAndroidPlatform: () => false,
          ),
          isAndroidPlatform: () => false,
        );
        await restartedProvider.initializeForEmployee('emp-ad-1');
        expect(restartedProvider.activeDialerSession?.sessionId, 'sess-900');
        expect(restartedProvider.activeDialerOffer?.queueEntryId, 'qe-555');

        // First call: pre-offer or wrong number -> NOT linked as AUTO_DIALER.
        // Second call: matches employee, normalized phone (09876500101), and timestamp -> AUTO_DIALER + queueEntryId.
        await expectLater(
          () => restartedProvider.ingestCapturedCalls([
            NativeCapturedCall(
              nativeCallId: 'ad-unrelated',
              direction: CallDirection.outgoing,
              startedAt: DateTime.utc(2026, 12, 16, 4, 10, 30),
              phoneNumber: '+919999988888',
              connectionState: 'CONNECTED',
              durationSeconds: 12,
            ),
            NativeCapturedCall(
              nativeCallId: 'ad-matched',
              direction: CallDirection.outgoing,
              startedAt: DateTime.utc(2026, 12, 16, 4, 11, 0),
              phoneNumber: '09876500101',
              connectionState: 'CONNECTED',
              durationSeconds: 45,
            ),
          ]),
          throwsA(isA<ApiException>()),
        );

        expect(callBatchPayloads, hasLength(2));
        expect(callBatchPayloads[0]['origin'], 'UNKNOWN');
        expect(callBatchPayloads[0].containsKey('queueEntryId'), isFalse);

        final firstTryMatched = callBatchPayloads[1];
        expect(firstTryMatched['origin'], 'AUTO_DIALER');
        expect(firstTryMatched['queueEntryId'], 'qe-555');

        // Offer retains queueEntryId while sync retry is still pending.
        expect(restartedProvider.activeDialerOffer?.queueEntryId, 'qe-555');

        // Retry sync -> exact same queueEntryId and externalId!
        await restartedProvider.flushPendingSync();
        expect(callBatchPayloads, hasLength(4));
        final retryMatched = callBatchPayloads[3];
        expect(retryMatched['origin'], 'AUTO_DIALER');
        expect(retryMatched['queueEntryId'], 'qe-555');
        expect(retryMatched['externalId'], firstTryMatched['externalId']);

        // Once synchronized, retained offer is cleared.
        expect(restartedProvider.activeDialerOffer, isNull);
      },
    );

    test(
      'refreshes queue on lost eligibility and reconciles GET /mobile/calling/sessions/{id}/progress after timeout before deciding whether to dial',
      () async {
        final tokenStore = _AutoDialerTokenStore('jwt-recover');
        final store = CallingLocalStore(useSecureStorage: false);
        final installId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();

        final registration = CallingDeviceRegistration(
          deviceId: 'dev-ad-2',
          registeredAt: DateTime.utc(2026, 12, 16, 4, 0),
          installationId: installId,
          employeeId: 'emp-ad-2',
        );
        await store.saveDeviceRegistration(registration);

        var eligibleFetches = 0;
        var progressFetches = 0;
        var nextAttempts = 0;
        var serverSessionState = 'ACTIVE';
        var serverWaiting = 1;
        var serverOffered = 0;
        var serverIneligible = 0;

        final mockClient = MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/config')) {
            return http.Response(
              jsonEncode({'postCallUpdateMandatory': false}),
              200,
            );
          }
          if (request.method == 'POST' &&
              request.url.path.endsWith('/mobile/calling/sessions')) {
            return http.Response(
              jsonEncode({
                'sessionId': 'sess-rec-1',
                'statusId': 'st-hot',
                'state': 'ACTIVE',
              }),
              201,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/eligible')) {
            eligibleFetches++;
            return http.Response(
              jsonEncode({
                'page': 1,
                'leads': [
                  {
                    'leadId': 'lead-202',
                    'name': 'Refreshed Lead',
                    'phone': '+919800000202',
                  },
                ],
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith(
                '/mobile/calling/sessions/sess-rec-1/next',
              )) {
            nextAttempts++;
            if (nextAttempts == 1) {
              // First attempt: lead lost eligibility -> must refresh queue.
              return http.Response(
                jsonEncode({
                  'sessionState': 'ACTIVE',
                  'leadIneligible': true,
                  'offer': {
                    'queueEntryId': null,
                    'eligible': false,
                    'ineligibleReason': 'Lead moved out of status',
                    'lead': {
                      'leadId': 'lead-201',
                      'name': 'Stale Lead',
                    },
                  },
                }),
                200,
              );
            }
            if (nextAttempts == 2) {
              // Second attempt: simulate network timeout!
              throw TimeoutException('Timed out fetching next offer');
            }
            // Third attempt after progress reconciliation: valid offer with nullable queueEntryId.
            return http.Response(
              jsonEncode({
                'sessionState': 'ACTIVE',
                'offer': {
                  'queueEntryId': 'qe-202',
                  'lead': {
                    'leadId': 'lead-202',
                    'name': 'Refreshed Lead',
                    'phone': '+919800000202',
                  },
                },
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith(
                '/mobile/calling/sessions/sess-rec-1/progress',
              )) {
            progressFetches++;
            return http.Response(
              jsonEncode({
                'sessionId': 'sess-rec-1',
                'state': serverSessionState,
                'WAITING': serverWaiting,
                'OFFERED': serverOffered,
                'CALLED': 2,
                'SKIPPED': 1,
                'INELIGIBLE': serverIneligible,
              }),
              200,
            );
          }
          return http.Response('Unexpected', 500);
        });

        final apiClient = ApiClient(
          httpClient: mockClient,
          tokenStore: tokenStore,
        );
        final repo = CallingDeviceRepository(
          apiClient: apiClient,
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
        await provider.initializeForEmployee('emp-ad-2');
        await provider.startAutoDialerSession(statusId: 'st-hot');

        // 1. Lead loses eligibility -> triggers queue refresh (eligible + progress).
        final ineligibleResp = await provider.fetchNextAutoDialerOffer();
        expect(ineligibleResp.leadIneligible, isTrue);
        expect(eligibleFetches, 1);
        expect(progressFetches, 1);
        expect(provider.activeDialerOffer, isNull);

        // 2. Next call times out -> marks reconciliation required.
        await expectLater(
          () => provider.fetchNextAutoDialerOffer(),
          throwsA(
            isA<ApiException>().having(
              (e) => e.type,
              'type',
              ApiExceptionType.timeout,
            ),
          ),
        );
        expect(provider.autoDialerNeedsProgressReconciliation, isTrue);

        // 3. Reconcile while server reports PAUSED -> must NOT dial.
        serverSessionState = 'PAUSED';
        final pausedDecision = await provider.reconcileSessionBeforeDial();
        expect(pausedDecision.shouldDial, isFalse);
        expect(pausedDecision.sessionState, CallingSessionState.paused);
        expect(pausedDecision.progress?.calledCount, 2);
        expect(pausedDecision.progress?.skippedCount, 1);

        // 4. Server resumes ACTIVE with WAITING=1 and INELIGIBLE incremented -> refreshes queue and fetches next offer to dial.
        serverSessionState = 'ACTIVE';
        serverWaiting = 1;
        serverIneligible = 1;
        final activeDecision = await provider.reconcileSessionBeforeDial();
        expect(activeDecision.shouldDial, isTrue);
        expect(activeDecision.queueRefreshed, isTrue);
        expect(activeDecision.offer?.queueEntryId, 'qe-202');
        expect(activeDecision.progress?.ineligibleCount, 1);

        // 5. Explicit skip clears retained queueEntryId.
        await provider.skipCurrentAutoDialerOffer();
        expect(provider.activeDialerOffer, isNull);
        expect(await store.getAutoDialerOffer('emp-ad-2'), isNull);

        // 6. Server COMPLETED -> must NOT dial.
        serverSessionState = 'COMPLETED';
        serverWaiting = 0;
        final completedDecision = await provider.reconcileSessionBeforeDial();
        expect(completedDecision.shouldDial, isFalse);
        expect(completedDecision.sessionState, CallingSessionState.completed);
      },
    );

    testWidgets(
      'AutoDialerScreen previews eligible leads, starts session, fetches offer, and reconciles progress before dialing',
      (tester) async {
        final tokenStore = _AutoDialerTokenStore('jwt-ui-dialer');
        final store = CallingLocalStore(useSecureStorage: false);
        await store.acknowledgeCompanyCallLoggingAndEnsureInstallationId();

        final dialedNumbers = <String>[];

        final mockClient = MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/config')) {
            return http.Response(
              jsonEncode({'postCallUpdateMandatory': false}),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/statuses')) {
            return http.Response(
              jsonEncode({
                'statuses': [
                  {'id': 'st-1', 'label': 'Callback Ready'},
                ],
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/eligible')) {
            return http.Response(
              jsonEncode({
                'page': 1,
                'leads': [
                  {
                    'leadId': 'lead-ui-1',
                    'name': 'Priya Nair',
                    'phone': '+919876512345',
                    'projectOrProperty': 'Palm Grove',
                  },
                ],
              }),
              200,
            );
          }
          if (request.method == 'POST' &&
              request.url.path.endsWith('/mobile/calling/sessions')) {
            return http.Response(
              jsonEncode({
                'sessionId': 'sess-ui-1',
                'statusId': 'st-1',
                'state': 'ACTIVE',
              }),
              201,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/sessions/sess-ui-1/next')) {
            return http.Response(
              jsonEncode({
                'sessionState': 'ACTIVE',
                'offer': {
                  'queueEntryId': 'qe-ui-1',
                  'lead': {
                    'leadId': 'lead-ui-1',
                    'name': 'Priya Nair',
                    'phone': '+919876512345',
                  },
                },
                'progress': {
                  'sessionId': 'sess-ui-1',
                  'state': 'ACTIVE',
                  'WAITING': 0,
                  'OFFERED': 1,
                  'CALLED': 0,
                  'SKIPPED': 0,
                  'INELIGIBLE': 0,
                },
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith(
                '/mobile/calling/sessions/sess-ui-1/progress',
              )) {
            return http.Response(
              jsonEncode({
                'sessionId': 'sess-ui-1',
                'state': 'ACTIVE',
                'WAITING': 0,
                'OFFERED': 1,
                'CALLED': 0,
                'SKIPPED': 0,
                'INELIGIBLE': 0,
              }),
              200,
            );
          }
          return http.Response('Unexpected', 500);
        });

        final apiClient = ApiClient(
          httpClient: mockClient,
          tokenStore: tokenStore,
        );
        final repo = CallingDeviceRepository(
          apiClient: apiClient,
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
        await provider.initializeForEmployee('emp-ui-1');

        await tester.pumpWidget(
          ScreenUtilInit(
            designSize: const Size(428, 926),
            builder: (context, child) => ChangeNotifierProvider.value(
              value: provider,
              child: MaterialApp(
                home: AutoDialerScreen(
                  onLaunchDialer: (phone) async => dialedNumbers.add(phone),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Callback Ready'), findsOneWidget);
        expect(find.text('Priya Nair'), findsOneWidget);

        await tester.ensureVisible(find.text('Start Auto-Dialer Session'));
        await tester.tap(find.text('Start Auto-Dialer Session'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Fetch Next Lead Offer'));
        await tester.tap(find.text('Fetch Next Lead Offer'));
        await tester.pumpAndSettle();

        expect(find.text('Queue Entry: qe-ui-1'), findsOneWidget);

        await tester.ensureVisible(find.text('Dial Lead'));
        await tester.tap(find.text('Dial Lead'));
        await tester.pumpAndSettle();

        expect(dialedNumbers, equals(['+919876512345']));
      },
    );
  });
}
