import 'dart:async';

import 'package:flutter/foundation.dart';

/// Enforces daily automatic logout at 7:30 PM IST (UTC+05:30).
class AutoLogoutService {
  AutoLogoutService._();

  static final AutoLogoutService instance = AutoLogoutService._();

  static const Duration _istOffset = Duration(hours: 5, minutes: 30);
  static const int cutoffHourIst = 19;
  static const int cutoffMinuteIst = 30;

  Timer? _timer;
  VoidCallback? _onCutoffTriggered;

  static DateTime nowIst([DateTime? utcNow]) {
    final utc = (utcNow ?? DateTime.now()).toUtc();
    return utc.add(_istOffset);
  }

  static DateTime toIst(DateTime time) {
    return time.toUtc().add(_istOffset);
  }

  /// Returns the 7:30 PM IST cutoff for the given IST calendar date.
  static DateTime cutoffForIstDate(DateTime istDate) {
    return DateTime.utc(
      istDate.year,
      istDate.month,
      istDate.day,
      cutoffHourIst,
      cutoffMinuteIst,
    );
  }

  /// Returns the next upcoming 7:30 PM IST cutoff as a UTC [DateTime].
  static DateTime nextCutoffUtc([DateTime? utcNow]) {
    final currentUtc = (utcNow ?? DateTime.now()).toUtc();
    final ist = nowIst(currentUtc);
    var cutoffIst = cutoffForIstDate(ist);
    if (!ist.isBefore(cutoffIst)) {
      cutoffIst = cutoffIst.add(const Duration(days: 1));
    }
    return cutoffIst.subtract(_istOffset);
  }

  /// Returns true if a session logged in at [loginUtc] has crossed a 7:30 PM
  /// IST cutoff as of [utcNow].
  static bool hasCrossedCutoff({
    required DateTime loginUtc,
    DateTime? utcNow,
  }) {
    final currentIst = nowIst(utcNow);
    final loginIst = toIst(loginUtc);
    final loginDayCutoff = cutoffForIstDate(loginIst);

    // If user logged in before 7:30 PM IST on login day, crossing loginDayCutoff expires it.
    // If user logged in at/after 7:30 PM IST on login day, crossing the next day's 7:30 PM IST expires it.
    final effectiveCutoffIst = loginIst.isBefore(loginDayCutoff)
        ? loginDayCutoff
        : loginDayCutoff.add(const Duration(days: 1));

    return !currentIst.isBefore(effectiveCutoffIst);
  }

  Duration timeRemainingUntilCutoff([DateTime? utcNow]) {
    final currentUtc = (utcNow ?? DateTime.now()).toUtc();
    final nextUtc = nextCutoffUtc(currentUtc);
    final diff = nextUtc.difference(currentUtc);
    return diff.isNegative ? Duration.zero : diff;
  }

  void startMonitoring({required VoidCallback onCutoffTriggered}) {
    _onCutoffTriggered = onCutoffTriggered;
    _scheduleNextTimer();
  }

  void stopMonitoring() {
    _timer?.cancel();
    _timer = null;
    _onCutoffTriggered = null;
  }

  void _scheduleNextTimer() {
    _timer?.cancel();
    final delay = timeRemainingUntilCutoff();
    _timer = Timer(delay + const Duration(seconds: 1), () {
      _onCutoffTriggered?.call();
    });
  }
}
