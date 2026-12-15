import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:trueroot_attendance/data/models/calling_analytics_models.dart';
import 'package:trueroot_attendance/data/models/calling_device_models.dart';
import 'package:trueroot_attendance/provider/calling_provider.dart';

class CallingPerformanceScreen extends StatefulWidget {
  const CallingPerformanceScreen({super.key});

  @override
  State<CallingPerformanceScreen> createState() =>
      _CallingPerformanceScreenState();
}

class _CallingPerformanceScreenState extends State<CallingPerformanceScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final provider = context.read<CallingProvider>();
      if (provider.canViewCallPerformance) {
        provider.fetchCallingPerformance();
      }
    });
  }

  Future<void> _applyFilter(CallingPerformanceFilter filter) async {
    await context.read<CallingProvider>().fetchCallingPerformance(
      filter: filter,
    );
  }

  Future<void> _selectIstPreset(
    CallingProvider provider, {
    required int daysBack,
  }) async {
    final nowIst = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final endUtc = DateTime.utc(
      nowIst.year,
      nowIst.month,
      nowIst.day,
    ).subtract(const Duration(hours: 5, minutes: 30));
    final startUtc = endUtc.subtract(Duration(days: daysBack));
    await _applyFilter(
      provider.performanceFilter.copyWith(dateFrom: startUtc, dateTo: endUtc),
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

    const istOffset = Duration(hours: 5, minutes: 30);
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
      provider.performanceFilter.copyWith(dateFrom: fromUtc, dateTo: toUtc),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<CallingProvider>();
    final theme = Theme.of(context);
    final filter = provider.performanceFilter;
    final metrics = provider.performanceMetrics;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Calling Performance'),
        actions: [
          if (provider.canViewCallPerformance)
            IconButton(
              tooltip: 'Refresh',
              onPressed: provider.isLoadingPerformance
                  ? null
                  : () => provider.fetchCallingPerformance(),
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: !provider.canViewCallPerformance
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'You do not have permission to view calling performance.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.today_rounded, size: 16),
                        label: const Text('Today (IST)'),
                        onPressed: () =>
                            _selectIstPreset(provider, daysBack: 0),
                      ),
                      const SizedBox(width: 6),
                      ActionChip(
                        label: const Text('Last 7d (IST)'),
                        onPressed: () =>
                            _selectIstPreset(provider, daysBack: 6),
                      ),
                      const SizedBox(width: 6),
                      ActionChip(
                        avatar: const Icon(Icons.date_range_rounded, size: 16),
                        label: Text(
                          filter.dateFrom != null && filter.dateTo != null
                              ? '${formatIstDateOnly(filter.dateFrom!)} .. ${formatIstDateOnly(filter.dateTo!)}'
                              : 'IST Range',
                        ),
                        onPressed: () => _pickIstDateRange(provider),
                      ),
                      if (filter.dateFrom != null || filter.dateTo != null) ...[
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
                        label: const Text('Auto-Dialer'),
                        selected: filter.origin == CallOrigin.autoDialer,
                        onSelected: (selected) => _applyFilter(
                          filter.copyWith(
                            origin: selected ? CallOrigin.autoDialer : null,
                            clearOrigin: !selected,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (provider.performanceErrorMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      provider.performanceErrorMessage!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                if (provider.isLoadingPerformance && metrics == null)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (metrics == null)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: Text('No performance metrics yet.')),
                  )
                else ...[
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _MetricTile(
                        label: 'Total Calls',
                        value: '${metrics.totalCalls}',
                      ),
                      _MetricTile(
                        label: 'Connected',
                        value:
                            '${metrics.connectedCalls} (${metrics.connectRatePercent.toStringAsFixed(0)}%)',
                      ),
                      _MetricTile(
                        label: 'Missed',
                        value: '${metrics.missedCalls}',
                      ),
                      _MetricTile(
                        label: 'Talk Time',
                        value: '${metrics.totalDurationSeconds}s',
                      ),
                      _MetricTile(
                        label: 'Avg Call',
                        value: '${metrics.averageDurationSeconds}s',
                      ),
                      _MetricTile(
                        label: 'Leads Updated',
                        value: '${metrics.leadsUpdated}',
                      ),
                      _MetricTile(
                        label: 'Auto-Dialer',
                        value: '${metrics.autoDialerCalls}',
                      ),
                      _MetricTile(
                        label: 'Out / In',
                        value:
                            '${metrics.outgoingCalls} / ${metrics.incomingCalls}',
                      ),
                    ],
                  ),
                  if (metrics.employees.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Text(
                      'Team Hierarchy Breakdown',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final row in metrics.employees)
                      Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          title: Text(row.employeeName),
                          subtitle: Text(
                            'Connected ${row.connectedCalls}/${row.totalCalls} (${row.connectRatePercent.toStringAsFixed(0)}%) • ${row.totalDurationSeconds}s talk • ${row.leadsUpdated} updated',
                          ),
                        ),
                      ),
                  ],
                ],
              ],
            ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 156,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.bodySmall),
              const SizedBox(height: 4),
              Text(
                value,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
