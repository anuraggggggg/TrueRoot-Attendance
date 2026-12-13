import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';

class AttendancePunchLocation {
  const AttendancePunchLocation({
    required this.latitude,
    required this.longitude,
    this.address,
  });

  final double latitude;
  final double longitude;
  final String? address;

  Map<String, dynamic> toPunchInPayload() {
    return {
      if (address != null && address!.trim().isNotEmpty)
        'checkInLocationAddress': address!.trim(),
      'checkInLatitude': latitude,
      'checkInLongitude': longitude,
    };
  }

  Map<String, dynamic> toPunchOutPayload() {
    return {
      if (address != null && address!.trim().isNotEmpty)
        'checkOutLocationAddress': address!.trim(),
      'checkOutLatitude': latitude,
      'checkOutLongitude': longitude,
    };
  }
}

class AttendanceLocationResult {
  const AttendanceLocationResult._({
    this.location,
    this.error,
    this.isPermanentlyDenied = false,
  });

  final AttendancePunchLocation? location;
  final String? error;
  final bool isPermanentlyDenied;

  bool get isSuccess => location != null;

  factory AttendanceLocationResult.success(AttendancePunchLocation location) {
    return AttendanceLocationResult._(location: location);
  }

  factory AttendanceLocationResult.failure(
    String message, {
    bool isPermanentlyDenied = false,
  }) {
    return AttendanceLocationResult._(
      error: message,
      isPermanentlyDenied: isPermanentlyDenied,
    );
  }
}

class AttendanceLocationService {
  const AttendanceLocationService();

  Future<AttendanceLocationResult> currentPunchLocation() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return AttendanceLocationResult.failure(
        'Turn on device location services to punch in or out.',
      );
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      return AttendanceLocationResult.failure(
        'Foreground location permission is required to verify your punch location.',
      );
    }
    if (permission == LocationPermission.deniedForever) {
      return AttendanceLocationResult.failure(
        'Location permission is permanently denied. Enable it in device Settings.',
        isPermanentlyDenied: true,
      );
    }

    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      return AttendanceLocationResult.success(
        AttendancePunchLocation(
          latitude: position.latitude,
          longitude: position.longitude,
          address: await _addressFor(position),
        ),
      );
    } catch (_) {
      return AttendanceLocationResult.failure(
        'Unable to read your current location. Please try again.',
      );
    }
  }

  Future<String?> _addressFor(Position position) async {
    try {
      final placemarks = await Geocoding()
          .placemarkFromCoordinates(position.latitude, position.longitude)
          .timeout(const Duration(seconds: 8));
      if (placemarks.isEmpty) return null;
      final place = placemarks.first;
      final parts = [
        place.name,
        place.subLocality,
        place.locality,
        place.subAdministrativeArea,
        place.administrativeArea,
        place.postalCode,
      ];
      final uniqueParts = <String>[];
      for (final part in parts) {
        final value = part?.trim();
        if (value == null || value.isEmpty) continue;
        if (!uniqueParts.contains(value)) uniqueParts.add(value);
      }
      return uniqueParts.isEmpty ? null : uniqueParts.join(', ');
    } catch (_) {
      return null;
    }
  }
}
