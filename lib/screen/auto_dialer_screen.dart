import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/core/theme/app_theme.dart';
import 'package:trueroot_attendance/data/models/auto_dialer_models.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/router/app_router.dart';
import 'package:url_launcher/url_launcher.dart';

/// Auto-Dialer queue preview, session lifecycle, offer display, and timeout
/// progress reconciliation UI.
class AutoDialerScreen extends StatefulWidget {
  const AutoDialerScreen({super.key, this.onLaunchDialer});

  /// Optional test hook to observe dialer launches instead of invoking `tel:`.
  final Future<void> Function(String phoneNumber)? onLaunchDialer;

  @override
  State<AutoDialerScreen> createState() => _AutoDialerScreenState();
}

class _AutoDialerScreenState extends State<AutoDialerScreen> {
  String? _selectedStatusId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  Future<void> _bootstrap() async {
    if (!mounted) return;
    final calling = context.read<CallingProvider>();
    try {
      await calling.fetchAutoDialerStatuses();
      if (!mounted) return;
      final session = calling.activeDialerSession;
      if (session != null) {
        setState(() => _selectedStatusId = session.statusId);
        await calling.refreshAutoDialerProgress();
      } else if (calling.autoDialerStatuses.isNotEmpty) {
        final firstId = calling.autoDialerStatuses.first.id;
        setState(() => _selectedStatusId = firstId);
        await calling.previewEligibleLeads(statusId: firstId, page: 1);
      }
    } catch (_) {}
  }

  Future<void> _selectStatus(String statusId) async {
    setState(() => _selectedStatusId = statusId);
    try {
      await context.read<CallingProvider>().previewEligibleLeads(
        statusId: statusId,
        page: 1,
      );
    } catch (_) {}
  }

