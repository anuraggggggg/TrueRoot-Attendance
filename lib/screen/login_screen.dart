import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/core/theme/app_theme.dart';
import 'package:trueroot_attendance/constant/screen_utils.dart';
import 'package:trueroot_attendance/provider/auth_provider.dart';
import 'package:trueroot_attendance/router/app_router.dart';
import 'package:trueroot_attendance/screen/forgot_password_screen.dart';
import 'package:url_launcher/url_launcher.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _rememberMe = true;
  bool _hidePassword = true;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final autoLogoutNotice = context.watch<AuthProvider>().autoLogoutNotice;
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
                    const _HeaderArt(),
                    Padding(
                      padding: EdgeInsets.fromLTRB(10.w, 0.h, 10.w, 20.h),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(height: 24.h),
                          SizedBox(height: 196.h),
                          if (autoLogoutNotice != null) ...[
                            Container(
                              width: double.infinity,
                              margin: EdgeInsets.only(bottom: 12.h),
                              padding: EdgeInsets.all(12.r),
                              decoration: BoxDecoration(
                                color: AppColors.orangeSoft,
                                borderRadius: BorderRadius.circular(12.r),
                                border: Border.all(
                                  color: AppColors.orangeBorder,
                                ),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.schedule_outlined,
                                    color: AppColors.secondaryOrange,
                                  ),
                                  SizedBox(width: 10.w),
                                  Expanded(
                                    child: Text(
                                      autoLogoutNotice,
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5.sp,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    onPressed: () => context
                                        .read<AuthProvider>()
                                        .clearAutoLogoutNotice(),
                                    icon: const Icon(
                                      Icons.close,
                                      size: 18,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          _LoginCard(
                            emailController: _emailController,
                            passwordController: _passwordController,
                            rememberMe: _rememberMe,
                            hidePassword: _hidePassword,
                            onRememberChanged: (value) {
                              setState(() => _rememberMe = value ?? false);
                            },
                            onPasswordVisibilityChanged: () {
                              setState(() => _hidePassword = !_hidePassword);
                            },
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

class _HeaderArt extends StatelessWidget {
  const _HeaderArt();

  @override
  Widget build(BuildContext context) {
    return Stack(children: [Image.asset('assets/login.png')]);
  }
}

class _LoginCard extends StatelessWidget {
  const _LoginCard({
    required this.emailController,
    required this.passwordController,
    required this.rememberMe,
    required this.hidePassword,
    required this.onRememberChanged,
    required this.onPasswordVisibilityChanged,
  });

  final TextEditingController emailController;
  final TextEditingController passwordController;
  final bool rememberMe;
  final bool hidePassword;
  final ValueChanged<bool?> onRememberChanged;
  final VoidCallback onPasswordVisibilityChanged;

  @override
  Widget build(BuildContext context) {
    final authProvider = context.watch<AuthProvider>();

    Future<void> loginWithEmailAndPassword() async {
      final identifier = emailController.text.trim();
      final password = passwordController.text;

      if (identifier.isEmpty || password.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please enter email/mobile and password.'),
          ),
        );
        return;
      }

      final auth = context.read<AuthProvider>();
      final response = await auth.login(
        email: identifier.contains('@') ? identifier : null,
        mobile: identifier.contains('@') ? null : identifier,
        password: password,
      );

      if (!context.mounted) return;

      if (response != null && auth.requiresOtp) {
        Navigator.of(context).pushNamed(AppRouter.otpVerification);
        return;
      }

      if (response != null && auth.isAuthenticated) {
        Navigator.of(context).pushReplacementNamed(AppRouter.dashboard);
        return;
      }

      final error = auth.loginError;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error ?? 'Login failed. Please try again.')),
      );
    }

    return Container(
      width: double.infinity,
      padding: AppSpacing.cardPadding,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(28.r),
        border: Border.all(color: AppColors.border),
        boxShadow: [
          BoxShadow(
            color: AppColors.shadowElevated,
            blurRadius: 28.r,
            offset: Offset(0, 12.h),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Welcome Back!',
            style: GoogleFonts.inter(
              fontSize: 24,
              fontWeight: FontWeight.bold,
              height: 1.33,
              color: AppColors.textPrimary,
            ),
          ),
          SizedBox(height: 12.h),
          Text(
            'Login with your TrueRoot Realty CRM credentials to mark attendance, apply for leaves, and view payslips.',
            style: GoogleFonts.inter(
              fontSize: 15,
              fontWeight: FontWeight.normal,
              height: 1.5,
              color: AppColors.textSecondary,
            ),
          ),
          SizedBox(height: 26.h),
          CommonWidgets.fieldLabel('Email / Mobile Number'),
          SizedBox(height: 10.h),
          _LoginInputField(
            icon: Icons.person_outline_rounded,
            hint: 'Enter registered email or mobile',
            controller: emailController,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.next,
            enabled: !authProvider.isLoading,
          ),
          SizedBox(height: 20.h),
          CommonWidgets.fieldLabel('Password'),
          SizedBox(height: 10.h),
          _LoginInputField(
            icon: Icons.lock_outline,
            hint: 'Enter your password',
            controller: passwordController,
            obscureText: hidePassword,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
              if (!authProvider.isLoading) {
                loginWithEmailAndPassword();
              }
            },
            enabled: !authProvider.isLoading,
            suffix: IconButton(
              onPressed: authProvider.isLoading
                  ? null
                  : onPasswordVisibilityChanged,
              icon: Icon(
                hidePassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                color: AppColors.textSecondary,
                size: 24.sp,
              ),
            ),
          ),
          SizedBox(height: 14.h),
          Row(
            children: [
              SizedBox(
                width: 24.w,
                height: 24.h,
                child: Checkbox(
                  value: rememberMe,
                  onChanged: authProvider.isLoading ? null : onRememberChanged,
                  activeColor: AppColors.primaryBlue,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(4.r),
                  ),
                ),
              ),
              SizedBox(width: 8.w),
              Expanded(
                child: Text(
                  'Remember me',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w600,
                    fontSize: 14.sp,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(width: 8.w),
              TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const ForgotPasswordScreen(),
                    ),
                  );
                },
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  'Forgot Password?',
                  style: TextStyle(
                    color: AppColors.primaryBlue,
                    fontWeight: FontWeight.w800,
                    fontSize: 14.sp,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: 18.h),
          SizedBox(
            height: 58.h,
            width: double.infinity,
            child: ElevatedButton(
              onPressed: authProvider.isLoading
                  ? null
                  : loginWithEmailAndPassword,
              style: AppTheme.ctaElevatedButtonStyle.copyWith(
                shape: WidgetStatePropertyAll(
                  RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10.r),
                  ),
                ),
              ),
              child: authProvider.isLoading
                  ? SizedBox(
                      width: 22.w,
                      height: 22.w,
                      child: const CircularProgressIndicator(
                        strokeWidth: 2.4,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          AppColors.white,
                        ),
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Login',
                          style: TextStyle(
                            fontSize: 18.sp,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        SizedBox(width: 16.w),
                        Icon(Icons.arrow_forward, size: 24.sp),
                      ],
                    ),
            ),
          ),
          SizedBox(height: 24.h),
          const _HelpPanel(),
        ],
      ),
    );
  }
}

