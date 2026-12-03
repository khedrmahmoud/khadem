import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../exceptions/s3_exception.dart';

/// Strategy determining when and how transient S3 failures are retried.
class RetryPolicy {
  /// Base delay before the first retry.
  final Duration baseDelay;

  /// Maximum delay cap between retries.
  final Duration maxDelay;

  /// HTTP status codes considered transient and eligible for retry.
  final Set<int> retryableStatusCodes;

  const RetryPolicy({
    this.baseDelay = const Duration(milliseconds: 200),
    this.maxDelay = const Duration(seconds: 15),
    this.retryableStatusCodes = const {429, 500, 502, 503, 504},
  });

  /// Evaluates whether an HTTP [statusCode] is eligible for retry.
  bool shouldRetryStatusCode(int statusCode) {
    return retryableStatusCodes.contains(statusCode);
  }

  /// Evaluates whether a thrown [error] is eligible for retry.
  bool shouldRetryError(Object error) {
    if (error is SocketException ||
        error is HttpException ||
        error is http.ClientException ||
        error is TimeoutException ||
        error is S3ConnectionException ||
        error is S3TimeoutException) {
      return true;
    }
    return false;
  }

  /// Calculates backoff duration with full jitter for [attempt] (0-indexed).
  Duration calculateDelay(int attempt, [Random? randomGenerator]) {
    final rand = randomGenerator ?? Random();
    final exponential = baseDelay.inMilliseconds * pow(2, attempt);
    final capped = min(maxDelay.inMilliseconds, exponential.toInt());
    // Full jitter: uniformly distributed in [0, capped]
    final jittered = rand.nextInt(max(1, capped));
    return Duration(milliseconds: jittered);
  }
}
