import 'dart:io';

import 'package:permission_handler/permission_handler.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';
import 'package:trueroot_attendance/data/local/calling_local_store.dart';

typedef PhonePermissionRequester = Future<PermissionStatus> Function();
typedef PhonePermissionStatusReader = Future<PermissionStatus> Function();

class AppPermissionSummary {
  const AppPermissionSummary({
    required this.camera,
    required this.location,
    required this.notification,
    this.phone,
  });

  final PermissionStatus camera;
  final PermissionStatus location;
  final PermissionStatus notification;
  final PermissionStatus? phone;

  bool get allGranted =>
      camera.isGranted &&
      (location.isGranted || location.isLimited) &&
      (notification.isGranted || notification.isProvisional);

  bool get phoneGranted => phone != null && phone!.isGranted;

  bool get anyPermanentlyDenied =>
      camera.isPermanentlyDenied ||
      location.isPermanentlyDenied ||
      notification.isPermanentlyDenied ||
      (phone?.isPermanentlyDenied ?? false);
}

/// Coordinates initial permission setup for Camera, foreground Location
/// (`locationWhenInUse`), Notifications, and notice-gated Android phone/call-log
/// permissions.
class PermissionOnboardingService {
  PermissionOnboardingService({
    AuthTokenStore? tokenStore,
    CallingLocalStore? callingLocalStore,
    this.phonePermissionRequester,
    this.phonePermissionStatusReader,
    bool Function()? isAndroidPlatform,
  }) : _tokenStore = tokenStore ?? AuthTokenStore(),
       _callingLocalStore = callingLocalStore ?? CallingLocalStore(),
       _isAndroidPlatform = isAndroidPlatform ?? (() => Platform.isAndroid);

  final AuthTokenStore _tokenStore;
  final CallingLocalStore _callingLocalStore;
  final PhonePermissionRequester? phonePermissionRequester;
  final PhonePermissionStatusReader? phonePermissionStatusReader;
  final bool Function() _isAndroidPlatform;

  static final PermissionOnboardingService instance =
      PermissionOnboardingService();

  Future<AppPermissionSummary> checkAll() async {
    final results = await Future.wait([
      Permission.camera.status,
      Permission.locationWhenInUse.status,
      Permission.notification.status,
      checkPhoneAndCallLogPermission(),
    ]);
    return AppPermissionSummary(
      camera: results[0],
      location: results[1],
      notification: results[2],
      phone: results[3],
    );
  }

  Future<PermissionStatus> checkPhoneAndCallLogPermission() async {
    if (phonePermissionStatusReader != null) {
      return phonePermissionStatusReader!();
    }
    if (!_isAndroidPlatform()) {
      return PermissionStatus.granted;
    }
    return Permission.phone.status;
  }

  /// Requests Camera, foreground Location, and Notifications together in a
  /// single onboarding pass. Never requests Android phone/call-log permissions
  /// here; those require explicit company-phone call-logging notice first.
  Future<AppPermissionSummary> requestAllRequired() async {
    final statuses = await <Permission>[
      Permission.camera,
      Permission.locationWhenInUse,
      Permission.notification,
    ].request();

    await _tokenStore.setPermissionsOnboarded(true);

    return AppPermissionSummary(
      camera: statuses[Permission.camera] ?? await Permission.camera.status,
      location:
          statuses[Permission.locationWhenInUse] ??
          await Permission.locationWhenInUse.status,
      notification:
          statuses[Permission.notification] ??
          await Permission.notification.status,
      phone: await checkPhoneAndCallLogPermission(),
    );
  }

  /// Requests Android phone and call-log permissions (`Permission.phone`,
  /// backed by `READ_PHONE_STATE` and `READ_CALL_LOG` in AndroidManifest).
  ///
  /// Throws [StateError] if the mandatory company-phone call-logging notice has
  /// not yet been acknowledged and persisted with an installation UUID.
  Future<PermissionStatus> requestPhoneAndCallLogPermissions({
    CallingLocalStore? callingLocalStore,
  }) async {
    final store = callingLocalStore ?? _callingLocalStore;
    final acknowledged = await store.isCompanyCallLoggingAcknowledged();
    final installationId = await store.getInstallationId();
    if (!acknowledged || installationId == null || installationId.isEmpty) {
      throw StateError(
        'Mandatory company-phone call-logging notice must be acknowledged '
        'and an installation UUID persisted before requesting Android '
        'phone/call-log permissions.',
      );
    }

    if (phonePermissionRequester != null) {
      return phonePermissionRequester!();
    }
    if (!_isAndroidPlatform()) {
      return PermissionStatus.granted;
    }
    return Permission.phone.request();
  }

  Future<bool> shouldShowOnboarding() async {
    final alreadyOnboarded = await _tokenStore.isPermissionsOnboarded();
    if (alreadyOnboarded) return false;
    final summary = await checkAll();
    if (summary.allGranted) {
      await _tokenStore.setPermissionsOnboarded(true);
      return false;
    }
    return true;
  }

  Future<void> markOnboarded() => _tokenStore.setPermissionsOnboarded(true);

  Future<bool> openDeviceSettings() => openAppSettings();
}
