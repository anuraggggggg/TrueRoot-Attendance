import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/core/theme/app_colors.dart';
import 'package:trueroot_attendance/data/models/calling_analytics_models.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/data/models/calling_workflow_models.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';
import 'package:trueroot_attendance/router/app_router.dart';

class CallingHistoryScreen extends StatefulWidget {
  const CallingHistoryScreen({
    super.key,
    this.onCreateLead,
    this.onPlayRecording,
    this.onDownloadRecording,
  });

  /// Optional external lead-creation handler for unknown contacts. When null,
  /// a built-in dialog creates the lead via `CallingProvider.createLeadFromUnknownCall`.
  final ValueChanged<RemoteCallHistoryItem>? onCreateLead;
  final ValueChanged<RemoteCallHistoryItem>? onPlayRecording;
  final ValueChanged<RemoteCallHistoryItem>? onDownloadRecording;

  @override
  State<CallingHistoryScreen> createState() => _CallingHistoryScreenState();
}

class _CallingHistoryScreenState extends State<CallingHistoryScreen> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final provider = context.read<CallingProvider>();
      _searchController.text = provider.historyFilter.searchQuery ?? '';
      if (provider.canViewCallHistory) {
        provider.fetchServerCallHistory();
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _applyFilter(CallingHistoryFilter filter) async {
    await context.read<CallingProvider>().fetchServerCallHistory(
      filter: filter.copyWith(page: 1),
    );
  }

  Future<void> _pickIstDateRange(CallingProvider provider) async {
    final nowIst = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2024),
      lastDate: DateTime(nowIst.year + 1, 12, 31),
    );
    if (picked == null || !mounted) return;

    // Interpret chosen calendar dates directly in IST (+05:30).
    final istOffset = const Duration(hours: 5, minutes: 30);
    final fromUtc = DateTime.utc(
      picked.start.year,
      picked.start.month,
      picked.start.day,
    ).subtract(istOffset);
    final toUtc = DateTime.utc(
      picked.end.year,
      picked.end.month,
      picked.end.day,
    ).subtract(istOffset);

    await _applyFilter(
      provider.historyFilter.copyWith(dateFrom: fromUtc, dateTo: toUtc),
    );
  }

  Future<void> _openCreateLeadDialog(RemoteCallHistoryItem item) async {
    if (widget.onCreateLead != null) {
      widget.onCreateLead!(item);
      return;
    }
    final callingProvider = context.read<CallingProvider>();
    if (!callingProvider.canCreateLead) return;

    final nameController = TextEditingController(
      text: item.contactName?.trim() ?? '',
    );
    final phoneController = TextEditingController(
      text: item.phoneNumber?.trim() ?? '',
    );
    final notesController = TextEditingController();

    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Create Lead'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                decoration: const InputDecoration(
                  labelText: 'Lead Name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: phoneController,
                decoration: const InputDecoration(
                  labelText: 'Phone Number',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notesController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final name = nameController.text.trim();
              final phone = phoneController.text.trim();
              if (name.isEmpty || phone.isEmpty) return;
              final result = await callingProvider.createLeadFromUnknownCall(
                callId: item.callId,
                name: name,
                phone: phone,
                notes: notesController.text,
              );
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop(result != null);
              }
            },
            child: const Text('Create Lead'),
          ),
        ],
      ),
    );

    nameController.dispose();
    phoneController.dispose();
    notesController.dispose();

    if (created == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Lead created from unknown contact.')),
      );
    }
  }

  void _handlePlayRecording(
    CallingProvider provider,
    RemoteCallHistoryItem item,
  ) {
    if (!provider.canPlayRecording) return;
    if (widget.onPlayRecording != null) {
      widget.onPlayRecording!(item);
      return;
    }
    final url = provider.getPlayableRecordingUrl(item);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          url != null && url.isNotEmpty
              ? 'Playing recording: $url'
              : 'Recording playback URL unavailable.',
        ),
      ),
    );
  }

  Future<void> _handleDownloadRecording(
    CallingProvider provider,
    RemoteCallHistoryItem item,
  ) async {
    if (!provider.canDownloadRecording) return;
    if (widget.onDownloadRecording != null) {
      widget.onDownloadRecording!(item);
      return;
    }
    final url = provider.getDownloadableRecordingUrl(item);
    if (url != null && url.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: url));
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          url != null && url.isNotEmpty
              ? 'Recording download link copied.'
              : 'Recording download URL unavailable.',
        ),
      ),
    );
  }

  Future<void> _handleDeleteRecording(
    CallingProvider provider,
    RemoteCallHistoryItem item,
  ) async {
    if (!provider.canDeleteRecording) return;
    final deleted = await provider.deleteCallRecording(callId: item.callId);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          deleted
              ? 'Call recording deleted.'
              : (provider.historyErrorMessage ??
                    'Failed to delete call recording.'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CallingProvider>();
    final theme = Theme.of(context);
    final filter = provider.historyFilter;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Call History'),
        actions: [
          if (provider.canViewCallPerformance)
            IconButton(
              tooltip: 'Performance',
              onPressed: () =>
                  Navigator.of(context).pushNamed(AppRouter.callingPerformance),
              icon: const Icon(Icons.bar_chart_rounded),
            ),
          if (provider.canSyncCalls)
            IconButton(
              tooltip: 'Sync Calls',
              onPressed: provider.isBusy
                  ? null
                  : () => provider.captureCallLogsAndSync(),
              icon: const Icon(Icons.sync_rounded),
            ),
        ],
      ),
      body: !provider.canViewCallHistory
          ? (!provider.permissions.hasExplicitSource &&
                    provider.callHistory.isNotEmpty
                ? _LocalCallHistoryFallbackView(
                    events: provider.callHistory,
                    canCreateLead: provider.canCreateLead,
                    onCreateLead: _openCreateLeadDialog,
                  )
                : const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'You do not have permission to view call history.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ))
          : Column(
              children: [
                if (provider.needsPostCallWorkflow)
                  MaterialBanner(
                    content: Text(
                      '${provider.pendingPostCallItems.length} call(s) awaiting post-call match or CRM status update.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(
                          context,
                        ).pushNamed(AppRouter.postCallWorkflow),
                        child: const Text('Open'),
                      ),
                    ],
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    children: [
                      TextField(
                        controller: _searchController,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Search phone, lead, or employee...',
                          prefixIcon: const Icon(Icons.search_rounded),
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.arrow_forward_rounded),
                            onPressed: () => _applyFilter(
                              filter.copyWith(
                                searchQuery: _searchController.text,
                                clearSearchQuery:
                                    _searchController.text.trim().isEmpty,
                              ),
                            ),
                          ),
                          isDense: true,
                          border: const OutlineInputBorder(),
                        ),
                        onSubmitted: (value) => _applyFilter(
                          filter.copyWith(
                            searchQuery: value,
                            clearSearchQuery: value.trim().isEmpty,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ActionChip(
                              avatar: const Icon(
                                Icons.date_range_rounded,
                                size: 16,
                              ),
                              label: Text(
                                filter.dateFrom != null && filter.dateTo != null
                                    ? 'IST: ${formatIstDateOnly(filter.dateFrom!)} .. ${formatIstDateOnly(filter.dateTo!)}'
                                    : 'IST Date Range',
                              ),
                              onPressed: () => _pickIstDateRange(provider),
                            ),
                            if (filter.dateFrom != null ||
                                filter.dateTo != null) ...[
                              const SizedBox(width: 6),
                              ActionChip(
                                label: const Text('Clear Dates'),
                                onPressed: () => _applyFilter(
                                  filter.copyWith(
                                    clearDateFrom: true,
                                    clearDateTo: true,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(width: 6),
                            FilterChip(
                              label: const Text('Incoming'),
                              selected:
                                  filter.direction == CallDirection.incoming,
                              onSelected: (selected) => _applyFilter(
                                filter.copyWith(
                                  direction: selected
                                      ? CallDirection.incoming
                                      : null,
                                  clearDirection: !selected,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            FilterChip(
                              label: const Text('Outgoing'),
                              selected:
                                  filter.direction == CallDirection.outgoing,
                              onSelected: (selected) => _applyFilter(
                                filter.copyWith(
                                  direction: selected
                                      ? CallDirection.outgoing
                                      : null,
                                  clearDirection: !selected,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            FilterChip(
                              label: const Text('Unknown Contacts'),
                              selected: filter.onlyUnmatched,
                              onSelected: (selected) => _applyFilter(
                                filter.copyWith(onlyUnmatched: selected),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (provider.historyErrorMessage != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    child: Text(
                      provider.historyErrorMessage!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                Expanded(
                  child: provider.isLoadingHistory &&
                          provider.remoteCallHistory.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : provider.remoteCallHistory.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'No synchronized calls found for the selected filters.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: () => provider.fetchServerCallHistory(),
                          child: ListView.separated(
                            padding: const EdgeInsets.all(16),
                            itemCount:
                                provider.remoteCallHistory.length +
                                (provider.remoteHistoryHasMore ? 1 : 0),
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              if (index >= provider.remoteCallHistory.length) {
                                return Center(
                                  child: TextButton(
                                    onPressed: provider.isLoadingHistory
                                        ? null
                                        : () => provider.fetchServerCallHistory(
                                            filter: filter.copyWith(
                                              page: filter.page + 1,
                                            ),
                                            append: true,
                                          ),
                                    child: const Text('Load More'),
                                  ),
                                );
                              }
                              final item = provider.remoteCallHistory[index];
                              return _RemoteCallHistoryCard(
                                item: item,
                                canPlayRecording: provider.canPlayRecording,
                                canDownloadRecording:
                                    provider.canDownloadRecording,
                                canDeleteRecording: provider.canDeleteRecording,
                                canCreateLead: provider.canCreateLead,
                                onPlayRecording: () =>
                                    _handlePlayRecording(provider, item),
                                onDownloadRecording: () =>
                                    _handleDownloadRecording(provider, item),
                                onDeleteRecording: () =>
                                    _handleDeleteRecording(provider, item),
                                onCreateLead: () => _openCreateLeadDialog(item),
                              );
                            },
                          ),
                        ),
                ),
              ],
            ),
    );
  }
}

class _RemoteCallHistoryCard extends StatelessWidget {
  const _RemoteCallHistoryCard({
    required this.item,
    required this.canPlayRecording,
    required this.canDownloadRecording,
    required this.canDeleteRecording,
    required this.canCreateLead,
    required this.onPlayRecording,
    required this.onDownloadRecording,
    required this.onDeleteRecording,
    required this.onCreateLead,
  });

  final RemoteCallHistoryItem item;
  final bool canPlayRecording;
  final bool canDownloadRecording;
  final bool canDeleteRecording;
  final bool canCreateLead;
  final VoidCallback onPlayRecording;
  final VoidCallback onDownloadRecording;
  final VoidCallback onDeleteRecording;
  final VoidCallback onCreateLead;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isIncoming = item.direction == CallDirection.incoming;
    final phoneLabel =
        (item.phoneNumber == null || item.phoneNumber!.trim().isEmpty)
        ? 'Withheld number'
        : item.phoneNumber!.trim();
    final title = item.leadName?.trim().isNotEmpty == true
        ? item.leadName!.trim()
        : item.contactName?.trim().isNotEmpty == true
        ? item.contactName!.trim()
        : (item.isUnknownContact ? 'Unknown Contact ($phoneLabel)' : phoneLabel);

    final durationLabel = item.durationSeconds == null
        ? 'Duration unknown'
        : '${item.durationSeconds}s';
    final istTimestamp = item.startedAt != null
        ? '${formatIstDateOnly(item.startedAt!)} (IST)'
        : '';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isIncoming
                      ? Icons.call_received_rounded
                      : Icons.call_made_rounded,
                  color: isIncoming ? AppColors.success : AppColors.primaryBlue,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (item.leadStatusName != null &&
                    item.leadStatusName!.isNotEmpty)
                  Chip(
                    label: Text(item.leadStatusName!),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              [
                phoneLabel,
                durationLabel,
                item.origin.wireValue,
                if (istTimestamp.isNotEmpty) istTimestamp,
              ].join(' • '),
              style: theme.textTheme.bodySmall,
            ),
            if (item.employeeName != null && item.employeeName!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Employee: ${item.employeeName}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (item.hasRecording ||
                (item.isUnknownContact && canCreateLead)) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (item.hasRecording && canPlayRecording)
                    OutlinedButton.icon(
                      onPressed: onPlayRecording,
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: const Text('Play'),
                    ),
                  if (item.hasRecording && canDownloadRecording)
                    OutlinedButton.icon(
                      onPressed: onDownloadRecording,
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: const Text('Download'),
                    ),
                  if (item.hasRecording && canDeleteRecording)
                    OutlinedButton.icon(
                      onPressed: onDeleteRecording,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 18,
                        color: theme.colorScheme.error,
                      ),
                      label: Text(
                        'Delete',
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  if (item.isUnknownContact && canCreateLead)
                    FilledButton.tonalIcon(
                      onPressed: onCreateLead,
                      icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                      label: const Text('Create Lead'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LocalCallHistoryFallbackView extends StatelessWidget {
  const _LocalCallHistoryFallbackView({
    required this.events,
    required this.canCreateLead,
    required this.onCreateLead,
  });

  final List<CallingSyncEvent> events;
  final bool canCreateLead;
  final ValueChanged<RemoteCallHistoryItem> onCreateLead;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: events.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final item = events[index];
        final isUnknown =
            item.matchStatus == CallMatchStatus.unmatched ||
            item.matchedLead == null;
        final phoneText =
            (item.phoneNumber == null || item.phoneNumber!.trim().isEmpty)
            ? 'Withheld number'
            : item.phoneNumber!;
        final title = item.matchedLead?.name.trim().isNotEmpty == true
            ? item.matchedLead!.name
            : (isUnknown ? 'Unknown Contact' : phoneText);
        final subtitle = isUnknown
            ? 'Unknown contact kept in history (no lead auto-created).'
            : '$phoneText • ${item.origin.wireValue}';

        return Card(
          child: ListTile(
            leading: Icon(
              item.direction == CallDirection.incoming
                  ? Icons.call_received_rounded
                  : Icons.call_made_rounded,
            ),
            title: Text(title),
            subtitle: Text(subtitle),
            trailing: isUnknown && canCreateLead
                ? TextButton(
                    onPressed: () => onCreateLead(
                      RemoteCallHistoryItem(
                        callId: item.serverId ?? item.externalId,
                        externalId: item.externalId,
                        phoneNumber: item.phoneNumber,
                        direction: item.direction,
                        origin: item.origin,
                        startedAt: item.startedAt,
                        durationSeconds: item.durationSeconds,
                        connectionState: item.connectionState,
                      ),
                    ),
                    child: const Text('Create Lead'),
                  )
                : null,
          ),
        );
      },
    );
  }
}
