import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/app_config.dart';
import 'package:trueroot_attendance/core/theme/app_theme.dart';
import 'package:trueroot_attendance/data/api/api_client.dart';
import 'package:trueroot_attendance/firebase_options.dart';
import 'package:trueroot_attendance/provider/attendance_provider.dart';
import 'package:trueroot_attendance/provider/auth_provider.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/provider/employee_provider.dart';
import 'package:trueroot_attendance/provider/notification_provider.dart';
import 'package:trueroot_attendance/provider/payroll_provider.dart';
import 'package:trueroot_attendance/provider/upload_provider.dart';
import 'package:trueroot_attendance/router/app_router.dart';
import 'package:trueroot_attendance/screen/attendance_home_shell.dart';
import 'package:trueroot_attendance/screen/login_screen.dart';
import 'package:trueroot_attendance/screen/splash_screen.dart';
import 'package:trueroot_attendance/services/notification_navigation.dart';
import 'package:trueroot_attendance/services/push_notification_service.dart';

final navigatorKey = GlobalKey<NavigatorState>();
Map<String, dynamic>? _pendingNotificationTap;
bool _notificationNavigationReady = false;

void _handleNotificationTap(Map<String, dynamic> data) {
  if (!_notificationNavigationReady || navigatorKey.currentState == null) {
    _pendingNotificationTap = data;
    return;
  }

  final currentContext = navigatorKey.currentContext;
  final destination = resolveNotificationDestination(data);

  if (destination.notificationId != null && currentContext != null) {
    try {
      Provider.of<NotificationProvider>(
        currentContext,
        listen: false,
      ).markNotificationRead(destination.notificationId!);
    } catch (_) {}
  }

  navigatorKey.currentState!.pushNamed(destination.route);
}

void _setNotificationNavigationReady(bool ready) {
  _notificationNavigationReady = ready;
  if (!ready) return;
  final pending = _pendingNotificationTap;
  if (pending == null) return;
  _pendingNotificationTap = null;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _handleNotificationTap(pending);
  });
}

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await PushNotificationService.instance.handleBackgroundMessage(message);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  await PushNotificationService.instance.initialize(
    onTap: _handleNotificationTap,
  );
  runApp(const TrueRootAttendanceApp());
}

class TrueRootAttendanceApp extends StatelessWidget {
  const TrueRootAttendanceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => CallingProvider()),
        ChangeNotifierProxyProvider<CallingProvider, AuthProvider>(
          create: (context) {
            final callingProvider = context.read<CallingProvider>();
            return AuthProvider(
              beforeLogoutHandoff: (employeeId) => callingProvider
                  .prepareLogoutHandoff(employeeIdOverride: employeeId),
            );
          },
          update: (context, callingProvider, authProvider) {
            final provider = authProvider ?? AuthProvider();
            provider.setBeforeLogoutHandoff(
              (employeeId) => callingProvider.prepareLogoutHandoff(
                employeeIdOverride: employeeId,
              ),
            );
            return provider;
          },
        ),
        ChangeNotifierProvider(create: (_) => EmployeeProvider()),
        ChangeNotifierProvider(create: (_) => AttendanceProvider()),
        ChangeNotifierProvider(create: (_) => PayrollProvider()),
        ChangeNotifierProvider(create: (_) => NotificationProvider()),
        ChangeNotifierProvider(create: (_) => UploadProvider()),
      ],
      child: ScreenUtilInit(
        designSize: const Size(428, 926),
        minTextAdapt: true,
        splitScreenMode: true,
        builder: (context, child) {
          return MaterialApp(
            navigatorKey: navigatorKey,
            debugShowCheckedModeBanner: false,
            title: AppConfig.appName,
            theme: AppTheme.light,
            onGenerateRoute: AppRouter.generateRoute,
            home: const _SessionGate(),
          );
        },
      ),
    );
  }
}

class _SessionGate extends StatefulWidget {
  const _SessionGate();

  @override
  State<_SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<_SessionGate> {
  Future<void>? _loadSession;
  bool _listeningForSessionExpiry = false;
  bool _registeredPushTokenForSession = false;
  bool _splashCompleted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadSession ??= context.read<AuthProvider>().loadSavedSession();
    if (!_listeningForSessionExpiry) {
      ApiClient.sessionExpiredNotifier.addListener(_handleSessionExpired);
      _listeningForSessionExpiry = true;
    }
  }

  Future<void> _handleSessionExpired() async {
    if (!mounted) return;
    final authProvider = context.read<AuthProvider>();
    if (authProvider.isAuthenticated) {
      await authProvider.clearSession();
    }
  }

  @override
  void dispose() {
    if (_listeningForSessionExpiry) {
      ApiClient.sessionExpiredNotifier.removeListener(_handleSessionExpired);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _loadSession,
      builder: (context, snapshot) {
        final sessionReady = snapshot.connectionState == ConnectionState.done;
        if (!sessionReady || !_splashCompleted) {
          return TrueRootSplashScreen(
            onCompleted: () {
              if (mounted && !_splashCompleted) {
                setState(() => _splashCompleted = true);
              }
            },
          );
        }
        final isAuthenticated = context.watch<AuthProvider>().isAuthenticated;
        if (isAuthenticated) {
          _setNotificationNavigationReady(true);
          if (!_registeredPushTokenForSession) {
            _registeredPushTokenForSession = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _registerForPushNotifications();
            });
          }
        } else {
          _registeredPushTokenForSession = false;
          _setNotificationNavigationReady(false);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              context.read<CallingProvider>().clearInMemorySession();
            }
          });
        }
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 350),
          child: isAuthenticated
              ? const AttendanceHomeShell()
              : const LoginScreen(),
        );
      },
    );
  }

  Future<void> _registerForPushNotifications() async {
    try {
      await PushNotificationService.instance.registerTokenIfAuthorized(
        requestIfNotDetermined: false,
        registerToken: (registration) async {
          if (!mounted || !context.read<AuthProvider>().isAuthenticated) return;
          await context.read<NotificationProvider>().registerDeviceToken(
            registration,
          );
        },
      );
    } catch (e) {
      debugPrint('Unable to register FCM device token: $e');
    }
  }
}
