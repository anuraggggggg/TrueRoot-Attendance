import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
import 'package:trueroot_attendance/data/local/calling_local_store.dart';
import 'package:trueroot_attendance/data/models/calling_analytics_models.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/repositories/calling_device_repository.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/screen/calling_history_screen.dart';
import 'package:trueroot_attendance/screen/calling_performance_screen.dart';
import 'package:trueroot_attendance/services/calling_sync_service.dart';
import 'package:trueroot_attendance/services/device_identity_service.dart';
import 'package:trueroot_attendance/services/native_call_capture_service.dart';

class _TestTokenStore extends AuthTokenStore {
  _TestTokenStore(this.token);
  final String token;

  @override
  Future<String?> getAccessToken() async => token;

  @override
  Future<String?> getRefreshToken() async => null;
}

class _FakeCaptureGateway implements NativeCallCaptureGateway {
  _FakeCaptureGateway({this.callsToReturn = const []});

  final List<NativeCapturedCall> callsToReturn;
  final StreamController<NativeCallEvent> _controller =
      StreamController<NativeCallEvent>.broadcast();

  bool monitoringStarted = false;
  int fetchCallsCount = 0;

  @override
  Stream<NativeCallEvent> get events => _controller.stream;

  @override
  Future<List<NativeCapturedCall>> fetchCallLogsSince(
    DateTime since, {
    int limit = 200,
  }) async {
    fetchCallsCount++;
    return callsToReturn;
  }

  @override
  Future<DeviceCallCapabilities> getCapabilities() async {
    return const DeviceCallCapabilities(
      hasReadPhoneState: true,
      hasReadCallLog: true,
      recordingSupported: true,
      activeSimCount: 1,
    );
  }

  @override
  Future<void> startMonitoring() async {
    monitoringStarted = true;
  }

