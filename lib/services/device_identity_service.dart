import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trueroot_attendance/app_config.dart';
import 'package:uuid/uuid.dart';

class DeviceIdentity {
  const DeviceIdentity({
    required this.deviceId,
    required this.platform,
    required this.deviceName,
    required this.deviceModel,
    required this.osVersion,
    required this.appVersion,
  });

  final String deviceId;
  final String platform;
  final String deviceName;
  final String deviceModel;
  final String osVersion;
  final String appVersion;

  Map<String, dynamic> toPayload() {
    return {
      'deviceId': deviceId,
      'platform': platform,
      'deviceName': deviceName,
      'deviceModel': deviceModel,
      'osVersion': osVersion,
      'appVersion': appVersion,
    };
  }
}

/// Provides a persistent, hardware-backed device identity for one-phone-per-employee
/// enforcement, API request headers, and FCM token registration.
class DeviceIdentityService {
  DeviceIdentityService._();

  static final DeviceIdentityService instance = DeviceIdentityService._();

  static const String _deviceIdStorageKey = 'attendance_device_id';
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();
  static const Uuid _uuid = Uuid();

  DeviceIdentity? _cached;

  @visibleForTesting
  void setTestIdentity(DeviceIdentity? identity) {
    _cached = identity;
  }

  /// Returns the persistent attendance device UUID stored in secure storage
  /// (never deleted on logout).
  Future<String> attendanceDeviceId() async {
    final identity = await getIdentity();
    return identity.deviceId;
  }

  /// Returns the standard headers required for attendance device registration,
  /// punch-in, and punch-out requests.
  Future<Map<String, String>> attendanceHeaders(String token) async {
    final identity = await getIdentity();
    return {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
      'X-Client-App': AppConfig.clientAppHeader,
      'X-Device-Id': identity.deviceId,
      'X-App-Version': identity.appVersion,
    };
  }

  Future<DeviceIdentity> getIdentity() async {
    if (_cached != null) return _cached!;

    var appVersion = '1.0.0';
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      if (packageInfo.version.trim().isNotEmpty) {
        appVersion = packageInfo.version.trim();
      }
    } catch (_) {}

    final deviceInfo = DeviceInfoPlugin();

    var platform = Platform.isIOS
        ? 'IOS'
        : Platform.isAndroid
        ? 'ANDROID'
        : Platform.operatingSystem.toUpperCase();
    var deviceName = 'Mobile Device';
    var deviceModel = 'Unknown';
    var osVersion = Platform.operatingSystemVersion;

    try {
      if (Platform.isAndroid) {
        final android = await deviceInfo.androidInfo;
        platform = 'ANDROID';
        deviceName = '${android.manufacturer} ${android.model}'.trim();
        deviceModel = android.model;
        osVersion = 'Android ${android.version.release}';
      } else if (Platform.isIOS) {
        final ios = await deviceInfo.iosInfo;
        platform = 'IOS';
        deviceName = ios.name.trim().isNotEmpty ? ios.name.trim() : ios.model;
        deviceModel = ios.utsname.machine;
        osVersion = '${ios.systemName} ${ios.systemVersion}';
      } else {
        deviceName = Platform.localHostname;
        deviceModel = Platform.operatingSystem;
      }
    } catch (_) {}

    final resolvedId = await _resolveOrPersistDeviceId();
    _cached = DeviceIdentity(
      deviceId: resolvedId,
      platform: platform,
      deviceName: deviceName.isEmpty ? 'Mobile Device' : deviceName,
      deviceModel: deviceModel.isEmpty ? 'Unknown' : deviceModel,
      osVersion: osVersion,
      appVersion: appVersion,
    );
    return _cached!;
  }

  Future<String> _resolveOrPersistDeviceId() async {
    try {
      final existing = await _secureStorage.read(key: _deviceIdStorageKey);
      if (existing != null && existing.trim().isNotEmpty) {
        return existing.trim();
      }
    } catch (_) {}

    final prefs = await SharedPreferences.getInstance();
    final prefExisting = prefs.getString(_deviceIdStorageKey);
    if (prefExisting != null && prefExisting.trim().isNotEmpty) {
      try {
        await _secureStorage.write(
          key: _deviceIdStorageKey,
          value: prefExisting.trim(),
        );
      } catch (_) {}
      return prefExisting.trim();
    }

    final created = _uuid.v4();
    try {
      await _secureStorage.write(key: _deviceIdStorageKey, value: created);
    } catch (_) {}
    await prefs.setString(_deviceIdStorageKey, created);
    return created;
  }
}
