import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/models/api_response.dart';
import 'package:trueroot_attendance/data/models/auth_models.dart';
import 'package:trueroot_attendance/data/repositories/auth_repository.dart';
import 'package:trueroot_attendance/data/repositories/notification_repository.dart';
import 'package:trueroot_attendance/provider/api_provider_base.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/services/auto_logout_service.dart';
import 'package:trueroot_attendance/services/device_identity_service.dart';
import 'package:trueroot_attendance/services/push_notification_service.dart';

enum UserRole { owner, telecaller, fieldExecutive, backendExe, hr }

typedef BeforeLogoutHandoffCallback =
    Future<CallingLogoutHandoffResult> Function(String? employeeId);

class AuthProvider extends ApiProviderBase {
  AuthProvider({
    AuthRepository? repository,
    this.beforeLogoutHandoff,
  }) : _repository = repository ?? AuthRepository();

  final AuthRepository _repository;
  BeforeLogoutHandoffCallback? beforeLogoutHandoff;
  UserRole _role = UserRole.telecaller;
  AuthSession? _session;
  String? _loginValidationError;
  String? _logoutError;
  String? _autoLogoutNotice;
  OtpChallenge? _otpChallenge;
  LoginRequest? _pendingLoginRequest;
  bool _attendanceDeviceRegistered = false;

  UserRole get role => _role;
  AuthSession? get session => _session;
  OtpChallenge? get otpChallenge => _otpChallenge;
  bool get isAuthenticated => _session?.hasTokens ?? false;
  bool get isAttendanceDeviceRegistered => _attendanceDeviceRegistered;
  bool get requiresOtp => _otpChallenge != null;
  String? get loginError => _loginValidationError ?? error;
  String? get logoutError => _logoutError ?? error;
  String? get autoLogoutNotice => _autoLogoutNotice;

  void setBeforeLogoutHandoff(BeforeLogoutHandoffCallback? callback) {
    beforeLogoutHandoff = callback;
  }

  void clearAutoLogoutNotice() {
    if (_autoLogoutNotice == null) return;
    _autoLogoutNotice = null;
    notifyListeners();
  }

  String? get currentUserId {
    final user = _session?.user;
    if (user == null) return null;
    for (final key in const ['id', '_id', 'userId']) {
      final candidate = user[key]?.toString().trim() ?? '';
      if (candidate.isNotEmpty) return candidate;
    }
    if (user['employee'] is Map) {
      final emp = Map<String, dynamic>.from(user['employee'] as Map);
      for (final key in const ['id', '_id', 'userId']) {
        final candidate = emp[key]?.toString().trim() ?? '';
        if (candidate.isNotEmpty) return candidate;
      }
    }
    return null;
  }

  String? get currentEmployeeId {
    final user = _session?.user;
    if (user == null) return null;
    for (final key in const [
      'employeeId',
      'employee_id',
      'fieldExecutiveId',
      'assignedToId',
    ]) {
      final candidate = user[key]?.toString().trim() ?? '';
      if (candidate.isNotEmpty) return candidate;
    }
    if (user['employee'] is Map) {
      final emp = Map<String, dynamic>.from(user['employee'] as Map);
      for (final key in const ['id', '_id', 'employeeId', 'employee_id']) {
        final candidate = emp[key]?.toString().trim() ?? '';
        if (candidate.isNotEmpty) return candidate;
      }
    }
    return currentUserId;
  }

  String? get currentUserName {
    final user = _session?.user;
    if (user == null) return null;
    final candidates = [
      user['name'],
      user['fullName'],
      '${user['firstName'] ?? ''} ${user['lastName'] ?? ''}'.trim(),
      if (user['employee'] is Map) ...[
        user['employee']['name'],
        user['employee']['fullName'],
        '${user['employee']['firstName'] ?? ''} ${user['employee']['lastName'] ?? ''}'
            .trim(),
      ],
    ];
    for (final candidate in candidates) {
      final text = candidate?.toString().trim() ?? '';
      if (text.isNotEmpty && text != 'null null') return text;
    }
    return null;
  }

