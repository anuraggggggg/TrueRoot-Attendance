import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/data/models/user_profile_model.dart';
import 'package:trueroot_attendance/provider/auth_provider.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/provider/employee_provider.dart';
import 'package:trueroot_attendance/router/app_router.dart';
import 'package:trueroot_attendance/services/device_identity_service.dart';
import 'package:trueroot_attendance/services/permission_onboarding_service.dart';
import 'package:trueroot_attendance/widget/app_loading.dart';

class EmployeeProfileTab extends StatefulWidget {
  const EmployeeProfileTab({super.key});

  @override
  State<EmployeeProfileTab> createState() => _EmployeeProfileTabState();
}

class _EmployeeProfileTabState extends State<EmployeeProfileTab> {
  UserProfileModel? _profile;
  DeviceIdentity? _deviceIdentity;
  AppPermissionSummary? _permissions;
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

    final employeeProvider = context.read<EmployeeProvider>();
    final employeeId = context.read<AuthProvider>().currentEmployeeId;

    final results = await Future.wait([
      employeeId == null || employeeId.isEmpty
          ? employeeProvider.fetchCurrentEmployee()
          : employeeProvider.fetchEmployee(employeeId),
      DeviceIdentityService.instance.getIdentity(),
      PermissionOnboardingService.instance.checkAll(),
    ]);

    if (!mounted) return;
    final response = results[0] as dynamic;
    final identity = results[1] as DeviceIdentity;
    final permissions = results[2] as AppPermissionSummary;

    final raw = response?.data;
    final map = raw is Map
        ? (raw['data'] is Map
              ? Map<String, dynamic>.from(raw['data'] as Map)
              : Map<String, dynamic>.from(raw))
        : const <String, dynamic>{};

