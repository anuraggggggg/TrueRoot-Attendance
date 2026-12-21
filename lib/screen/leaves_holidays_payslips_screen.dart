import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/core/theme/app_theme.dart';
import 'package:trueroot_attendance/data/api/api_constants.dart';
import 'package:trueroot_attendance/provider/attendance_provider.dart';
import 'package:trueroot_attendance/provider/auth_provider.dart';
import 'package:trueroot_attendance/provider/payroll_provider.dart';
import 'package:trueroot_attendance/widget/app_loading.dart';
import 'package:url_launcher/url_launcher.dart';

class LeavesHolidaysPayslipsScreen extends StatefulWidget {
  const LeavesHolidaysPayslipsScreen({
    super.key,
    this.initialTab = 0,
    this.showBackButton = false,
  });

  final int initialTab;
  final bool showBackButton;

  @override
  State<LeavesHolidaysPayslipsScreen> createState() =>
      _LeavesHolidaysPayslipsScreenState();
}

class _LeavesHolidaysPayslipsScreenState
    extends State<LeavesHolidaysPayslipsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  List<Map<String, dynamic>> _leaves = const [];
  List<Map<String, dynamic>> _holidays = const [];
  List<Map<String, dynamic>> _payslips = const [];

  bool _loadingLeaves = true;
  bool _loadingHolidays = true;
  bool _loadingPayslips = true;

  String? _leavesError;
  String? _holidaysError;
  String? _payslipsError;

  int _selectedHolidayYear = DateTime.now().year;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAll());
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await Future.wait([_loadLeaves(), _loadHolidays(), _loadPayslips()]);
  }

  Future<void> _loadLeaves() async {
    setState(() {
      _loadingLeaves = true;
      _leavesError = null;
    });
    final employeeId = context.read<AuthProvider>().currentEmployeeId;
    final provider = context.read<AttendanceProvider>();
    final response = await provider.fetchLeaves(
      employeeId: (employeeId == null || employeeId.isEmpty)
          ? null
          : employeeId,
    );
    if (!mounted) return;
    setState(() {
      _loadingLeaves = false;
      if (response == null) {
        _leavesError = provider.error ?? 'Unable to load leaves.';
      } else {
        _leaves = _rows(response.data);
      }
    });
  }

  Future<void> _loadHolidays() async {
    setState(() {
      _loadingHolidays = true;
      _holidaysError = null;
    });
    final provider = context.read<AttendanceProvider>();
    final response = await provider.fetchHolidays(year: _selectedHolidayYear);
    if (!mounted) return;
    setState(() {
      _loadingHolidays = false;
      if (response == null) {
        _holidaysError = provider.error ?? 'Unable to load holidays.';
      } else {
        _holidays = _rows(response.data);
      }
    });
  }

  Future<void> _loadPayslips() async {
    setState(() {
      _loadingPayslips = true;
      _payslipsError = null;
    });
    final provider = context.read<PayrollProvider>();
    final response = await provider.fetchPayslips();
    if (!mounted) return;
    setState(() {
      _loadingPayslips = false;
      if (response == null) {
        _payslipsError = provider.error ?? 'Unable to load payslips.';
      } else {
        _payslips = _rows(response.data);
      }
    });
  }

  Future<void> _openApplyLeaveSheet() async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      showDragHandle: true,
      builder: (_) => const _ApplyLeaveSheet(),
    );
    if (created == true && mounted) {
      await _loadLeaves();
    }
  }

  Future<void> _cancelLeave(String leaveId) async {
    final provider = context.read<AttendanceProvider>();
    final response = await provider.cancelLeave(leaveId);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          response != null
              ? 'Leave request cancelled.'
              : (provider.error ?? 'Unable to cancel leave request.'),
        ),
      ),
    );
    if (response != null) {
      await _loadLeaves();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        automaticallyImplyLeading: widget.showBackButton,
        title: Text(
          'Leaves, Holidays & Payslips',
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w800,
            fontSize: 18.sp,
          ),
        ),
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppColors.primaryBlue,
          unselectedLabelColor: AppColors.textSecondary,
          indicatorColor: AppColors.secondaryOrange,
          labelStyle: GoogleFonts.inter(
            fontWeight: FontWeight.w700,
            fontSize: 13.sp,
          ),
          tabs: const [
            Tab(text: 'Leaves'),
            Tab(text: 'Holidays'),
            Tab(text: 'Payslips'),
          ],
        ),
      ),
      floatingActionButton: ListenableBuilder(
        listenable: _tabController,
        builder: (context, _) {
          if (_tabController.index != 0) return const SizedBox.shrink();
          return FloatingActionButton.extended(
            onPressed: _openApplyLeaveSheet,
            backgroundColor: AppColors.secondaryOrange,
            foregroundColor: AppColors.white,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Apply Leave'),
          );
        },
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _LeavesListTab(
            records: _leaves,
            loading: _loadingLeaves,
            error: _leavesError,
            onRefresh: _loadLeaves,
            onApply: _openApplyLeaveSheet,
            onCancelLeave: _cancelLeave,
          ),
          _HolidaysListTab(
            year: _selectedHolidayYear,
            records: _holidays,
            loading: _loadingHolidays,
            error: _holidaysError,
            onPreviousYear: () {
              setState(() => _selectedHolidayYear -= 1);
              _loadHolidays();
            },
            onNextYear: () {
              setState(() => _selectedHolidayYear += 1);
              _loadHolidays();
            },
            onRefresh: _loadHolidays,
          ),
          _PayslipsListTab(
            records: _payslips,
            loading: _loadingPayslips,
            error: _payslipsError,
            onRefresh: _loadPayslips,
          ),
        ],
      ),
    );
  }
}