  Future<ApiResponse<AuthSession>?> login({
    String? email,
    String? mobile,
    required String password,
  }) async {
    _loginValidationError = null;
    _autoLogoutNotice = null;
    final identifier = (email ?? mobile ?? '').trim();
    if (identifier.isEmpty || password.isEmpty) {
      _loginValidationError = 'Please enter your email/mobile and password.';
      notifyListeners();
      return null;
    }

    final identity = await DeviceIdentityService.instance.getIdentity();
    final request = _buildLoginRequest(
      identifier: identifier,
      password: password,
      identity: identity,
    );

    final response = await runApiRequest(() async {
      final loginResponse = await _repository.login(request);
      final session = loginResponse.data;
      if (!session.requiresOtp && session.hasTokens) {
        await _registerAttendanceDeviceForLogin(session);
      }
      return loginResponse;
    });
    final session = response?.data;
    if (session == null) {
      notifyListeners();
      return null;
    }

    if (session.requiresOtp) {
      _pendingLoginRequest = request;
      _otpChallenge =
          session.otpChallenge ??
          OtpChallenge(
            identifier: request.email ?? request.mobile ?? identifier,
            deliveryTarget: 'your registered phone',
            expiresInSeconds: 300,
            resendAfterSeconds: 60,
            message: response?.message,
          );
      _session = null;
      notifyListeners();
      return response;
    }

    await _completeAuthenticatedSession(session);
    return response;
  }

  Future<ApiResponse<AuthSession>?> verifyOtp({required String otp}) async {
    _loginValidationError = null;
    final challenge = _otpChallenge;
    final identifier = challenge?.identifier.trim() ?? '';
    if (identifier.isEmpty) {
      _loginValidationError = 'OTP session expired. Please login again.';
      notifyListeners();
      return null;
    }
    if (otp.trim().length != 6) {
      _loginValidationError = 'Please enter the 6-digit OTP.';
      notifyListeners();
      return null;
    }

    final identity = await DeviceIdentityService.instance.getIdentity();
    final response = await runApiRequest(() async {
      final verifyResponse = await _repository.verifyOtp(
        VerifyOtpRequest(
          identifier: identifier,
          otp: otp.trim(),
          deviceId: identity.deviceId,
          deviceName: identity.deviceName,
          platform: identity.platform,
        ),
      );
      final session = verifyResponse.data;
      if (session.hasTokens) {
        await _registerAttendanceDeviceForLogin(session);
      }
      return verifyResponse;
    });
    final session = response?.data;
    if (session == null || !session.hasTokens) {
      notifyListeners();
      return null;
    }

    _otpChallenge = null;
    _pendingLoginRequest = null;
    await _completeAuthenticatedSession(session);
    return response;
  }

  Future<ApiResponse<AuthSession>?> resendOtp() async {
    _loginValidationError = null;
    final pending = _pendingLoginRequest;
    if (pending == null) {
      _loginValidationError = 'OTP session expired. Please login again.';
      notifyListeners();
      return null;
    }

    final response = await runApiRequest(() async {
      final resendResponse = await _repository.resendOtp(pending);
      final session = resendResponse.data;
      if (!session.requiresOtp && session.hasTokens) {
        await _registerAttendanceDeviceForLogin(session);
      }
      return resendResponse;
    });
    final session = response?.data;
    if (session == null) {
      notifyListeners();
      return null;
    }

    if (session.requiresOtp) {
      _otpChallenge =
          session.otpChallenge ??
          OtpChallenge(
            identifier: pending.email ?? pending.mobile ?? '',
            deliveryTarget:
                _otpChallenge?.deliveryTarget ?? 'your registered phone',
            expiresInSeconds: 300,
            resendAfterSeconds: 60,
            message: response?.message,
          );
      notifyListeners();
      return response;
    }

    if (session.hasTokens) {
      _otpChallenge = null;
      _pendingLoginRequest = null;
      await _completeAuthenticatedSession(session);
    }
    return response;
  }

  void clearOtpChallenge() {
    _otpChallenge = null;
    _pendingLoginRequest = null;
    _loginValidationError = null;
    notifyListeners();
  }

