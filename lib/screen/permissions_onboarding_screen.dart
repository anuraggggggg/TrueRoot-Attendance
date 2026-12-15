import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/core/theme/app_theme.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/router/app_router.dart';
import 'package:trueroot_attendance/services/permission_onboarding_service.dart';

class PermissionsOnboardingScreen extends StatefulWidget {
  const PermissionsOnboardingScreen({super.key, this.onCompleted});

  final VoidCallback? onCompleted;

  @override
  State<PermissionsOnboardingScreen> createState() =>
      _PermissionsOnboardingScreenState();
}

class _PermissionsOnboardingScreenState
    extends State<PermissionsOnboardingScreen>
    with WidgetsBindingObserver {
  AppPermissionSummary? _summary;
  bool _requesting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshStatus();
    }
  }

  Future<void> _refreshStatus() async {
    final summary = await PermissionOnboardingService.instance.checkAll();
    if (!mounted) return;
    setState(() => _summary = summary);
  }

  Future<void> _grantPermissions() async {
    setState(() => _requesting = true);
    final callingProvider = context.read<CallingProvider>();

    if (!callingProvider.noticeAcknowledged) {
      await Navigator.of(context).pushNamed(AppRouter.callingNotice);
      if (!mounted) return;
    }

    var summary = await PermissionOnboardingService.instance
        .requestAllRequired();
    if (!mounted) return;

    if (callingProvider.noticeAcknowledged) {
      await callingProvider.requestPhoneAndCallLogPermissions();
      if (!mounted) return;
      if (!callingProvider.isRegisteredForCurrentEmployee &&
          !callingProvider.needsOwnershipHandoff) {
        await callingProvider.registerDevice();
      }
      summary = await PermissionOnboardingService.instance.checkAll();
      if (!mounted) return;
    }

    setState(() {
      _summary = summary;
      _requesting = false;
    });
    if (summary.allGranted &&
        (!callingProvider.isAndroid || summary.phoneGranted)) {
      _finish();
    }
  }

  Future<void> _skipOrContinue() async {
    await PermissionOnboardingService.instance.markOnboarded();
    if (!mounted) return;
    _finish();
  }

  void _finish() {
    if (widget.onCompleted != null) {
      widget.onCompleted!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    final anyPermanentlyDenied = summary?.anyPermanentlyDenied ?? false;
    final allGranted = summary?.allGranted ?? false;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(
          'Permissions Setup',
          style: GoogleFonts.inter(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.all(20.r),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Enable essential access',
                style: GoogleFonts.inter(
                  fontSize: 22.sp,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              SizedBox(height: 8.h),
              Text(
                'We request Camera, Foreground Location, and Notifications once here so you are not interrupted repeatedly across screens.',
                style: GoogleFonts.inter(
                  fontSize: 13.5.sp,
                  height: 1.45,
                  color: AppColors.textSecondary,
                ),
              ),
              SizedBox(height: 20.h),
              Expanded(
                child: ListView(
                  children: [
                    _PermissionTile(
                      icon: Icons.camera_alt_outlined,
                      title: 'Camera',
                      reason: 'Required to capture a live verification selfie when punching in and punching out.',
                      status: summary?.camera,
                    ),
                    SizedBox(height: 12.h),
                    _PermissionTile(
                      icon: Icons.my_location_outlined,
                      title: 'Location (While Using App)',
                      reason: 'Records your foreground GPS coordinates and address only at the moment you punch in or out. Background location is never requested.',
                      status: summary?.location,
                    ),
                    SizedBox(height: 12.h),
                    _PermissionTile(
                      icon: Icons.notifications_active_outlined,
                      title: 'Notifications',
                      reason: 'Delivers shift reminders, leave approval updates, holiday notices, and payslip alerts.',
                      status: summary?.notification,
                    ),
                    SizedBox(height: 12.h),
                    _PermissionTile(
                      icon: Icons.phone_in_talk_outlined,
                      title: 'Phone & Call Logs',
                      reason:
                          'Required for Trueroot Realty company-phone call logging after acknowledging the mandatory call-logging notice.',
                      status: summary?.phone,
                    ),
                    if (anyPermanentlyDenied) ...[
                      SizedBox(height: 16.h),
                      Container(
                        padding: EdgeInsets.all(14.r),
                        decoration: BoxDecoration(
                          color: AppColors.orangeSoft,
                          borderRadius: BorderRadius.circular(12.r),
                          border: Border.all(color: AppColors.orangeBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Some permissions were permanently denied',
                              style: GoogleFonts.inter(
                                fontSize: 13.sp,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            SizedBox(height: 6.h),
                            Text(
                              'You can enable them anytime from your device Settings.',
                              style: GoogleFonts.inter(
                                fontSize: 12.sp,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            SizedBox(height: 10.h),
                            OutlinedButton.icon(
                              onPressed: () => PermissionOnboardingService
                                  .instance
                                  .openDeviceSettings(),
                              icon: const Icon(Icons.settings_outlined),
                              label: const Text('Open Device Settings'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(height: 12.h),
              SizedBox(
                width: double.infinity,
                height: 52.h,
                child: ElevatedButton(
                  onPressed: _requesting
                      ? null
                      : allGranted
                      ? _finish
                      : _grantPermissions,
                  style: AppTheme.ctaElevatedButtonStyle.copyWith(
                    shape: WidgetStatePropertyAll(
                      RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12.r),
                      ),
                    ),
                  ),
                  child: _requesting
                      ? const CircularProgressIndicator(
                          color: AppColors.white,
                          strokeWidth: 2,
                        )
                      : Text(
                          allGranted ? 'Continue to App' : 'Allow Permissions',
                          style: GoogleFonts.inter(
                            fontSize: 15.sp,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
              SizedBox(height: 10.h),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: _requesting ? null : _skipOrContinue,
                  child: Text(
                    allGranted ? 'Done' : 'Continue for now',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({
    required this.icon,
    required this.title,
    required this.reason,
    required this.status,
  });

  final IconData icon;
  final String title;
  final String reason;
  final PermissionStatus? status;

  @override
  Widget build(BuildContext context) {
    final granted =
        status != null &&
        (status!.isGranted || status!.isLimited || status!.isProvisional);
    final deniedForever = status?.isPermanentlyDenied ?? false;

    final badgeText = granted
        ? 'Allowed'
        : deniedForever
        ? 'Blocked'
        : 'Required';
    final badgeColor = granted
        ? AppColors.success
        : deniedForever
        ? AppColors.error
        : AppColors.secondaryOrange;

    return Container(
      padding: EdgeInsets.all(14.r),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: EdgeInsets.all(10.r),
            decoration: BoxDecoration(
              color: AppColors.primaryLight,
              borderRadius: BorderRadius.circular(10.r),
            ),
            child: Icon(icon, color: AppColors.primaryBlue, size: 22.sp),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: GoogleFonts.inter(
                          fontSize: 14.5.sp,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: 8.w,
                        vertical: 4.h,
                      ),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(999.r),
                      ),
                      child: Text(
                        badgeText,
                        style: GoogleFonts.inter(
                          fontSize: 10.5.sp,
                          fontWeight: FontWeight.w700,
                          color: badgeColor,
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 6.h),
                Text(
                  reason,
                  style: GoogleFonts.inter(
                    fontSize: 12.sp,
                    height: 1.4,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
