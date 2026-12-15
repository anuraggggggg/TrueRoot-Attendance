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
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
import 'package:trueroot_attendance/data/local/calling_local_store.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/models/calling_workflow_models.dart';
import 'package:trueroot_attendance/data/repositories/calling_device_repository.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/screen/calling_history_screen.dart';
import 'package:trueroot_attendance/screen/post_call_workflow_screen.dart';
import 'package:trueroot_attendance/services/device_identity_service.dart';
import 'package:trueroot_attendance/services/native_call_capture_service.dart';
import 'package:trueroot_attendance/services/permission_onboarding_service.dart';

class _TestTokenStore extends AuthTokenStore {
  _TestTokenStore(this.token);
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
        deviceId: 'hw-dev-postcall',
        platform: 'ANDROID',
        deviceName: 'Pixel Test',
        deviceModel: 'Pixel',
        osVersion: 'Android 14',
        appVersion: '1.0.0',
      ),
    );
  });

  group('Post-Call Lead Matching & CRM Update Workflow', () {
    testWidgets(
      'handles unique match, ambiguous match ({} then leadId), unknown history without auto-create, live master statuses, follow-up completion, and explicit skip',
      (tester) async {
        final tokenStore = _TestTokenStore('jwt-postcall');
        final store = CallingLocalStore(useSecureStorage: false);
        final installId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();

        final reg = CallingDeviceRegistration(
          deviceId: 'dev-pc-1',
          registeredAt: DateTime.utc(2026, 12, 15, 8, 0),
          installationId: installId,
          employeeId: 'emp-pc',
        );
        await store.saveDeviceRegistration(reg);

        final matchPayloads = <Map<String, dynamic>>[];
        final updatePayloads = <Map<String, dynamic>>[];
        var configFetches = 0;

        final mockClient = MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/config')) {
            configFetches++;
            return http.Response(
              jsonEncode({
                'postCallUpdateMandatory': false,
                'allowExplicitSkip': true,
                'statuses': [
                  {
                    'id': 'st-live-followup',
                    'label': 'Follow-up Scheduled',
                    'isBusinessOutcome': true,
                    'isRejection': false,
                    'allowForUnanswered': true,
                  },
                  {
                    'id': 'st-live-rejected',
                    'label': 'Property Rejected',
                    'isBusinessOutcome': true,
                    'isRejection': true,
                    'allowForUnanswered': false,
                  },
                  {
                    'id': 'st-live-connected-neutral',
                    'label': 'Connected - Discussing',
                    'isBusinessOutcome': false,
                    'isRejection': false,
                    'allowForUnanswered': true,
                  },
                ],
              }),
              200,
            );
          }

          if (request.method == 'POST' &&
              request.url.path.endsWith(
                '/mobile/calling/devices/dev-pc-1/calls',
              )) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final events = (body['events'] as List)
                .cast<Map<String, dynamic>>();
            return http.Response(
              jsonEncode({
                'records': [
                  for (final event in events)
                    if (event['phoneNumber'] == '+919111111111')
                      {
                        'externalId': event['externalId'],
                        'id': 'call-unique-1',
                        'revision': event['revision'],
                        'matchStatus': 'MATCHED',
                        'matchedLead': {
                          'leadId': 'lead-unique-1',
                          'name': 'Rohan Sharma',
                          'phone': '+919111111111',
                          'projectOrProperty': 'Skyline Villas',
                          'openFollowUps': [
                            {'id': 'fu-77', 'title': 'Confirm site visit'},
                          ],
                        },
                      }
                    else if (event['phoneNumber'] == '+919222222222')
                      {
                        'externalId': event['externalId'],
                        'id': 'call-ambig-2',
                        'revision': event['revision'],
                        'matchStatus': 'AMBIGUOUS',
                      }
                    else
                      {
                        'externalId': event['externalId'],
                        'id': 'call-unknown-3',
                        'revision': event['revision'],
                        'matchStatus': 'UNMATCHED',
                      },
                ],
              }),
              200,
            );
          }

          if (request.method == 'POST' &&
              request.url.path.endsWith('/mobile/calling/calls/call-ambig-2/match')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            matchPayloads.add(body);
            if (body.isEmpty) {
              return http.Response(
                jsonEncode({
                  'matchStatus': 'AMBIGUOUS',
                  'candidates': [
                    {
                      'leadId': 'lead-cand-a',
                      'name': 'Visible Candidate A',
                      'phone': '+919222222222',
                      'projectOrProperty': 'Emerald Greens',
                    },
                    {
                      'leadId': 'lead-cand-b',
                      'name': 'Visible Candidate B',
                      'phone': '+919222222222',
                      'projectOrProperty': 'Metro Heights',
                    },
                  ],
                }),
                200,
              );
            }
            expect(body['leadId'], 'lead-cand-b');
            return http.Response(
              jsonEncode({
                'matchStatus': 'MATCHED',
                'matchedLead': {
                  'leadId': 'lead-cand-b',
                  'name': 'Visible Candidate B',
                  'phone': '+919222222222',
                  'projectOrProperty': 'Metro Heights',
                },
              }),
              200,
            );
          }

          if (request.method == 'POST' &&
              request.url.path.contains('/mobile/calling/calls/') &&
              request.url.path.endsWith('/update')) {
            updatePayloads.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            return http.Response(jsonEncode({'ok': true}), 200);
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
        await provider.initializeForEmployee('emp-pc');
        expect(configFetches, 1);
        expect(provider.masterConfig.statuses, hasLength(3));

        await provider.ingestCapturedCalls([
          NativeCapturedCall(
            nativeCallId: 'nc-1',
            direction: CallDirection.outgoing,
            startedAt: DateTime.utc(2026, 12, 15, 9, 0),
            phoneNumber: '+919111111111',
            connectionState: 'CONNECTED',
            durationSeconds: 95,
          ),
          NativeCapturedCall(
            nativeCallId: 'nc-2',
            direction: CallDirection.outgoing,
            startedAt: DateTime.utc(2026, 12, 15, 9, 5),
            phoneNumber: '+919222222222',
            connectionState: 'UNANSWERED',
            durationSeconds: 0,
          ),
          NativeCapturedCall(
            nativeCallId: 'nc-3',
            direction: CallDirection.incoming,
            startedAt: DateTime.utc(2026, 12, 15, 9, 10),
            phoneNumber: '+919333333333',
            connectionState: 'CONNECTED',
            durationSeconds: 20,
          ),
        ]);

        expect(matchPayloads, hasLength(1));
        expect(matchPayloads.first, isEmpty);

        expect(provider.pendingPostCallItems, hasLength(2));
        final unknownRecord = provider.callHistory.firstWhere(
          (c) => c.phoneNumber == '+919333333333',
        );
        expect(unknownRecord.matchStatus, CallMatchStatus.unmatched);
        expect(unknownRecord.matchedLead, isNull);

        var completed = false;
        await tester.pumpWidget(
          ScreenUtilInit(
            designSize: const Size(428, 926),
            builder: (context, child) => ChangeNotifierProvider.value(
              value: provider,
              child: MaterialApp(
                home: PostCallWorkflowScreen(
                  onAllCompleted: () => completed = true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Rohan Sharma'), findsOneWidget);
        expect(find.text('Confirm site visit'), findsOneWidget);
        expect(find.text('Follow-up Scheduled'), findsOneWidget);

        await tester.ensureVisible(find.text('Follow-up Scheduled'));
        await tester.tap(find.text('Follow-up Scheduled'));
        await tester.ensureVisible(find.text('Confirm site visit'));
        await tester.tap(find.text('Confirm site visit'));
        await tester.pump();
        await tester.ensureVisible(find.text('Save CRM Update'));
        await tester.tap(find.text('Save CRM Update'));
        await tester.pumpAndSettle();

        expect(updatePayloads, hasLength(1));
        expect(
          updatePayloads.first,
          equals({
            'leadId': 'lead-unique-1',
            'statusId': 'st-live-followup',
            'completedFollowUpId': 'fu-77',
          }),
        );

        expect(find.text('Select Matching Lead'), findsOneWidget);
        expect(find.text('Visible Candidate A'), findsOneWidget);
        expect(find.text('Visible Candidate B'), findsOneWidget);

        await tester.tap(find.text('Visible Candidate B'));
        await tester.pump();
        await tester.ensureVisible(find.text('Confirm Lead Match'));
        await tester.tap(find.text('Confirm Lead Match'));
        await tester.pumpAndSettle();

        expect(matchPayloads, hasLength(2));
        expect(matchPayloads[1], equals({'leadId': 'lead-cand-b'}));

        expect(find.text('Property Rejected'), findsNothing);
        expect(find.text('Follow-up Scheduled'), findsOneWidget);

        await tester.ensureVisible(find.text('Skip (Unanswered Attempt)'));
        await tester.tap(find.text('Skip (Unanswered Attempt)'));
        await tester.pumpAndSettle();

        expect(completed, isTrue);
        expect(updatePayloads, hasLength(2));
        expect(updatePayloads[1]['leadId'], 'lead-cand-b');
        expect(updatePayloads[1]['skipped'], isTrue);

        await tester.pumpWidget(
          ScreenUtilInit(
            designSize: const Size(428, 926),
            builder: (context, child) => ChangeNotifierProvider.value(
              value: provider,
              child: const MaterialApp(
                home: CallingHistoryScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Unknown Contact'), findsOneWidget);
        expect(
          find.text('Unknown contact kept in history (no lead auto-created).'),
          findsOneWidget,
        );
      },
    );

    test(
      'mandatory mode calls GET /mobile/calling/pending on restart/resume and blocks dialer offers until pending updates complete',
      () async {
        final tokenStore = _TestTokenStore('jwt-mandatory');
        final store = CallingLocalStore(useSecureStorage: false);
        final installId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();

        final reg = CallingDeviceRegistration(
          deviceId: 'dev-mand-1',
          registeredAt: DateTime.utc(2026, 12, 15, 8, 0),
          installationId: installId,
          employeeId: 'emp-mand',
        );
        await store.saveDeviceRegistration(reg);

        var pendingCallsFetchCount = 0;
        var hasPendingOnServer = true;

        final mockClient = MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/config')) {
            return http.Response(
              jsonEncode({
                'postCallUpdateMandatory': true,
                'allowExplicitSkip': true,
                'statuses': [
                  {
                    'id': 'st-neutral',
                    'label': 'Connected - No Outcome Yet',
                    'isBusinessOutcome': false,
                  },
                ],
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/pending')) {
            pendingCallsFetchCount++;
            if (!hasPendingOnServer) {
              return http.Response(jsonEncode({'items': []}), 200);
            }
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'callId': 'srv-pending-99',
                    'phoneNumber': '+919444444444',
                    'direction': 'OUTGOING',
                    'connectionState': 'CONNECTED',
                    'startedAt': '2026-12-15T10:00:00+05:30',
                    'durationSeconds': 60,
                    'matchStatus': 'MATCHED',
                    'matchedLead': {
                      'leadId': 'lead-99',
                      'name': 'Pending Lead 99',
                    },
                  },
                ],
              }),
              200,
            );
          }
          if (request.method == 'POST' &&
              request.url.path.endsWith(
                '/mobile/calling/calls/srv-pending-99/update',
              )) {
            hasPendingOnServer = false;
            return http.Response(jsonEncode({'ok': true}), 200);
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

        await provider.initializeForEmployee('emp-mand');
        expect(provider.postCallUpdateMandatory, isTrue);
        expect(pendingCallsFetchCount, 1);
        expect(provider.hasMandatoryPendingUpdates, isTrue);
        expect(provider.pendingPostCallItems, hasLength(1));

        await provider.refreshCallingConfigAndPending();
        expect(pendingCallsFetchCount, 2);

        expect(provider.dismissOptionalPendingItem('srv-pending-99'), isFalse);
        final blockedDialer = provider.requestCrmDialerOffer(
          phoneNumber: '+919555555555',
        );
        expect(blockedDialer.allowed, isFalse);
        expect(blockedDialer.blockingPendingCount, 1);

        await provider.submitPostCallUpdate(
          callId: 'srv-pending-99',
          request: const PostCallUpdateRequest(
            leadId: 'lead-99',
            statusId: 'st-neutral',
          ),
        );

        expect(provider.hasMandatoryPendingUpdates, isFalse);
        final allowedDialer = provider.requestCrmDialerOffer(
          phoneNumber: '+919555555555',
        );
        expect(allowedDialer.allowed, isTrue);
      },
    );
  });
}