  LoginRequest _buildLoginRequest({
    required String identifier,
    required String password,
    required DeviceIdentity identity,
  }) {
    if (identifier.contains('@')) {
      return LoginRequest(
        email: identifier,
        password: password,
        deviceId: identity.deviceId,
        deviceName: identity.deviceName,
        platform: identity.platform,
      );
    }
    return LoginRequest(
      mobile: identifier.replaceAll(RegExp(r'\s+'), ''),
      password: password,
      deviceId: identity.deviceId,
      deviceName: identity.deviceName,
      platform: identity.platform,
    );
  }

  Future<void> _registerAttendanceDeviceForLogin(AuthSession session) async {
    try {
      await _repository.registerAttendanceDevice(
        accessToken: session.accessToken,
      );
      _attendanceDeviceRegistered = true;
    } catch (_) {
      _attendanceDeviceRegistered = false;
      await _repository.clearSession();
      rethrow;
    }
  }

  Future<bool> ensureAttendanceDeviceRegistered() async {
    if (_attendanceDeviceRegistered) return true;
    if (!isAuthenticated) return false;
    final result = await runApiRequest(() async {
      await _repository.registerAttendanceDevice(
        accessToken: _session?.accessToken,
      );
      _attendanceDeviceRegistered = true;
      return const ApiResponse<bool>(statusCode: 200, data: true);
    });
    return result?.data ?? false;
  }

  Future<void> _completeAuthenticatedSession(AuthSession session) async {
    _session = session;
    final nowUtc = DateTime.now().toUtc();
    await _repository.saveLoginTimestampUtc(nowUtc);
    final empId = currentEmployeeId;
    if (empId != null && empId.isNotEmpty) {
      await _repository.saveBoundEmployeeId(empId);
    }
    final authenticatedRole = _roleFromSession();
    if (authenticatedRole != null) {
      _role = authenticatedRole;
      await _repository.saveRole(_role.name);
    }
    notifyListeners();
  }

  Future<void> loadSavedSession() async {
    final results = await Future.wait([
      _repository.getAccessToken(),
      _repository.getRole(),
      _repository.getSavedUser(),
      _repository.getLoginTimestampUtc(),
    ]);
    final token = results[0] as String?;
    final savedRole = results[1] as String?;
    final savedUser = results[2] as Map<String, dynamic>?;
    final loginUtc = results[3] as DateTime?;

    if (token == null || token.isEmpty) {
      _session = null;
      notifyListeners();
      return;
    }

    if (loginUtc != null &&
        AutoLogoutService.hasCrossedCutoff(loginUtc: loginUtc)) {
      _autoLogoutNotice =
          'Your session expired at 7:30 PM IST. Please sign in again.';
      await clearSession();
      return;
    }

    _role = _parseRole(savedRole) ?? _role;

    try {
      final refreshResponse = await _repository.refresh();
      if (refreshResponse.data.hasTokens) {
        final refreshed = refreshResponse.data;
        _session = refreshed.user != null
            ? refreshed
            : refreshed.copyWith(user: savedUser);
        _syncRoleFromSession();
        await _repository.saveRole(_role.name);
        if (loginUtc == null) {
          await _repository.saveLoginTimestampUtc(DateTime.now().toUtc());
        }
      } else {
        await clearSession();
        return;
      }
    } on ApiException catch (e) {
      if (e.statusCode == 401 ||
          e.statusCode == 403 ||
          e.type == ApiExceptionType.unauthorized) {
        await clearSession();
        return;
      }
      _session = AuthSession(accessToken: token, user: savedUser);
    } catch (_) {
      await clearSession();
      return;
    }

    final activeToken = _session?.accessToken ?? token;
    try {
      await _repository.registerAttendanceDevice(accessToken: activeToken);
      _attendanceDeviceRegistered = true;
    } on ApiException catch (e) {
      _attendanceDeviceRegistered = false;
      if (e.statusCode == 401 ||
          e.statusCode == 403 ||
          e.statusCode == 409 ||
          e.type == ApiExceptionType.unauthorized ||
          e.type == ApiExceptionType.forbidden ||
          e.type == ApiExceptionType.conflict) {
        _autoLogoutNotice = e.message;
        await clearSession();
        return;
      }
    } catch (_) {
      _attendanceDeviceRegistered = false;
    }

    notifyListeners();
  }

