import 'package:trueroot_attendance/app_config.dart';

class ApiConstants {
  const ApiConstants._();

  static const String baseUrl = String.fromEnvironment(
    'TRUROOT_ATTENDANCE_BASE_URL',
    defaultValue: AppConfig.apiBaseUrl,
  );

  static const Duration requestTimeout = Duration(seconds: 30);
}
