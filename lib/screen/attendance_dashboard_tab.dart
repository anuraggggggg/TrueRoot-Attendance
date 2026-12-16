import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/provider/attendance_provider.dart';
import 'package:trueroot_attendance/provider/auth_provider.dart';
import 'package:trueroot_attendance/provider/employee_provider.dart';
import 'package:trueroot_attendance/provider/notification_provider.dart';
import 'package:trueroot_attendance/provider/upload_provider.dart';
import 'package:trueroot_attendance/router/app_router.dart';
import 'package:trueroot_attendance/services/attendance_location_service.dart';
import 'package:trueroot_attendance/services/auto_logout_service.dart';
import 'package:trueroot_attendance/services/permission_onboarding_service.dart';
import 'package:trueroot_attendance/widget/attendance_punch_card.dart';
import 'package:trueroot_attendance/widget/punch_selfie_dialog.dart';

class AttendanceDashboardTab extends StatefulWidget {
  const AttendanceDashboardTab({
    super.key,
    required this.onNavigateTab,
    required this.onOpenHrSubTab,
  });

  final ValueChanged<int> onNavigateTab;
  final ValueChanged<int> onOpenHrSubTab;

  @override
  State<AttendanceDashboardTab> createState() => _AttendanceDashboardTabState();
}

class _AttendanceDashboardTabState extends State<AttendanceDashboardTab> {
  TodayAttendanceSummary _today = const TodayAttendanceSummary();
  bool _loading = true;
  bool _actionLoading = false;
  int _unreadNotifications = 0;
  List<Map<String, dynamic>> _upcomingHolidays = const [];
  Timer? _clockTimer;
  Duration _untilCutoff = Duration.zero;

  @override
  void initState() {
    super.initState();
    _untilCutoff = AutoLogoutService.instance.timeRemainingUntilCutoff();
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      setState(() {
        _untilCutoff = AutoLogoutService.instance.timeRemainingUntilCutoff();
      });
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final employeeProvider = context.read<EmployeeProvider>();
    if (employeeProvider.currentEmployee == null &&
        !employeeProvider.isLoading) {
      unawaited(employeeProvider.fetchCurrentEmployee());
    }

    final attendanceProvider = context.read<AttendanceProvider>();
    final notificationProvider = context.read<NotificationProvider>();

    final results = await Future.wait([
      attendanceProvider.fetchTodayAttendance(),
      attendanceProvider.fetchHolidays(year: DateTime.now().year),
      notificationProvider.fetchNotifications(limit: 50, unreadOnly: true),
    ]);

    if (!mounted) return;
    final todayResponse = results[0];
    final holidayResponse = results[1];
    final notifResponse = results[2];

    setState(() {
      _loading = false;
      if (todayResponse != null) {
        _today = TodayAttendanceSummary.fromApi(todayResponse.data);
      }
      _upcomingHolidays = _extractHolidayList(holidayResponse?.data).take(3).toList();
      _unreadNotifications = _extractListCount(notifResponse?.data);
    });
  }

  Future<void> _handlePunch({required bool isPunchOut}) async {
    if (_actionLoading) return;
    if (!isPunchOut && !_today.canPunchIn) return;
    if (isPunchOut && !_today.canPunchOut) return;

    final result = await showDialog<dynamic>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PunchInSelfieDialog(isPunchOut: isPunchOut),
    );
    if (result == null || !mounted) return;

    String? imagePath;
    String? note;
    if (result is PunchSelfieResult) {
      imagePath = result.imagePath;
      note = result.note;
    } else if (result is String) {
      imagePath = result;
    }
    if (imagePath == null) return;

    setState(() => _actionLoading = true);
    final authProvider = context.read<AuthProvider>();
    final uploadProvider = context.read<UploadProvider>();
    final attendanceProvider = context.read<AttendanceProvider>();

    if (!authProvider.isAttendanceDeviceRegistered) {
      final registered = await authProvider.ensureAttendanceDeviceRegistered();
      if (!mounted) return;
      if (!registered) {
        setState(() => _actionLoading = false);
        _showMessage(
          authProvider.error ??
              'Unable to register this phone for attendance. Please try again.',
        );
        return;
      }
    }

    final locationResult =
        await const AttendanceLocationService().currentPunchLocation();
    if (!mounted) return;

