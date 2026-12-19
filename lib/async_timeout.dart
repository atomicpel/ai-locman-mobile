import 'dart:async';
import 'dart:math' as math;

/// Терминальная контекстная ошибка операции.
class AsyncOperationError implements Exception {
  final String message;
  final String operation;
  final int attempt;
  final int retries;
  final String traceId;
  const AsyncOperationError(
    this.message, {
    required this.operation,
    required this.attempt,
    required this.retries,
    required this.traceId,
  });

  @override
  String toString() => message;
}

/// Терминальная ошибка таймаута операции (после исчерпания попыток).
class AsyncTimeoutError implements Exception {
  final String message;
  final String operation;
  final int attempt;
  final int retries;
  final String traceId;
  const AsyncTimeoutError(
    this.message, {
    required this.operation,
    required this.attempt,
    required this.retries,
    required this.traceId,
  });

  @override
  String toString() => message;
}

/// Проверяет, можно ли повторить ошибку (только свежие таймауты).
bool isRetryable(Object exc) => exc is TimeoutException;

/// Обёртка с таймаутом, контекстом и повторными попытками.
Future<T> callWithTimeout<T>(
  Future<T> Function() operation, {
  Duration timeout = const Duration(seconds: 20),
  Map<String, dynamic>? context,
  int retries = 3,
  Duration baseDelay = const Duration(milliseconds: 500),
  Duration maxDelay = const Duration(seconds: 30),
}) async {
  final op = (context?['operation'] as String?) ?? 'unknown';
  final traceId = (context?['trace_id'] as String?) ?? 'unknown';
  for (int attempt = 1; attempt <= retries; attempt++) {
    try {
      final fut = operation();
      final result = await fut.timeout(timeout);
      return result;
    } on TimeoutException {
      if (attempt < retries) {
        var delay = baseDelay * math.pow(2, attempt - 1).toInt();
        if (delay > maxDelay) {
          delay = maxDelay;
        }
        await Future<void>.delayed(delay);
        continue;
      }
      throw AsyncTimeoutError(
        '$op не завершился за $timeout (попытка $attempt/$retries, trace_id=$traceId)',
        operation: op,
        attempt: attempt,
        retries: retries,
        traceId: traceId,
      );
    } on Object catch (exc) {
      throw AsyncOperationError(
        '$op не подлежит повтору (попытка $attempt/$retries, trace_id=$traceId): $exc',
        operation: op,
        attempt: attempt,
        retries: retries,
        traceId: traceId,
      );
    }
  }
  // unreachable when retries >= 1; guards against a non-nullable return
  // type being able to fall through.
  throw StateError('retries must be >= 1');
}
