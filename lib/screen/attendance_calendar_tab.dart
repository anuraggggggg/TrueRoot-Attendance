import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/data/api/api_constants.dart';
import 'package:trueroot_attendance/data/models/user_profile_model.dart';
import 'package:trueroot_attendance/provider/attendance_provider.dart';
import 'package:trueroot_attendance/provider/auth_provider.dart';
import 'package:trueroot_attendance/provider/employee_provider.dart';
import 'package:trueroot_attendance/widget/monthly_attendance_calendar.dart';
import 'package:url_launcher/url_launcher.dart';

class AttendanceCalendarTab extends StatefulWidget {
  const AttendanceCalendarTab({super.key});

  @override
  State<AttendanceCalendarTab> createState() => _AttendanceCalendarTabState();
}

class _AttendanceCalendarTabState extends State<AttendanceCalendarTab> {
  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  List<ProfileAttendanceRecord> _records = const [];
  String? _employeeId;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final auth = context.read<AuthProvider>();
    final employeeProvider = context.read<EmployeeProvider>();

    var employeeId = auth.currentEmployeeId ?? '';
    if (employeeId.isEmpty) {
      final meResponse = await employeeProvider.fetchCurrentEmployee();
      final meMap = meResponse?.data is Map
          ? Map<String, dynamic>.from(meResponse!.data as Map)
          : const <String, dynamic>{};
      final data = meMap['data'] is Map
          ? Map<String, dynamic>.from(meMap['data'] as Map)
          : meMap;
      employeeId = (data['id'] ?? data['employeeId'] ?? '').toString().trim();
    }

    if (!mounted) return;
    if (employeeId.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Employee ID not available for attendance calendar.';
      });
      return;
    }

    _employeeId = employeeId;
    final provider = context.read<AttendanceProvider>();
    final response = await provider.fetchMonthlyAttendance(
      employeeId: employeeId,
      month: _selectedMonth.month,
      year: _selectedMonth.year,
    );

    if (!mounted) return;
    setState(() {
      _loading = false;
      if (response == null || response.data == null) {
        _error = provider.error ?? 'Unable to load monthly attendance.';
      } else {
        _records = ProfileAttendanceRecord.listFrom(response.data);
      }
    });
  }

  Future<void> _changeMonth(int offset) async {
    setState(() {
      _selectedMonth = DateTime(
        _selectedMonth.year,
        _selectedMonth.month + offset,
      );
    });
    await _load();
  }

  Future<void> _openMonthlyPdfReport() async {
    final messenger = ScaffoldMessenger.of(context);
    final provider = context.read<AttendanceProvider>();
    final response = await provider.fetchAttendanceReportPdf(
      employeeId: _employeeId,
      month: _selectedMonth.month,
      year: _selectedMonth.year,
    );
    if (!mounted) return;
    final raw = response?.data;
    String url = '';
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      for (final key in const ['pdfUrl', 'url', 'downloadUrl', 'fileUrl']) {
        final v = map[key]?.toString().trim() ?? '';
        if (v.isNotEmpty) {
          url = v;
          break;
        }
      }
      if (url.isEmpty && map['data'] is Map) {
        final nested = Map<String, dynamic>.from(map['data'] as Map);
        for (final key in const ['pdfUrl', 'url', 'downloadUrl', 'fileUrl']) {
          final v = nested[key]?.toString().trim() ?? '';
          if (v.isNotEmpty) {
            url = v;
            break;
          }
        }
      }
    }
    if (url.isEmpty) {
      final base = Uri.parse(ApiConstants.baseUrl);
      final fallbackUri = base.replace(
        path: '${base.path}/attendance/report.pdf',
        queryParameters: {
          'employeeId': ?_employeeId,
          'month': '${_selectedMonth.month}',
          'year': '${_selectedMonth.year}',
        },
      );
      await launchUrl(fallbackUri, mode: LaunchMode.externalApplication);
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Unable to open attendance report PDF.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(
          'Attendance Calendar',
          style: GoogleFonts.inter(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: 'Attendance PDF Report',
            onPressed: _loading ? null : _openMonthlyPdfReport,
            icon: const Icon(Icons.picture_as_pdf_outlined),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: AppColors.secondaryOrange,
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
          children: [
            AttendanceSummaryCard(
              month: _selectedMonth,
              records: _records,
              loading: _loading,
              onPreviousMonth: () => _changeMonth(-1),
              onNextMonth: () => _changeMonth(1),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.orangeSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.orangeBorder),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.info_outline,
                      color: AppColors.secondaryOrange,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(_error!)),
                    TextButton(onPressed: _load, child: const Text('Retry')),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            Text(
              'Tap any day to inspect check-in, check-out, GPS location, and shift details.',
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            MonthlyAttendanceCalendar(
              month: _selectedMonth,
              records: _records,
            ),
          ],
        ),
      ),
    );
  }
}
