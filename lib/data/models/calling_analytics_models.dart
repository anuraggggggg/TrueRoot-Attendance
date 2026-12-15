import 'calling_device_models.dart';

const Duration _istOffset = Duration(hours: 5, minutes: 30);

/// Formats [dateTime] strictly as an India Standard Time (IST / `+05:30`)
/// date-only string (`YYYY-MM-DD`).
String formatIstDateOnly(DateTime dateTime) {
  final istWallClock = dateTime.toUtc().add(_istOffset);
  final year = istWallClock.year.toString().padLeft(4, '0');
  final month = istWallClock.month.toString().padLeft(2, '0');
  final day = istWallClock.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

/// Parses an IST date-only string (`YYYY-MM-DD`) into a UTC [DateTime]
/// representing midnight IST (`+05:30`) if needed for display/comparison.
DateTime? parseIstDateOnly(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(trimmed);
  if (match == null) return null;
  final year = int.tryParse(match.group(1)!);
  final month = int.tryParse(match.group(2)!);
  final day = int.tryParse(match.group(3)!);
  if (year == null || month == null || day == null) return null;
  return DateTime.utc(year, month, day).subtract(_istOffset);
}

/// Normalized RBAC permission flags for mobile calling and lead creation.
class CallingPermissions {
  const CallingPermissions({
    this.canSyncCalls = false,
    this.canViewCallHistory = false,
    this.canViewCallPerformance = false,
    this.canPlayRecording = false,
    this.canDownloadRecording = false,
    this.canDeleteRecording = false,
    this.canCreateLead = false,
    this.hasExplicitSource = false,
  });

  static const CallingPermissions allDenied = CallingPermissions();

  final bool canSyncCalls;
  final bool canViewCallHistory;
  final bool canViewCallPerformance;
  final bool canPlayRecording;
  final bool canDownloadRecording;
  final bool canDeleteRecording;
  final bool canCreateLead;

  /// Whether at least one permission payload was explicitly parsed from the
  /// server (`GET /mobile/calling/config` or auth session).
  final bool hasExplicitSource;

  CallingPermissions copyWith({
    bool? canSyncCalls,
    bool? canViewCallHistory,
    bool? canViewCallPerformance,
    bool? canPlayRecording,
    bool? canDownloadRecording,
    bool? canDeleteRecording,
    bool? canCreateLead,
    bool? hasExplicitSource,
  }) {
    return CallingPermissions(
      canSyncCalls: canSyncCalls ?? this.canSyncCalls,
      canViewCallHistory: canViewCallHistory ?? this.canViewCallHistory,
      canViewCallPerformance:
          canViewCallPerformance ?? this.canViewCallPerformance,
      canPlayRecording: canPlayRecording ?? this.canPlayRecording,
      canDownloadRecording: canDownloadRecording ?? this.canDownloadRecording,
      canDeleteRecording: canDeleteRecording ?? this.canDeleteRecording,
      canCreateLead: canCreateLead ?? this.canCreateLead,
      hasExplicitSource: hasExplicitSource ?? this.hasExplicitSource,
    );
  }

  CallingPermissions merge(CallingPermissions? other) {
    if (other == null || !other.hasExplicitSource) return this;
    if (!hasExplicitSource) return other;
    return CallingPermissions(
      canSyncCalls: other.canSyncCalls || canSyncCalls,
      canViewCallHistory: other.canViewCallHistory || canViewCallHistory,
      canViewCallPerformance:
          other.canViewCallPerformance || canViewCallPerformance,
      canPlayRecording: other.canPlayRecording || canPlayRecording,
      canDownloadRecording: other.canDownloadRecording || canDownloadRecording,
      canDeleteRecording: other.canDeleteRecording || canDeleteRecording,
      canCreateLead: other.canCreateLead || canCreateLead,
      hasExplicitSource: true,
    );
  }

  /// Extracts RBAC flags from diverse backend payload shapes:
  /// - boolean flags inside `permissions` / `callingPermissions` map
  /// - resource/action map (`{ "calling_sync": { "create": true }, ... }` or
  ///   `{ "calling_sync": ["create"] }`)
  /// - permission string lists (`["calling_sync:create", "calling_history:view", ...]`)
  /// - user/session objects wrapping `permissions` or `rolePermissions`.
  static CallingPermissions fromPayload(Object? raw) {
    if (raw == null) return const CallingPermissions();
    if (raw is CallingPermissions) return raw;

    final sources = <Object?>[];
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      if (map['permissions'] != null) sources.add(map['permissions']);
      if (map['callingPermissions'] != null) {
        sources.add(map['callingPermissions']);
      }
      if (map['rolePermissions'] != null) sources.add(map['rolePermissions']);
      if (map['user'] is Map) {
        final userMap = Map<String, dynamic>.from(map['user'] as Map);
        if (userMap['permissions'] != null) sources.add(userMap['permissions']);
        if (userMap['rolePermissions'] != null) {
          sources.add(userMap['rolePermissions']);
        }
      }
      if (sources.isEmpty && _looksLikePermissionMap(map)) {
        sources.add(map);
      }
    } else if (raw is List) {
      sources.add(raw);
    }

    if (sources.isEmpty) {
      return const CallingPermissions();
    }

    var canSyncCalls = false;
    var canViewCallHistory = false;
    var canViewCallPerformance = false;
    var canPlayRecording = false;
    var canDownloadRecording = false;
    var canDeleteRecording = false;
    var canCreateLead = false;

    for (final source in sources) {
      if (source is List) {
        final tokens = source
            .map((e) => _normalizePermissionToken(e?.toString()))
            .where((e) => e.isNotEmpty)
            .toSet();
        canSyncCalls =
            canSyncCalls ||
            _hasAnyToken(tokens, const [
              'calling_sync:create',
              'calling_sync.create',
              'callingsync:create',
              'calling:sync',
              'calling_sync',
            ]);
        canViewCallHistory =
            canViewCallHistory ||
            _hasAnyToken(tokens, const [
              'calling_history:view',
              'calling_history:read',
              'calling_history.view',
              'calling_history.read',
              'calling_history',
              'call_history:view',
              'call_history:read',
              'call_history',
            ]);
        canViewCallPerformance =
            canViewCallPerformance ||
            _hasAnyToken(tokens, const [
              'calling_performance:view',
              'calling_performance:read',
              'calling_performance.view',
              'calling_performance.read',
              'calling_performance',
              'call_performance:view',
              'call_performance:read',
              'call_performance',
            ]);
        canPlayRecording =
            canPlayRecording ||
            _hasAnyToken(tokens, const [
              'calling_recording:play',
              'calling_recording:listen',
              'calling_recordings:play',
              'calling_recordings:listen',
              'calling_recording_play',
              'play_recording',
              'calling_recording:view',
              'calling_recording:read',
            ]);
        canDownloadRecording =
            canDownloadRecording ||
            _hasAnyToken(tokens, const [
              'calling_recording:download',
              'calling_recordings:download',
              'calling_recording_download',
              'download_recording',
            ]);
        canDeleteRecording =
            canDeleteRecording ||
            _hasAnyToken(tokens, const [
              'calling_recording:delete',
              'calling_recordings:delete',
              'calling_recording_delete',
              'delete_recording',
            ]);
        canCreateLead =
            canCreateLead ||
            _hasAnyToken(tokens, const [
              'leads:create',
              'leads.create',
              'lead:create',
              'leads_create',
              'create_lead',
            ]);
      } else if (source is Map) {
        final permMap = Map<String, dynamic>.from(source);
        canSyncCalls =
            canSyncCalls ||
            _readFlag(permMap, const [
              'canSyncCalls',
              'callingSyncCreate',
              'calling_sync_create',
            ]) ||
            _readModuleAction(permMap, const [
              'calling_sync',
              'callingSync',
            ], const ['create', 'write', 'sync', 'allow']);

        canViewCallHistory =
            canViewCallHistory ||
            _readFlag(permMap, const [
              'canViewCallHistory',
              'canViewHistory',
              'callingHistoryView',
              'calling_history_view',
            ]) ||
            _readModuleAction(permMap, const [
              'calling_history',
              'call_history',
              'callingHistory',
              'callHistory',
            ], const ['view', 'read', 'list', 'page', 'allow']);

        canViewCallPerformance =
            canViewCallPerformance ||
            _readFlag(permMap, const [
              'canViewCallPerformance',
              'canViewPerformance',
              'callingPerformanceView',
              'calling_performance_view',
            ]) ||
            _readModuleAction(permMap, const [
              'calling_performance',
              'call_performance',
              'callingPerformance',
              'callPerformance',
            ], const ['view', 'read', 'list', 'page', 'allow']);

        canPlayRecording =
            canPlayRecording ||
            _readFlag(permMap, const [
              'canPlayRecording',
              'canPlayRecordings',
              'recordingPlay',
              'playRecording',
              'calling_recording_play',
            ]) ||
            _readModuleAction(permMap, const [
              'calling_recording',
              'calling_recordings',
              'call_recording',
              'call_recordings',
              'recording',
              'recordings',
            ], const ['play', 'listen', 'stream', 'view', 'read']);

        canDownloadRecording =
            canDownloadRecording ||
            _readFlag(permMap, const [
              'canDownloadRecording',
              'canDownloadRecordings',
              'recordingDownload',
              'downloadRecording',
              'calling_recording_download',
            ]) ||
            _readModuleAction(permMap, const [
              'calling_recording',
              'calling_recordings',
              'call_recording',
              'call_recordings',
              'recording',
              'recordings',
            ], const ['download', 'export']);

        canDeleteRecording =
            canDeleteRecording ||
            _readFlag(permMap, const [
              'canDeleteRecording',
              'canDeleteRecordings',
              'recordingDelete',
              'deleteRecording',
              'calling_recording_delete',
            ]) ||
            _readModuleAction(permMap, const [
              'calling_recording',
              'calling_recordings',
              'call_recording',
              'call_recordings',
              'recording',
              'recordings',
            ], const ['delete', 'remove']);

        canCreateLead =
            canCreateLead ||
            _readFlag(permMap, const [
              'canCreateLead',
              'canCreateLeads',
              'leadsCreate',
              'leads_create',
            ]) ||
            _readModuleAction(permMap, const [
              'leads',
              'lead',
            ], const ['create', 'write', 'add']);
      }
    }

    return CallingPermissions(
      canSyncCalls: canSyncCalls,
      canViewCallHistory: canViewCallHistory,
      canViewCallPerformance: canViewCallPerformance,
      canPlayRecording: canPlayRecording,
      canDownloadRecording: canDownloadRecording,
      canDeleteRecording: canDeleteRecording,
      canCreateLead: canCreateLead,
      hasExplicitSource: true,
    );
  }

  static bool _looksLikePermissionMap(Map<String, dynamic> map) {
    const knownKeys = {
      'canSyncCalls',
      'canViewCallHistory',
      'canViewCallPerformance',
      'canPlayRecording',
      'canDownloadRecording',
      'canDeleteRecording',
      'canCreateLead',
      'calling_sync',
      'calling_history',
      'calling_performance',
      'calling_recording',
      'calling_recordings',
      'leads',
    };
    return map.keys.any(knownKeys.contains);
  }

  static String _normalizePermissionToken(String? raw) {
    if (raw == null) return '';
    return raw.trim().toLowerCase();
  }

  static bool _hasAnyToken(Set<String> tokens, List<String> candidates) {
    for (final candidate in candidates) {
      if (tokens.contains(candidate.toLowerCase())) return true;
    }
    return false;
  }

  static bool _readFlag(Map<String, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value is bool) return value;
    }
    return false;
  }

  static bool _readModuleAction(
    Map<String, dynamic> map,
    List<String> moduleKeys,
    List<String> actionKeys,
  ) {
    for (final moduleKey in moduleKeys) {
      final entry = map[moduleKey];
      if (entry is bool && entry) return true;
      if (entry is List) {
        final actions = entry
            .map((e) => _normalizePermissionToken(e?.toString()))
            .toSet();
        if (_hasAnyToken(actions, actionKeys)) return true;
      }
      if (entry is Map) {
        final actionMap = Map<String, dynamic>.from(entry);
        for (final action in actionKeys) {
          if (actionMap[action] == true) return true;
        }
      }
    }
    return false;
  }
}