    final location = locationResult.location;
    if (location == null) {
      setState(() => _actionLoading = false);
      _showLocationError(locationResult);
      return;
    }

    final uploadResponse = await uploadProvider.uploadImage(imagePath);
    final imageUrl = _uploadedImageUrl(uploadResponse?.data);
    if (imageUrl == null) {
      if (!mounted) return;
      setState(() => _actionLoading = false);
      _showMessage(
        uploadProvider.error ??
            'Unable to upload selfie. Please try again.',
      );
      return;
    }

    final response = isPunchOut
        ? await attendanceProvider.punchOut(
            checkOutImageUrl: imageUrl,
            checkOutLocation: location,
            note: note,
          )
        : await attendanceProvider.punchIn(
            checkInImageUrl: imageUrl,
            checkInLocation: location,
            note: note,
          );

    if (!mounted) return;
    if (response == null) {
      setState(() => _actionLoading = false);
      _showMessage(
        attendanceProvider.error ??
            (isPunchOut ? 'Unable to punch out.' : 'Unable to punch in.'),
      );
      return;
    }

    final refreshed = await attendanceProvider.fetchTodayAttendance();
    if (!mounted) return;
    setState(() {
      _actionLoading = false;
      _today = TodayAttendanceSummary.fromApi(
        refreshed?.data ?? response.data,
      );
    });
    _showMessage(isPunchOut ? 'Punch out completed.' : 'Punch in completed.');
  }

  void _showLocationError(AttendanceLocationResult result) {
    final msg = result.error ?? 'Foreground location is required.';
    if (result.isPermanentlyDenied) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(msg),
            action: SnackBarAction(
              label: 'Settings',
              onPressed: () =>
                  PermissionOnboardingService.instance.openDeviceSettings(),
            ),
          ),
        );
      return;
    }
    _showMessage(msg);
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final employee = context.watch<EmployeeProvider>().currentEmployee;
    final userName =
        employee?['fullName']?.toString().trim() ??
        employee?['name']?.toString().trim() ??
        auth.currentUserName ??
        'Employee';

    final istNow = AutoLogoutService.nowIst();
    final hoursLeft = _untilCutoff.inHours;
    final minsLeft = _untilCutoff.inMinutes.remainder(60);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'TrueRoot Attendance',
              style: GoogleFonts.inter(
                fontSize: 17.sp,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            Text(
              'Welcome, $userName',
              style: GoogleFonts.inter(
                fontSize: 12.sp,
                fontWeight: FontWeight.w500,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          Stack(
            alignment: Alignment.center,
            children: [
              IconButton(
                tooltip: 'Notifications',
                onPressed: () async {
                  await Navigator.of(
                    context,
                  ).pushNamed(AppRouter.notifications);
                  if (mounted) _load();
                },
                icon: const Icon(Icons.notifications_none_rounded),
              ),
              if (_unreadNotifications > 0)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.secondaryOrange,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      _unreadNotifications > 99
                          ? '99+'
                          : '$_unreadNotifications',
                      style: GoogleFonts.inter(
                        color: AppColors.white,
                        fontSize: 9.sp,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        color: AppColors.secondaryOrange,
        onRefresh: _load,
        child: ListView(
          padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 28.h),
          children: [
            Container(
              padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 10.h),
              decoration: BoxDecoration(
                color: AppColors.primaryLight,
                borderRadius: BorderRadius.circular(12.r),
                border: Border.all(color: AppColors.infoBorder),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.schedule_rounded,
                    color: AppColors.primaryBlue,
                    size: 18,
                  ),
                  SizedBox(width: 8.w),
                  Expanded(
                    child: Text(
                      'IST ${_formatIst(istNow)} • Auto logout at 7:30 PM IST (${hoursLeft}h ${minsLeft}m left)',
                      style: GoogleFonts.inter(
                        fontSize: 12.sp,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: 16.h),
            if (_loading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(),
                ),
              )
            else
              AttendancePunchCard(
                data: _today,
                isLoading: _actionLoading,
                onPunchIn: () => _handlePunch(isPunchOut: false),
                onPunchOut: () => _handlePunch(isPunchOut: true),
              ),
            SizedBox(height: 18.h),
            Text(
              'Quick Actions',
              style: GoogleFonts.inter(
                fontSize: 16.sp,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            SizedBox(height: 10.h),
            Row(
              children: [
                Expanded(
                  child: _QuickTile(
                    icon: Icons.calendar_month_outlined,
                    label: 'Calendar',
                    color: AppColors.primaryBlue,
                    onTap: () => widget.onNavigateTab(1),
                  ),
                ),
                SizedBox(width: 10.w),
                Expanded(
                  child: _QuickTile(
                    icon: Icons.beach_access_outlined,
                    label: 'Apply Leave',
                    color: AppColors.secondaryOrange,
                    onTap: () => widget.onOpenHrSubTab(0),
                  ),
                ),
                SizedBox(width: 10.w),
                Expanded(
                  child: _QuickTile(
                    icon: Icons.receipt_long_outlined,
                    label: 'Payslips',
                    color: AppColors.success,
                    onTap: () => widget.onOpenHrSubTab(2),
                  ),
                ),
              ],
            ),
            if (_upcomingHolidays.isNotEmpty) ...[
              SizedBox(height: 20.h),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Holidays (${DateTime.now().year})',
                      style: GoogleFonts.inter(
                        fontSize: 16.sp,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => widget.onOpenHrSubTab(1),
                    child: const Text('View all'),
                  ),
                ],
              ),
              SizedBox(height: 6.h),
              for (final holiday in _upcomingHolidays)
                Container(
                  margin: EdgeInsets.only(bottom: 8.h),
                  padding: EdgeInsets.all(12.r),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(12.r),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.celebration_outlined,
                        color: AppColors.secondaryOrange,
                      ),
                      SizedBox(width: 10.w),
                      Expanded(
                        child: Text(
                          (holiday['name'] ??
                                  holiday['title'] ??
                                  holiday['holidayName'] ??
                                  'Holiday')
                              .toString(),
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        _formatHolidayDate(
                          (holiday['date'] ?? holiday['holidayDate'] ?? '')
                              .toString(),
                        ),
                        style: GoogleFonts.inter(
                          fontSize: 12.sp,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _QuickTile extends StatelessWidget {
  const _QuickTile({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12.r),
      child: Container(
        padding: EdgeInsets.symmetric(vertical: 14.h, horizontal: 8.w),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12.r),
          border: Border.all(color: AppColors.border),
          boxShadow: const [
            BoxShadow(
              color: AppColors.shadowSoft,
              blurRadius: 8,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          children: [
            CircleAvatar(
              radius: 20.r,
              backgroundColor: color.withValues(alpha: .12),
              child: Icon(icon, color: color, size: 20.sp),
            ),
            SizedBox(height: 8.h),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 12.sp,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String? _uploadedImageUrl(Object? source) {
  if (source is! Map) return null;
  final map = Map<String, dynamic>.from(source);
  for (final key in const ['url', 'fileUrl', 'imageUrl', 'path', 'location']) {
    final value = map[key]?.toString().trim();
    if (value != null && value.isNotEmpty) return value;
  }
  for (final key in const ['data', 'file', 'image', 'upload']) {
    final nested = _uploadedImageUrl(map[key]);
    if (nested != null) return nested;
  }
  return null;
}

List<Map<String, dynamic>> _extractHolidayList(Object? source) {
  if (source is List) {
    return source.whereType<Map>().map(Map<String, dynamic>.from).toList();
  }
  if (source is Map) {
    for (final key in const ['holidays', 'data', 'items', 'results', 'rows']) {
      final result = _extractHolidayList(source[key]);
      if (result.isNotEmpty) return result;
    }
  }
  return const [];
}

int _extractListCount(Object? source) {
  if (source is List) return source.length;
  if (source is Map) {
    for (final key in const ['notifications', 'data', 'items', 'results']) {
      final val = source[key];
      if (val is List) return val.length;
      if (val is Map) {
        final nested = _extractListCount(val);
        if (nested > 0) return nested;
      }
    }
  }
  return 0;
}

String _formatIst(DateTime ist) {
  final hour = ist.hour % 12 == 0 ? 12 : ist.hour % 12;
  final minute = ist.minute.toString().padLeft(2, '0');
  return '$hour:$minute ${ist.hour >= 12 ? 'PM' : 'AM'}';
}

String _formatHolidayDate(String raw) {
  final dt = DateTime.tryParse(raw)?.toLocal();
  if (dt == null) return raw;
  return '${dt.day.toString().padLeft(2, '0')}/'
      '${dt.month.toString().padLeft(2, '0')}/${dt.year}';
}