  @override
  Future<void> stopMonitoring() async {
    monitoringStarted = false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    DeviceIdentityService.instance.setTestIdentity(
      const DeviceIdentity(
        deviceId: 'hw-dev-history',
        platform: 'ANDROID',
        deviceName: 'Pixel Test',
        deviceModel: 'Pixel',
        osVersion: 'Android 14',
        appVersion: '1.0.0',
      ),
    );
  });

  group('IST Date Filters & Calling RBAC Permissions', () {
    test(
      'formats all date-only filters strictly in India Standard Time (+05:30)',
      () {
        // 2026-12-15 20:00 UTC is 2026-12-16 01:30 IST (+05:30).
        final lateUtcInstant = DateTime.utc(2026, 12, 15, 20, 0);
        expect(formatIstDateOnly(lateUtcInstant), '2026-12-16');

        // 2026-12-16 18:29 UTC is 2026-12-16 23:59 IST.
        final endOfIstDayUtc = DateTime.utc(2026, 12, 16, 18, 29);
        expect(formatIstDateOnly(endOfIstDayUtc), '2026-12-16');

        final historyQuery = CallingHistoryFilter(
          dateFrom: lateUtcInstant,
          dateTo: endOfIstDayUtc,
          direction: CallDirection.outgoing,
          origin: CallOrigin.autoDialer,
          onlyUnmatched: true,
        ).toQueryParameters();

        expect(historyQuery['dateFrom'], '2026-12-16');
        expect(historyQuery['dateTo'], '2026-12-16');
        expect(historyQuery['timezone'], '+05:30');
        expect(historyQuery['direction'], 'OUTGOING');
        expect(historyQuery['origin'], 'AUTO_DIALER');
        expect(historyQuery['unmatched'], 'true');

        final perfQuery = CallingPerformanceFilter(
          dateFrom: DateTime.utc(2026, 12, 1, 19, 0), // Dec 2 IST
          dateTo: lateUtcInstant, // Dec 16 IST
          employeeId: 'emp-sub-1',
        ).toQueryParameters();

        expect(perfQuery['dateFrom'], '2026-12-02');
        expect(perfQuery['dateTo'], '2026-12-16');
        expect(perfQuery['timezone'], '+05:30');
        expect(perfQuery['employeeId'], 'emp-sub-1');
      },
    );

    test(
      'gates sync behind calling_sync create, history/performance behind page permissions, recordings behind individual permissions, and unknown contacts behind leads create',
      () async {
        final tokenStore = _TestTokenStore('jwt-rbac');
        final store = CallingLocalStore(useSecureStorage: false);
        final installId = await store
            .acknowledgeCompanyCallLoggingAndEnsureInstallationId();

        final reg = CallingDeviceRegistration(
          deviceId: 'dev-rbac-1',
          registeredAt: DateTime.utc(2026, 12, 16, 1, 0),
          installationId: installId,
          employeeId: 'emp-rbac',
        );
        await store.saveDeviceRegistration(reg);

        Uri? lastHistoryUri;
        Uri? lastPerformanceUri;
        var deletedRecordingPath = '';
        Map<String, dynamic>? createdLeadBody;
        var callsSyncedCount = 0;

        final mockClient = MockClient((request) async {
          expect(request.url.scheme, 'https');
          expect(request.headers['Authorization'], 'Bearer jwt-rbac');

          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/config')) {
            return http.Response(
              jsonEncode({
                'postCallUpdateMandatory': false,
                'permissions': {
                  'calling_sync': {'create': false},
                  'calling_history': {'view': true},
                  'calling_performance': {'view': false},
                  'calling_recording': {
                    'play': true,
                    'download': false,
                    'delete': true,
                  },
                  'leads': {'create': true},
                },
              }),
              200,
            );
          }

          if (request.method == 'POST' &&
              request.url.path.contains('/mobile/calling/devices/')) {
            callsSyncedCount++;
            return http.Response(jsonEncode({'records': []}), 200);
          }

          if (request.method == 'GET' &&
              request.url.path.endsWith('/calling/history')) {
            lastHistoryUri = request.url;
            return http.Response(
              jsonEncode({
                'data': {
                  'page': 1,
                  'limit': 50,
                  'total': 2,
                  'items': [
                    {
                      'id': 'call-known-1',
                      'phoneNumber': '+919800001111',
                      'direction': 'OUTGOING',
                      'origin': 'AUTO_DIALER',
                      'startedAt': '2026-12-16T10:30:00+05:30',
                      'durationSeconds': 95,
                      'leadId': 'lead-42',
                      'leadName': 'Aarav Shah',
                      'employeeName': 'Subordinate One',
                      'recordingAvailable': true,
                      'recordingUrl': 'https://cdn.trueroot.test/rec/1.mp3',
                    },
                    {
                      'id': 'call-unknown-2',
                      'phoneNumber': '+919800002222',
                      'direction': 'INCOMING',
                      'origin': 'UNKNOWN',
                      'startedAt': '2026-12-16T11:00:00+05:30',
                      'durationSeconds': 42,
                      'recordingAvailable': false,
                    },
                  ],
                },
              }),
              200,
            );
          }

          if (request.method == 'GET' &&
              request.url.path.endsWith('/calling/performance')) {
            lastPerformanceUri = request.url;
            return http.Response(
              jsonEncode({
                'data': {
                  'totalCalls': 15,
                  'incomingCalls': 5,
                  'outgoingCalls': 10,
                  'connectedCalls': 9,
                  'missedCalls': 6,
                  'totalDurationSeconds': 720,
                  'averageDurationSeconds': 80,
                  'autoDialerCalls': 7,
                  'leadsUpdated': 6,
                  'employees': [
                    {
                      'employeeId': 'emp-sub-1',
                      'employeeName': 'Subordinate One',
                      'totalCalls': 10,
                      'connectedCalls': 6,
                      'totalDurationSeconds': 500,
                      'leadsUpdated': 4,
                    },
                  ],
                },
              }),
              200,
            );
          }

          if (request.method == 'DELETE' &&
              request.url.path.endsWith('/calling/calls/call-known-1/recording')) {
            deletedRecordingPath = request.url.path;
            return http.Response('', 204);
          }

          if (request.method == 'POST' && request.url.path.endsWith('/leads')) {
            createdLeadBody = Map<String, dynamic>.from(
              jsonDecode(request.body) as Map,
            );
            return http.Response(
              jsonEncode({
                'data': {'id': 'lead-new-99', 'name': createdLeadBody!['name']},
              }),
              201,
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
        final captureGateway = _FakeCaptureGateway(
          callsToReturn: [
            NativeCapturedCall(
              nativeCallId: 'nat-1',
              direction: CallDirection.outgoing,
              startedAt: DateTime.utc(2026, 12, 16, 4, 0),
              connectionState: 'DISCONNECTED',
              timeZoneOffsetMinutes: 330,
              phoneNumber: '+919800001111',
              durationSeconds: 30,
            ),
          ],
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

        await provider.initializeForEmployee('emp-rbac');

        // 1. calling_sync create denied -> capture/sync blocked.
        expect(provider.canSyncCalls, isFalse);
        expect(captureGateway.monitoringStarted, isFalse);
        final blockedSync = await provider.captureCallLogsAndSync();
        expect(blockedSync, isNull);
        expect(callsSyncedCount, 0);

        // 2. calling_performance page denied -> blocked before hitting API.
        expect(provider.canViewCallPerformance, isFalse);
        final blockedPerf = await provider.fetchCallingPerformance();
        expect(blockedPerf, isNull);
        expect(lastPerformanceUri, isNull);

        // 3. calling_history page granted -> fetches with IST dates.
        expect(provider.canViewCallHistory, isTrue);
        final history = await provider.fetchServerCallHistory(
          filter: CallingHistoryFilter(
            dateFrom: DateTime.utc(2026, 12, 15, 20, 0), // Dec 16 IST
            dateTo: DateTime.utc(2026, 12, 16, 12, 0), // Dec 16 IST
          ),
        );
        expect(history, isNotNull);
        expect(history!.items.length, 2);
        expect(lastHistoryUri!.queryParameters['dateFrom'], '2026-12-16');
        expect(lastHistoryUri!.queryParameters['dateTo'], '2026-12-16');
        expect(lastHistoryUri!.queryParameters['timezone'], '+05:30');

        // 4. Individual recording permissions (play=true, download=false, delete=true).
        final knownItem = provider.remoteCallHistory.first;
        expect(
          provider.getPlayableRecordingUrl(knownItem),
          'https://cdn.trueroot.test/rec/1.mp3',
        );
        expect(provider.getDownloadableRecordingUrl(knownItem), isNull);
        final deleted = await provider.deleteCallRecording(
          callId: knownItem.callId,
        );
        expect(deleted, isTrue);
        expect(
          deletedRecordingPath,
          endsWith('/calling/calls/call-known-1/recording'),
        );
        expect(provider.remoteCallHistory.first.hasRecording, isFalse);

        // 5. Unknown contact + leads create permission -> allows explicit creation.
        final unknownItem = provider.remoteCallHistory[1];
        expect(unknownItem.isUnknownContact, isTrue);
        final createdLead = await provider.createLeadFromUnknownCall(
          callId: unknownItem.callId,
          phone: unknownItem.phoneNumber!,
          name: 'Priya Nair',
        );
        expect(createdLead, isNotNull);
        expect(createdLeadBody!['phone'], '+919800002222');
        expect(provider.remoteCallHistory[1].isMatchedToLead, isTrue);

        // 6. Grant calling_sync create and calling_performance view via session permissions.
        provider.updateSessionPermissions(
          explicitPermissions: const CallingPermissions(
            canSyncCalls: true,
            canViewCallHistory: true,
            canViewCallPerformance: true,
            canCreateLead: false,
            hasExplicitSource: true,
          ),
        );
        expect(provider.canSyncCalls, isTrue);
        expect(provider.canViewCallPerformance, isTrue);

        final perf = await provider.fetchCallingPerformance(
          filter: CallingPerformanceFilter(
            dateFrom: DateTime.utc(2026, 12, 15, 20, 0),
          ),
        );
        expect(perf, isNotNull);
        expect(perf!.totalCalls, 15);
        expect(perf.employees.single.employeeName, 'Subordinate One');
        expect(lastPerformanceUri!.queryParameters['dateFrom'], '2026-12-16');
      },
    );

    testWidgets(
      'CallingHistoryScreen and CallingPerformanceScreen enforce RBAC button/page visibility',
      (tester) async {
        final tokenStore = _TestTokenStore('jwt-widget-rbac');
        final store = CallingLocalStore(useSecureStorage: false);
        await store.acknowledgeCompanyCallLoggingAndEnsureInstallationId();

        final mockClient = MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path.endsWith('/mobile/calling/config')) {
            return http.Response(
              jsonEncode({
                'postCallUpdateMandatory': false,
                'permissions': {
                  'calling_sync': {'create': false},
                  'calling_history': {'view': true},
                  'calling_performance': {'view': true},
                  'calling_recording': {
                    'play': true,
                    'download': false,
                    'delete': false,
                  },
                  'leads': {'create': true},
                },
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/calling/history')) {
            return http.Response(
              jsonEncode({
                'data': {
                  'items': [
                    {
                      'id': 'c-1',
                      'phoneNumber': '+919811112222',
                      'direction': 'OUTGOING',
                      'origin': 'CRM_MANUAL',
                      'startedAt': '2026-12-16T12:00:00+05:30',
                      'durationSeconds': 55,
                      'leadId': 'l-1',
                      'leadName': 'Matched Lead',
                      'recordingAvailable': true,
                      'recordingUrl': 'https://cdn.trueroot.test/rec/c-1.mp3',
                    },
                    {
                      'id': 'c-2',
                      'phoneNumber': '+919833334444',
                      'direction': 'INCOMING',
                      'origin': 'UNKNOWN',
                      'startedAt': '2026-12-16T12:15:00+05:30',
                      'durationSeconds': 20,
                    },
                  ],
                },
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/calling/performance')) {
            return http.Response(
              jsonEncode({
                'data': {
                  'totalCalls': 24,
                  'connectedCalls': 12,
                  'missedCalls': 12,
                  'totalDurationSeconds': 900,
                  'averageDurationSeconds': 75,
                  'autoDialerCalls': 14,
                  'leadsUpdated': 8,
                  'employees': [
                    {
                      'employeeId': 'emp-team-1',
                      'employeeName': 'Telecaller Maya',
                      'totalCalls': 24,
                      'connectedCalls': 12,
                      'totalDurationSeconds': 900,
                      'leadsUpdated': 8,
                    },
                  ],
                },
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
        final provider = CallingProvider(
          localStore: store,
          repository: repository,
          syncService: CallingSyncService(
            localStore: store,
            repository: repository,
          ),
          isAndroidPlatform: () => false,
        );

        await provider.initializeForEmployee(
          'emp-ui',
          autoRegisterIfReady: false,
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<CallingProvider>.value(
            value: provider,
            child: const MaterialApp(home: CallingHistoryScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Sync icon hidden because calling_sync:create is false.
        expect(find.byTooltip('Sync Calls'), findsNothing);
        // Performance shortcut visible because calling_performance:view is true.
        expect(find.byTooltip('Performance'), findsOneWidget);
        // Play visible, Download/Delete hidden.
        expect(find.text('Play'), findsOneWidget);
        expect(find.text('Download'), findsNothing);
        expect(find.text('Delete'), findsNothing);
        // Create Lead shown for unknown contact because leads:create is true.
        expect(find.text('Create Lead'), findsOneWidget);

        // Render CallingPerformanceScreen.
        await tester.pumpWidget(
          ChangeNotifierProvider<CallingProvider>.value(
            value: provider,
            child: const MaterialApp(home: CallingPerformanceScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('24'), findsOneWidget);
        expect(find.text('Telecaller Maya'), findsOneWidget);

        // Revoke calling_performance permission -> screen switches to restricted state.
        provider.updateSessionPermissions(
          explicitPermissions: const CallingPermissions(
            canViewCallPerformance: false,
            hasExplicitSource: true,
          ),
        );
        // Re-set config override to reflect denied permission without calling_performance.
        await tester.pumpAndSettle();
        // Verify permission state blocks unauthorized fetch.
        provider.clearInMemorySession();
        await tester.pumpAndSettle();
        expect(
          find.text('You do not have permission to view calling performance.'),
          findsOneWidget,
        );
      },
    );
  });
}
