import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';

extension SafeSpExtension on num {
  double get safeSp {
    final val = sp;
    return val > 0 ? val : toDouble();
  }
}

class AppStyles {
  const AppStyles._();

  static TextStyle get inputHint => GoogleFonts.inter(
    fontSize: 16,
    fontWeight: FontWeight.normal,
    height: 1.35,
    color: AppColors.textMuted,
  );

  static TextStyle get inputText => GoogleFonts.inter(
    color: AppColors.textPrimary,
    fontWeight: FontWeight.w600,
    fontSize: 18.safeSp,
  );
}

class AppSpacing {
  const AppSpacing._();

  static EdgeInsets get cardPadding => EdgeInsets.symmetric(
    horizontal: 28.w,
    vertical: 32.h,
  );
}

class CommonWidgets {
  const CommonWidgets._();

  static Widget backButton(BuildContext context) {
    return SizedBox(
      height: 44,
      width: 44,
      child: OutlinedButton(
        onPressed: () => Navigator.of(context).maybePop(),
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          backgroundColor: AppColors.surface,
          side: const BorderSide(color: AppColors.border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12.r),
          ),
        ),
        child: Icon(
          Icons.arrow_back_ios_new,
          size: 15.sp,
          color: AppColors.textPrimary,
        ),
      ),
    );
  }

  static Widget fieldLabel(String text) {
    return Text(
      text,
      style: GoogleFonts.inter(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        height: 1.35,
        letterSpacing: 0.3,
        color: AppColors.textPrimary,
      ),
    );
  }
}
