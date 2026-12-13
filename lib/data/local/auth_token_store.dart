import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AuthTokenStore {
  static const String _accessTokenKey = 'truroot_access_token';
  static const String _refreshTokenKey = 'truroot_refresh_token';
  static const String _roleKey = 'truroot_user_role';
  static const String _sessionUserKey = 'truroot_session_user_json';
  static const String _loginUtcMillisKey = 'truroot_login_utc_ms';
  static const String _permissionsOnboardedKey =
      'truroot_attendance_permissions_onboarded';
  static const String _boundEmployeeIdKey =
      'truroot_attendance_bound_employee_id';

  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();

  Future<String?> getAccessToken() async {
    try {
      final secure = await _secureStorage.read(key: _accessTokenKey);
      if (secure != null && secure.isNotEmpty) return secure;
    } catch (_) {}
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString(_accessTokenKey);
  }

  Future<String?> getRefreshToken() async {
    try {
      final secure = await _secureStorage.read(key: _refreshTokenKey);
      if (secure != null && secure.isNotEmpty) return secure;
    } catch (_) {}
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString(_refreshTokenKey);
  }

  Future<String?> getCookieHeader() async {
    final accessToken = await getAccessToken();
    final refreshToken = await getRefreshToken();
    final cookies = <String>[];

    if (accessToken != null && accessToken.isNotEmpty) {
      cookies.add('accessToken=$accessToken');
    }
    if (refreshToken != null && refreshToken.isNotEmpty) {
      cookies.add('refreshToken=$refreshToken');
    }

    return cookies.isEmpty ? null : cookies.join('; ');
  }

  Future<void> saveTokens({String? accessToken, String? refreshToken}) async {
    final preferences = await SharedPreferences.getInstance();
    if (accessToken != null && accessToken.isNotEmpty) {
      try {
        await _secureStorage.write(key: _accessTokenKey, value: accessToken);
      } catch (_) {}
      await preferences.setString(_accessTokenKey, accessToken);
    }
    if (refreshToken != null && refreshToken.isNotEmpty) {
      try {
        await _secureStorage.write(key: _refreshTokenKey, value: refreshToken);
      } catch (_) {}
      await preferences.setString(_refreshTokenKey, refreshToken);
    }
  }

  Future<void> saveRole(String role) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_roleKey, role);
  }

  Future<String?> getRole() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString(_roleKey);
  }

  Future<void> saveSessionUser(Map<String, dynamic>? user) async {
    final preferences = await SharedPreferences.getInstance();
    if (user == null) {
      await preferences.remove(_sessionUserKey);
      return;
    }
    await preferences.setString(_sessionUserKey, jsonEncode(user));
  }

  Future<Map<String, dynamic>?> getSessionUser() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_sessionUserKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLoginTimestampUtc(DateTime utcTime) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setInt(
      _loginUtcMillisKey,
      utcTime.toUtc().millisecondsSinceEpoch,
    );
  }

  Future<DateTime?> getLoginTimestampUtc() async {
    final preferences = await SharedPreferences.getInstance();
    final ms = preferences.getInt(_loginUtcMillisKey);
    if (ms == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  Future<void> saveBoundEmployeeId(String employeeId) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_boundEmployeeIdKey, employeeId);
  }

  Future<String?> getBoundEmployeeId() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getString(_boundEmployeeIdKey);
  }

  Future<void> setPermissionsOnboarded(bool value) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_permissionsOnboardedKey, value);
  }

  Future<bool> isPermissionsOnboarded() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool(_permissionsOnboardedKey) ?? false;
  }

  Future<void> clear() async {
    try {
      await _secureStorage.delete(key: _accessTokenKey);
      await _secureStorage.delete(key: _refreshTokenKey);
    } catch (_) {}
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_accessTokenKey);
    await preferences.remove(_refreshTokenKey);
    await preferences.remove(_roleKey);
    await preferences.remove(_sessionUserKey);
    await preferences.remove(_loginUtcMillisKey);
  }
}
