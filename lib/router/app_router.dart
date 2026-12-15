import 'package:flutter/material.dart';
import 'package:trueroot_attendance/screen/attendance_home_shell.dart';
import 'package:trueroot_attendance/screen/auto_dialer_screen.dart';
import 'package:trueroot_attendance/screen/calling_device_handoff_screen.dart';
import 'package:trueroot_attendance/screen/calling_history_screen.dart';
import 'package:trueroot_attendance/screen/calling_performance_screen.dart';
import 'package:trueroot_attendance/screen/company_call_logging_notice_screen.dart';
import 'package:trueroot_attendance/screen/forgot_password_screen.dart';
import 'package:trueroot_attendance/screen/leaves_holidays_payslips_screen.dart';
import 'package:trueroot_attendance/screen/login_screen.dart';
import 'package:trueroot_attendance/screen/logout_confirmation_screen.dart';
import 'package:trueroot_attendance/screen/notifications_screen.dart';
import 'package:trueroot_attendance/screen/otp_verification_screen.dart';
import 'package:trueroot_attendance/screen/permissions_onboarding_screen.dart';
import 'package:trueroot_attendance/screen/personal_settings_screen.dart';
import 'package:trueroot_attendance/screen/post_call_workflow_screen.dart';

class AppRouter {
  static const String login = '/login';
  static const String forgotPassword = '/forgot-password';
  static const String otpVerification = '/otp-verification';
  static const String permissionsSetup = '/permissions-setup';
  static const String callingNotice = '/calling-notice';
  static const String callingDeviceHandoff = '/calling-device-handoff';
  static const String callingHistory = '/calling-history';
  static const String callingPerformance = '/calling-performance';
  static const String postCallWorkflow = '/post-call-workflow';
  static const String autoDialer = '/auto-dialer';
  static const String dashboard = '/dashboard';
  static const String leaves = '/my-leave';
  static const String holidays = '/holidays';
  static const String payslips = '/my-payslips';
  static const String profile = '/profile';
  static const String personalSettings = '/personal-settings';
  static const String notifications = '/notifications';
  static const String logoutConfirmation = '/logout-confirmation';

  static Route<dynamic> generateRoute(RouteSettings settings) {
    switch (settings.name) {
      case login:
        return MaterialPageRoute(builder: (_) => const LoginScreen());
      case forgotPassword:
        return MaterialPageRoute(builder: (_) => const ForgotPasswordScreen());
      case otpVerification:
        return MaterialPageRoute(builder: (_) => const OtpVerificationScreen());
      case permissionsSetup:
        return MaterialPageRoute(
          builder: (_) => const PermissionsOnboardingScreen(),
        );
      case callingNotice:
        return MaterialPageRoute(
          builder: (_) => const CompanyCallLoggingNoticeScreen(),
        );
      case callingDeviceHandoff:
        return MaterialPageRoute(
          builder: (_) => const CallingDeviceHandoffScreen(),
        );
      case callingHistory:
        return MaterialPageRoute(
          builder: (_) => const CallingHistoryScreen(),
        );
      case callingPerformance:
        return MaterialPageRoute(
          builder: (_) => const CallingPerformanceScreen(),
        );
      case postCallWorkflow:
        return MaterialPageRoute(
          builder: (_) => const PostCallWorkflowScreen(),
        );
      case autoDialer:
        return MaterialPageRoute(
          builder: (_) => const AutoDialerScreen(),
        );
      case dashboard:
        return MaterialPageRoute(builder: (_) => const AttendanceHomeShell());
      case leaves:
        return MaterialPageRoute(
          builder: (_) => const LeavesHolidaysPayslipsScreen(
            initialTab: 0,
            showBackButton: true,
          ),
        );
      case holidays:
        return MaterialPageRoute(
          builder: (_) => const LeavesHolidaysPayslipsScreen(
            initialTab: 1,
            showBackButton: true,
          ),
        );
      case payslips:
        return MaterialPageRoute(
          builder: (_) => const LeavesHolidaysPayslipsScreen(
            initialTab: 2,
            showBackButton: true,
          ),
        );
      case profile:
        return MaterialPageRoute(
          builder: (_) => const AttendanceHomeShell(initialIndex: 3),
        );
      case personalSettings:
        return MaterialPageRoute(
          builder: (_) => const PersonalSettingsScreen(),
        );
      case notifications:
        return MaterialPageRoute(builder: (_) => const NotificationsScreen());
      case logoutConfirmation:
        return MaterialPageRoute(
          builder: (_) => const LogoutConfirmationScreen(),
        );
      default:
        return MaterialPageRoute(builder: (_) => const AttendanceHomeShell());
    }
  }
}
