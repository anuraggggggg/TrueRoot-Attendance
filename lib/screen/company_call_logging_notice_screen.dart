import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/core/theme/app_theme.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/router/app_router.dart';

/// Mandatory first-launch disclosure shown before requesting Android
/// phone/call-log permissions or registering the device for calling.
class CompanyCallLoggingNoticeScreen extends StatefulWidget {
  const CompanyCallLoggingNoticeScreen({super.key, this.onCompleted});

  final VoidCallback? onCompleted;

  @override
  State<CompanyCallLoggingNoticeScreen> createState() =>
      _CompanyCallLoggingNoticeScreenState();
}

class _CompanyCallLoggingNoticeScreenState
    extends State<CompanyCallLoggingNoticeScreen> {
  bool _acknowledgedChecked = false;
  bool _submitting = false;

  Future<void> _acknowledgeAndProceed() async {
    if (!_acknowledgedChecked || _submitting) return;
    setState(() => _submitting = true);

    final callingProvider = context.read<CallingProvider>();
    try {
      await callingProvider.acknowledgeCompanyCallLoggingNotice();
      if (!mounted) return;

      await callingProvider.requestPhoneAndCallLogPermissions();
      if (!mounted) return;

      final registration = await callingProvider.registerDevice();
      if (!mounted) return;

      if (callingProvider.needsOwnershipHandoff) {
        if (widget.onCompleted != null) {
          widget.onCompleted!();
        } else {
          await Navigator.of(
            context,
          ).pushReplacementNamed(AppRouter.callingDeviceHandoff);
        }
        return;
      }

      if (registration != null) {
        if (widget.onCompleted != null) {
          widget.onCompleted!();
        } else {
          Navigator.of(context).maybePop(true);
        }
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final callingProvider = context.watch<CallingProvider>();
    final errorText = callingProvider.errorMessage;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        automaticallyImplyLeading: widget.onCompleted == null,
        title: Text(
          'Company Call-Logging Notice',
          style: GoogleFonts.inter(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.all(20.r),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: EdgeInsets.all(14.r),
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(14.r),
                  border: Border.all(color: AppColors.infoBorder),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: EdgeInsets.all(10.r),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(10.r),
                      ),
                      child: Icon(
                        Icons.phone_in_talk_outlined,
                        color: AppColors.primaryBlue,
                        size: 24.sp,
                      ),
                    ),
                    SizedBox(width: 12.w),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Trueroot Realty Calling Integration',
                            style: GoogleFonts.inter(
                              fontSize: 15.sp,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          SizedBox(height: 2.h),
                          Text(
                            'Mandatory notice before enabling Android Phone & Call Log permissions.',
                            style: GoogleFonts.inter(
                              fontSize: 12.sp,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: 18.h),
              Expanded(
                child: ListView(
                  children: [
                    _NoticePoint(
                      icon: Icons.security_outlined,
                      title: 'Company-Phone Call Logging',
                      description:
                          'While you are signed in with your Trueroot Realty CRM account, this app accesses Android Phone State and Call Log metadata to record and synchronize company-phone calling activity.',
                    ),
                    SizedBox(height: 12.h),
                    _NoticePoint(
                      icon: Icons.lock_outline_rounded,
                      title: 'Encrypted & Employee-Partitioned',
                      description:
                          'All calling traffic uses HTTPS with your CRM bearer token. Offline call records are strictly isolated by your employee ID and device registration ID.',
                    ),
                    SizedBox(height: 12.h),
                    _NoticePoint(
                      icon: Icons.logout_rounded,
                      title: 'Clean Release on Logout',
                      description:
                          'Before signing out, pending call synchronization finishes and this device registration is released so another employee never receives your unsent events.',
                    ),
                    if (errorText != null) ...[
                      SizedBox(height: 16.h),
                      Container(
                        padding: EdgeInsets.all(12.r),
                        decoration: BoxDecoration(
                          color: AppColors.errorSoft,
                          borderRadius: BorderRadius.circular(12.r),
                          border: Border.all(color: AppColors.errorBorder),
                        ),
                        child: Text(
                          errorText,
                          style: GoogleFonts.inter(
                            fontSize: 12.5.sp,
                            fontWeight: FontWeight.w600,
                            color: AppColors.error,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(height: 12.h),
              InkWell(
                borderRadius: BorderRadius.circular(12.r),
                onTap: _submitting
                    ? null
                    : () => setState(
                        () => _acknowledgedChecked = !_acknowledgedChecked,
                      ),
                child: Container(
                  padding: EdgeInsets.all(12.r),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(12.r),
                    border: Border.all(
                      color: _acknowledgedChecked
                          ? AppColors.primaryBlue
                          : AppColors.border,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Checkbox(
                        value: _acknowledgedChecked,
                        onChanged: _submitting
                            ? null
                            : (value) => setState(
                                () => _acknowledgedChecked = value ?? false,
                              ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(top: 10.h),
                          child: Text(
                            'I acknowledge the company-phone call-logging notice and consent to registering this device for Trueroot Realty CRM calling.',
                            style: GoogleFonts.inter(
                              fontSize: 12.5.sp,
                              height: 1.4,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: 14.h),
              SizedBox(
                width: double.infinity,
                height: 52.h,
                child: ElevatedButton(
                  onPressed: (_acknowledgedChecked && !_submitting)
                      ? _acknowledgeAndProceed
                      : null,
                  style: AppTheme.ctaElevatedButtonStyle.copyWith(
                    shape: WidgetStatePropertyAll(
                      RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12.r),
                      ),
                    ),
                  ),
                  child: _submitting || callingProvider.isBusy
                      ? const CircularProgressIndicator(
                          color: AppColors.white,
                          strokeWidth: 2,
                        )
                      : Text(
                          callingProvider.noticeAcknowledged
                              ? 'Retry Device Registration'
                              : 'Acknowledge & Continue',
                          style: GoogleFonts.inter(
                            fontSize: 15.sp,
                            fontWeight: FontWeight.w700,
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

class _NoticePoint extends StatelessWidget {
  const _NoticePoint({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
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
            child: Icon(icon, color: AppColors.primaryBlue, size: 20.sp),
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.inter(
                    fontSize: 14.sp,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                SizedBox(height: 4.h),
                Text(
                  description,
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

