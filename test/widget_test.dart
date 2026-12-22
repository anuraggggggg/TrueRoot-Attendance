import 'package:flutter_test/flutter_test.dart';
import 'package:trueroot_attendance/services/auto_logout_service.dart';

void main() {
  test('AutoLogoutService enforces daily 7:30 PM IST cutoff', () {
    // 14:00 UTC is 19:30 IST.
    final beforeCutoffLoginUtc = DateTime.utc(2026, 12, 13, 4, 0); // 09:30 IST
    final beforeCutoffCheckUtc = DateTime.utc(
      2026,
      12,
      13,
      13,
      59,
    ); // 19:29 IST
    final atCutoffCheckUtc = DateTime.utc(2026, 12, 13, 14, 0); // 19:30 IST

    expect(
      AutoLogoutService.hasCrossedCutoff(
        loginUtc: beforeCutoffLoginUtc,
        utcNow: beforeCutoffCheckUtc,
      ),
      isFalse,
    );
    expect(
      AutoLogoutService.hasCrossedCutoff(
        loginUtc: beforeCutoffLoginUtc,
        utcNow: atCutoffCheckUtc,
      ),
      isTrue,
    );

    // Logging in after 7:30 PM IST remains valid until next day's 7:30 PM IST.
    final afterCutoffLoginUtc = DateTime.utc(2026, 12, 13, 14, 30); // 20:00 IST
    final lateNightUtc = DateTime.utc(2026, 12, 13, 17, 0); // 22:30 IST
    final nextDayCutoffUtc = DateTime.utc(
      2026,
      12,
      14,
      14,
      0,
    ); // next 19:30 IST
    expect(
      AutoLogoutService.hasCrossedCutoff(
        loginUtc: afterCutoffLoginUtc,
        utcNow: lateNightUtc,
      ),
      isFalse,
    );
    expect(
      AutoLogoutService.hasCrossedCutoff(
        loginUtc: afterCutoffLoginUtc,
        utcNow: nextDayCutoffUtc,
      ),
      isTrue,
    );
  });
}
