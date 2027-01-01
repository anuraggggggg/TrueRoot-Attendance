import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
import 'package:trueroot_attendance/data/repositories/auth_repository.dart';
import 'package:trueroot_attendance/provider/auth_provider.dart';
import 'package:trueroot_attendance/services/device_identity_service.dart';

class _InMemoryAuthTokenStore extends AuthTokenStore {
  _InMemoryAuthTokenStore({
    this.accessToken,
    this.refreshToken,
    this.user,
    this.loginUtc,
  });

  String? accessToken;
  String? refreshToken;
  Map<String, dynamic>? user;
  DateTime? loginUtc;
  String? role;
  String? boundEmployeeId;
  int clearCount = 0;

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
  Future<void> clear() async {
    clearCount += 1;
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
    SharedPreferences.setMockInitialValues({});
    DeviceIdentityService.instance.setTestIdentity(
      const DeviceIdentity(
        deviceId: 'test-device-uuid-1234',
        platform: 'ANDROID',
        deviceName: 'Pixel Test',
        deviceModel: 'Pixel',
        osVersion: 'Android 15',
        appVersion: '1.0.0',
      ),
    );
  });

  tearDown(() {
    DeviceIdentityService.instance.setTestIdentity(null);
  });

  test(
    'loadSavedSession stays logged in past 7:30 PM IST cutoff and renews both tokens',
    () async {
      final tokenStore = _InMemoryAuthTokenStore(
        accessToken: 'old-access',
        refreshToken: 'old-refresh',
        user: {'id': 'u1', 'employeeId': 'emp-1', 'role': 'telecaller'},
        // Logged in 5 days ago before 7:30 PM IST.
        loginUtc: DateTime.now().toUtc().subtract(const Duration(days: 5)),
      );

      final mockClient = MockClient((request) async {
        expect(request.headers['X-Client-App'], 'trueroot-attendance');
        expect(request.headers['X-Device-Id'], 'test-device-uuid-1234');
        if (request.url.path.endsWith('/auth/refresh')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['refreshToken'], 'old-refresh');
          return http.Response(
            jsonEncode({
              'accessToken': 'new-access',
              'refreshToken': 'new-refresh',
              'user': {'id': 'u1', 'employeeId': 'emp-1', 'role': 'telecaller'},
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/attendance/app/device/register')) {
          expect(request.headers['Authorization'], 'Bearer new-access');
          return http.Response(jsonEncode({'status': 'BOUND'}), 200);
        }
        return http.Response(jsonEncode({'ok': true}), 200);
      });

      final apiClient = ApiClient(
        httpClient: mockClient,
        tokenStore: tokenStore,
        baseUrl: 'https://crm.truerootrealty.com/api',
      );
      final authProvider = AuthProvider(
        repository: AuthRepository(apiClient: apiClient, tokenStore: tokenStore),
      );

      await authProvider.loadSavedSession();

      expect(authProvider.isAuthenticated, isTrue);
      expect(authProvider.autoLogoutNotice, isNull);
      expect(await tokenStore.getAccessToken(), 'new-access');
      expect(await tokenStore.getRefreshToken(), 'new-refresh');
      expect(tokenStore.clearCount, 0);
    },
  );

  test(
    'loadSavedSession recovers using refreshToken even when accessToken is missing',
    () async {
      final tokenStore = _InMemoryAuthTokenStore(
        accessToken: null,
        refreshToken: 'valid-refresh',
        user: {'id': 'u1', 'employeeId': 'emp-1', 'role': 'telecaller'},
      );

      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/auth/refresh')) {
          return http.Response(
            jsonEncode({
              'accessToken': 'recovered-access',
              'refreshToken': 'recovered-refresh',
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/attendance/app/device/register')) {
          return http.Response(jsonEncode({'status': 'BOUND'}), 200);
        }
        return http.Response(jsonEncode({'ok': true}), 200);
      });

      final apiClient = ApiClient(
        httpClient: mockClient,
        tokenStore: tokenStore,
        baseUrl: 'https://crm.truerootrealty.com/api',
      );
      final authProvider = AuthProvider(
        repository: AuthRepository(apiClient: apiClient, tokenStore: tokenStore),
      );

      await authProvider.loadSavedSession();

      expect(authProvider.isAuthenticated, isTrue);
      expect(await tokenStore.getAccessToken(), 'recovered-access');
      expect(await tokenStore.getRefreshToken(), 'recovered-refresh');
    },
  );

  test(
    'loadSavedSession logs out with notice when server rejects refresh (password change / HR reset / deactivated / 90d expiry)',
    () async {
      final tokenStore = _InMemoryAuthTokenStore(
        accessToken: 'old-access',
        refreshToken: 'revoked-refresh',
        user: {'id': 'u1', 'employeeId': 'emp-1', 'role': 'telecaller'},
      );

      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({'message': 'Session expired. Please login again.'}),
          401,
        );
      });

      final apiClient = ApiClient(
        httpClient: mockClient,
        tokenStore: tokenStore,
        baseUrl: 'https://crm.truerootrealty.com/api',
      );
      final authProvider = AuthProvider(
        repository: AuthRepository(apiClient: apiClient, tokenStore: tokenStore),
      );

      await authProvider.loadSavedSession();

      expect(authProvider.isAuthenticated, isFalse);
      expect(
        authProvider.autoLogoutNotice,
        'Session expired. Please login again.',
      );
      expect(await tokenStore.getAccessToken(), isNull);
      expect(await tokenStore.getRefreshToken(), isNull);
    },
  );

  test(
    'loadSavedSession preserves session when refresh fails due to transient server error',
    () async {
      final tokenStore = _InMemoryAuthTokenStore(
        accessToken: 'old-access',
        refreshToken: 'valid-refresh',
        user: {'id': 'u1', 'employeeId': 'emp-1', 'role': 'telecaller'},
      );

      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/auth/refresh')) {
          return http.Response(
            jsonEncode({'message': 'Temporary outage'}),
            503,
          );
        }
        return http.Response(jsonEncode({'status': 'BOUND'}), 200);
      });

      final apiClient = ApiClient(
        httpClient: mockClient,
        tokenStore: tokenStore,
        baseUrl: 'https://crm.truerootrealty.com/api',
      );
      final authProvider = AuthProvider(
        repository: AuthRepository(apiClient: apiClient, tokenStore: tokenStore),
      );

      await authProvider.loadSavedSession();

      expect(authProvider.isAuthenticated, isTrue);
      expect(authProvider.session?.refreshToken, 'valid-refresh');
      expect(tokenStore.clearCount, 0);
    },
  );

  test(
    'ApiClient refreshes once for concurrent 401s, saves both tokens, and retries',
    () async {
      final tokenStore = _InMemoryAuthTokenStore(
        accessToken: 'expired-access',
        refreshToken: 'refresh-v1',
      );
      var refreshCalls = 0;
      final refreshCompleter = Completer<void>();
      final beforeCount = ApiClient.sessionExpiredNotifier.value;

      final mockClient = MockClient((request) async {
        expect(request.headers['X-Client-App'], 'trueroot-attendance');
        expect(request.headers['X-Device-Id'], 'test-device-uuid-1234');
        if (request.url.path.endsWith('/auth/refresh')) {
          refreshCalls += 1;
          await refreshCompleter.future;
          return http.Response(
            jsonEncode({
              'accessToken': 'fresh-access',
              'refreshToken': 'refresh-v2',
            }),
            200,
          );
        }
        if (request.headers['Authorization'] == 'Bearer expired-access') {
          return http.Response(jsonEncode({'message': 'Expired'}), 401);
        }
        expect(request.headers['Authorization'], 'Bearer fresh-access');
        return http.Response(jsonEncode({'ok': true}), 200);
      });

      final apiClient = ApiClient(
        httpClient: mockClient,
        tokenStore: tokenStore,
        baseUrl: 'https://crm.truerootrealty.com/api',
      );

      final f1 = apiClient.get('/attendance/today');
      final f2 = apiClient.get('/holidays');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      refreshCompleter.complete();
      final responses = await Future.wait([f1, f2]);

      expect(refreshCalls, 1);
      expect(responses[0].statusCode, 200);
      expect(responses[1].statusCode, 200);
      expect(await tokenStore.getAccessToken(), 'fresh-access');
      expect(await tokenStore.getRefreshToken(), 'refresh-v2');
      expect(ApiClient.sessionExpiredNotifier.value, beforeCount);
    },
  );

  test(
    'ApiClient does NOT expire session when refresh fails transiently on 401',
    () async {
      final tokenStore = _InMemoryAuthTokenStore(
        accessToken: 'expired-access',
        refreshToken: 'refresh-v1',
      );
      final beforeCount = ApiClient.sessionExpiredNotifier.value;

      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/auth/refresh')) {
          return http.Response(
            jsonEncode({'message': 'Bad gateway'}),
            502,
          );
        }
        return http.Response(jsonEncode({'message': 'Expired'}), 401);
      });

      final apiClient = ApiClient(
        httpClient: mockClient,
        tokenStore: tokenStore,
        baseUrl: 'https://crm.truerootrealty.com/api',
      );

      await expectLater(
        () => apiClient.get('/attendance/today'),
        throwsA(isA<ApiException>()),
      );

      expect(tokenStore.clearCount, 0);
      expect(await tokenStore.getAccessToken(), 'expired-access');
      expect(await tokenStore.getRefreshToken(), 'refresh-v1');
      expect(ApiClient.sessionExpiredNotifier.value, beforeCount);
    },
  );

  test(
    'ApiClient expires session when refresh is rejected with 401',
    () async {
      final tokenStore = _InMemoryAuthTokenStore(
        accessToken: 'expired-access',
        refreshToken: 'revoked-refresh',
      );
      final beforeCount = ApiClient.sessionExpiredNotifier.value;

      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/auth/refresh')) {
          return http.Response(
            jsonEncode({'message': 'Refresh token revoked'}),
            401,
          );
        }
        return http.Response(jsonEncode({'message': 'Expired'}), 401);
      });

      final apiClient = ApiClient(
        httpClient: mockClient,
        tokenStore: tokenStore,
        baseUrl: 'https://crm.truerootrealty.com/api',
      );

      await expectLater(
        () => apiClient.get('/attendance/today'),
        throwsA(isA<ApiException>()),
      );

      expect(await tokenStore.getAccessToken(), isNull);
      expect(await tokenStore.getRefreshToken(), isNull);
      expect(ApiClient.sessionExpiredNotifier.value, beforeCount + 1);
    },
  );

  test(
    'ApiClient expires session when retry after successful refresh still returns 401',
    () async {
      final tokenStore = _InMemoryAuthTokenStore(
        accessToken: 'expired-access',
        refreshToken: 'refresh-v1',
      );
      final beforeCount = ApiClient.sessionExpiredNotifier.value;

      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/auth/refresh')) {
          return http.Response(
            jsonEncode({
              'accessToken': 'fresh-access',
              'refreshToken': 'refresh-v2',
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'message': 'Still unauthorized'}), 401);
      });

      final apiClient = ApiClient(
        httpClient: mockClient,
        tokenStore: tokenStore,
        baseUrl: 'https://crm.truerootrealty.com/api',
      );

      await expectLater(
        () => apiClient.get('/attendance/today'),
        throwsA(isA<ApiException>()),
      );

      expect(await tokenStore.getAccessToken(), isNull);
      expect(await tokenStore.getRefreshToken(), isNull);
      expect(ApiClient.sessionExpiredNotifier.value, beforeCount + 1);
    },
  );
}
