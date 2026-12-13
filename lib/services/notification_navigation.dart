import 'dart:convert';

import 'package:trueroot_attendance/router/app_router.dart';

class NotificationDestination {
  const NotificationDestination({
    required this.route,
    this.notificationId,
    this.tabIndex,
  });

  final String route;
  final String? notificationId;
  final int? tabIndex;
}

class NotificationNavigationResolver {
  static NotificationDestination resolve(Map<String, dynamic> payload) {
    final details = _mapValue(payload['details']);

    final notificationId =
        _firstString(payload, const ['notificationId', 'notification_id', 'id']) ??
        _firstString(details, const ['notificationId', 'notification_id', 'id']);

    final rawDestination =
        _firstString(payload, const ['destination', 'dest', 'type']) ??
        _firstString(details, const ['destination', 'dest', 'type']) ??
        _extractDestinationFromPath(payload, details) ??
        _extractDestinationFromText(payload, details);

    final normalized = (rawDestination ?? '').trim().toLowerCase().replaceAll('_', '-');

    if (normalized.contains('leave')) {
      return NotificationDestination(
        route: AppRouter.leaves,
        notificationId: notificationId,
        tabIndex: 0,
      );
    }
    if (normalized.contains('holiday')) {
      return NotificationDestination(
        route: AppRouter.holidays,
        notificationId: notificationId,
        tabIndex: 1,
      );
    }
    if (normalized.contains('payslip') || normalized.contains('payroll')) {
      return NotificationDestination(
        route: AppRouter.payslips,
        notificationId: notificationId,
        tabIndex: 2,
      );
    }
    if (normalized.contains('attendance') || normalized.contains('punch')) {
      return NotificationDestination(
        route: AppRouter.dashboard,
        notificationId: notificationId,
      );
    }

    return NotificationDestination(
      route: AppRouter.notifications,
      notificationId: notificationId,
    );
  }

  static String? _extractDestinationFromPath(
    Map<String, dynamic> payload,
    Map<String, dynamic> details,
  ) {
    final path =
        _firstString(payload, const ['mobilePath', 'mobile_path', 'route']) ??
        _firstString(details, const ['mobilePath', 'mobile_path', 'route']) ??
        _firstString(payload, const ['deepLink', 'deep_link']) ??
        _firstString(details, const ['deepLink', 'deep_link']);
    if (path == null) return null;
    final normalized = path.toLowerCase();
    if (normalized.contains('leave')) return 'leave';
    if (normalized.contains('holiday')) return 'holiday';
    if (normalized.contains('payslip') || normalized.contains('payroll')) {
      return 'payslip';
    }
    if (normalized.contains('attendance')) return 'attendance';
    return null;
  }

  static String? _extractDestinationFromText(
    Map<String, dynamic> payload,
    Map<String, dynamic> details,
  ) {
    final text = [
      _firstString(payload, const [
        'title',
        'body',
        'message',
        'description',
        '_notificationTitle',
        '_notificationBody',
      ]),
      _firstString(details, const ['title', 'body', 'message', 'description']),
    ].whereType<String>().join(' ').toLowerCase();
    if (text.isEmpty) return null;
    if (text.contains('leave')) return 'leave';
    if (text.contains('holiday')) return 'holiday';
    if (text.contains('payslip') || text.contains('salary') || text.contains('payroll')) {
      return 'payslip';
    }
    if (text.contains('attendance') || text.contains('punch') || text.contains('shift')) {
      return 'attendance';
    }
    return null;
  }
}

NotificationDestination resolveNotificationDestination(
  Map<String, dynamic> payload,
) {
  return NotificationNavigationResolver.resolve(payload);
}

Map<String, dynamic> _mapValue(Object? value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  if (value is String && value.trim().startsWith('{')) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } on FormatException {
      // Ignore malformed details.
    }
  }
  return const <String, dynamic>{};
}

String? _firstString(Map<String, dynamic> source, List<String> keys) {
  for (final key in keys) {
    final value = source[key]?.toString().trim();
    if (value != null && value.isNotEmpty) return value;
  }
  return null;
}
