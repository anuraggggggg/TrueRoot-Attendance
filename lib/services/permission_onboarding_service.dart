import 'package:permission_handler/permission_handler.dart';
import 'package:trueroot_attendance/data/local/auth_token_store.dart';

class AppPermissionSummary {
  const AppPermissionSummary({
    required this.camera,
    required this.location,
    required this.notification,
  });

  final PermissionStatus camera;
  final PermissionStatus location;
  final PermissionStatus notification;

  bool get allGranted =>
      camera.isGranted &&
      (location.isGranted || location.isLimited) &&
      (notification.isGranted || notification.isProvisional);

  bool get anyPermanentlyDenied =>
      camera.isPermanentlyDenied ||
      location.isPermanentlyDenied ||
      notification.isPermanentlyDenied;
}

/// Coordinates the one-time initial permission setup for Camera, foreground
/// Location (`locationWhenInUse`), and Notifications.
class PermissionOnboardingService {
  PermissionOnboardingService({AuthTokenStore? tokenStore})
    : _tokenStore = tokenStore ?? AuthTokenStore();

  final AuthTokenStore _tokenStore;

  static final PermissionOnboardingService instance =
      PermissionOnboardingService();

  Future<AppPermissionSummary> checkAll() async {
    final results = await Future.wait([
      Permission.camera.status,
      Permission.locationWhenInUse.status,
      Permission.notification.status,
    ]);
    return AppPermissionSummary(
      camera: results[0],
      location: results[1],
      notification: results[2],
    );
  }

  /// Requests Camera, foreground Location, and Notifications together in a
  /// single onboarding pass (sequential OS dialogs on iOS/Android where needed).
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
    );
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
