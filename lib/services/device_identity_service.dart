import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

  static const String _deviceIdStorageKey = 'trueroot_attendance_device_id';
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();
  static const Uuid _uuid = Uuid();

  DeviceIdentity? _cached;

  Future<DeviceIdentity> getIdentity() async {
    if (_cached != null) return _cached!;

    final packageInfo = await PackageInfo.fromPlatform();
    final deviceInfo = DeviceInfoPlugin();

    String platform;
    String deviceName;
    String deviceModel;
    String osVersion;
    String? hardwareId;

    if (Platform.isAndroid) {
      final android = await deviceInfo.androidInfo;
      platform = 'ANDROID';
      deviceName = '${android.manufacturer} ${android.model}'.trim();
      deviceModel = android.model;
      osVersion = 'Android ${android.version.release}';
      final candidate = android.id.trim();
      if (candidate.isNotEmpty) {
        hardwareId = candidate;
      }
    } else if (Platform.isIOS) {
      final ios = await deviceInfo.iosInfo;
      platform = 'IOS';
      deviceName = ios.name.trim().isNotEmpty ? ios.name.trim() : ios.model;
      deviceModel = ios.utsname.machine;
      osVersion = '${ios.systemName} ${ios.systemVersion}';
      final candidate = ios.identifierForVendor?.trim();
      if (candidate != null && candidate.isNotEmpty) {
        hardwareId = candidate;
      }
    } else {
      platform = Platform.operatingSystem.toUpperCase();
      deviceName = Platform.localHostname;
      deviceModel = Platform.operatingSystem;
      osVersion = Platform.operatingSystemVersion;
    }

    final resolvedId = await _resolveOrPersistDeviceId(hardwareId);
    _cached = DeviceIdentity(
      deviceId: resolvedId,
      platform: platform,
      deviceName: deviceName.isEmpty ? 'Mobile Device' : deviceName,
      deviceModel: deviceModel.isEmpty ? 'Unknown' : deviceModel,
      osVersion: osVersion,
      appVersion: packageInfo.version,
    );
    return _cached!;
  }

  Future<String> _resolveOrPersistDeviceId(String? hardwareId) async {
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

    final created = (hardwareId != null && hardwareId.isNotEmpty)
        ? '$hardwareId-${_uuid.v4().substring(0, 8)}'
        : _uuid.v4();
    try {
      await _secureStorage.write(key: _deviceIdStorageKey, value: created);
    } catch (_) {}
    await prefs.setString(_deviceIdStorageKey, created);
    return created;
  }
}