class _LeavesListTab extends StatelessWidget {
  const _LeavesListTab({
    required this.records,
    required this.loading,
    required this.error,
    required this.onRefresh,
    required this.onApply,
    required this.onCancelLeave,
  });

  final List<Map<String, dynamic>> records;
  final bool loading;
  final String? error;
  final Future<void> Function() onRefresh;
  final VoidCallback onApply;
  final ValueChanged<String> onCancelLeave;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const SingleChildScrollView(
        padding: EdgeInsets.all(16),
        child: AppListSkeleton(itemCount: 4, itemHeight: 124),
      );
    }
    return RefreshIndicator(
      color: AppColors.secondaryOrange,
      onRefresh: onRefresh,
      child: records.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.all(24.r),
              children: [
                SizedBox(height: 80.h),
                _EmptyState(
                  icon: Icons.beach_access_outlined,
                  message: error ?? 'No leave requests found.',
                  actionLabel: error != null ? 'Retry' : 'Apply Leave',
                  onAction: error != null ? onRefresh : onApply,
                ),
              ],
            )
          : ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(16.w, 16.h, 16.w, 88.h),
              itemCount: records.length,
              separatorBuilder: (_, _) => SizedBox(height: 10.h),
              itemBuilder: (context, index) {
                final data = records[index];
                final id = _read(data, const ['id', '_id', 'leaveId'], '');
                final title = _read(data, const [
                  'leaveTypeName',
                  'leaveType',
                  'type',
                ], 'Leave request');
                final status = _read(data, const [
                  'statusName',
                  'status',
                ], 'Pending');
                final canCancel =
                    id.isNotEmpty && status.toLowerCase().contains('pending');
                return _RecordCard(
                  icon: Icons.beach_access_outlined,
                  title: title,
                  status: status,
                  details: [
                    (
                      'From',
                      _date(
                        _read(data, const [
                          'dateFrom',
                          'startDate',
                          'from',
                        ], ''),
                      ),
                    ),
                    (
                      'To',
                      _date(_read(data, const ['dateTo', 'endDate', 'to'], '')),
                    ),
                    (
                      'Reason',
                      _read(data, const ['reason', 'remarks', 'notes'], '—'),
                    ),
                  ],
                  footer: canCancel
                      ? SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () => onCancelLeave(id),
                            icon: const Icon(Icons.close_rounded, size: 17),
                            label: const Text('Cancel Request'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.error,
                              side: const BorderSide(color: AppColors.error),
                            ),
                          ),
                        )
                      : null,
                );
              },
            ),
    );
  }
}

class _HolidaysListTab extends StatelessWidget {
  const _HolidaysListTab({
    required this.year,
    required this.records,
    required this.loading,
    required this.error,
    required this.onPreviousYear,
    required this.onNextYear,
    required this.onRefresh,
  });