/// Filter parameters for `GET /calling/history`.
class CallingHistoryFilter {
  const CallingHistoryFilter({
    this.dateFrom,
    this.dateTo,
    this.direction,
    this.origin,
    this.employeeId,
    this.searchQuery,
    this.onlyUnmatched = false,
    this.page = 1,
    this.limit = 50,
  });

  final DateTime? dateFrom;
  final DateTime? dateTo;
  final CallDirection? direction;
  final CallOrigin? origin;
  final String? employeeId;
  final String? searchQuery;
  final bool onlyUnmatched;
  final int page;
  final int limit;

  CallingHistoryFilter copyWith({
    DateTime? dateFrom,
    DateTime? dateTo,
    bool clearDateFrom = false,
    bool clearDateTo = false,
    CallDirection? direction,
    bool clearDirection = false,
    CallOrigin? origin,
    bool clearOrigin = false,
    String? employeeId,
    bool clearEmployeeId = false,
    String? searchQuery,
    bool clearSearchQuery = false,
    bool? onlyUnmatched,
    int? page,
    int? limit,
  }) {
    return CallingHistoryFilter(
      dateFrom: clearDateFrom ? null : (dateFrom ?? this.dateFrom),
      dateTo: clearDateTo ? null : (dateTo ?? this.dateTo),
      direction: clearDirection ? null : (direction ?? this.direction),
      origin: clearOrigin ? null : (origin ?? this.origin),
      employeeId: clearEmployeeId ? null : (employeeId ?? this.employeeId),
      searchQuery: clearSearchQuery ? null : (searchQuery ?? this.searchQuery),
      onlyUnmatched: onlyUnmatched ?? this.onlyUnmatched,
      page: page ?? this.page,
      limit: limit ?? this.limit,
    );
  }