class _LoginInputField extends StatelessWidget {
  const _LoginInputField({
    required this.icon,
    required this.hint,
    required this.controller,
    this.keyboardType,
    this.textInputAction,
    this.obscureText = false,
    this.suffix,
    this.onSubmitted,
    this.enabled = true,
  });

  final IconData icon;
  final String hint;
  final TextEditingController controller;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final bool obscureText;
  final Widget? suffix;
  final ValueChanged<String>? onSubmitted;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      obscureText: obscureText,
      onSubmitted: onSubmitted,
      enabled: enabled,
      style: AppStyles.inputText,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: AppStyles.inputHint,
        prefixIcon: Container(
          width: 54.w,
          height: 54.h,
          margin: EdgeInsets.all(8.r),
          decoration: BoxDecoration(
            color: AppColors.primaryLight,
            borderRadius: BorderRadius.circular(8.r),
          ),
          child: Icon(icon, color: AppColors.primaryBlue, size: 24.sp),
        ),
        suffixIcon: suffix,
        filled: true,
        fillColor: AppColors.surface,
        contentPadding: EdgeInsets.symmetric(horizontal: 18.w, vertical: 20.h),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10.r),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10.r),
          borderSide: const BorderSide(color: AppColors.primaryBlue, width: 1.4),
        ),
      ),
    );
  }
}

class _HelpPanel extends StatelessWidget {
  const _HelpPanel();

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => launchUrl(Uri(scheme: 'tel', path: '+919876543210')),
      borderRadius: BorderRadius.circular(12.r),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.all(16.r),
        decoration: BoxDecoration(
          color: AppColors.primaryLight,
          borderRadius: BorderRadius.circular(12.r),
          border: Border.all(color: AppColors.infoBorder),
        ),
        child: Row(
          children: [
            CircleAvatar(
              radius: 26.r,
              backgroundColor: AppColors.surface,
              child: Icon(
                Icons.headset_mic_outlined,
                color: AppColors.primaryBlue,
                size: 26.sp,
              ),
            ),
            SizedBox(width: 14.w),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Need help?',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      height: 1.5,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 4.h),
                  Text(
                    'Contact TrueRoot HR / IT support',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.phone, color: AppColors.primaryBlue, size: 18.sp),
          ],
        ),
      ),
    );
  }
}