  /// Checks whether the current active session has crossed the 7:30 PM IST
  /// cutoff and logs out automatically if so.
  Future<bool> checkDailyCutoffAndLogoutIfNeeded() async {
    if (!isAuthenticated) return false;
    final loginUtc = await _repository.getLoginTimestampUtc();
    if (loginUtc != null &&
        AutoLogoutService.hasCrossedCutoff(loginUtc: loginUtc)) {
      await performAutoLogoutAtCutoff();
      return true;
    }
    return false;
  }

  Future<void> performAutoLogoutAtCutoff() async {
    if (!isAuthenticated) return;
    if (beforeLogoutHandoff != null) {
      try {
        await beforeLogoutHandoff!(currentEmployeeId);
      } catch (_) {}
    }
    _autoLogoutNotice =
        'Daily automatic logout triggered at 7:30 PM IST. Please sign in again.';
    await clearSession();
  }

  Future<ApiResponse<dynamic>?> logout({bool force = false}) async {
    _logoutError = null;
    if (isAuthenticated && beforeLogoutHandoff != null) {
      final handoff = await beforeLogoutHandoff!(currentEmployeeId);
      if (!handoff.succeeded && !force) {
        _logoutError =
            handoff.errorMessage ??
            'Unable to finish call sync and release this device before logout.';
        notifyListeners();
        return null;
      }
    }
    await _unregisterPushToken();
    final response = await runApiRequest(_repository.logout);
    _session = null;
    _otpChallenge = null;
    _pendingLoginRequest = null;
    _attendanceDeviceRegistered = false;
    notifyListeners();
    return response;
  }

  Future<void> clearSession() async {
    await _unregisterPushToken();
    await _repository.clearSession();
    _session = null;
    _otpChallenge = null;
    _pendingLoginRequest = null;
    _attendanceDeviceRegistered = false;
    notifyListeners();
  }

  bool _syncRoleFromSession() {
    final resolvedRole = _roleFromSession();
    if (resolvedRole != null) {
      _role = resolvedRole;
      return true;
    }
    return false;
  }

  UserRole? _roleFromSession() {
    final sessionRole = _findRole(_session?.user) ?? _findRole(_session?.raw);
    return _parseRole(sessionRole);
  }

  String? _findRole(Object? value, [int depth = 0]) {
    if (value == null || depth > 5) return null;
    if (value is Map) {
      const roleKeys = [
        'role',
        'roleName',
        'role_name',
        'userRole',
        'user_role',
        'employeeRole',
        'employee_role',
      ];
      for (final key in roleKeys) {
        final role = value[key];
        if (role is String && role.trim().isNotEmpty) return role;
        if (role is Map) {
          final name = role['name'] ?? role['title'] ?? role['slug'];
          if (name != null && name.toString().trim().isNotEmpty) {
            return name.toString();
          }
        }
      }
      for (final nestedKey in const [
        'user',
        'employee',
        'profile',
        'data',
        'result',
      ]) {
        final role = _findRole(value[nestedKey], depth + 1);
        if (role != null) return role;
      }
    }
    return null;
  }

  UserRole? _parseRole(String? value) {
    final normalized = value?.trim().toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9]'),
      '',
    );
    switch (normalized) {
      case 'owner':
      case 'admin':
      case 'administrator':
        return UserRole.owner;
      case 'telecaller':
      case 'telecalling':
      case 'caller':
        return UserRole.telecaller;
      case 'fieldexecutive':
      case 'fieldagent':
      case 'salesagent':
      case 'salesexecutive':
      case 'executive':
        return UserRole.fieldExecutive;
      case 'backend':
      case 'backendexe':
      case 'backendexecutive':
      case 'backoffice':
        return UserRole.backendExe;
      case 'hr':
      case 'hrexecutive':
      case 'hrmanager':
      case 'humanresources':
        return UserRole.hr;
      default:
        return null;
    }
  }

  Future<void> _unregisterPushToken() async {
    try {
      await PushNotificationService.instance.unregisterToken(
        unregisterToken: (token) async {
          await NotificationRepository().unregisterDeviceToken(token);
        },
      );
    } catch (_) {
      // Ignore if Firebase/push notifications are unavailable in this runtime.
    }
  }
}