  /// Serializes filter fields to query parameters, formatting date-only fields
  /// strictly in India Standard Time (`+05:30`).
  Map<String, dynamic> toQueryParameters() {
    final params = <String, dynamic>{
      'page': page,
      'limit': limit,
      'timezone': '+05:30',
    };
    if (dateFrom != null) {
      params['dateFrom'] = formatIstDateOnly(dateFrom!);
    }
    if (dateTo != null) {
      params['dateTo'] = formatIstDateOnly(dateTo!);
    }
    if (direction != null) {
      params['direction'] = direction!.wireValue;
    }
    if (origin != null) {
      params['origin'] = origin!.wireValue;
    }
    if (employeeId != null && employeeId!.trim().isNotEmpty) {
      params['employeeId'] = employeeId!.trim();
    }
    if (searchQuery != null && searchQuery!.trim().isNotEmpty) {
      params['q'] = searchQuery!.trim();
    }
    if (onlyUnmatched) {
      params['unmatched'] = 'true';
    }
    return params;
  }
}

/// Filter parameters for `GET /calling/performance`.
class CallingPerformanceFilter {
  const CallingPerformanceFilter({
    this.dateFrom,
    this.dateTo,
    this.employeeId,
    this.origin,
  });

  final DateTime? dateFrom;
  final DateTime? dateTo;
  final String? employeeId;
  final CallOrigin? origin;

