import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
import 'package:trueroot_attendance/data/repositories/attendance_repository.dart';
import 'package:trueroot_attendance/data/repositories/auth_repository.dart';
import 'package:trueroot_attendance/provider/auth_provider.dart';
import 'package:trueroot_attendance/services/device_identity_service.dart';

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
    DeviceIdentityService.instance.setTestIdentity(null);
  });

  tearDown(() {
    DeviceIdentityService.instance.setTestIdentity(null);
  });

  test(
    'attendanceDeviceId persists UUID across logout and attendanceHeaders matches contract',
    () async {
      final firstId = await DeviceIdentityService.instance.attendanceDeviceId();
      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ).hasMatch(firstId),
        isTrue,
      );

      final tokenStore = AuthTokenStore();
      await tokenStore.saveTokens(accessToken: 'jwt-1', refreshToken: 'ref-1');
      await tokenStore.clear();

      // Clear in-memory cache to verify persistence in storage after logout.
      DeviceIdentityService.instance.setTestIdentity(null);
      final afterLogoutId =
          await DeviceIdentityService.instance.attendanceDeviceId();
      expect(afterLogoutId, equals(firstId));

      final headers =
          await DeviceIdentityService.instance.attendanceHeaders('jwt-2');
      expect(headers['Authorization'], 'Bearer jwt-2');
      expect(headers['Content-Type'], 'application/json');
      expect(headers['X-Client-App'], 'trueroot-attendance');
      expect(headers['X-Device-Id'], firstId);
      expect(headers['X-App-Version'], '1.0.0');
    },
  );

  test(
    'login registers attendance device before punch-in/punch-out with identical X-Device-Id',
    () async {
      final tokenStore = _InMemoryAuthTokenStore();
      final callOrder = <String>[];
      final seenDeviceIds = <String, String?>{};
      Map<String, dynamic>? registerPayload;

      final mockClient = MockClient((request) async {
        final path = request.url.path;
        callOrder.add('${request.method} $path');
        seenDeviceIds[path] = request.headers['X-Device-Id'];

        if (path.endsWith('/auth/login')) {
          return http.Response(
            jsonEncode({
              'accessToken': 'jwt-login-1',
              'refreshToken': 'ref-login-1',
              'user': {
                'id': 'u1',
                'employeeId': 'emp-1',
                'role': 'telecaller',
              },
            }),
            200,
          );
        }
        if (path.endsWith('/attendance/app/device/register')) {
          expect(request.headers['Authorization'], 'Bearer jwt-login-1');
          expect(request.headers['X-Client-App'], 'trueroot-attendance');
          expect(request.headers['X-App-Version'], '1.0.0');
          registerPayload = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(jsonEncode({'status': 'BOUND'}), 201);
        }
        if (path.endsWith('/attendance/punch-in')) {
          expect(request.headers['Authorization'], 'Bearer jwt-login-1');
          expect(request.headers['X-Client-App'], 'trueroot-attendance');
          expect(request.headers['X-App-Version'], '1.0.0');
          return http.Response(jsonEncode({'ok': true}), 201);
        }
        if (path.endsWith('/attendance/punch-out')) {
          expect(request.headers['Authorization'], 'Bearer jwt-login-1');
          expect(request.headers['X-Client-App'], 'trueroot-attendance');
          expect(request.headers['X-App-Version'], '1.0.0');
          return http.Response(jsonEncode({'ok': true}), 200);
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
      final attendanceRepo = AttendanceRepository(apiClient: apiClient);

      final loginRes = await authProvider.login(
        email: 'anuraag@truerootrealty.com',
        password: 'secret',
      );
      expect(loginRes, isNotNull);
      expect(authProvider.isAuthenticated, isTrue);
      expect(authProvider.isAttendanceDeviceRegistered, isTrue);

      await attendanceRepo.punchIn(checkInImageUrl: 'https://cdn/selfie.jpg');
      await attendanceRepo.punchOut(checkOutImageUrl: 'https://cdn/out.jpg');

      expect(
        callOrder,
        equals([
          'POST /api/auth/login',
          'POST /api/attendance/app/device/register',
          'POST /api/attendance/punch-in',
          'POST /api/attendance/punch-out',
        ]),
      );

      final expectedDeviceId =
          await DeviceIdentityService.instance.attendanceDeviceId();
      expect(registerPayload?['deviceId'], expectedDeviceId);
      expect(registerPayload?['platform'], anyOf('ANDROID', 'IOS'));
      expect(registerPayload?['appVersion'], '1.0.0');

      expect(seenDeviceIds['/api/auth/login'], expectedDeviceId);
      expect(
        seenDeviceIds['/api/attendance/app/device/register'],
        expectedDeviceId,
      );
      expect(seenDeviceIds['/api/attendance/punch-in'], expectedDeviceId);
      expect(seenDeviceIds['/api/attendance/punch-out'], expectedDeviceId);
    },
  );

  test('verifyOtp registers attendance device before completing session', () async {
    final tokenStore = _InMemoryAuthTokenStore();
    final callOrder = <String>[];

    final mockClient = MockClient((request) async {
      callOrder.add('${request.method} ${request.url.path}');
      if (request.url.path.endsWith('/auth/login')) {
        return http.Response(
          jsonEncode({
            'requiresOtp': true,
            'identifier': 'anuraag@truerootrealty.com',
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/auth/otp/verify')) {
        return http.Response(
          jsonEncode({
            'accessToken': 'jwt-otp-1',
            'refreshToken': 'ref-otp-1',
            'user': {'id': 'u1', 'employeeId': 'emp-1', 'role': 'telecaller'},
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/attendance/app/device/register')) {
        expect(request.headers['Authorization'], 'Bearer jwt-otp-1');
        return http.Response(jsonEncode({'status': 'BOUND'}), 201);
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

    await authProvider.login(
      email: 'anuraag@truerootrealty.com',
      password: 'secret',
    );
    expect(authProvider.requiresOtp, isTrue);
    expect(authProvider.isAuthenticated, isFalse);

    await authProvider.verifyOtp(otp: '123456');
    expect(authProvider.isAuthenticated, isTrue);
    expect(authProvider.isAttendanceDeviceRegistered, isTrue);
    expect(
      callOrder,
      equals([
        'POST /api/auth/login',
        'POST /api/auth/otp/verify',
        'POST /api/attendance/app/device/register',
      ]),
    );
  });

  test(
    'loadSavedSession registers attendance device on app start when already logged in',
    () async {
      final tokenStore = _InMemoryAuthTokenStore(
        accessToken: 'jwt-saved',
        refreshToken: 'ref-saved',
        user: {'id': 'u1', 'employeeId': 'emp-1', 'role': 'telecaller'},
      );
      final callOrder = <String>[];

      final mockClient = MockClient((request) async {
        callOrder.add('${request.method} ${request.url.path}');
        if (request.url.path.endsWith('/auth/refresh')) {
          return http.Response(
            jsonEncode({
              'accessToken': 'jwt-refreshed',
              'refreshToken': 'ref-next',
              'user': {'id': 'u1', 'employeeId': 'emp-1', 'role': 'telecaller'},
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/attendance/app/device/register')) {
          expect(request.headers['Authorization'], 'Bearer jwt-refreshed');
          return http.Response(jsonEncode({'status': 'BOUND'}), 201);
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
      expect(authProvider.isAttendanceDeviceRegistered, isTrue);
      expect(
        callOrder,
        equals([
          'POST /api/auth/refresh',
          'POST /api/attendance/app/device/register',
        ]),
      );
    },
  );

  test(
    'login rejects and clears tokens when device register returns status != BOUND',
    () async {
      final tokenStore = _InMemoryAuthTokenStore();
      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/auth/login')) {
          return http.Response(
            jsonEncode({
              'accessToken': 'jwt-1',
              'refreshToken': 'ref-1',
              'user': {'id': 'u1', 'employeeId': 'emp-1', 'role': 'telecaller'},
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/attendance/app/device/register')) {
          return http.Response(
            jsonEncode({
              'status': 'CONFLICT',
              'message': 'Linked to another phone. HR must reset.',
            }),
            200,
          );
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

      final result = await authProvider.login(
        email: 'anuraag@truerootrealty.com',
        password: 'secret',
      );

      expect(result, isNull);
      expect(authProvider.isAuthenticated, isFalse);
      expect(authProvider.isAttendanceDeviceRegistered, isFalse);
      expect(
        authProvider.loginError,
        'Linked to another phone. HR must reset.',
      );
      expect(await tokenStore.getAccessToken(), isNull);
    },
  );

  test(
    'loadSavedSession clears session and records notice when device is linked to another phone',
    () async {
      final tokenStore = _InMemoryAuthTokenStore(
        accessToken: 'jwt-saved',
        refreshToken: 'ref-saved',
        user: {'id': 'u1', 'employeeId': 'emp-1', 'role': 'telecaller'},
      );
      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/auth/refresh')) {
          return http.Response(
            jsonEncode({
              'accessToken': 'jwt-refreshed',
              'refreshToken': 'ref-next',
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/attendance/app/device/register')) {
          return http.Response(
            jsonEncode({
              'status': 'BLOCKED',
              'message': 'Device bound to another phone, HR must reset.',
            }),
            200,
          );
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
      expect(authProvider.isAuthenticated, isFalse);
      expect(authProvider.isAttendanceDeviceRegistered, isFalse);
      expect(
        authProvider.autoLogoutNotice,
        'Device bound to another phone, HR must reset.',
      );
    },
  );
}
