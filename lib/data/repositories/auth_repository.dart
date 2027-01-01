import 'dart:io';

import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/data/api/api_debugger.dart';
import 'package:trueroot_attendance/data/api/api_exception.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
import 'package:trueroot_attendance/data/models/api_response.dart';
import 'package:trueroot_attendance/data/models/auth_models.dart';
import 'package:trueroot_attendance/services/device_identity_service.dart';

class AuthRepository {
  AuthRepository({ApiClient? apiClient, AuthTokenStore? tokenStore})
    : _apiClient = apiClient ?? ApiClient(tokenStore: tokenStore),
      _tokenStore = tokenStore ?? AuthTokenStore();

  final ApiClient _apiClient;
  final AuthTokenStore _tokenStore;

  Future<ApiResponse<AuthSession>> login(LoginRequest request) async {
    final response = await _apiClient.post(
      '/auth/login',
      body: request.toJson(),
      requiresAuth: false,
    );
    final session = AuthSession.fromJson(response.data);
    final cookieTokens = _tokensFromSetCookie(response.headers['set-cookie']);
    final resolved = session.copyWith(
      accessToken: session.accessToken ?? cookieTokens.accessToken,
      refreshToken: session.refreshToken ?? cookieTokens.refreshToken,
    );

    if (resolved.requiresOtp || !resolved.hasTokens) {
      return response.copyWithData(resolved);
    }

    await _tokenStore.saveTokens(
      accessToken: resolved.accessToken,
      refreshToken: resolved.refreshToken,
    );
    await _tokenStore.saveSessionUser(resolved.user);
    return response.copyWithData(resolved);
  }

  Future<ApiResponse<AuthSession>> verifyOtp(VerifyOtpRequest request) async {
    final response = await _apiClient.post(
      '/auth/otp/verify',
      body: request.toJson(),
      requiresAuth: false,
    );
    final session = AuthSession.fromJson(response.data);
    final cookieTokens = _tokensFromSetCookie(response.headers['set-cookie']);
    final resolved = session.copyWith(
      accessToken: session.accessToken ?? cookieTokens.accessToken,
      refreshToken: session.refreshToken ?? cookieTokens.refreshToken,
      requiresOtp: false,
    );
    if (resolved.hasTokens) {
      await _tokenStore.saveTokens(
        accessToken: resolved.accessToken,
        refreshToken: resolved.refreshToken,
      );
      await _tokenStore.saveSessionUser(resolved.user);
    }
    return response.copyWithData(resolved);
  }

  Future<ApiResponse<AuthSession>> resendOtp(LoginRequest request) {
    return login(request);
  }

  Future<ApiResponse<AuthSession>> refresh() async {
    final refreshToken = await _tokenStore.getRefreshToken();
    final response = await _apiClient.post(
      '/auth/refresh',
      body: refreshToken == null ? null : {'refreshToken': refreshToken},
      requiresAuth: false,
    );
    final session = AuthSession.fromJson(response.data);
    final cookieTokens = _tokensFromSetCookie(response.headers['set-cookie']);
    final resolvedAccess = session.accessToken ?? cookieTokens.accessToken;
    final resolvedRefresh = session.refreshToken ?? cookieTokens.refreshToken;
    await _tokenStore.saveTokens(
      accessToken: resolvedAccess,
      refreshToken: resolvedRefresh,
    );
    if (session.user != null) {
      await _tokenStore.saveSessionUser(session.user);
    }
    return response.copyWithData(
      session.copyWith(
        accessToken: resolvedAccess,
        refreshToken: resolvedRefresh,
      ),
    );
  }

  Future<ApiResponse<dynamic>> logout() async {
    try {
      return await _apiClient.post('/auth/logout');
    } finally {
      await _tokenStore.clear();
    }
  }

  /// Registers and binds this phone's persistent attendance device UUID via
  /// `POST /attendance/app/device/register`. Throws [ApiException] if the
  /// request fails or the server returns a status other than `BOUND`.
  Future<void> registerAttendanceDevice({String? accessToken}) async {
    final identity = await DeviceIdentityService.instance.getIdentity();
    final storedToken = await _tokenStore.getAccessToken();
    final fallbackToken = accessToken?.trim();
    final needsExplicitAuth =
        (storedToken == null || storedToken.isEmpty) &&
        fallbackToken != null &&
        fallbackToken.isNotEmpty;

    final response = await _apiClient.post(
      '/attendance/app/device/register',
      headers: needsExplicitAuth
          ? {HttpHeaders.authorizationHeader: 'Bearer $fallbackToken'}
          : null,
      body: {
        'deviceId': identity.deviceId,
        'platform': identity.platform == 'IOS' ? 'IOS' : 'ANDROID',
        'appVersion': identity.appVersion,
      },
    );

    String? status;
    String? message;
    final raw = response.data;
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      final nested = map['data'] is Map
          ? Map<String, dynamic>.from(map['data'] as Map)
          : null;
      status = (map['status'] ?? nested?['status'])
          ?.toString()
          .trim()
          .toUpperCase();
      message = (map['message'] ?? nested?['message'])?.toString().trim();
    }

    ApiDebugger.log(
      '⬅️ POST /attendance/app/device/register -> ${response.statusCode}, "status": "${status ?? ''}"',
    );

    if (status != 'BOUND') {
      throw ApiException(
        type: ApiExceptionType.forbidden,
        statusCode: response.statusCode,
        message: (message != null && message.isNotEmpty)
            ? message
            : 'This account is linked to another phone. HR must reset your device binding.',
        body: raw,
      );
    }
  }

  Future<String?> getAccessToken() => _tokenStore.getAccessToken();
  Future<String?> getRefreshToken() => _tokenStore.getRefreshToken();
  Future<Map<String, dynamic>?> getSavedUser() => _tokenStore.getSessionUser();
  Future<void> saveRole(String role) => _tokenStore.saveRole(role);
  Future<String?> getRole() => _tokenStore.getRole();
  Future<void> clearSession() => _tokenStore.clear();

  Future<void> saveLoginTimestampUtc(DateTime utcTime) =>
      _tokenStore.saveLoginTimestampUtc(utcTime);
  Future<DateTime?> getLoginTimestampUtc() =>
      _tokenStore.getLoginTimestampUtc();

  Future<void> saveBoundEmployeeId(String employeeId) =>
      _tokenStore.saveBoundEmployeeId(employeeId);
  Future<String?> getBoundEmployeeId() => _tokenStore.getBoundEmployeeId();

  _CookieTokens _tokensFromSetCookie(String? setCookie) {
    if (setCookie == null || setCookie.isEmpty) {
      return const _CookieTokens();
    }

    return _CookieTokens(
      accessToken: _cookieValue(setCookie, 'accessToken'),
      refreshToken: _cookieValue(setCookie, 'refreshToken'),
    );
  }

  String? _cookieValue(String setCookie, String name) {
    final match = RegExp('(?:^|,\\s*)$name=([^;]+)').firstMatch(setCookie);
    return match?.group(1);
  }
}

class _CookieTokens {
  const _CookieTokens({this.accessToken, this.refreshToken});

  final String? accessToken;
  final String? refreshToken;
}