  CallingPerformanceFilter copyWith({
    DateTime? dateFrom,
    DateTime? dateTo,
    bool clearDateFrom = false,
    bool clearDateTo = false,
    String? employeeId,
    bool clearEmployeeId = false,
    CallOrigin? origin,
    bool clearOrigin = false,
  }) {
    return CallingPerformanceFilter(
      dateFrom: clearDateFrom ? null : (dateFrom ?? this.dateFrom),
      dateTo: clearDateTo ? null : (dateTo ?? this.dateTo),
      employeeId: clearEmployeeId ? null : (employeeId ?? this.employeeId),
      origin: clearOrigin ? null : (origin ?? this.origin),
    );
  }

  /// Serializes filter fields to query parameters, formatting date-only fields
  /// strictly in India Standard Time (`+05:30`).
  Map<String, dynamic> toQueryParameters() {
    final params = <String, dynamic>{'timezone': '+05:30'};
    if (dateFrom != null) {
      params['dateFrom'] = formatIstDateOnly(dateFrom!);
    }
    if (dateTo != null) {
      params['dateTo'] = formatIstDateOnly(dateTo!);
    }
    if (employeeId != null && employeeId!.trim().isNotEmpty) {
      params['employeeId'] = employeeId!.trim();
    }
    if (origin != null) {
      params['origin'] = origin!.wireValue;
    }
    return params;
  }
}

