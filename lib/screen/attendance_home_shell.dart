import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/provider/auth_provider.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/provider/notification_provider.dart';
import 'package:trueroot_attendance/screen/attendance_calendar_tab.dart';
import 'package:trueroot_attendance/screen/attendance_dashboard_tab.dart';
import 'package:trueroot_attendance/screen/calling_device_handoff_screen.dart';
import 'package:trueroot_attendance/screen/company_call_logging_notice_screen.dart';
import 'package:trueroot_attendance/screen/employee_profile_tab.dart';
import 'package:trueroot_attendance/screen/leaves_holidays_payslips_screen.dart';
import 'package:trueroot_attendance/screen/permissions_onboarding_screen.dart';
import 'package:trueroot_attendance/screen/post_call_workflow_screen.dart';
import 'package:trueroot_attendance/services/auto_logout_service.dart';
import 'package:trueroot_attendance/services/permission_onboarding_service.dart';
import 'package:trueroot_attendance/services/push_notification_service.dart';

class AttendanceHomeShell extends StatefulWidget {
  const AttendanceHomeShell({super.key, this.initialIndex = 0});

  final int initialIndex;

  @override
  State<AttendanceHomeShell> createState() => _AttendanceHomeShellState();
}

class _AttendanceHomeShellState extends State<AttendanceHomeShell>
    with WidgetsBindingObserver {
  late int _currentIndex;
  int _hrInitialTab = 0;
  int _hrTabVersion = 0;
  bool _checkingPermissions = true;
  bool _showPermissionOnboarding = false;
  bool _dismissedCallingPermissionPrompt = false;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex.clamp(0, 3);
    WidgetsBinding.instance.addObserver(this);
    _initOnboardingAndAutoLogout();
  }

  Future<void> _initOnboardingAndAutoLogout() async {
    AutoLogoutService.instance.startMonitoring(
      onCutoffTriggered: () {
        if (!mounted) return;
        context.read<AuthProvider>().performAutoLogoutAtCutoff();
      },
    );

    final authProvider = context.read<AuthProvider>();
    final callingProvider = context.read<CallingProvider>();

    final session = authProvider.session;
    if (session != null) {
      callingProvider.updateSessionPermissions(
        user: session.user,
        rawSession: session.raw,
      );
    }

    final results = await Future.wait([
      PermissionOnboardingService.instance.shouldShowOnboarding(),
      callingProvider.initializeForEmployee(authProvider.currentEmployeeId),
    ]);
    final showOnboarding = results[0] as bool;
    if (!mounted) return;
    setState(() {
      _checkingPermissions = false;
      _showPermissionOnboarding = showOnboarding;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      final authProvider = context.read<AuthProvider>();
      authProvider.checkDailyCutoffAndLogoutIfNeeded();
      final callingProvider = context.read<CallingProvider>();
      final session = authProvider.session;
      if (session != null) {
        callingProvider.updateSessionPermissions(
          user: session.user,
          rawSession: session.raw,
        );
      }
      callingProvider.refreshCallingConfigAndPending();
      if (callingProvider.activeDialerSession != null &&
          callingProvider.autoDialerNeedsProgressReconciliation) {
        callingProvider.reconcileSessionBeforeDial();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AutoLogoutService.instance.stopMonitoring();
    super.dispose();
  }

  void _openHrSubTab(int subTab) {
    setState(() {
      _hrInitialTab = subTab;
      _hrTabVersion += 1;
      _currentIndex = 2;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_checkingPermissions) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final callingProvider = context.watch<CallingProvider>();
    if (callingProvider.needsMandatoryNotice) {
      return CompanyCallLoggingNoticeScreen(
        onCompleted: () {
          if (!mounted) return;
          setState(() {
            _dismissedCallingPermissionPrompt = true;
          });
        },
      );
    }

    if (callingProvider.needsOwnershipHandoff) {
      return const CallingDeviceHandoffScreen();
    }

    final needsCallingPermissionPrompt =
        !_dismissedCallingPermissionPrompt &&
        callingProvider.stage == CallingOnboardingStage.permissionRequired;

    if (_showPermissionOnboarding || needsCallingPermissionPrompt) {
      return PermissionsOnboardingScreen(
        onCompleted: () async {
          if (!mounted) return;
          setState(() {
            _showPermissionOnboarding = false;
            _dismissedCallingPermissionPrompt = true;
          });
          if (callingProvider.noticeAcknowledged &&
              !callingProvider.isRegisteredForCurrentEmployee &&
              !callingProvider.needsOwnershipHandoff) {
            await callingProvider.registerDevice();
          }
          if (!mounted) return;
          await PushNotificationService.instance.registerTokenIfAuthorized(
            requestIfNotDetermined: false,
            registerToken: (registration) async {
              if (!mounted || !context.read<AuthProvider>().isAuthenticated) {
                return;
              }
              await context.read<NotificationProvider>().registerDeviceToken(
                registration,
              );
            },
          );
        },
      );
    }

    if (callingProvider.needsPostCallWorkflow) {
      return const PostCallWorkflowScreen();
    }

    final pages = [
      AttendanceDashboardTab(
        onNavigateTab: (index) => setState(() => _currentIndex = index),
        onOpenHrSubTab: _openHrSubTab,
      ),
      const AttendanceCalendarTab(),
      LeavesHolidaysPayslipsScreen(
        key: ValueKey('hr-tab-$_hrTabVersion'),
        initialTab: _hrInitialTab,
      ),
      const EmployeeProfileTab(),
    ];

    return Scaffold(
      body: IndexedStack(index: _currentIndex, children: pages),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: (index) => setState(() => _currentIndex = index),
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.dashboard_outlined),
            activeIcon: Icon(Icons.dashboard_rounded),
            label: 'Attendance',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.calendar_month_outlined),
            activeIcon: Icon(Icons.calendar_month_rounded),
            label: 'Calendar',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.event_note_outlined),
            activeIcon: Icon(Icons.event_note_rounded),
            label: 'Leaves & HR',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.person_outline_rounded),
            activeIcon: Icon(Icons.person_rounded),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}
