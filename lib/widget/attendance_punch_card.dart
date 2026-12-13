import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/core/theme/app_theme.dart';

class TodayAttendanceSummary {
  const TodayAttendanceSummary({
    this.status = 'Not Checked In',
    this.checkInAt,
    this.checkOutAt,
    this.canPunchIn = true,
    this.canPunchOut = false,
    this.note,
    this.checkInLocationAddress,
    this.checkOutLocationAddress,
    this.shiftName,
    this.shiftSchedule,
  });

  final String status;
  final DateTime? checkInAt;
  final DateTime? checkOutAt;
  final bool canPunchIn;
  final bool canPunchOut;
  final String? note;
  final String? checkInLocationAddress;
  final String? checkOutLocationAddress;
  final String? shiftName;
  final String? shiftSchedule;

  factory TodayAttendanceSummary.fromApi(Object? source) {
    var root = source is Map
        ? Map<String, dynamic>.from(source)
        : <String, dynamic>{};
    if (root['data'] is Map) {
      root = Map<String, dynamic>.from(root['data'] as Map);
    }
    final record = root['record'] is Map
        ? Map<String, dynamic>.from(root['record'] as Map)
        : root['attendance'] is Map
        ? Map<String, dynamic>.from(root['attendance'] as Map)
        : const <String, dynamic>{};
    final shift = root['shift'] is Map
        ? Map<String, dynamic>.from(root['shift'] as Map)
        : record['shift'] is Map
        ? Map<String, dynamic>.from(record['shift'] as Map)
        : const <String, dynamic>{};

    final checkIn = _parseDate(
      root['checkInAt'] ??
          record['checkInAt'] ??
          root['punchInAt'] ??
          record['punchInAt'],
    );
    final checkOut = _parseDate(
      root['checkOutAt'] ??
          record['checkOutAt'] ??
          root['punchOutAt'] ??
          record['punchOutAt'],
    );

    final status = _firstText([
      root['status'],
      record['status'],
      checkIn == null ? 'Not Checked In' : 'Checked In',
    ]);
    final note =
        (root['note'] ??
                record['note'] ??
                root['reason'] ??
                record['reason'])
            ?.toString();

    final apiCanPunchIn = root['canPunchIn'] ?? record['canPunchIn'];
    final apiCanPunchOut = root['canPunchOut'] ?? record['canPunchOut'];
    final canPunchIn = apiCanPunchIn is bool ? apiCanPunchIn : checkIn == null;
    final canPunchOut = apiCanPunchOut is bool
        ? apiCanPunchOut
        : checkIn != null && checkOut == null;

    final startLabel = _minutesLabel(shift['startTimeMinutes']);
    final endLabel = _minutesLabel(shift['endTimeMinutes']);
    final schedule = startLabel.isEmpty || endLabel.isEmpty
        ? null
        : '$startLabel - $endLabel';

    return TodayAttendanceSummary(
      status: status,
      checkInAt: checkIn,
      checkOutAt: checkOut,
      canPunchIn: canPunchIn,
      canPunchOut: canPunchOut,
      note: note,
      checkInLocationAddress: _firstTextOrNull([
        root['checkInLocationAddress'],
        record['checkInLocationAddress'],
      ]),
      checkOutLocationAddress: _firstTextOrNull([
        root['checkOutLocationAddress'],
        record['checkOutLocationAddress'],
      ]),
      shiftName: _firstTextOrNull([shift['name'], root['shiftName']]),
      shiftSchedule: schedule,
    );
  }

  String get statusLabel => checkInAt == null
      ? 'Not Checked In'
      : checkOutAt == null
      ? 'Checked In'
      : 'Checked Out';

  String get checkInLabel =>
      checkInAt == null ? '---' : _formatTime(checkInAt!);
  String get checkOutLabel =>
      checkOutAt == null ? '---' : _formatTime(checkOutAt!);
  bool get hasPunchedIn => checkInAt != null;
  bool get hasPunchedOut => checkOutAt != null;
}

class AttendancePunchCard extends StatelessWidget {
  const AttendancePunchCard({
    super.key,
    required this.data,
    required this.isLoading,
    required this.onPunchIn,
    required this.onPunchOut,
  });

  final TodayAttendanceSummary data;
  final bool isLoading;
  final VoidCallback onPunchIn;
  final VoidCallback onPunchOut;

