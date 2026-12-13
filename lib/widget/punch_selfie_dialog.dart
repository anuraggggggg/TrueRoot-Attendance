import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/core/theme/app_theme.dart';
import 'package:trueroot_attendance/services/permission_onboarding_service.dart';

class PunchSelfieResult {
  const PunchSelfieResult({required this.imagePath, this.note});

  final String imagePath;
  final String? note;
}

class PunchInSelfieDialog extends StatefulWidget {
  const PunchInSelfieDialog({super.key, this.isPunchOut = false});

  final bool isPunchOut;

  @override
  State<PunchInSelfieDialog> createState() => _PunchInSelfieDialogState();
}

class _PunchInSelfieDialogState extends State<PunchInSelfieDialog>
    with WidgetsBindingObserver {
  CameraController? _cameraController;
  List<CameraDescription> _cameras = const [];
  CameraDescription? _selectedCamera;
  String? _imagePath;
  Uint8List? _preview;
  bool _isCameraLoading = true;
  bool _isCapturing = false;
  bool _permissionDenied = false;
  String? _error;
  final TextEditingController _noteController = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startCamera();
  }

  Future<void> _disposeCameraController() async {
    final controller = _cameraController;
    if (controller == null) return;

    if (mounted) {
      setState(() => _cameraController = null);
      final frame = Completer<void>();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!frame.isCompleted) frame.complete();
      });
      await frame.future;
    } else {
      _cameraController = null;
    }

    try {
      await controller.dispose();
    } catch (_) {}
  }

  Future<void> _startCamera({CameraDescription? camera}) async {
    if (mounted) {
      setState(() {
        _isCameraLoading = true;
        _permissionDenied = false;
        _error = null;
      });
    }
    try {
      final cameraStatus = await Permission.camera.status;
      if (cameraStatus.isDenied || cameraStatus.isPermanentlyDenied) {
        if (mounted) {
          setState(() {
            _isCameraLoading = false;
            _permissionDenied = true;
            _error =
                'Camera permission is disabled. Open device Settings to allow Camera for selfie verification.';
          });
        }
        return;
      }

      final cameras = _cameras.isEmpty ? await availableCameras() : _cameras;
      if (cameras.isEmpty) {
        throw StateError('No camera was found on this device.');
      }
      final preferredCamera = camera ?? _selectedCamera;
      final selectedCamera =
          preferredCamera ??
          cameras.firstWhere(
            (c) => c.lensDirection == CameraLensDirection.front,
            orElse: () => cameras.firstWhere(
              (c) => c.lensDirection == CameraLensDirection.back,
              orElse: () => cameras.first,
            ),
          );

      await _disposeCameraController();

      final controller = CameraController(
        selectedCamera,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _cameras = cameras;
        _selectedCamera = selectedCamera;
        _cameraController = controller;
        _isCameraLoading = false;
      });
    } catch (error) {
      if (mounted) {
        final msg = error.toString().toLowerCase();
        setState(() {
          _isCameraLoading = false;
          _permissionDenied =
              msg.contains('access') || msg.contains('permission');
          _error = 'Camera access is required: $error';
        });
      }
    }
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _isCameraLoading || _isCapturing) return;
    final current = _selectedCamera;
    final backCamera = _cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
      orElse: () => _cameras.first,
    );
    final frontCamera = _cameras.firstWhere(
      (c) => c.lensDirection == CameraLensDirection.front,
      orElse: () => _cameras.first,
    );
    final nextCamera = current?.lensDirection == CameraLensDirection.back
        ? frontCamera
        : backCamera;
    setState(() {
      _imagePath = null;
      _preview = null;
    });
    await _startCamera(camera: nextCamera);
  }

  Future<void> _capture() async {
    if (_preview != null) {
      await _cameraController?.resumePreview();
      setState(() {
        _imagePath = null;
        _preview = null;
      });
      return;
    }
    final controller = _cameraController;
    if (controller == null ||
        !controller.value.isInitialized ||
        controller.value.isTakingPicture) {
      return;
    }
    setState(() {
      _isCapturing = true;
      _error = null;
    });
    try {
      final image = await controller.takePicture();
      final bytes = await image.readAsBytes();
      if (!mounted) return;
      await controller.pausePreview();
      setState(() {
        _imagePath = image.path;
        _preview = bytes;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Camera capture failed: $error');
      }
    } finally {
      if (mounted) setState(() => _isCapturing = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      _disposeCameraController();
    } else if (state == AppLifecycleState.resumed) {
      _startCamera(camera: _selectedCamera);
    }
  }

  @override
  void dispose() {
    _noteController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    final controller = _cameraController;
    _cameraController = null;
    controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: EdgeInsets.all(16.r),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16.r)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960, maxHeight: 760),
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.all(18.r),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.isPunchOut
                              ? 'Capture punch-out selfie'
                              : 'Capture punch-in selfie',
                          style: GoogleFonts.inter(
                            fontSize: 21.sp,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        SizedBox(height: 7.h),
                        Text(
                          widget.isPunchOut
                              ? 'Take a clear photo, review it, and confirm to complete today’s punch out.'
                              : 'Take a clear photo, review it, and confirm to complete today’s punch in.',
                          style: GoogleFonts.inter(
                            fontSize: 12.sp,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Padding(
                padding: EdgeInsets.all(18.r),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final preview = Container(
                      width: double.infinity,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: AppColors.darkBackground,
                        borderRadius: BorderRadius.circular(14.r),
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (_preview != null)
                            Image.memory(_preview!, fit: BoxFit.cover)
                          else if (_cameraController?.value.isInitialized ??
                              false)
                            CameraPreview(
                              _cameraController!,
                              key: ValueKey(
                                _selectedCamera?.name ?? 'camera-preview',
                              ),
                            )
                          else
                            Center(
                              child: _isCameraLoading
                                  ? const CircularProgressIndicator(
                                      color: AppColors.white,
                                    )
                                  : const Icon(
                                      Icons.no_photography_outlined,
                                      size: 64,
                                      color: AppColors.whiteMuted,
                                    ),
                            ),
                          if (_preview == null &&
                              (_cameraController?.value.isInitialized ?? false))
                            Center(
                              child: Container(
                                width: constraints.maxWidth < 720 ? 190.w : 260,
                                height: constraints.maxWidth < 720
                                    ? 230.h
                                    : 320,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(120.r),
                                  border: Border.all(
                                    color: AppColors.white,
                                    width: 2,
                                  ),
                                ),
                              ),
                            ),
                          if (_preview == null && _cameras.length > 1)
                            Positioned(
                              top: 12.h,
                              right: 12.w,
                              child: Material(
                                color: AppColors.scrim,
                                borderRadius: BorderRadius.circular(999.r),
                                child: InkWell(
                                  onTap: _isCameraLoading || _isCapturing
                                      ? null
                                      : _switchCamera,
                                  borderRadius: BorderRadius.circular(999.r),
                                  child: Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 10.w,
                                      vertical: 8.h,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.cameraswitch_rounded,
                                          size: 18.sp,
                                          color: AppColors.white,
                                        ),
                                        SizedBox(width: 6.w),
                                        Text(
                                          _selectedCamera?.lensDirection ==
                                                  CameraLensDirection.back
                                              ? 'Back'
                                              : 'Front',
                                          style: GoogleFonts.inter(
                                            color: AppColors.white,
                                            fontSize: 11.sp,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          Positioned(
                            left: 12.w,
                            right: 12.w,
                            bottom: 14.h,
                            child: Text(
                              _preview == null
                                  ? 'Align your face inside the frame'
                                  : 'Review your selfie before confirming',
                              textAlign: TextAlign.center,
                              style: GoogleFonts.inter(
                                color: AppColors.white,
                                fontWeight: FontWeight.w600,
                                shadows: const [
                                  Shadow(color: AppColors.black, blurRadius: 5),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                    final actions = Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _SelfieTip(
                          icon: Icons.camera_alt_outlined,
                          title: 'Capture a clear selfie',
                          description:
                              'Use the front or back camera in a well-lit area and keep your face centred.',
                        ),
                        if (_error != null) ...[
                          SizedBox(height: 12.h),
                          _SelfieError(
                            message: _error!,
                            showOpenSettings: _permissionDenied,
                          ),
                        ],
                        SizedBox(height: 14.h),
                        TextFormField(
                          controller: _noteController,
                          maxLines: 2,
                          style: GoogleFonts.inter(
                            fontSize: 12.sp,
                            color: AppColors.textPrimary,
                          ),
                          decoration: InputDecoration(
                            hintText: widget.isPunchOut
                                ? 'Add punch-out note / remark (optional)...'
                                : 'Add punch-in note / remark (optional)...',
                            hintStyle: GoogleFonts.inter(
                              fontSize: 11.5.sp,
                              color: AppColors.textMuted,
                            ),
                            filled: true,
                            fillColor: AppColors.surfaceAlt,
                            contentPadding: EdgeInsets.all(10.r),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10.r),
                              borderSide: const BorderSide(
                                color: AppColors.border,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10.r),
                              borderSide: const BorderSide(
                                color: AppColors.border,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10.r),
                              borderSide: const BorderSide(
                                color: AppColors.primaryBlue,
                                width: 1.4,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(height: 14.h),
                        ElevatedButton.icon(
                          onPressed:
                              _isCameraLoading || _isCapturing || _error != null
                              ? null
                              : _capture,
                          style: AppTheme.ctaElevatedButtonStyle,
                          icon: _isCapturing
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.white,
                                  ),
                                )
                              : const Icon(Icons.camera_alt_outlined),
                          label: Text(
                            _preview == null
                                ? 'Capture selfie'
                                : 'Retake selfie',
                          ),
                        ),
                        SizedBox(height: 10.h),
                        ElevatedButton.icon(
                          onPressed: _imagePath == null
                              ? null
                              : () {
                                  final noteText = _noteController.text.trim();
                                  Navigator.pop(
                                    context,
                                    PunchSelfieResult(
                                      imagePath: _imagePath!,
                                      note: noteText.isEmpty ? null : noteText,
                                    ),
                                  );
                                },
                          icon: const Icon(Icons.verified_outlined),
                          label: Text(
                            widget.isPunchOut
                                ? 'Confirm punch-out selfie'
                                : 'Confirm punch-in selfie',
                          ),
                        ),
                        SizedBox(height: 10.h),
                        OutlinedButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Cancel'),
                        ),
                      ],
                    );
                    if (constraints.maxWidth < 720) {
                      return Column(
                        children: [
                          Expanded(flex: 3, child: preview),
                          SizedBox(height: 14.h),
                          Flexible(
                            flex: 2,
                            child: SingleChildScrollView(child: actions),
                          ),
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(flex: 3, child: preview),
                        SizedBox(width: 18.w),
                        Expanded(flex: 2, child: actions),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SelfieTip extends StatelessWidget {
  const _SelfieTip({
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
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(12.r),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: AppColors.primaryBlue),
          SizedBox(width: 10.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                SizedBox(height: 5.h),
                Text(
                  description,
                  style: GoogleFonts.inter(
                    fontSize: 11.sp,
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

class _SelfieError extends StatelessWidget {
  const _SelfieError({
    required this.message,
    this.showOpenSettings = false,
  });

  final String message;
  final bool showOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(12.r),
      decoration: BoxDecoration(
        color: AppColors.errorSoft,
        borderRadius: BorderRadius.circular(10.r),
        border: Border.all(color: AppColors.errorBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message,
            style: GoogleFonts.inter(
              fontSize: 11.sp,
              fontWeight: FontWeight.w600,
              color: AppColors.error,
            ),
          ),
          if (showOpenSettings) ...[
            SizedBox(height: 8.h),
            OutlinedButton.icon(
              onPressed: () =>
                  PermissionOnboardingService.instance.openDeviceSettings(),
              icon: const Icon(Icons.settings_outlined, size: 16),
              label: const Text('Open Device Settings'),
            ),
          ],
        ],
      ),
    );
  }
}
