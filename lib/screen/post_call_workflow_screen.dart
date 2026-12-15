import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/core/theme/app_theme.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/models/calling_workflow_models.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';

/// Displays the post-call lead matching (for ambiguous matches) and CRM
/// status/follow-up update workflow for synchronized calls.
class PostCallWorkflowScreen extends StatefulWidget {
  const PostCallWorkflowScreen({super.key, this.onAllCompleted});

  final VoidCallback? onAllCompleted;

  @override
  State<PostCallWorkflowScreen> createState() => _PostCallWorkflowScreenState();
}

class _PostCallWorkflowScreenState extends State<PostCallWorkflowScreen> {
  String? _activeCallId;
  String? _selectedCandidateLeadId;
  String? _selectedStatusId;
  String? _selectedFollowUpId;
  final TextEditingController _notesController = TextEditingController();
  String? _localError;
  bool _fetchedCandidatesForCall = false;

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  void _syncSelectionState(PendingPostCallItem? item) {
    if (item == null) {
      _activeCallId = null;
      _selectedCandidateLeadId = null;
      _selectedStatusId = null;
      _selectedFollowUpId = null;
      _fetchedCandidatesForCall = false;
      return;
    }
    if (_activeCallId != item.callId) {
      _activeCallId = item.callId;
      _selectedCandidateLeadId = null;
      _selectedStatusId = null;
      _selectedFollowUpId = null;
      _notesController.clear();
      _localError = null;
      _fetchedCandidatesForCall = false;

      if (item.needsCandidateSelection && item.candidates.isEmpty) {
        _fetchedCandidatesForCall = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            context.read<CallingProvider>().fetchMatchCandidatesForCall(
              item.callId,
            );
          }
        });
      }
    } else if (!_fetchedCandidatesForCall &&
        item.needsCandidateSelection &&
        item.candidates.isEmpty) {
      _fetchedCandidatesForCall = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.read<CallingProvider>().fetchMatchCandidatesForCall(
            item.callId,
          );
        }
      });
    }
  }

  Future<void> _confirmCandidate(PendingPostCallItem item) async {
    final leadId = _selectedCandidateLeadId;
    if (leadId == null || leadId.isEmpty) return;
    setState(() => _localError = null);
    try {
      await context.read<CallingProvider>().selectLeadForAmbiguousCall(
        callId: item.callId,
        leadId: leadId,
      );
    } catch (error) {
      if (mounted) {
        setState(() => _localError = error.toString());
      }
    }
  }

  Future<void> _submitUpdate(
    PendingPostCallItem item, {
    required bool skipped,
  }) async {
    final lead = item.matchedLead;
    if (lead == null) return;
    if (!skipped && (_selectedStatusId == null || _selectedStatusId!.isEmpty)) {
      setState(() => _localError = 'Please select a CRM status or skip.');
      return;
    }

    setState(() => _localError = null);
    final callingProvider = context.read<CallingProvider>();
    try {
      await callingProvider.submitPostCallUpdate(
        callId: item.callId,
        request: PostCallUpdateRequest(
          leadId: lead.leadId,
          statusId: skipped ? null : _selectedStatusId,
          completedFollowUpId: _selectedFollowUpId,
          notes: _notesController.text,
          skipped: skipped,
          skipReason: skipped
              ? (item.isUnansweredAttempt
                    ? 'UNANSWERED_ATTEMPT'
                    : 'CONNECTED_NO_BUSINESS_OUTCOME')
              : null,
        ),
      );
      if (!mounted) return;
      if (!callingProvider.needsPostCallWorkflow) {
        if (widget.onAllCompleted != null) {
          widget.onAllCompleted!();
        } else {
          Navigator.of(context).maybePop(true);
        }
      }
    } catch (error) {
      if (mounted) {
        setState(() => _localError = error.toString());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final callingProvider = context.watch<CallingProvider>();
    final mandatory = callingProvider.postCallUpdateMandatory;
    final item = callingProvider.nextPendingPostCallItem;
    _syncSelectionState(item);

    if (item == null) {
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(title: const Text('Post-Call Update')),
        body: Center(
          child: ElevatedButton(
            onPressed: () {
              if (widget.onAllCompleted != null) {
                widget.onAllCompleted!();
              } else {
                Navigator.of(context).maybePop(true);
              }
            },
            child: const Text('All Caught Up'),
          ),
        ),
      );
    }

    final liveStatuses = item.statuses.isNotEmpty
        ? item.statuses
        : callingProvider.masterConfig.statuses;
    final selectableStatuses = item.isUnansweredAttempt
        ? liveStatuses
              .where((s) => s.allowForUnanswered && !s.isRejection)
              .toList(growable: false)
        : liveStatuses;

    return PopScope(
      canPop: !mandatory,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          automaticallyImplyLeading: !mandatory,
          title: Text(
            item.needsCandidateSelection
                ? 'Select Matching Lead'
                : 'Post-Call CRM Update',
            style: GoogleFonts.inter(fontWeight: FontWeight.w800),
          ),
          actions: [
            if (!mandatory)
              TextButton(
                onPressed: callingProvider.isBusy
                    ? null
                    : () {
                        callingProvider.dismissOptionalPendingItem(item.callId);
                        if (!callingProvider.needsPostCallWorkflow) {
                          if (widget.onAllCompleted != null) {
                            widget.onAllCompleted!();
                          } else {
                            Navigator.of(context).maybePop(false);
                          }
                        }
                      },
                child: const Text('Later'),
              ),
          ],
        ),
        body: SafeArea(
          child: Padding(
            padding: EdgeInsets.all(18.r),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (mandatory) ...[
                  Container(
                    width: double.infinity,
                    margin: EdgeInsets.only(bottom: 12.h),
                    padding: EdgeInsets.all(12.r),
                    decoration: BoxDecoration(
                      color: AppColors.orangeSoft,
                      borderRadius: BorderRadius.circular(12.r),
                      border: Border.all(color: AppColors.orangeBorder),
                    ),
                    child: Text(
                      'Mandatory post-call update (${callingProvider.pendingPostCallItems.length} pending). Complete before starting another call.',
                      style: GoogleFonts.inter(
                        fontSize: 12.sp,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
                _CallHeaderCard(item: item),
                SizedBox(height: 14.h),
                Expanded(
                  child: SingleChildScrollView(
                    child: item.needsCandidateSelection
                        ? _buildCandidateSelection(item, callingProvider)
                        : _buildUpdateForm(
                            item: item,
                            statuses: selectableStatuses,
                            callingProvider: callingProvider,
                          ),
                  ),
                ),
                if (_localError != null || callingProvider.errorMessage != null)
                  Padding(
                    padding: EdgeInsets.only(bottom: 10.h),
                    child: Text(
                      _localError ?? callingProvider.errorMessage!,
                      style: GoogleFonts.inter(
                        fontSize: 12.sp,
                        fontWeight: FontWeight.w600,
                        color: AppColors.error,
                      ),
                    ),
                  ),
                if (item.needsCandidateSelection)
                  SizedBox(
                    width: double.infinity,
                    height: 50.h,
                    child: ElevatedButton(
                      onPressed:
                          (_selectedCandidateLeadId != null &&
                              !callingProvider.isBusy)
                          ? () => _confirmCandidate(item)
                          : null,
                      style: AppTheme.ctaElevatedButtonStyle,
                      child: callingProvider.isBusy
                          ? const CircularProgressIndicator(
                              color: AppColors.white,
                              strokeWidth: 2,
                            )
                          : const Text('Confirm Lead Match'),
                    ),
                  )
                else ...[
                  SizedBox(
                    width: double.infinity,
                    height: 50.h,
                    child: ElevatedButton(
                      onPressed:
                          (_selectedStatusId != null && !callingProvider.isBusy)
                          ? () => _submitUpdate(item, skipped: false)
                          : null,
                      style: AppTheme.ctaElevatedButtonStyle,
                      child: callingProvider.isBusy
                          ? const CircularProgressIndicator(
                              color: AppColors.white,
                              strokeWidth: 2,
                            )
                          : const Text('Save CRM Update'),
                    ),
                  ),
                  if (callingProvider.masterConfig.allowExplicitSkip) ...[
                    SizedBox(height: 8.h),
                    SizedBox(
                      width: double.infinity,
                      height: 46.h,
                      child: OutlinedButton(
                        onPressed: callingProvider.isBusy
                            ? null
                            : () => _submitUpdate(item, skipped: true),
                        child: Text(
                          item.isUnansweredAttempt
                              ? 'Skip (Unanswered Attempt)'
                              : 'Skip Without Business Outcome',
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCandidateSelection(
    PendingPostCallItem item,
    CallingProvider callingProvider,
  ) {
    final candidates = item.candidates;
    if (candidates.isEmpty) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.all(16.r),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14.r),
          border: Border.all(color: AppColors.border),
        ),
        child: Column(
          children: [
            Text(
              'Multiple matching CRM leads were detected. Load the visible candidates to select the right lead.',
              style: GoogleFonts.inter(
                fontSize: 13.sp,
                color: AppColors.textSecondary,
              ),
            ),
            SizedBox(height: 12.h),
            OutlinedButton(
              onPressed: callingProvider.isBusy
                  ? null
                  : () =>
                        callingProvider.fetchMatchCandidatesForCall(item.callId),
              child: const Text('Fetch Visible Candidates'),
            ),
          ],
        ),
      );
    }

    return RadioGroup<String>(
      groupValue: _selectedCandidateLeadId,
      onChanged: (value) {
        if (!callingProvider.isBusy) {
          setState(() => _selectedCandidateLeadId = value);
        }
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Multiple visible CRM leads match this number. Select one:',
            style: GoogleFonts.inter(
              fontSize: 13.sp,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          SizedBox(height: 10.h),
          for (final candidate in candidates)
            Padding(
              padding: EdgeInsets.only(bottom: 10.h),
              child: Material(
                color: AppColors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12.r),
                  side: BorderSide(
                    color: _selectedCandidateLeadId == candidate.leadId
                        ? AppColors.primaryBlue
                        : AppColors.border,
                  ),
                ),
                child: RadioListTile<String>(
                  value: candidate.leadId,
                  title: Text(
                    candidate.name,
                    style: GoogleFonts.inter(
                      fontSize: 14.sp,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    [
                      if (candidate.phone != null) candidate.phone!,
                      if (candidate.projectOrProperty != null)
                        candidate.projectOrProperty!,
                      if (candidate.stage != null) candidate.stage!,
                    ].join(' • '),
                    style: GoogleFonts.inter(
                      fontSize: 12.sp,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildUpdateForm({
    required PendingPostCallItem item,
    required List<CallingMasterStatusOption> statuses,
    required CallingProvider callingProvider,
  }) {
    final lead = item.matchedLead!;
    final followUps = item.effectiveFollowUps;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(14.r),
          decoration: BoxDecoration(
            color: AppColors.primaryLight,
            borderRadius: BorderRadius.circular(12.r),
            border: Border.all(color: AppColors.infoBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                lead.name,
                style: GoogleFonts.inter(
                  fontSize: 15.sp,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              if (lead.projectOrProperty != null ||
                  lead.statusName != null) ...[
                SizedBox(height: 4.h),
                Text(
                  [
                    if (lead.projectOrProperty != null) lead.projectOrProperty!,
                    if (lead.statusName != null) lead.statusName!,
                  ].join(' • '),
                  style: GoogleFonts.inter(
                    fontSize: 12.sp,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        SizedBox(height: 12.h),
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(12.r),
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(12.r),
            border: Border.all(color: AppColors.border),
          ),
          child: Text(
            item.isUnansweredAttempt
                ? 'Unanswered attempt: does not imply property rejection. Rejection statuses are excluded.'
                : 'Connected call: choose a live CRM status or skip without recording a business outcome.',
            style: GoogleFonts.inter(
              fontSize: 12.sp,
              color: AppColors.textSecondary,
            ),
          ),
        ),
        SizedBox(height: 14.h),
        Text(
          'CRM Lead Status',
          style: GoogleFonts.inter(
            fontSize: 13.sp,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        SizedBox(height: 8.h),
        if (statuses.isEmpty)
          Text(
            'No live master statuses returned from configuration; use explicit skip or refresh config.',
            style: GoogleFonts.inter(
              fontSize: 12.sp,
              color: AppColors.textSecondary,
            ),
          )
        else
          RadioGroup<String>(
            groupValue: _selectedStatusId,
            onChanged: (value) {
              if (!callingProvider.isBusy) {
                setState(() => _selectedStatusId = value);
              }
            },
            child: Column(
              children: [
                for (final status in statuses)
                  Padding(
                    padding: EdgeInsets.only(bottom: 8.h),
                    child: Material(
                      color: AppColors.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12.r),
                        side: BorderSide(
                          color: _selectedStatusId == status.id
                              ? AppColors.primaryBlue
                              : AppColors.border,
                        ),
                      ),
                      child: RadioListTile<String>(
                        value: status.id,
                        title: Text(
                          status.label,
                          style: GoogleFonts.inter(
                            fontSize: 13.5.sp,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: !status.isBusinessOutcome
                            ? Text(
                                'No business outcome',
                                style: GoogleFonts.inter(
                                  fontSize: 11.sp,
                                  color: AppColors.textSecondary,
                                ),
                              )
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (followUps.isNotEmpty) ...[
          SizedBox(height: 12.h),
          Text(
            'Complete Existing Follow-up (Optional)',
            style: GoogleFonts.inter(
              fontSize: 13.sp,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          SizedBox(height: 8.h),
          for (final followUp in followUps)
            CheckboxListTile(
              value: _selectedFollowUpId == followUp.id,
              onChanged: callingProvider.isBusy
                  ? null
                  : (checked) => setState(
                      () => _selectedFollowUpId = (checked ?? false)
                          ? followUp.id
                          : null,
                    ),
              title: Text(
                followUp.title,
                style: GoogleFonts.inter(fontSize: 13.sp),
              ),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
            ),
        ],
        SizedBox(height: 12.h),
        TextField(
          controller: _notesController,
          maxLines: 3,
          enabled: !callingProvider.isBusy,
          decoration: const InputDecoration(
            labelText: 'Call Notes (Optional)',
            hintText: 'Add context from the call...',
          ),
        ),
        SizedBox(height: 14.h),
      ],
    );
  }
}

class _CallHeaderCard extends StatelessWidget {
  const _CallHeaderCard({required this.item});

  final PendingPostCallItem item;

  @override
  Widget build(BuildContext context) {
    final directionLabel = item.direction == CallDirection.outgoing
        ? 'Outgoing'
        : 'Incoming';
    final durationText = item.durationSeconds == null
        ? 'Unknown duration'
        : '${item.durationSeconds}s';

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(14.r),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14.r),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Icon(
            item.direction == CallDirection.outgoing
                ? Icons.call_made_rounded
                : Icons.call_received_rounded,
            color: AppColors.primaryBlue,
          ),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.phoneNumber ?? 'Withheld Number',
                  style: GoogleFonts.inter(
                    fontSize: 14.5.sp,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                SizedBox(height: 2.h),
                Text(
                  '$directionLabel • ${item.connectionState} • $durationText',
                  style: GoogleFonts.inter(
                    fontSize: 12.sp,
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
