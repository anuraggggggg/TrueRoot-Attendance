import 'dart:convert';

import 'package:flutter/foundation.dart';

class ApiDebugger {
  const ApiDebugger._();

  static const int _maxLogLineLength = 800;
  static const JsonEncoder _prettyJson = JsonEncoder.withIndent('  ');

  static void log(String message) {
    if (kDebugMode) {
      debugPrint(message);
    }
  }

  static Map<String, String> sanitizeHeaders(Map<String, String> headers) {
    final sanitized = Map<String, String>.from(headers);
    for (final key in sanitized.keys.toList()) {
      final lower = key.toLowerCase();
      if (lower == 'authorization' || lower == 'cookie') {
        sanitized[key] = '***';
      }
    }
    return sanitized;
  }

  static void logRequest({
    required String method,
    required Uri uri,
    required bool requiresAuth,
    required Map<String, String> headers,
    Object? body,
  }) {
    if (!kDebugMode) return;
    debugPrint(
      '➡️ $method $uri (auth=$requiresAuth) headers=${sanitizeHeaders(headers)}',
    );
  }

  static void logUploadRequest({
    required Uri uri,
    required String filePath,
    Map<String, String>? headers,
    Map<String, Object?>? fields,
  }) {
    if (!kDebugMode) return;
    debugPrint('➡️ UPLOAD $uri file=$filePath fields=$fields');
  }

  static void logResponse({
    required String method,
    required Uri uri,
    required int statusCode,
    required Duration duration,
    String? responseBody,
    bool isRetry = false,
  }) {
    if (!kDebugMode) return;
    final retryTag = isRetry ? ' [retry]' : '';
    debugPrint(
      '⬅️ $method $uri -> $statusCode (${duration.inMilliseconds}ms)$retryTag',
    );
    if (responseBody != null && responseBody.isNotEmpty) {
      _logFormattedBody('response', responseBody);
    }
  }

  static void _logFormattedBody(String label, String body) {
    var formatted = body;
    try {
      final decoded = jsonDecode(body);
      formatted = _prettyJson.convert(decoded);
    } catch (_) {
      // Fall back to raw body when it is not valid JSON.
    }

    debugPrint('   $label:');
    for (final line in formatted.split('\n')) {
      if (line.length <= _maxLogLineLength) {
        debugPrint('   $line');
      } else {
        for (var i = 0; i < line.length; i += _maxLogLineLength) {
          final end = (i + _maxLogLineLength < line.length)
              ? i + _maxLogLineLength
              : line.length;
          debugPrint('   ${line.substring(i, end)}');
        }
      }
    }
  }

  static void logTimeout({
    required String method,
    required Uri uri,
    required Duration duration,
    required Object error,
  }) {
    if (!kDebugMode) return;
    debugPrint(
      '⏱️ TIMEOUT $method $uri (${duration.inMilliseconds}ms): $error',
    );
  }

  static void logSocketError({
    required String method,
    required Uri uri,
    required Duration duration,
    required Object error,
  }) {
    if (!kDebugMode) return;
    debugPrint(
      '🌐 SOCKET ERROR $method $uri (${duration.inMilliseconds}ms): $error',
    );
  }

  static void logApiError({
    required String method,
    required Uri uri,
    required Duration duration,
    int? statusCode,
    required String message,
    Object? errorBody,
  }) {
    if (!kDebugMode) return;
    debugPrint(
      '❌ API ERROR $method $uri status=${statusCode ?? '-'} '
      '(${duration.inMilliseconds}ms): $message body=$errorBody',
    );
  }

  static void logValidationError({
    required String method,
    required Uri uri,
    required String message,
    List<String> validationErrors = const <String>[],
    Object? errorBody,
  }) {
    if (!kDebugMode) return;
    debugPrint(
      '⚠️ VALIDATION ERROR (400) $method $uri: $message '
      'fields=$validationErrors body=$errorBody',
    );
  }

  static void logUnexpectedError({
    required String method,
    required Uri uri,
    required Duration duration,
    required Object error,
  }) {
    if (!kDebugMode) return;
    debugPrint(
      '💥 UNEXPECTED ERROR $method $uri (${duration.inMilliseconds}ms): $error',
    );
  }
}
