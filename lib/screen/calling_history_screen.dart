import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/models/calling_workflow_models.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/router/app_router.dart';

/// Displays synchronized call history for the active employee partition,
/// preserving unknown contacts without auto-creating CRM leads.
class CallingHistoryScreen extends StatelessWidget {
  const CallingHistoryScreen({super.key, this.onCreateLead});

  /// Separate explicit lead-creation hook for unknown contacts.
  final ValueChanged<CallingSyncEvent>? onCreateLead;

  @override
  Widget build(BuildContext context) {
    final callingProvider = context.watch<CallingProvider>();
    final history = callingProvider.callHistory.reversed.toList(
      growable: false,
    );

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(
          'Calling History',
          style: GoogleFonts.inter(fontWeight: FontWeight.w800),
        ),
        actions: [
          if (callingProvider.needsPostCallWorkflow)
            TextButton(
              onPressed: () =>
                  Navigator.of(context).pushNamed(AppRouter.postCallWorkflow),
              child: Text(
                'Pending (${callingProvider.pendingPostCallItems.length})',
                style: GoogleFonts.inter(
                  fontWeight: FontWeight.w700,
                  color: AppColors.secondaryOrange,
                ),
              ),
            ),
          IconButton(
            tooltip: 'Sync Calls',
            onPressed: callingProvider.isBusy
                ? null
                : () => callingProvider.captureCallLogsAndSync(),
            icon: const Icon(Icons.sync_rounded),
          ),
        ],
      ),
      body: history.isEmpty
          ? Center(
              child: Padding(
                padding: EdgeInsets.all(24.r),
                child: Text(
                  'No calling history recorded under this device registration yet.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: 13.sp,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            )
          : ListView.separated(
              padding: EdgeInsets.all(16.r),
              itemCount: history.length,
              separatorBuilder: (_, _) => SizedBox(height: 10.h),
              itemBuilder: (context, index) {
                final call = history[index];
                return _CallHistoryTile(
                  call: call,
                  onCreateLead: onCreateLead == null
                      ? null
                      : () => onCreateLead!(call),
                );
              },
            ),
    );
  }
}

class _CallHistoryTile extends StatelessWidget {
  const _CallHistoryTile({required this.call, this.onCreateLead});

  final CallingSyncEvent call;
  final VoidCallback? onCreateLead;

  @override
  Widget build(BuildContext context) {
    final isUnknown = call.matchStatus == CallMatchStatus.unmatched;
    final badgeText = switch (call.matchStatus) {
      CallMatchStatus.matched =>
        call.postCallUpdateState == PostCallUpdateState.updated
            ? 'Updated'
            : call.postCallUpdateState == PostCallUpdateState.skipped
            ? 'Skipped'
            : 'Matched',
      CallMatchStatus.ambiguous => 'Needs Match',
      CallMatchStatus.unmatched => 'Unknown Contact',
      CallMatchStatus.pending => call.needsSync ? 'Pending Sync' : 'Synced',
    };

    return Container(
      padding: EdgeInsets.all(14.r),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                call.direction == CallDirection.outgoing
                    ? Icons.call_made_rounded
                    : Icons.call_received_rounded,
                size: 18.sp,
                color: AppColors.primaryBlue,
              ),
              SizedBox(width: 8.w),
              Expanded(
                child: Text(
                  call.matchedLead?.name ??
                      call.phoneNumber ??
                      'Withheld Number',
                  style: GoogleFonts.inter(
                    fontSize: 14.sp,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Text(
                badgeText,
                style: GoogleFonts.inter(
                  fontSize: 11.sp,
                  fontWeight: FontWeight.w700,
                  color: isUnknown
                      ? AppColors.textSecondary
                      : AppColors.primaryBlue,
                ),
              ),
            ],
          ),
          SizedBox(height: 6.h),
          Text(
            '${call.phoneNumber ?? 'Withheld'} • ${call.connectionState} • ${call.durationSeconds == null ? 'Unknown duration' : '${call.durationSeconds}s'}',
            style: GoogleFonts.inter(
              fontSize: 12.sp,
              color: AppColors.textSecondary,
            ),
          ),
          if (isUnknown) ...[
            SizedBox(height: 6.h),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Unknown contact kept in history (no lead auto-created).',
                    style: GoogleFonts.inter(
                      fontSize: 11.sp,
                      color: AppColors.textMuted,
                    ),
                  ),
                ),
                if (onCreateLead != null)
                  TextButton(
                    onPressed: onCreateLead,
                    child: const Text('Create Lead'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