/// Server call-history record returned by `GET /calling/history`.
class RemoteCallHistoryItem {
  const RemoteCallHistoryItem({
    required this.callId,
    this.externalId,
    this.phoneNumber,
    this.contactName,
    this.direction = CallDirection.outgoing,
    this.origin = CallOrigin.unknown,
    this.startedAt,
    this.durationSeconds,
    this.connectionState,
    this.leadId,
    this.leadName,
    this.leadStatusName,
    this.employeeId,
    this.employeeName,
    this.recordingUrl,
    this.recordingAvailable = false,
    this.recordingState,
  });

  final String callId;
  final String? externalId;
  final String? phoneNumber;
  final String? contactName;
  final CallDirection direction;
  final CallOrigin origin;
  final DateTime? startedAt;
  final int? durationSeconds;
  final String? connectionState;
  final String? leadId;
  final String? leadName;
  final String? leadStatusName;
  final String? employeeId;
  final String? employeeName;
  final String? recordingUrl;
  final bool recordingAvailable;
  final CallRecordingState? recordingState;

  bool get isMatchedToLead => leadId != null && leadId!.trim().isNotEmpty;

  bool get isUnknownContact => !isMatchedToLead;

  bool get hasRecording =>
      recordingAvailable ||
      (recordingUrl != null && recordingUrl!.trim().isNotEmpty) ||
      recordingState == CallRecordingState.uploaded;

  RemoteCallHistoryItem copyWith({
    String? leadId,
    String? leadName,
    String? leadStatusName,
    String? recordingUrl,
    bool clearRecordingUrl = false,
    bool? recordingAvailable,
    CallRecordingState? recordingState,
  }) {
    return RemoteCallHistoryItem(
      callId: callId,
      externalId: externalId,
      phoneNumber: phoneNumber,
      contactName: contactName,
      direction: direction,
      origin: origin,
      startedAt: startedAt,
      durationSeconds: durationSeconds,
      connectionState: connectionState,
      leadId: leadId ?? this.leadId,
      leadName: leadName ?? this.leadName,
      leadStatusName: leadStatusName ?? this.leadStatusName,
      employeeId: employeeId,
      employeeName: employeeName,
      recordingUrl: clearRecordingUrl
          ? null
          : (recordingUrl ?? this.recordingUrl),
      recordingAvailable: recordingAvailable ?? this.recordingAvailable,
      recordingState: recordingState ?? this.recordingState,
    );
  }

  factory RemoteCallHistoryItem.fromJson(Map<String, dynamic> json) {
    final leadMap = json['lead'] is Map
        ? Map<String, dynamic>.from(json['lead'] as Map)
        : null;
    final empMap = json['employee'] is Map
        ? Map<String, dynamic>.from(json['employee'] as Map)
        : null;
    final recMap = json['recording'] is Map
        ? Map<String, dynamic>.from(json['recording'] as Map)
        : null;

    final recordingUrl =
        (json['recordingUrl'] ?? recMap?['url'] ?? recMap?['playbackUrl'])
            ?.toString();
    final recordingStateRaw =
        (json['recordingState'] ?? recMap?['state'])?.toString();
    final parsedRecState = recordingStateRaw == null
        ? null
        : CallRecordingState.values
              .where((e) => e.wireValue == recordingStateRaw)
              .firstOrNull;

    final directionRaw = json['direction']?.toString().toUpperCase();
    final direction = directionRaw == CallDirection.incoming.wireValue
        ? CallDirection.incoming
        : CallDirection.outgoing;

    final originRaw = json['origin']?.toString().toUpperCase();
    final origin = CallOrigin.values
        .where((e) => e.wireValue == originRaw)
        .firstOrNull ??
        CallOrigin.unknown;

    final rawDuration = json['durationSeconds'];
    final duration = rawDuration is num
        ? rawDuration.toInt()
        : int.tryParse(rawDuration?.toString() ?? '');

    final startedRaw = (json['startedAt'] ?? json['createdAt'])?.toString();
    final startedAt = startedRaw == null ? null : DateTime.tryParse(startedRaw);

    final leadIdRaw = (json['leadId'] ?? leadMap?['id'])?.toString().trim();

    return RemoteCallHistoryItem(
      callId: (json['id'] ?? json['callId'] ?? json['externalId'] ?? '')
          .toString(),
      externalId: json['externalId']?.toString(),
      phoneNumber: (json['phoneNumber'] ?? json['phone'])?.toString(),
      contactName: (json['contactName'] ?? json['name'])?.toString(),
      direction: direction,
      origin: origin,
      startedAt: startedAt,
      durationSeconds: duration,
      connectionState: json['connectionState']?.toString(),
      leadId: (leadIdRaw == null || leadIdRaw.isEmpty) ? null : leadIdRaw,
      leadName: (json['leadName'] ?? leadMap?['name'])?.toString(),
      leadStatusName:
          (json['leadStatusName'] ?? leadMap?['statusName'] ?? json['status'])
              ?.toString(),
      employeeId: (json['employeeId'] ?? empMap?['id'])?.toString(),
      employeeName: (json['employeeName'] ?? empMap?['name'])?.toString(),
      recordingUrl: recordingUrl,
      recordingAvailable:
          json['recordingAvailable'] == true ||
          json['hasRecording'] == true ||
          recMap?['available'] == true ||
          (recordingUrl != null && recordingUrl.trim().isNotEmpty),
      recordingState: parsedRecState,
    );
  }
}

