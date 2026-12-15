import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/core/theme/app_theme.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/router/app_router.dart';

/// Displayed when `POST /mobile/calling/devices` reports an ownership
/// conflict requiring release/handoff from an existing registration.
class CallingDeviceHandoffScreen extends StatelessWidget {
  const CallingDeviceHandoffScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final callingProvider = context.watch<CallingProvider>();
    final conflict = callingProvider.ownershipConflict;
    final conflictingDeviceId = conflict?.conflictingDeviceId;
    final hasReleasableId =
        conflictingDeviceId != null && conflictingDeviceId.trim().isNotEmpty;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(
          'Device Handoff Required',
          style: GoogleFonts.inter(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.all(20.r),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: double.infinity,
                        padding: EdgeInsets.all(18.r),
                        decoration: BoxDecoration(
                          color: AppColors.orangeSoft,
                          borderRadius: BorderRadius.circular(16.r),
                          border: Border.all(color: AppColors.orangeBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.swap_horiz_rounded,
                                  color: AppColors.secondaryOrange,
                                  size: 28.sp,
                                ),
                                SizedBox(width: 10.w),
                                Expanded(
                                  child: Text(
                                    'Existing Calling Ownership Detected',
                                    style: GoogleFonts.inter(
                                      fontSize: 16.sp,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: 10.h),
                            Text(
                              conflict?.message ??
                                  'This Android device is currently registered to another employee and must be released before your calling registration can complete.',
                              style: GoogleFonts.inter(
                                fontSize: 13.sp,
                                height: 1.45,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            if (conflict?.conflictingEmployeeName != null ||
                                conflict?.conflictingEmployeeId != null ||
                                hasReleasableId) ...[
                              SizedBox(height: 12.h),
                              if (conflict?.conflictingEmployeeName != null)
                                Text(
                                  'Current Owner: ${conflict!.conflictingEmployeeName}',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.sp,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              if (conflict?.conflictingEmployeeId != null)
                                Text(
                                  'Owner Employee ID: ${conflict!.conflictingEmployeeId}',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.sp,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              if (hasReleasableId)
                                Text(
                                  'Active Registration ID: $conflictingDeviceId',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.sp,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                      SizedBox(height: 16.h),
                      Container(
                        width: double.infinity,
                        padding: EdgeInsets.all(14.r),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(14.r),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Text(
                          'To hand off this company phone cleanly without mixing call logs across employees, release the existing device registration first and then re-register.',
                          style: GoogleFonts.inter(
                            fontSize: 12.5.sp,
                            height: 1.45,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                      if (callingProvider.errorMessage != null &&
                          callingProvider.errorMessage !=
                              conflict?.message) ...[
                        SizedBox(height: 14.h),
                        Container(
                          width: double.infinity,
                          padding: EdgeInsets.all(12.r),
                          decoration: BoxDecoration(
                            color: AppColors.errorSoft,
                            borderRadius: BorderRadius.circular(12.r),
                            border: Border.all(color: AppColors.errorBorder),
                          ),
                          child: Text(
                            callingProvider.errorMessage!,
                            style: GoogleFonts.inter(
                              fontSize: 12.sp,
                              fontWeight: FontWeight.w600,
                              color: AppColors.error,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              SizedBox(height: 12.h),
              if (hasReleasableId) ...[
                SizedBox(
                  width: double.infinity,
                  height: 52.h,
                  child: ElevatedButton(
                    onPressed: callingProvider.isBusy
                        ? null
                        : () async {
                            final reg = await context
                                .read<CallingProvider>()
                                .releaseConflictAndRetryRegistration();
                            if (reg != null && context.mounted) {
                              Navigator.of(context).maybePop(true);
                            }
                          },
                    style: AppTheme.ctaElevatedButtonStyle.copyWith(
                      shape: WidgetStatePropertyAll(
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12.r),
                        ),
                      ),
                    ),
                    child: callingProvider.isBusy
                        ? const CircularProgressIndicator(
                            color: AppColors.white,
                            strokeWidth: 2,
                          )
                        : Text(
                            'Release Device & Register',
                            style: GoogleFonts.inter(
                              fontSize: 15.sp,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                  ),
                ),
                SizedBox(height: 10.h),
              ],
              SizedBox(
                width: double.infinity,
                height: 48.h,
                child: OutlinedButton(
                  onPressed: callingProvider.isBusy
                      ? null
                      : () async {
                          final reg = await context
                              .read<CallingProvider>()
                              .registerDevice();
                          if (reg != null && context.mounted) {
                            Navigator.of(context).maybePop(true);
                          }
                        },
                  child: Text(
                    'Retry Registration',
                    style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              SizedBox(height: 8.h),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: callingProvider.isBusy
                      ? null
                      : () => Navigator.of(
                          context,
                        ).pushNamed(AppRouter.logoutConfirmation),
                  child: Text(
                    'Logout / Switch Account',
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w600,
                      color: AppColors.error,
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
