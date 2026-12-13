import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/core/theme/app_theme.dart';
import 'package:trueroot_attendance/constant/screen_utils.dart';

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final TextEditingController _emailController = TextEditingController();

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Stack(
                  children: [
                    Image.asset(
                      'assets/top_heades.png',
                      width: double.infinity,
                      height: 306.h,
                      fit: BoxFit.cover,
                      alignment: Alignment.topRight,
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(10.w, 36.h, 20.w, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CommonWidgets.backButton(context),
                          SizedBox(height: 20.h),
                          Image.asset(
                            'assets/app_icon.png',
                            width: 220.w,
                            fit: BoxFit.cover,
                          ),
                        ],
                      ),
                    ),
                    Container(
                      width: double.infinity,
                      margin: EdgeInsets.only(top: 252.h, bottom: 15.h),
                      padding: EdgeInsets.fromLTRB(16.w, 32.h, 16.w, 28.h),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(22.r),
                        border: Border.all(color: AppColors.border),
                        boxShadow: const [
                          BoxShadow(
                            color: AppColors.shadowSoft,
                            offset: Offset(0, -8),
                            blurRadius: 24,
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Forgot Password?',
                            style: GoogleFonts.inter(
                              fontSize: 24.sp,
                              fontWeight: FontWeight.bold,
                              height: 1.33,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          SizedBox(height: 10.h),
                          Text(
                            "Enter your registered email address or contact HR / IT support to reset your CRM password.",
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              height: 1.43,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          SizedBox(height: 26.h),
                          TextField(
                            controller: _emailController,
                            keyboardType: TextInputType.emailAddress,
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 16.sp,
                            ),
                            decoration: InputDecoration(
                              hintText: 'Enter your registered email',
                              prefixIcon: const Icon(
                                Icons.mail_outline,
                                color: AppColors.primaryBlue,
                              ),
                              filled: true,
                              fillColor: AppColors.surface,
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8.r),
                                borderSide: const BorderSide(
                                  color: AppColors.border,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8.r),
                                borderSide: const BorderSide(
                                  color: AppColors.primaryBlue,
                                  width: 1.4,
                                ),
                              ),
                            ),
                          ),
                          SizedBox(height: 22.h),
                          SizedBox(
                            height: 54.h,
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed: () {
                                final email = _emailController.text.trim();
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      email.isEmpty
                                          ? 'Please enter your registered email address.'
                                          : 'Please contact TrueRoot IT/HR to reset access for $email.',
                                    ),
                                  ),
                                );
                              },
                              style: AppTheme.ctaElevatedButtonStyle.copyWith(
                                shape: WidgetStatePropertyAll(
                                  RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8.r),
                                  ),
                                ),
                              ),
                              child: Text(
                                'Request Password Reset',
                                style: TextStyle(
                                  fontSize: 16.sp,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