  Future<void> _dialOffer(CallingDialerOffer offer) async {
    final calling = context.read<CallingProvider>();
    final decision = await calling.reconcileSessionBeforeDial();
    if (!mounted) return;
    if (!decision.shouldDial || decision.offer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            decision.reason ?? 'Session is no longer eligible to dial.',
          ),
        ),
      );
      return;
    }

    final phone = decision.offer!.phoneNumber;
    if (phone == null || phone.isEmpty) return;

    if (widget.onLaunchDialer != null) {
      await widget.onLaunchDialer!(phone);
    } else {
      final uri = Uri(scheme: 'tel', path: phone);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final calling = context.watch<CallingProvider>();
    final statuses = calling.autoDialerStatuses;
    final eligiblePage = calling.eligibleLeadsPage;
    final session = calling.activeDialerSession;
    final offer = calling.activeDialerOffer;
    final progress = calling.activeDialerProgress;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(
          'Auto-Dialer',
          style: GoogleFonts.inter(fontWeight: FontWeight.w800),
        ),
        actions: [
          if (calling.needsPostCallWorkflow)
            TextButton(
              onPressed: () => Navigator.of(
                context,
              ).pushNamed(AppRouter.postCallWorkflow),
              child: Text(
                'Pending (${calling.pendingPostCallItems.length})',
                style: GoogleFonts.inter(
                  color: AppColors.secondaryOrange,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          IconButton(
            tooltip: 'Refresh Progress',
            onPressed: calling.isBusy
                ? null
                : () async {
                    if (session != null) {
                      await calling.refreshAutoDialerProgress();
                    } else {
                      await calling.fetchAutoDialerStatuses();
                    }
                  },
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.all(16.r),
          children: [
            if (calling.hasMandatoryPendingUpdates)
              Container(
                margin: EdgeInsets.only(bottom: 12.h),
                padding: EdgeInsets.all(12.r),
                decoration: BoxDecoration(
                  color: AppColors.orangeSoft,
                  borderRadius: BorderRadius.circular(12.r),
                  border: Border.all(color: AppColors.orangeBorder),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: AppColors.secondaryOrange,
                    ),
                    SizedBox(width: 8.w),
                    Expanded(
                      child: Text(
                        'Complete pending post-call updates before requesting another dialer offer.',
                        style: GoogleFonts.inter(
                          fontSize: 12.sp,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (calling.isHaltedByForbidden || calling.errorMessage != null)
              Container(
                margin: EdgeInsets.only(bottom: 12.h),
                padding: EdgeInsets.all(12.r),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(12.r),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: Text(
                  calling.isHaltedByForbidden
                      ? (calling.errorMessage ??
                            'Access denied. Permissions and device registration were refreshed.')
                      : calling.errorMessage!,
                  style: GoogleFonts.inter(
                    fontSize: 12.sp,
                    fontWeight: FontWeight.w600,
                    color: Colors.red.shade900,
                  ),
                ),
              ),
            if (progress != null) ...[
              _SessionProgressCard(progress: progress),
              SizedBox(height: 14.h),
            ],
            if (offer != null) ...[
              _ActiveOfferCard(
                offer: offer,
                isBusy: calling.isBusy,
                onDial:
                    (calling.hasMandatoryPendingUpdates ||
                        calling.isHaltedByForbidden)
                    ? null
                    : () => _dialOffer(offer),
                onSkip: calling.isBusy
                    ? null
                    : () => calling.skipCurrentAutoDialerOffer(),
              ),
              SizedBox(height: 14.h),
            ] else if (session != null && session.isActive) ...[
              SizedBox(
                width: double.infinity,
                height: 50.h,
                child: ElevatedButton(
                  onPressed:
                      (calling.isBusy ||
                          calling.hasMandatoryPendingUpdates ||
                          calling.isHaltedByForbidden)
                      ? null
                      : () async {
                          if (calling.autoDialerNeedsProgressReconciliation) {
                            await calling.reconcileSessionBeforeDial();
                          } else {
                            await calling.fetchNextAutoDialerOffer();
                          }
                        },
                  style: AppTheme.ctaElevatedButtonStyle,
                  child: Text(
                    calling.autoDialerNeedsProgressReconciliation
                        ? 'Recover Session & Fetch Next Lead'
                        : 'Fetch Next Lead Offer',
                  ),
                ),
              ),
              SizedBox(height: 14.h),
            ],
            Container(
              padding: EdgeInsets.all(14.r),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14.r),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Active Calling Statuses',
                    style: GoogleFonts.inter(
                      fontSize: 14.sp,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 10.h),
                  if (statuses.isEmpty)
                    Text(
                      'No active calling statuses loaded.',
                      style: GoogleFonts.inter(
                        fontSize: 12.sp,
                        color: AppColors.textSecondary,
                      ),
                    )
                  else
                    Wrap(
                      spacing: 8.w,
                      runSpacing: 8.h,
                      children: [
                        for (final status in statuses)
                          ChoiceChip(
                            label: Text(status.label),
                            selected: _selectedStatusId == status.id,
                            onSelected: (_) => _selectStatus(status.id),
                          ),
                      ],
                    ),
                  if (_selectedStatusId != null && session == null) ...[
                    SizedBox(height: 12.h),
                    SizedBox(
                      width: double.infinity,
                      height: 48.h,
                      child: ElevatedButton(
                        onPressed: calling.isBusy
                            ? null
                            : () => calling.startAutoDialerSession(
                                statusId: _selectedStatusId!,
                              ),
                        style: AppTheme.ctaElevatedButtonStyle,
                        child: const Text('Start Auto-Dialer Session'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            SizedBox(height: 14.h),
            Container(
              padding: EdgeInsets.all(14.r),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(14.r),
                border: Border.all(color: AppColors.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Eligible Assigned Leads (${eligiblePage?.leads.length ?? 0})',
                    style: GoogleFonts.inter(
                      fontSize: 14.sp,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 8.h),
                  if (eligiblePage == null || eligiblePage.leads.isEmpty)
                    Text(
                      'Select a status to preview eligible assigned leads.',
                      style: GoogleFonts.inter(
                        fontSize: 12.sp,
                        color: AppColors.textSecondary,
                      ),
                    )
                  else
                    for (final lead in eligiblePage.leads)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          lead.name,
                          style: GoogleFonts.inter(
                            fontSize: 13.5.sp,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(
                          [
                            if (lead.phone != null) lead.phone!,
                            if (lead.projectOrProperty != null)
                              lead.projectOrProperty!,
                          ].join(' • '),
                          style: GoogleFonts.inter(
                            fontSize: 12.sp,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionProgressCard extends StatelessWidget {
  const _SessionProgressCard({required this.progress});

  final CallingSessionProgress progress;

  @override
  Widget build(BuildContext context) {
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
              Expanded(
                child: Text(
                  'Session ${progress.sessionId}',
                  style: GoogleFonts.inter(
                    fontSize: 13.5.sp,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                progress.state.wireValue,
                style: GoogleFonts.inter(
                  fontSize: 11.sp,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryBlue,
                ),
              ),
            ],
          ),
          SizedBox(height: 8.h),
          Wrap(
            spacing: 12.w,
            runSpacing: 4.h,
            children: [
              Text('Waiting: ${progress.waitingCount}'),
              Text('Offered: ${progress.offeredCount}'),
              Text('Called: ${progress.calledCount}'),
              Text('Skipped: ${progress.skippedCount}'),
              Text('Ineligible: ${progress.ineligibleCount}'),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActiveOfferCard extends StatelessWidget {
  const _ActiveOfferCard({
    required this.offer,
    required this.isBusy,
    required this.onDial,
    required this.onSkip,
  });

  final CallingDialerOffer offer;
  final bool isBusy;
  final VoidCallback? onDial;
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(16.r),
      decoration: BoxDecoration(
        color: AppColors.primaryLight,
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: AppColors.infoBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            offer.lead.name,
            style: GoogleFonts.inter(
              fontSize: 16.sp,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          SizedBox(height: 4.h),
          Text(
            offer.phoneNumber ?? 'No phone number',
            style: GoogleFonts.inter(
              fontSize: 13.sp,
              color: AppColors.textSecondary,
            ),
          ),
          if (offer.queueEntryId != null) ...[
            SizedBox(height: 4.h),
            Text(
              'Queue Entry: ${offer.queueEntryId}',
              style: GoogleFonts.inter(
                fontSize: 11.sp,
                color: AppColors.textSecondary,
              ),
            ),
          ],
          SizedBox(height: 12.h),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: isBusy ? null : onSkip,
                  child: const Text('Skip'),
                ),
              ),
              SizedBox(width: 10.w),
              Expanded(
                child: ElevatedButton(
                  onPressed: isBusy ? null : onDial,
                  style: AppTheme.ctaElevatedButtonStyle,
                  child: const Text('Dial Lead'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