    setState(() {
      _deviceIdentity = identity;
      _permissions = permissions;
      _loading = false;
      if (map.isEmpty) {
        _error = employeeProvider.error ?? 'Unable to load employee profile.';
      } else {
        _profile = UserProfileModel.fromJson(map);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(
          'Employee Profile',
          style: GoogleFonts.inter(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: 'Logout',
            onPressed: () =>
                Navigator.of(context).pushNamed(AppRouter.logoutConfirmation),
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      body: _loading
          ? const SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: AppListSkeleton(itemCount: 4, itemHeight: 140),
            )
          : _profile == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.person_off_outlined,
                      size: 48,
                      color: AppColors.textMuted,
                    ),
                    const SizedBox(height: 12),
                    Text(_error ?? 'Unable to load profile.'),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      onPressed: _load,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              color: AppColors.secondaryOrange,
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                children: [
                  _HeaderCard(
                    profile: _profile!,
                    onEdit: () async {
                      await Navigator.of(context)
                          .pushNamed(AppRouter.personalSettings);
                      if (mounted) _load();
                    },
                  ),
                  const SizedBox(height: 16),
                  _InfoCard(profile: _profile!),
                  const SizedBox(height: 16),
                  if (_deviceIdentity != null)
                    _DeviceRegistrationCard(identity: _deviceIdentity!),
                  const SizedBox(height: 16),
                  const _CallingDeviceStatusCard(),
                  const SizedBox(height: 16),
                  if (_permissions != null)
                    _PermissionsStatusCard(
                      summary: _permissions!,
                      onManage: () async {
                        await Navigator.of(context)
                            .pushNamed(AppRouter.permissionsSetup);
                        if (mounted) _load();
                      },
                    ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: OutlinedButton.icon(
                      onPressed: () =>
                          Navigator.of(context)
                              .pushNamed(AppRouter.logoutConfirmation),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.error,
                        side: const BorderSide(color: AppColors.error),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(Icons.logout_rounded),
                      label: const Text(
                        'Logout',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.profile, required this.onEdit});

  final UserProfileModel profile;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 38,
                backgroundColor: AppColors.primaryLight,
                backgroundImage:
                    profile.imageUrl != null && profile.imageUrl!.isNotEmpty
                    ? NetworkImage(profile.imageUrl!)
                    : null,
                child: profile.imageUrl == null || profile.imageUrl!.isEmpty
                    ? Text(
                        _initials(profile.name),
                        style: GoogleFonts.inter(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primaryDark,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primaryLight,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        profile.role.replaceAll('_', ' ').toUpperCase(),
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primaryBlue,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      profile.name,
                      style: GoogleFonts.inter(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      profile.email.isEmpty ? profile.role : profile.email,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Edit Profile'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primaryBlue,
                side: const BorderSide(color: AppColors.border),
                minimumSize: const Size.fromHeight(46),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.profile});

  final UserProfileModel profile;

  @override
  Widget build(BuildContext context) {
    final rows = [
      ('Employee Code', profile.employeeCode ?? 'Not assigned'),
      ('Department', profile.department ?? 'Not assigned'),
      ('Employment Type', profile.employmentType ?? 'Active'),
      ('Join Date', _formatDate(profile.joinDate)),
      ('Reporting Manager', profile.reportingManager ?? 'Not assigned'),
      ('Office Location', profile.officeLocation ?? 'Not assigned'),
      if (profile.phone != null) ('Phone', profile.phone!),
      if (profile.address != null) ('Address', profile.address!),
    ];

    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Employee Details',
            style: GoogleFonts.inter(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          for (final item in rows)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: AppColors.border)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 130,
                    child: Text(
                      item.$1,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      item.$2,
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
            ),
        ],
      ),
    );
  }
}

class _DeviceRegistrationCard extends StatelessWidget {
  const _DeviceRegistrationCard({required this.identity});

  final DeviceIdentity identity;

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.smartphone_outlined,
                color: AppColors.primaryBlue,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Registered Device (One-Phone Policy)',
                  style: GoogleFonts.inter(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Device: ${identity.deviceName} (${identity.osVersion})',
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Device ID: ${identity.deviceId}',
            style: GoogleFonts.inter(
              fontSize: 11.5,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _CallingDeviceStatusCard extends StatelessWidget {
  const _CallingDeviceStatusCard();

  @override
  Widget build(BuildContext context) {
    final callingProvider = context.watch<CallingProvider>();
    final registration = callingProvider.activeRegistration;
    final conflict = callingProvider.ownershipConflict;

    final String statusText;
    final Color statusColor;
    if (conflict != null) {
      statusText = 'Handoff Required';
      statusColor = AppColors.secondaryOrange;
    } else if (registration != null) {
      statusText = 'Registered';
      statusColor = AppColors.success;
    } else if (!callingProvider.noticeAcknowledged) {
      statusText = 'Notice Required';
      statusColor = AppColors.secondaryOrange;
    } else {
      statusText = 'Not Registered';
      statusColor = AppColors.textSecondary;
    }

    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.phone_in_talk_outlined,
                color: AppColors.primaryBlue,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'CRM Calling Integration',
                  style: GoogleFonts.inter(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  statusText,
                  style: GoogleFonts.inter(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (registration != null) ...[
            Text(
              'Calling Device ID: ${registration.deviceId}',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Registered At: ${registration.registeredAt.toLocal()}',
              style: GoogleFonts.inter(
                fontSize: 11.5,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Pending Sync Events: ${callingProvider.pendingEventCount}',
              style: GoogleFonts.inter(
                fontSize: 11.5,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 4,
              children: [
                if (callingProvider.needsPostCallWorkflow)
                  TextButton(
                    onPressed: () =>
                        Navigator.of(context)
                            .pushNamed(AppRouter.postCallWorkflow),
                    child: Text(
                      'Pending (${callingProvider.pendingPostCallItems.length})',
                    ),
                  ),
                if (callingProvider.canSyncCalls)
                  TextButton(
                    onPressed: callingProvider.isBusy
                        ? null
                        : () => callingProvider.captureCallLogsAndSync(),
                    child: const Text('Sync Now'),
                  ),
                TextButton(
                  onPressed: () =>
                      Navigator.of(context).pushNamed(AppRouter.autoDialer),
                  child: const Text('Auto-Dialer'),
                ),
                if (callingProvider.canViewCallHistory)
                  TextButton(
                    onPressed: () =>
                        Navigator.of(context).pushNamed(AppRouter.callingHistory),
                    child: const Text('Call History'),
                  ),
                if (callingProvider.canViewCallPerformance)
                  TextButton(
                    onPressed: () => Navigator.of(context)
                        .pushNamed(AppRouter.callingPerformance),
                    child: const Text('Performance'),
                  ),
              ],
            ),
          ] else if (conflict != null) ...[
            Text(
              conflict.message,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () =>
                    Navigator.of(context)
                        .pushNamed(AppRouter.callingDeviceHandoff),
                child: const Text('Resolve Handoff'),
              ),
            ),
          ] else ...[
            Text(
              callingProvider.noticeAcknowledged
                  ? 'Installation ID ready. Complete device registration to enable CRM call sync.'
                  : 'Acknowledge the mandatory company-phone call-logging notice to enable CRM call sync.',
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () async {
                  if (!callingProvider.noticeAcknowledged) {
                    await Navigator.of(context)
                        .pushNamed(AppRouter.callingNotice);
                  } else {
                    await callingProvider.registerDevice();
                  }
                },
                child: Text(
                  callingProvider.noticeAcknowledged
                      ? 'Register Device'
                      : 'Review Notice',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PermissionsStatusCard extends StatelessWidget {
  const _PermissionsStatusCard({required this.summary, required this.onManage});

  final AppPermissionSummary summary;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: Row(
        children: [
          Icon(
            summary.allGranted
                ? Icons.verified_user_outlined
                : Icons.privacy_tip_outlined,
            color: summary.allGranted
                ? AppColors.success
                : AppColors.secondaryOrange,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'App Permissions',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  summary.allGranted
                      ? 'Camera, Foreground Location, and Notifications enabled'
                      : 'Review Camera, Location, or Notification permissions',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          TextButton(onPressed: onManage, child: const Text('Manage')),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
        boxShadow: const [
          BoxShadow(
            color: AppColors.shadowSoft,
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: child,
    );
  }
}

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+'));
  return parts
      .where((part) => part.isNotEmpty)
      .take(2)
      .map((part) => part[0].toUpperCase())
      .join();
}

String _formatDate(DateTime? date) {
  if (date == null) return 'Not available';
  return '${date.day.toString().padLeft(2, '0')}/'
      '${date.month.toString().padLeft(2, '0')}/${date.year}';
}
