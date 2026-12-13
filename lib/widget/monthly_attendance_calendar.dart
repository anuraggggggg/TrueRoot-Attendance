import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/data/models/user_profile_model.dart';
import 'package:trueroot_attendance/widget/app_loading.dart';

class AttendanceSummaryCard extends StatelessWidget {
  const AttendanceSummaryCard({
    super.key,
    required this.month,
    required this.records,
    required this.loading,
    required this.onPreviousMonth,
    required this.onNextMonth,
  });

  final DateTime month;
  final List<ProfileAttendanceRecord> records;
  final bool loading;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;

  @override
  Widget build(BuildContext context) {
    final present = _count(records, const ['present']);
    final absent = _count(records, const ['absent']);
    final leave = _count(records, const ['leave']);
    final halfDay = _count(records, const ['half day', 'half-day']);
    final late = _count(records, const ['late']);
    final workingTotal = present + absent + leave + halfDay + late;
    final percentage = workingTotal == 0
        ? 0
        : (((present + halfDay * .5) / workingTotal) * 100).round();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
        boxShadow: const [
          BoxShadow(
            color: AppColors.shadowSoft,
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${monthName(month.month)} ${month.year} Summary',
                  style: GoogleFonts.inter(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Previous month',
                onPressed: loading ? null : onPreviousMonth,
                icon: const Icon(Icons.chevron_left),
              ),
              IconButton(
                tooltip: 'Next month',
                onPressed: loading ? null : onNextMonth,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          if (loading) ...[
            const SizedBox(height: 12),
            const AppSkeleton(height: 154),
          ] else ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _SummaryMetric(
                    icon: Icons.verified_outlined,
                    label: 'Present',
                    value: present,
                    color: AppColors.success,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _SummaryMetric(
                    icon: Icons.person_off_outlined,
                    label: 'Absent',
                    value: absent,
                    color: AppColors.error,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _SummaryMetric(
                    icon: Icons.description_outlined,
                    label: 'Leave',
                    value: leave,
                    color: AppColors.secondaryOrange,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _SummaryMetric(
                    icon: Icons.calendar_today_outlined,
                    label: 'Half day',
                    value: halfDay,
                    color: AppColors.primaryBlue,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Text(
                  'Attendance Rate',
                  style: GoogleFonts.inter(color: AppColors.textSecondary),
                ),
                const Spacer(),
                Text(
                  '$percentage%',
                  style: GoogleFonts.inter(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: LinearProgressIndicator(
                minHeight: 8,
                value: percentage / 100,
                backgroundColor: AppColors.primaryLight,
                color: AppColors.primaryBlue,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class MonthlyAttendanceCalendar extends StatelessWidget {
  const MonthlyAttendanceCalendar({
    super.key,
    required this.month,
    required this.records,
  });

  final DateTime month;
  final List<ProfileAttendanceRecord> records;

  static const _weekdays = ['SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT'];

  @override
  Widget build(BuildContext context) {
    final firstDay = DateTime(month.year, month.month);
    final gridStart = firstDay.subtract(
      Duration(days: firstDay.weekday % DateTime.daysPerWeek),
    );
    final recordsByDay = <String, ProfileAttendanceRecord>{
      for (final record in records) _dayKey(record.date): record,
    };
    final days = List.generate(42, (index) {
      final date = gridStart.add(Duration(days: index));
      return (date: date, record: recordsByDay[_dayKey(date)]);
    });

    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              border: Border.all(color: AppColors.border),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Table(
              border: const TableBorder(
                horizontalInside: BorderSide(color: AppColors.border),
                verticalInside: BorderSide(color: AppColors.border),
              ),
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: [
                TableRow(
                  decoration: const BoxDecoration(color: AppColors.surfaceAlt),
                  children: _weekdays
                      .map(
                        (day) => SizedBox(
                          height: 44,
                          child: Center(
                            child: Text(
                              day,
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
                for (var week = 0; week < 6; week++)
                  TableRow(
                    children: [
                      for (var day = 0; day < 7; day++)
                        _AttendanceCalendarDay(
                          date: days[(week * 7) + day].date,
                          record: days[(week * 7) + day].record,
                          isCurrentMonth:
                              days[(week * 7) + day].date.month == month.month,
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.border),
          ),
          child: const Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _AttendanceLegendItem('Present', _AttendanceTone.present),
              _AttendanceLegendItem('Absent', _AttendanceTone.absent),
              _AttendanceLegendItem('Holiday', _AttendanceTone.holiday),
              _AttendanceLegendItem('Late', _AttendanceTone.late),
              _AttendanceLegendItem('Leave', _AttendanceTone.leave),
            ],
          ),
        ),
      ],
    );
  }

  static String _dayKey(DateTime date) =>
      '${date.year}-${date.month}-${date.day}';
}

class _AttendanceCalendarDay extends StatelessWidget {
  const _AttendanceCalendarDay({
    required this.date,
    required this.record,
    required this.isCurrentMonth,
  });

  final DateTime date;
  final ProfileAttendanceRecord? record;
  final bool isCurrentMonth;

  @override
  Widget build(BuildContext context) {
    final today = DateTime.now();
    final todayDate = DateTime(today.year, today.month, today.day);
    final cellDate = DateTime(date.year, date.month, date.day);
    final isFutureGenerated =
        cellDate.isAfter(todayDate) &&
        record?.isGenerated == true &&
        record?.checkInAt == null;
    final visibleRecord = isFutureGenerated ? null : record;
    final status = visibleRecord?.status ?? '';
    final tone = _attendanceTone(status);
    final isToday =
        date.year == today.year &&
        date.month == today.month &&
        date.day == today.day;

    return InkWell(
      onTap: visibleRecord == null
          ? null
          : () => showAttendanceDetailsSheet(context, visibleRecord),
      child: Container(
        height: 98,
        padding: const EdgeInsets.fromLTRB(6, 8, 6, 7),
        decoration: BoxDecoration(
          color: isCurrentMonth ? AppColors.surface : AppColors.surfaceMuted,
          border: isToday
              ? Border.all(color: AppColors.primaryBlue, width: 2)
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              date.day.toString(),
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: isCurrentMonth
                    ? AppColors.textPrimary
                    : AppColors.textMuted,
              ),
            ),
            const Spacer(),
            if (!isCurrentMonth || visibleRecord == null)
              Text(
                'No entry',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 10,
                  color: AppColors.textMuted,
                ),
              )
            else ...[
              _AttendanceDayChip(
                label: _shortAttendanceStatus(status),
                tone: tone,
              ),
              const SizedBox(height: 5),
              Text(
                _calendarRecordDetail(visibleRecord),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 10,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

void showAttendanceDetailsSheet(
  BuildContext context,
  ProfileAttendanceRecord record,
) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    backgroundColor: AppColors.surface,
    builder: (context) {
      final tone = _attendanceTone(record.status);
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${monthName(record.date.month)} ${record.date.day}, '
                      '${record.date.year}',
                      style: GoogleFonts.inter(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 104,
                    child: _AttendanceDayChip(label: record.status, tone: tone),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _AttendanceDetailLine(
                label: 'Check in',
                value: record.checkInAt == null
                    ? 'Not recorded'
                    : _calendarTime(record.checkInAt!),
              ),
              if (record.checkInLocationAddress != null &&
                  record.checkInLocationAddress!.trim().isNotEmpty)
                _AttendanceDetailLine(
                  label: 'In location',
                  value: record.checkInLocationAddress!.trim(),
                ),
              _AttendanceDetailLine(
                label: 'Check out',
                value: record.checkOutAt == null
                    ? 'Not recorded'
                    : _calendarTime(record.checkOutAt!),
              ),
              if (record.checkOutLocationAddress != null &&
                  record.checkOutLocationAddress!.trim().isNotEmpty)
                _AttendanceDetailLine(
                  label: 'Out location',
                  value: record.checkOutLocationAddress!.trim(),
                ),
              _AttendanceDetailLine(
                label: 'Shift',
                value: record.shiftName ?? 'Not assigned',
              ),
              if (record.isLate)
                _AttendanceDetailLine(
                  label: 'Late by',
                  value: '${record.lateMinutes} minutes',
                ),
              _AttendanceDetailLine(
                label: 'Reason',
                value:
                    record.derivedStatusReason ??
                    record.note ??
                    'No additional details',
              ),
              _AttendanceDetailLine(
                label: 'Record type',
                value: record.isGenerated
                    ? 'System generated'
                    : 'Punch recorded',
                isLast: true,
              ),
            ],
          ),
        ),
      );
    },
  );
}

enum _AttendanceTone { present, absent, holiday, late, leave, neutral }

class _AttendancePalette {
  const _AttendancePalette(this.foreground, this.background, this.border);

  final Color foreground;
  final Color background;
  final Color border;
}

_AttendancePalette _attendancePalette(_AttendanceTone tone) {
  return switch (tone) {
    _AttendanceTone.present => const _AttendancePalette(
      AppColors.success,
      AppColors.successSoft,
      AppColors.successBorder,
    ),
    _AttendanceTone.absent => const _AttendancePalette(
      AppColors.error,
      AppColors.errorSoft,
      AppColors.errorBorder,
    ),
    _AttendanceTone.holiday => const _AttendancePalette(
      AppColors.primaryBlue,
      AppColors.primaryLight,
      AppColors.infoBorder,
    ),
    _AttendanceTone.late => const _AttendancePalette(
      AppColors.warning,
      AppColors.warningSoft,
      AppColors.warningBorder,
    ),
    _AttendanceTone.leave => const _AttendancePalette(
      AppColors.secondaryOrange,
      AppColors.orangeSoft,
      AppColors.orangeBorder,
    ),
    _AttendanceTone.neutral => const _AttendancePalette(
      AppColors.textSecondary,
      AppColors.surfaceAlt,
      AppColors.border,
    ),
  };
}

_AttendanceTone _attendanceTone(String status) {
  final value = status.toLowerCase();
  if (value.contains('present')) return _AttendanceTone.present;
  if (value.contains('absent')) return _AttendanceTone.absent;
  if (value.contains('holiday') || value.contains('week off')) {
    return _AttendanceTone.holiday;
  }
  if (value.contains('late') || value.contains('half day')) {
    return _AttendanceTone.late;
  }
  if (value.contains('leave')) return _AttendanceTone.leave;
  return _AttendanceTone.neutral;
}

class _AttendanceDayChip extends StatelessWidget {
  const _AttendanceDayChip({required this.label, required this.tone});

  final String label;
  final _AttendanceTone tone;

  @override
  Widget build(BuildContext context) {
    final palette = _attendancePalette(tone);
    return SizedBox(
      width: double.infinity,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          label,
          maxLines: 1,
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: palette.foreground,
          ),
        ),
      ),
    );
  }
}

class _AttendanceLegendItem extends StatelessWidget {
  const _AttendanceLegendItem(this.label, this.tone);

  final String label;
  final _AttendanceTone tone;

  @override
  Widget build(BuildContext context) {
    final palette = _attendancePalette(tone);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: palette.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: palette.foreground,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: palette.foreground,
            ),
          ),
        ],
      ),
    );
  }
}

class _AttendanceDetailLine extends StatelessWidget {
  const _AttendanceDetailLine({
    required this.label,
    required this.value,
    this.isLast = false,
  });

  final String label;
  final String value;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: BoxDecoration(
        border: isLast
            ? null
            : const Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  final IconData icon;
  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 19, color: color),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  label,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value.toString(),
            style: GoogleFonts.inter(
              fontSize: 24,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          Text(
            'Days',
            style: GoogleFonts.inter(
              fontSize: 11,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

String _shortAttendanceStatus(String status) {
  final value = status.toLowerCase();
  if (value.contains('not checked')) return 'Not in';
  if (value.contains('half day')) return 'Half day';
  return status;
}

String _calendarRecordDetail(ProfileAttendanceRecord record) {
  if (record.checkInAt != null) return _calendarTime(record.checkInAt!);
  return record.note?.trim().isNotEmpty == true
      ? record.note!
      : 'No attendance';
}

String _calendarTime(DateTime value) {
  final local = value.toLocal();
  final hour = local.hour == 0
      ? 12
      : local.hour > 12
      ? local.hour - 12
      : local.hour;
  final minute = local.minute.toString().padLeft(2, '0');
  return '$hour:$minute ${local.hour >= 12 ? 'pm' : 'am'}';
}

int _count(List<ProfileAttendanceRecord> records, List<String> matches) {
  return records.where((record) {
    final status = record.status.toLowerCase().trim();
    return matches.any((match) => status == match);
  }).length;
}

String monthName(int month) {
  return const [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ][month - 1];
}