  final int year;
  final List<Map<String, dynamic>> records;
  final bool loading;
  final String? error;
  final VoidCallback onPreviousYear;
  final VoidCallback onNextYear;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          color: AppColors.surface,
          padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 8.h),
          child: Row(
            children: [
              Text(
                'Holiday Calendar $year',
                style: GoogleFonts.inter(
                  fontSize: 15.sp,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const Spacer(),
              IconButton(
                onPressed: loading ? null : onPreviousYear,
                icon: const Icon(Icons.chevron_left),
              ),
              IconButton(
                onPressed: loading ? null : onNextYear,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: loading
              ? const SingleChildScrollView(
                  padding: EdgeInsets.all(16),
                  child: AppListSkeleton(itemCount: 4, itemHeight: 110),
                )
              : RefreshIndicator(
                  color: AppColors.secondaryOrange,
                  onRefresh: onRefresh,
                  child: records.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.all(24.r),
                          children: [
                            SizedBox(height: 80.h),
                            _EmptyState(
                              icon: Icons.celebration_outlined,
                              message: error ?? 'No holidays found for $year.',
                              actionLabel: 'Refresh',
                              onAction: onRefresh,
                            ),
                          ],
                        )
                      : ListView.separated(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.all(16.w),
                          itemCount: records.length,
                          separatorBuilder: (_, _) => SizedBox(height: 10.h),
                          itemBuilder: (context, index) {
                            final data = records[index];
                            final title = _read(data, const [
                              'name',
                              'title',
                              'holidayName',
                              'occasion',
                            ], 'Holiday');
                            final type = _read(data, const [
                              'type',
                              'holidayType',
                            ], 'Public Holiday');
                            return _RecordCard(
                              icon: Icons.celebration_outlined,
                              title: title,
                              status: type,
                              details: [
                                (
                                  'Date',
                                  _date(
                                    _read(data, const [
                                      'date',
                                      'holidayDate',
                                    ], ''),
                                  ),
                                ),
                                (
                                  'Details',
                                  _read(data, const [
                                    'description',
                                    'notes',
                                  ], '—'),
                                ),
                              ],
                            );
                          },
                        ),
                ),
        ),
      ],
    );
  }
}

class _PayslipsListTab extends StatelessWidget {
  const _PayslipsListTab({
    required this.records,
    required this.loading,
    required this.error,
    required this.onRefresh,
  });

  final List<Map<String, dynamic>> records;
  final bool loading;
  final String? error;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const SingleChildScrollView(
        padding: EdgeInsets.all(16),
        child: AppListSkeleton(itemCount: 4, itemHeight: 132),
      );
    }
    return RefreshIndicator(
      color: AppColors.secondaryOrange,
      onRefresh: onRefresh,
      child: records.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.all(24.r),
              children: [
                SizedBox(height: 80.h),
                _EmptyState(
                  icon: Icons.receipt_long_outlined,
                  message: error ?? 'No payslips available yet.',
                  actionLabel: 'Refresh',
                  onAction: onRefresh,
                ),
              ],
            )
          : ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.all(16.w),
              itemCount: records.length,
              separatorBuilder: (_, _) => SizedBox(height: 10.h),
              itemBuilder: (context, index) {
                final data = records[index];
                final title = _payslipTitle(data);
                final status = _read(data, const [
                  'statusName',
                  'status',
                  'paymentStatus',
                ], 'Available');
                return _RecordCard(
                  icon: Icons.receipt_long_outlined,
                  title: title,
                  status: status,
                  details: [
                    (
                      'Net Pay',
                      _money(_read(data, const ['netPay', 'netSalary'], '')),
                    ),
                    (
                      'Gross Pay',
                      _money(
                        _read(data, const ['grossPay', 'grossSalary'], ''),
                      ),
                    ),
                    (
                      'Deductions',
                      _money(
                        _read(data, const [
                          'deductions',
                          'totalDeductions',
                        ], ''),
                      ),
                    ),
                    (
                      'Generated',
                      _date(
                        _read(data, const ['generatedAt', 'createdAt'], ''),
                      ),
                    ),
                  ],
                  footer: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _openPayslipPdf(context, data),
                          icon: Icon(
                            Icons.picture_as_pdf_outlined,
                            size: 18.sp,
                          ),
                          label: const Text('View PDF'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.primaryBlue,
                            side: const BorderSide(
                              color: AppColors.primaryBlue,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10.r),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(width: 10.w),
                      IconButton(
                        tooltip: 'Share Payslip Link',
                        onPressed: () => _sharePayslip(context, data),
                        icon: const Icon(
                          Icons.share_outlined,
                          color: AppColors.primaryBlue,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }

  Future<Uri?> _resolvePayslipUri(
    BuildContext context,
    Map<String, dynamic> data,
  ) async {
    var url = _payslipUrl(data);
    if (url.isEmpty) {
      final id = _read(data, const ['id', '_id', 'payslipId', 'payrollId'], '');
      if (id.isNotEmpty) {
        final response = await context.read<PayrollProvider>().fetchPayslip(id);
        url = _payslipUrl(response?.data);
      }
    }
    if (url.isEmpty) return null;
    return _downloadUri(url);
  }

  Future<void> _openPayslipPdf(
    BuildContext context,
    Map<String, dynamic> data,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final uri = await _resolvePayslipUri(context, data);
    if (uri == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Payslip PDF is not available yet.')),
      );
      return;
    }
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Unable to open the payslip PDF.')),
      );
    }
  }

  Future<void> _sharePayslip(
    BuildContext context,
    Map<String, dynamic> data,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final uri = await _resolvePayslipUri(context, data);
    if (uri == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Payslip PDF link is not available.')),
      );
      return;
    }
    await SharePlus.instance.share(
      ShareParams(text: '${_payslipTitle(data)} Payslip: ${uri.toString()}'),
    );
  }
}