  @override
  Widget build(BuildContext context) {
    final isCheckedOut = data.checkOutAt != null;
    final isCheckedIn = data.checkInAt != null && !isCheckedOut;
    final accent = isCheckedOut
        ? AppColors.success
        : isCheckedIn
        ? AppColors.primaryBlue
        : AppColors.secondaryOrange;
    final softAccent = isCheckedOut
        ? AppColors.successSoft
        : isCheckedIn
        ? AppColors.primaryLight
        : AppColors.orangeSoft;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(16.r),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.surface, softAccent],
        ),
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: AppColors.border, width: 1.2),
        boxShadow: const [
          BoxShadow(
            color: AppColors.shadow,
            blurRadius: 18,
            offset: Offset(0, 7),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TODAY’S ATTENDANCE',
                      style: GoogleFonts.inter(
                        fontSize: 10.sp,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    SizedBox(height: 5.h),
                    Text(
                      'Today’s punch',
                      style: GoogleFonts.inter(
                        fontSize: 19.sp,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              if (data.shiftName != null)
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: 10.w,
                    vertical: 6.h,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(10.r),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        data.shiftName!,
                        style: GoogleFonts.inter(
                          fontSize: 11.sp,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      if (data.shiftSchedule != null)
                        Text(
                          data.shiftSchedule!,
                          style: GoogleFonts.inter(
                            fontSize: 10.sp,
                            color: AppColors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
          SizedBox(height: 14.h),
          Container(
            width: double.infinity,
            padding: EdgeInsets.all(14.r),
            decoration: BoxDecoration(
              color: softAccent,
              borderRadius: BorderRadius.circular(9.r),
              border: Border.all(color: accent.withValues(alpha: .45)),
            ),
            child: Row(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Current status',
                      style: GoogleFonts.inter(
                        fontSize: 11.sp,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    SizedBox(height: 6.h),
                    _AttendanceStatusChip(
                      text: data.statusLabel,
                      color: accent,
                    ),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(height: 12.h),
          _PunchInfoBox(
            label: 'PUNCH LOG',
            value: data.checkInAt == null
                ? '---'
                : '${data.checkInLabel} – ${data.checkOutLabel}',
          ),
          SizedBox(height: 10.h),
          _PunchInfoBox(
            label: 'NOTES / LOCATION',
            value: _locationOrNote(data),
          ),
          SizedBox(height: 14.h),
          if (isCheckedOut)
            Container(
              width: double.infinity,
              padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 13.h),
              decoration: BoxDecoration(
                color: AppColors.success,
                borderRadius: BorderRadius.circular(9.r),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.verified_rounded,
                    color: AppColors.white,
                    size: 21,
                  ),
                  SizedBox(width: 10.w),
                  Expanded(
                    child: Text(
                      'Today’s attendance is complete',
                      style: GoogleFonts.inter(
                        color: AppColors.white,
                        fontSize: 13.sp,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: !isLoading && data.canPunchIn ? onPunchIn : null,
                    style: AppTheme.ctaElevatedButtonStyle.copyWith(
                      minimumSize: WidgetStatePropertyAll(Size.fromHeight(48.h)),
                      shape: WidgetStatePropertyAll(
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11.r),
                        ),
                      ),
                    ),
                    icon: isLoading && data.canPunchIn
                        ? SizedBox(
                            width: 17.w,
                            height: 17.w,
                            child: const CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.white,
                            ),
                          )
                        : const Icon(Icons.login_rounded),
                    label: const Text('Punch In'),
                  ),
                ),
                SizedBox(width: 12.w),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed:
                        !isLoading && data.canPunchOut ? onPunchOut : null,
                    style: OutlinedButton.styleFrom(
                      minimumSize: Size.fromHeight(48.h),
                      foregroundColor: AppColors.primaryBlue,
                      side: const BorderSide(color: AppColors.primaryBlue),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11.r),
                      ),
                    ),
                    icon: isLoading && data.canPunchOut
                        ? SizedBox(
                            width: 17.w,
                            height: 17.w,
                            child: const CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.primaryBlue,
                            ),
                          )
                        : const Icon(Icons.logout_rounded),
                    label: const Text('Punch Out'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  static String _locationOrNote(TodayAttendanceSummary data) {
    final parts = <String>[
      if (data.checkInLocationAddress != null)
        'In: ${data.checkInLocationAddress}',
      if (data.checkOutLocationAddress != null)
        'Out: ${data.checkOutLocationAddress}',
      if (data.note != null && data.note!.trim().isNotEmpty)
        data.note!.trim(),
    ];
    return parts.isEmpty ? 'Live selfie & foreground GPS verified on punch' : parts.join('\n');
  }
}

class _AttendanceStatusChip extends StatelessWidget {
  const _AttendanceStatusChip({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 5.h),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(999.r),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7.w,
            height: 7.w,
            decoration: const BoxDecoration(
              color: AppColors.white,
              shape: BoxShape.circle,
            ),
          ),
          SizedBox(width: 6.w),
          Text(
            text,
            style: GoogleFonts.inter(
              color: AppColors.white,
              fontSize: 12.sp,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _PunchInfoBox extends StatelessWidget {
  const _PunchInfoBox({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(12.r),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(9.r),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 10.sp,
              fontWeight: FontWeight.w800,
              letterSpacing: .7,
              color: AppColors.secondaryOrange,
            ),
          ),
          SizedBox(height: 5.h),
          Text(
            value,
            style: GoogleFonts.inter(
              fontSize: 13.sp,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

DateTime? _parseDate(Object? value) {
  if (value == null) return null;
  return DateTime.tryParse(value.toString())?.toLocal();
}

String _formatTime(DateTime value) {
  final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
  return '${hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')} '
      '${value.hour < 12 ? 'AM' : 'PM'}';
}

String _firstText(List<Object?> values) {
  for (final v in values) {
    final text = v?.toString().trim() ?? '';
    if (text.isNotEmpty && text != 'null') return text;
  }
  return '';
}

String? _firstTextOrNull(List<Object?> values) {
  for (final v in values) {
    final text = v?.toString().trim() ?? '';
    if (text.isNotEmpty && text != 'null') return text;
  }
  return null;
}

String _minutesLabel(Object? value) {
  final minutes = value is num ? value.toInt() : int.tryParse('$value');
  if (minutes == null) return '';
  final hour24 = minutes ~/ 60;
  final minute = minutes % 60;
  final hour = hour24 % 12 == 0 ? 12 : hour24 % 12;
  return '${hour.toString().padLeft(2, '0')}:'
      '${minute.toString().padLeft(2, '0')} '
      '${hour24 < 12 ? 'am' : 'pm'}';
}
