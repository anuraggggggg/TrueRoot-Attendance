import 'package:flutter/material.dart';

/// Centralized TrueRoot Realty brand palette and semantic color tokens.
///
/// This file is the single source of truth for all colors across the app.
class AppColors {
  const AppColors._();

  // Brand Core
  static const Color primaryBlue = Color(0xFF1568BD);
  static const Color primaryDark = Color(0xFF104E91);
  static const Color primaryLight = Color(0xFFE8F2FC);
  static const Color secondaryOrange = Color(0xFFF76D09);
  static const Color accentYellow = Color(0xFFFDBF06);
  static const Color skyBlue = Color(0xFF73A6D8);

  // Neutrals & Surfaces
  static const Color background = Color(0xFFF4F7FB);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color darkBackground = Color(0xFF18202A);
  static const Color darkSurface = Color(0xFF263445);
  static const Color textPrimary = Color(0xFF172333);
  static const Color textSecondary = Color(0xFF64748B);
  static const Color border = Color(0xFFE2E8F0);

  // Semantic Status
  static const Color success = Color(0xFF16A36A);
  static const Color error = Color(0xFFDC4545);
  static const Color warning = Color(0xFFD99A13);

  // Derived Tints & Utility Tokens (keep all color constants centralized here)
  static const Color white = surface;
  static const Color whiteMuted = Color(0x8AFFFFFF);
  static const Color black = Color(0xFF000000);
  static const Color transparent = Colors.transparent;
  static const Color textMuted = Color(0xFF94A3B8);
  static const Color surfaceAlt = Color(0xFFF8FAFC);
  static const Color surfaceMuted = Color(0xFFF1F5F9);

  // Soft Status Surfaces & Borders
  static const Color orangeSoft = Color(0xFFFFF1E6);
  static const Color orangeBorder = Color(0xFFFBD1B3);
  static const Color successSoft = Color(0xFFE8F8F1);
  static const Color successBorder = Color(0xFFA6E3C9);
  static const Color errorSoft = Color(0xFFFDECEC);
  static const Color errorBorder = Color(0xFFF5BABA);
  static const Color warningSoft = Color(0xFFFEF7E6);
  static const Color warningBorder = Color(0xFFF4DC9C);
  static const Color yellowSoft = Color(0xFFFFF8E1);
  static const Color infoBorder = Color(0xFFBDD8F5);

  // Shadows & Overlays
  static const Color shadow = Color(0x14172333);
  static const Color shadowSoft = Color(0x0D172333);
  static const Color shadowElevated = Color(0x1F104E91);
  static const Color scrim = Color(0x7518202A);

  // Brand Splash Tokens
  static const Color splashBackground = Color(0xFF0F1724);
  static const Color splashOrange = Color(0xFFFF5E00);
  static const Color splashOrangeMid = Color(0xFFFF9500);
  static const Color splashYellow = Color(0xFFFFCC00);
  static const Color splashBlue = Color(0xFF1E6BF1);
}