/// Paginated response wrapper for `GET /calling/history`.
class CallingHistoryResponse {
  const CallingHistoryResponse({
    required this.items,
    this.page = 1,
    this.limit = 50,
    this.total = 0,
    this.hasMore = false,
  });

  final List<RemoteCallHistoryItem> items;
  final int page;
  final int limit;
  final int total;
  final bool hasMore;

  factory CallingHistoryResponse.fromApiResponse(Object? body) {
    final root = body is Map
        ? Map<String, dynamic>.from(body)
        : const <String, dynamic>{};
    final data = root['data'] is Map
        ? Map<String, dynamic>.from(root['data'] as Map)
        : root;

    final rawList =
        data['items'] ??
        data['calls'] ??
        data['records'] ??
        root['items'] ??
        root['calls'] ??
        (root['data'] is List ? root['data'] : const []);

    final items = rawList is List
        ? rawList
              .whereType<Map>()
              .map(
                (entry) => RemoteCallHistoryItem.fromJson(
                  Map<String, dynamic>.from(entry),
                ),
              )
              .toList(growable: false)
        : const <RemoteCallHistoryItem>[];

    final page = _parseInt(data['page'] ?? root['page']) ?? 1;
    final limit = _parseInt(data['limit'] ?? root['limit']) ?? 50;
    final total = _parseInt(data['total'] ?? root['total']) ?? items.length;
    final hasMore =
        data['hasMore'] == true ||
        root['hasMore'] == true ||
        (page * limit < total);

    return CallingHistoryResponse(
      items: items,
      page: page,
      limit: limit,
      total: total,
      hasMore: hasMore,
    );
  }
}

/// Subordinate / per-employee breakdown row returned inside `GET /calling/performance`.
class CallingEmployeePerformance {
  const CallingEmployeePerformance({
    required this.employeeId,
    required this.employeeName,
    this.totalCalls = 0,
    this.connectedCalls = 0,
    this.missedCalls = 0,
    this.totalDurationSeconds = 0,
    this.averageDurationSeconds = 0,
    this.leadsUpdated = 0,
  });

  final String employeeId;
  final String employeeName;
  final int totalCalls;
  final int connectedCalls;
  final int missedCalls;
  final int totalDurationSeconds;
  final int averageDurationSeconds;
  final int leadsUpdated;

  double get connectRatePercent =>
      totalCalls <= 0 ? 0 : (connectedCalls / totalCalls) * 100;

