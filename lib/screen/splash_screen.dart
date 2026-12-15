import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';

/// Full-bleed animated startup splash screen for TrueRoot Realty.
///
/// Mirrors the standalone animated SVG sequence: "TRUE" and "ROOT" slide in,
/// the house roofline draws along its path, the 4-pane window pops in, and
/// "REALTY" plus the tagline fade upward above subtle architectural line art.
class TrueRootSplashScreen extends StatefulWidget {
  const TrueRootSplashScreen({super.key, this.onCompleted});

  /// Called once the entrance animation completes.
  final VoidCallback? onCompleted;

  @override
  State<TrueRootSplashScreen> createState() => _TrueRootSplashScreenState();
}

class _TrueRootSplashScreenState extends State<TrueRootSplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _completed = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2300),
    )..addStatusListener(_handleStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;

    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1.0;
      WidgetsBinding.instance.addPostFrameCallback((_) => _notifyCompleted());
    } else {
      _controller.forward();
    }
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _notifyCompleted();
    }
  }

  void _notifyCompleted() {
    if (_completed || !mounted) return;
    _completed = true;
    widget.onCompleted?.call();
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: AppColors.transparent,
        systemNavigationBarColor: AppColors.splashBackground,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: AppColors.splashBackground,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Subtle architectural blueprint line art anchored to the bottom.
            Align(
              alignment: Alignment.bottomCenter,
              child: IgnorePointer(
                child: SizedBox(
                  width: double.infinity,
                  height: MediaQuery.sizeOf(context).height * 0.30,
                  child: const RepaintBoundary(
                    child: CustomPaint(painter: _BlueprintPainter()),
                  ),
                ),
              ),
            ),
            // Centered animated TrueRoot Realty wordmark & tagline.
            SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: AspectRatio(
                      aspectRatio: 936 / 350,
                      child: RepaintBoundary(
                        child: AnimatedBuilder(
                          animation: _controller,
                          builder: (context, _) {
                            return CustomPaint(
                              painter: _TrueRootLogoPainter(
                                progress: _controller.value,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrueRootLogoPainter extends CustomPainter {
  const _TrueRootLogoPainter({required this.progress});

  final double progress;

  static const double _designW = 936.0;
  static const double _designH = 350.0;

  double _interval(double begin, double end, Curve curve) {
    if (progress <= begin) return 0.0;
    if (progress >= end) return 1.0;
    return curve.transform((progress - begin) / (end - begin));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / _designW, size.height / _designH);
    final offsetX = (size.width - _designW * scale) / 2;
    final offsetY = (size.height - _designH * scale) / 2;

    canvas.save();
    canvas.translate(offsetX, offsetY);
    canvas.scale(scale);

    _paintTrue(canvas);
    _paintRoot(canvas);
    _paintRoof(canvas);
    _paintWindow(canvas);
    _paintRealty(canvas);
    _paintTagline(canvas);

    canvas.restore();
  }

  void _paintTrue(Canvas canvas) {
    final t = _interval(0.03, 0.32, Curves.easeOutCubic);
    if (t <= 0) return;

    final dx = -46.0 * (1.0 - t);
    canvas.save();
    canvas.translate(dx, 0);

    final paint = Paint()
      ..shader = ui.Gradient.linear(
        const Offset(60, 126),
        const Offset(444, 126),
        [
          AppColors.splashOrange.withValues(alpha: t),
          AppColors.splashOrangeMid.withValues(alpha: t),
          AppColors.splashYellow.withValues(alpha: t),
        ],
        const [0.0, 0.55, 1.0],
      );

    // T
    final tPath = Path()
      ..moveTo(60, 66)
      ..lineTo(146, 66)
      ..lineTo(146, 90)
      ..lineTo(115, 90)
      ..lineTo(115, 186)
      ..lineTo(91, 186)
      ..lineTo(91, 90)
      ..lineTo(60, 90)
      ..close();

    // R
    final rPath = Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(160, 66)
      ..lineTo(214, 66)
      ..arcToPoint(
        const Offset(214, 136),
        radius: const Radius.elliptical(34, 35),
        clockwise: true,
      )
      ..lineTo(184, 136)
      ..lineTo(184, 186)
      ..lineTo(160, 186)
      ..close()
      ..moveTo(184, 88)
      ..lineTo(184, 114)
      ..lineTo(212, 114)
      ..arcToPoint(
        const Offset(212, 88),
        radius: const Radius.circular(13),
        clockwise: false,
      )
      ..close()
      ..moveTo(196, 134)
      ..lineTo(222, 134)
      ..lineTo(250, 186)
      ..lineTo(223, 186)
      ..close();

    // U
    final uPath = Path()
      ..moveTo(264, 66)
      ..lineTo(288, 66)
      ..lineTo(288, 142)
      ..arcToPoint(
        const Offset(328, 142),
        radius: const Radius.circular(20),
        clockwise: false,
      )
      ..lineTo(328, 66)
      ..lineTo(352, 66)
      ..lineTo(352, 142)
      ..arcToPoint(
        const Offset(264, 142),
        radius: const Radius.circular(44),
        clockwise: true,
      )
      ..close();

    // E (angled bottom bar framing the roof peak)
    final ePath = Path()
      ..moveTo(368, 66)
      ..lineTo(444, 66)
      ..lineTo(444, 88)
      ..lineTo(392, 88)
      ..lineTo(392, 115)
      ..lineTo(434, 115)
      ..lineTo(434, 137)
      ..lineTo(392, 137)
      ..lineTo(392, 164)
      ..lineTo(410, 164)
      ..lineTo(394, 186)
      ..lineTo(368, 186)
      ..close();

    canvas.drawPath(tPath, paint);
    canvas.drawPath(rPath, paint);
    canvas.drawPath(uPath, paint);
    canvas.drawPath(ePath, paint);
    canvas.restore();
  }

  void _paintRoot(Canvas canvas) {
    final t = _interval(0.06, 0.35, Curves.easeOutCubic);
    if (t <= 0) return;

    final dx = 46.0 * (1.0 - t);
    canvas.save();
    canvas.translate(dx, 0);

    final paint = Paint()..color = AppColors.splashBlue.withValues(alpha: t);

    // R (bowl + tailored stem + diagonal leg parallel to roofline)
    final rPath = Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(468, 66)
      ..lineTo(522, 66)
      ..arcToPoint(
        const Offset(522, 132),
        radius: const Radius.elliptical(34, 33),
        clockwise: true,
      )
      ..lineTo(492, 132)
      ..lineTo(492, 136)
      ..lineTo(468, 118)
      ..close()
      ..moveTo(492, 86)
      ..lineTo(492, 112)
      ..lineTo(520, 112)
      ..arcToPoint(
        const Offset(520, 86),
        radius: const Radius.circular(13),
        clockwise: false,
      )
      ..close()
      ..moveTo(490, 124)
      ..lineTo(518, 124)
      ..lineTo(576, 196)
      ..lineTo(549, 196)
      ..close();

    // O #1
    final o1Path = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCenter(center: const Offset(618, 126), width: 100, height: 120))
      ..addOval(Rect.fromCenter(center: const Offset(618, 126), width: 52, height: 72));

    // O #2
    final o2Path = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCenter(center: const Offset(732, 126), width: 100, height: 120))
      ..addOval(Rect.fromCenter(center: const Offset(732, 126), width: 52, height: 72));

    // T
    final tPath = Path()
      ..moveTo(792, 66)
      ..lineTo(878, 66)
      ..lineTo(878, 90)
      ..lineTo(847, 90)
      ..lineTo(847, 186)
      ..lineTo(823, 186)
      ..lineTo(823, 90)
      ..lineTo(792, 90)
      ..close();

    canvas.drawPath(rPath, paint);
    canvas.drawPath(o1Path, paint);
    canvas.drawPath(o2Path, paint);
    canvas.drawPath(tPath, paint);
    canvas.restore();
  }

  void _paintRoof(Canvas canvas) {
    final yellowT = _interval(0.24, 0.56, Curves.easeInOutCubic);
    if (yellowT > 0) {
      final yellowPath = Path()
        ..moveTo(412, 168)
        ..lineTo(456, 126)
        ..lineTo(516, 184);
      _drawPartialStroke(
        canvas,
        yellowPath,
        yellowT,
        Paint()
          ..color = AppColors.splashYellow
          ..style = PaintingStyle.stroke
          ..strokeWidth = 8.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    final blueT = _interval(0.33, 0.58, Curves.easeInOutCubic);
    if (blueT > 0) {
      final bluePath = Path()
        ..moveTo(482, 132)
        ..lineTo(542, 194);
      _drawPartialStroke(
        canvas,
        bluePath,
        blueT,
        Paint()
          ..color = AppColors.splashBlue
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
  }

  void _drawPartialStroke(
    Canvas canvas,
    Path path,
    double fraction,
    Paint paint,
  ) {
    for (final metric in path.computeMetrics()) {
      final extracted = metric.extractPath(0, metric.length * fraction);
      canvas.drawPath(extracted, paint);
    }
  }

  void _paintWindow(Canvas canvas) {
    const panes = [
      (rect: Rect.fromLTWH(444, 150, 10, 10), color: AppColors.splashYellow, delay: 0.48),
      (rect: Rect.fromLTWH(458, 150, 10, 10), color: AppColors.splashBlue, delay: 0.505),
      (rect: Rect.fromLTWH(444, 164, 10, 10), color: AppColors.splashYellow, delay: 0.53),
      (rect: Rect.fromLTWH(458, 164, 10, 10), color: AppColors.splashBlue, delay: 0.555),
    ];

    for (final pane in panes) {
      final t = _interval(pane.delay, pane.delay + 0.16, Curves.easeOutBack);
      if (t <= 0) continue;

      final opacity = t.clamp(0.0, 1.0);
      final scale = 0.15 + 0.85 * t;
      final center = pane.rect.center;

      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(scale);
      canvas.translate(-center.dx, -center.dy);
      canvas.drawRRect(
        RRect.fromRectAndRadius(pane.rect, const Radius.circular(1.5)),
        Paint()..color = pane.color.withValues(alpha: opacity),
      );
      canvas.restore();
    }
  }

  void _paintRealty(Canvas canvas) {
    final t = _interval(0.62, 0.86, Curves.easeOutCubic);
    if (t <= 0) return;

    final dy = 18.0 * (1.0 - t);
    canvas.save();
    canvas.translate(0, dy);
    final paint = Paint()..color = AppColors.splashBlue.withValues(alpha: t);

    // R
    final rPath = Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(60, 206)
      ..lineTo(85, 206)
      ..arcToPoint(const Offset(85, 229), radius: const Radius.circular(11.5), clockwise: true)
      ..lineTo(68, 229)
      ..lineTo(68, 246)
      ..lineTo(60, 246)
      ..close()
      ..moveTo(68, 213)
      ..lineTo(68, 222)
      ..lineTo(83, 222)
      ..arcToPoint(const Offset(83, 213), radius: const Radius.circular(4.5), clockwise: false)
      ..close()
      ..moveTo(78, 228)
      ..lineTo(87, 228)
      ..lineTo(101, 246)
      ..lineTo(91, 246)
      ..close();

    // E
    final ePath = Path()
      ..moveTo(128, 206)
      ..lineTo(164, 206)
      ..lineTo(164, 213)
      ..lineTo(136, 213)
      ..lineTo(136, 222)
      ..lineTo(158, 222)
      ..lineTo(158, 229)
      ..lineTo(136, 229)
      ..lineTo(136, 239)
      ..lineTo(164, 239)
      ..lineTo(164, 246)
      ..lineTo(128, 246)
      ..close();

    // A (chevron)
    final aPath = Path()
      ..moveTo(212, 206)
      ..lineTo(234, 246)
      ..lineTo(225, 246)
      ..lineTo(212, 221)
      ..lineTo(199, 246)
      ..lineTo(190, 246)
      ..close();

    // L
    final lPath = Path()
      ..moveTo(262, 206)
      ..lineTo(270, 206)
      ..lineTo(270, 239)
      ..lineTo(294, 239)
      ..lineTo(294, 246)
      ..lineTo(262, 246)
      ..close();

    // T
    final tPath = Path()
      ..moveTo(320, 206)
      ..lineTo(358, 206)
      ..lineTo(358, 213)
      ..lineTo(343, 213)
      ..lineTo(343, 246)
      ..lineTo(335, 246)
      ..lineTo(335, 213)
      ..lineTo(320, 213)
      ..close();

    // Y
    final yPath = Path()
      ..moveTo(384, 206)
      ..lineTo(393, 206)
      ..lineTo(404, 224)
      ..lineTo(415, 206)
      ..lineTo(424, 206)
      ..lineTo(408, 231)
      ..lineTo(408, 246)
      ..lineTo(400, 246)
      ..lineTo(400, 231)
      ..close();

    for (final path in [rPath, ePath, aPath, lPath, tPath, yPath]) {
      canvas.drawPath(path, paint);
    }
    canvas.restore();
  }

  void _paintTagline(Canvas canvas) {
    final t = _interval(0.72, 0.96, Curves.easeOutCubic);
    if (t <= 0) return;

    final dy = 16.0 * (1.0 - t);
    canvas.save();
    canvas.translate(0, dy);

    final orangePaint = Paint()
      ..shader = ui.Gradient.linear(
        const Offset(120, 290),
        const Offset(470, 290),
        [
          AppColors.splashOrange.withValues(alpha: t),
          AppColors.splashYellow.withValues(alpha: t),
        ],
      );

    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        style: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: 5.5,
        ),
        children: [
          TextSpan(
            text: 'PROPERTY WAHI ',
            style: TextStyle(foreground: orangePaint),
          ),
          TextSpan(
            text: 'JO HAI SAHI',
            style: TextStyle(
              color: AppColors.splashBlue.withValues(alpha: t),
            ),
          ),
        ],
      ),
    )..layout();

    textPainter.paint(
      canvas,
      Offset(468 - textPainter.width / 2, 274),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TrueRootLogoPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}

/// Subtle architectural wireframe elevation pattern at the bottom of the splash.
class _BlueprintPainter extends CustomPainter {
  const _BlueprintPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = ui.Gradient.linear(
        const Offset(0, 0),
        Offset(0, size.height),
        [
          AppColors.splashBlue.withValues(alpha: 0.0),
          AppColors.splashBlue.withValues(alpha: 0.16),
          AppColors.splashBlue.withValues(alpha: 0.24),
        ],
        const [0.0, 0.45, 1.0],
      );

    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..shader = ui.Gradient.linear(
        const Offset(0, 0),
        Offset(0, size.height),
        [
          AppColors.splashBlue.withValues(alpha: 0.0),
          AppColors.splashBlue.withValues(alpha: 0.08),
        ],
      );

    // Subtle blueprint grid lines.
    const cols = 12;
    const rows = 5;
    for (int i = 1; i < cols; i++) {
      final x = size.width * (i / cols);
      canvas.drawLine(Offset(x, size.height * 0.2), Offset(x, size.height), gridPaint);
    }
    for (int j = 1; j < rows; j++) {
      final y = size.height * (j / rows);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Architectural building elevations & pitched roof wireframe silhouettes.
    final w = size.width;
    final h = size.height;

    final elevation = Path()
      // Left residential tower wireframe
      ..moveTo(w * 0.04, h)
      ..lineTo(w * 0.04, h * 0.42)
      ..lineTo(w * 0.18, h * 0.30)
      ..lineTo(w * 0.30, h * 0.42)
      ..lineTo(w * 0.30, h)
      ..moveTo(w * 0.18, h * 0.30)
      ..lineTo(w * 0.18, h)
      // Mid-left architectural block
      ..moveTo(w * 0.26, h * 0.56)
      ..lineTo(w * 0.44, h * 0.56)
      ..lineTo(w * 0.44, h)
      ..moveTo(w * 0.34, h * 0.56)
      ..lineTo(w * 0.34, h)
      // Right modern pavilion & pitched roof
      ..moveTo(w * 0.58, h)
      ..lineTo(w * 0.58, h * 0.50)
      ..lineTo(w * 0.74, h * 0.34)
      ..lineTo(w * 0.96, h * 0.48)
      ..lineTo(w * 0.96, h)
      ..moveTo(w * 0.74, h * 0.34)
      ..lineTo(w * 0.74, h)
      ..moveTo(w * 0.64, h * 0.68)
      ..lineTo(w * 0.92, h * 0.68);

    canvas.drawPath(elevation, linePaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
