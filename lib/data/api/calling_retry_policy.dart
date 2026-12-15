import 'dart:math' as math;

import 'package:trueroot_attendance/data/api/api_debugger.dart';
import 'package:trueroot_attendance/data/api/api_exception.dart';

typedef CallingRetryDelay = Future<void> Function(Duration delay);

/// Exponential backoff retry policy for network and 5xx calling API failures.
///
/// Explicitly never retries client validation errors (400), auth/permission
/// errors (401/403), missing-entity errors (404), or state conflicts (409).
class CallingRetryPolicy {
  const CallingRetryPolicy({
    this.maxRetries = 3,
    this.maxReadRetries = 2,
    this.initialDelay = const Duration(milliseconds: 250),
    this.maxDelay = const Duration(seconds: 8),
    this.backoffMultiplier = 2.0,
    this.delay,
  });

  final int maxRetries;
  final int maxReadRetries;
  final Duration initialDelay;
  final Duration maxDelay;
  final double backoffMultiplier;
  final CallingRetryDelay? delay;

  /// Returns `true` only for transient network, timeout, or HTTP 5xx errors.
  bool shouldRetry(ApiException error) {
    if (error.isBadRequest ||
        error.isUnauthorized ||
        error.isForbidden ||
        error.isNotFound ||
        error.isConflict) {
      return false;
    }
    return error.isRetryableNetworkOrServer;
  }

  /// Computes the exponential backoff delay for 1-based [retryAttempt]
  /// (`1 -> initialDelay`, `2 -> initialDelay * multiplier`, etc.).
  Duration delayForAttempt(int retryAttempt) {
    if (retryAttempt <= 0) return Duration.zero;
    final factor = math.pow(backoffMultiplier, retryAttempt - 1).toDouble();
    final rawMs = (initialDelay.inMilliseconds * factor).round();
    final clampedMs = math.min(maxDelay.inMilliseconds, math.max(0, rawMs));
    return Duration(milliseconds: clampedMs);
  }

  /// Executes [operation], retrying on transient network/5xx [ApiException]s
  /// with exponential backoff while preserving identical caller payloads and
  /// event identities (`externalId`, `revision`, `queueEntryId`).
  Future<T> execute<T>(
    Future<T> Function() operation, {
    int? maxRetriesOverride,
    void Function(int retryAttempt, Duration delay, ApiException error)?
    onRetry,
  }) async {
    final allowedRetries = maxRetriesOverride ?? maxRetries;
    var retryAttempt = 0;

    while (true) {
      try {
        return await operation();
      } on ApiException catch (error) {
        if (!shouldRetry(error) || retryAttempt >= allowedRetries) {
          rethrow;
        }
        retryAttempt++;
        final wait = delayForAttempt(retryAttempt);
        ApiDebugger.log(
          '🔁 Retrying calling API request (attempt $retryAttempt/$allowedRetries) '
          'after ${wait.inMilliseconds}ms due to status=${error.statusCode ?? error.type.name}',
        );
        onRetry?.call(retryAttempt, wait, error);
        if (wait > Duration.zero) {
          await (delay ?? Future<void>.delayed)(wait);
        }
      }
    }
  }
}