class _ApplyLeaveSheet extends StatefulWidget {
  const _ApplyLeaveSheet();

  @override
  State<_ApplyLeaveSheet> createState() => _ApplyLeaveSheetState();
}

class _ApplyLeaveSheetState extends State<_ApplyLeaveSheet> {
  final _formKey = GlobalKey<FormState>();
  final _reasonController = TextEditingController();
  String _leaveType = 'CASUAL';
  DateTime _fromDate = DateTime.now();
  DateTime _toDate = DateTime.now();
  bool _submitting = false;

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool isFrom}) async {
    final initial = isFrom ? _fromDate : _toDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime.now().subtract(const Duration(days: 30)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked == null) return;
    setState(() {
      if (isFrom) {
        _fromDate = picked;
        if (_toDate.isBefore(_fromDate)) _toDate = _fromDate;
      } else {
        _toDate = picked.isBefore(_fromDate) ? _fromDate : picked;
      }
    });
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);
    final provider = context.read<AttendanceProvider>();
    final employeeId = context.read<AuthProvider>().currentEmployeeId;

    String isoDate(DateTime dt) =>
        '${dt.year.toString().padLeft(4, '0')}-'
        '${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')}';

    final response = await provider.createLeave({
      if (employeeId != null && employeeId.isNotEmpty) 'employeeId': employeeId,
      'leaveType': _leaveType,
      'startDate': isoDate(_fromDate),
      'endDate': isoDate(_toDate),
      'reason': _reasonController.text.trim(),
    });
    if (!mounted) return;
    setState(() => _submitting = false);
    if (response == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(provider.error ?? 'Unable to submit leave request.'),
        ),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Leave application submitted.')),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 20.h + bottomInset),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Apply for Leave',
                style: GoogleFonts.inter(
                  fontSize: 19.sp,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              SizedBox(height: 14.h),
              DropdownButtonFormField<String>(
                initialValue: _leaveType,
                decoration: const InputDecoration(
                  labelText: 'Leave Type',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'CASUAL',
                    child: Text('Casual Leave'),
                  ),
                  DropdownMenuItem(value: 'SICK', child: Text('Sick Leave')),
                  DropdownMenuItem(
                    value: 'EARNED',
                    child: Text('Earned Leave'),
                  ),
                  DropdownMenuItem(
                    value: 'UNPAID',
                    child: Text('Unpaid Leave'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _leaveType = value);
                },
              ),
              SizedBox(height: 12.h),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pickDate(isFrom: true),
                      icon: const Icon(Icons.date_range_outlined, size: 18),
                      label: Text('From: ${_formatSimpleDate(_fromDate)}'),
                    ),
                  ),
                  SizedBox(width: 10.w),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _pickDate(isFrom: false),
                      icon: const Icon(Icons.date_range_outlined, size: 18),
                      label: Text('To: ${_formatSimpleDate(_toDate)}'),
                    ),
                  ),
                ],
              ),
              SizedBox(height: 12.h),
              TextFormField(
                controller: _reasonController,
                maxLines: 3,
                validator: (value) => (value ?? '').trim().isEmpty
                    ? 'Please enter a reason.'
                    : null,
                decoration: const InputDecoration(
                  labelText: 'Reason',
                  hintText: 'Briefly describe the reason for leave',
                  border: OutlineInputBorder(),
                ),
              ),
              SizedBox(height: 16.h),
              SizedBox(
                width: double.infinity,
                height: 48.h,
                child: ElevatedButton(
                  onPressed: _submitting ? null : _submit,
                  style: AppTheme.ctaElevatedButtonStyle,
                  child: _submitting
                      ? const CircularProgressIndicator(
                          color: AppColors.white,
                          strokeWidth: 2,
                        )
                      : const Text('Submit Leave Request'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecordCard extends StatelessWidget {
  const _RecordCard({
    required this.icon,
    required this.title,
    required this.status,
    required this.details,
    this.footer,
  });

  final IconData icon;
  final String title;
  final String status;
  final List<(String, String)> details;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(15.w),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12.r),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: EdgeInsets.all(9.w),
                decoration: BoxDecoration(
                  color: AppColors.orangeSoft,
                  borderRadius: BorderRadius.circular(9.r),
                ),
                child: Icon(
                  icon,
                  color: AppColors.secondaryOrange,
                  size: 20.sp,
                ),
              ),
              SizedBox(width: 11.w),
              Expanded(
                child: Text(
                  title,
                  style: GoogleFonts.inter(
                    fontSize: 15.sp,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 4.h),
                decoration: BoxDecoration(
                  color: AppColors.primaryLight,
                  borderRadius: BorderRadius.circular(20.r),
                ),
                child: Text(
                  status,
                  style: GoogleFonts.inter(
                    fontSize: 10.sp,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primaryDark,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: 12.h),
          const Divider(height: 1),
          SizedBox(height: 10.h),
          for (final detail in details)
            Padding(
              padding: EdgeInsets.only(bottom: 7.h),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 90.w,
                    child: Text(
                      detail.$1,
                      style: GoogleFonts.inter(
                        fontSize: 11.sp,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      detail.$2,
                      style: GoogleFonts.inter(
                        fontSize: 11.sp,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (footer != null) ...[SizedBox(height: 8.h), footer!],
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        children: [
          Icon(icon, size: 46.sp, color: AppColors.textMuted),
          SizedBox(height: 10.h),
          Text(
            message,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(color: AppColors.textSecondary),
          ),
          SizedBox(height: 8.h),
          TextButton(onPressed: onAction, child: Text(actionLabel)),
        ],
      ),
    );
  }
}

List<Map<String, dynamic>> _rows(Object? source) {
  if (source is List) {
    return source.whereType<Map>().map(Map<String, dynamic>.from).toList();
  }
  if (source is Map) {
    for (final key in const [
      'data',
      'items',
      'results',
      'rows',
      'records',
      'leaves',
      'payslips',
      'holidays',
    ]) {
      final result = _rows(source[key]);
      if (result.isNotEmpty) return result;
    }
  }
  return const [];
}

String _read(Map<String, dynamic> map, List<String> keys, String fallback) {
  for (final key in keys) {
    final value = map[key]?.toString().trim();
    if (value != null && value.isNotEmpty && value != 'null') return value;
  }
  return fallback;
}

String _date(String value) {
  final date = DateTime.tryParse(value)?.toLocal();
  if (date == null) return value.isEmpty ? '—' : value;
  return _formatSimpleDate(date);
}

String _formatSimpleDate(DateTime date) {
  return '${date.day.toString().padLeft(2, '0')}/'
      '${date.month.toString().padLeft(2, '0')}/${date.year}';
}

String _money(String value) {
  if (value.isEmpty) return '—';
  final amount = num.tryParse(value);
  return amount == null ? value : '₹${amount.toStringAsFixed(0)}';
}

String _payslipTitle(Map<String, dynamic> data) {
  final label = _read(data, const ['periodLabel', 'monthName', 'title'], '');
  if (label.isNotEmpty) return label;
  final month = _read(data, const ['month'], '');
  final year = _read(data, const ['year'], '');
  final value = '$month $year'.trim();
  return value.isEmpty ? 'Payslip' : value;
}

String _payslipUrl(Object? source) {
  if (source is! Map) return '';
  final map = Map<String, dynamic>.from(source);
  final direct = _read(map, const [
    'pdfUrl',
    'payslipUrl',
    'fileUrl',
    'documentUrl',
    'downloadUrl',
    'url',
  ], '');
  if (direct.isNotEmpty) return direct;
  for (final key in const ['payslip', 'file', 'document', 'attachment']) {
    final nested = map[key];
    if (nested is Map) {
      final value = _payslipUrl(nested);
      if (value.isNotEmpty) return value;
    }
  }
  return '';
}

Uri? _downloadUri(String value) {
  final parsed = Uri.tryParse(value.trim());
  if (parsed == null) return null;
  if (parsed.hasScheme) return parsed;
  final base = Uri.tryParse(ApiConstants.baseUrl);
  if (base == null) return parsed;
  return base.resolve(value);
}