  factory CallingEmployeePerformance.fromJson(Map<String, dynamic> json) {
    final total =
        _parseInt(json['totalCalls'] ?? json['calls']) ?? 0;
    final connected =
        _parseInt(json['connectedCalls'] ?? json['connected']) ?? 0;
    final missed =
        _parseInt(json['missedCalls'] ?? json['missed']) ??
        (total - connected).clamp(0, total);
    final totalDuration =
        _parseInt(json['totalDurationSeconds'] ?? json['talkTimeSeconds']) ?? 0;
    final avgDuration =
        _parseInt(json['averageDurationSeconds'] ?? json['avgDurationSeconds']) ??
        (connected > 0 ? (totalDuration ~/ connected) : 0);

    return CallingEmployeePerformance(
      employeeId: (json['employeeId'] ?? json['id'] ?? '').toString(),
      employeeName: (json['employeeName'] ?? json['name'] ?? 'Employee')
          .toString(),
      totalCalls: total,
      connectedCalls: connected,
      missedCalls: missed,
      totalDurationSeconds: totalDuration,
      averageDurationSeconds: avgDuration,
      leadsUpdated: _parseInt(json['leadsUpdated'] ?? json['updatedLeads']) ?? 0,
    );
  }
}

/// Aggregate calling performance metrics from `GET /calling/performance`.
class CallingPerformanceMetrics {
  const CallingPerformanceMetrics({
    this.totalCalls = 0,
    this.incomingCalls = 0,
    this.outgoingCalls = 0,
    this.connectedCalls = 0,
    this.missedCalls = 0,
    this.totalDurationSeconds = 0,
    this.averageDurationSeconds = 0,
    this.autoDialerCalls = 0,
    this.leadsUpdated = 0,
    this.employees = const <CallingEmployeePerformance>[],
  });

  final int totalCalls;
  final int incomingCalls;
  final int outgoingCalls;
  final int connectedCalls;
  final int missedCalls;
  final int totalDurationSeconds;
  final int averageDurationSeconds;
  final int autoDialerCalls;
  final int leadsUpdated;
  final List<CallingEmployeePerformance> employees;

  double get connectRatePercent =>
      totalCalls <= 0 ? 0 : (connectedCalls / totalCalls) * 100;

  factory CallingPerformanceMetrics.fromApiResponse(Object? body) {
    final root = body is Map
        ? Map<String, dynamic>.from(body)
        : const <String, dynamic>{};
    final data = root['data'] is Map
        ? Map<String, dynamic>.from(root['data'] as Map)
        : root;
    final summary = data['summary'] is Map
        ? Map<String, dynamic>.from(data['summary'] as Map)
        : data;

    final rawEmployees =
        data['employees'] ??
        data['byEmployee'] ??
        data['team'] ??
        root['employees'];
    final employees = rawEmployees is List
        ? rawEmployees
              .whereType<Map>()
              .map(
                (entry) => CallingEmployeePerformance.fromJson(
                  Map<String, dynamic>.from(entry),
                ),
              )
              .toList(growable: false)
        : const <CallingEmployeePerformance>[];

    final total =
        _parseInt(summary['totalCalls'] ?? summary['calls']) ?? 0;
    final connected =
        _parseInt(summary['connectedCalls'] ?? summary['connected']) ?? 0;
    final missed =
        _parseInt(summary['missedCalls'] ?? summary['missed']) ??
        (total - connected).clamp(0, total);
    final totalDuration =
        _parseInt(summary['totalDurationSeconds'] ?? summary['talkTimeSeconds']) ??
        0;
    final avgDuration =
        _parseInt(
          summary['averageDurationSeconds'] ?? summary['avgDurationSeconds'],
        ) ??
        (connected > 0 ? (totalDuration ~/ connected) : 0);

    return CallingPerformanceMetrics(
      totalCalls: total,
      incomingCalls: _parseInt(summary['incomingCalls']) ?? 0,
      outgoingCalls: _parseInt(summary['outgoingCalls']) ?? 0,
      connectedCalls: connected,
      missedCalls: missed,
      totalDurationSeconds: totalDuration,
      averageDurationSeconds: avgDuration,
      autoDialerCalls: _parseInt(summary['autoDialerCalls']) ?? 0,
      leadsUpdated:
          _parseInt(summary['leadsUpdated'] ?? summary['updatedLeads']) ?? 0,
      employees: employees,
    );
  }
}

int? _parseInt(Object? raw) {
  if (raw is num) return raw.toInt();
  if (raw == null) return null;
  return int.tryParse(raw.toString());
}
