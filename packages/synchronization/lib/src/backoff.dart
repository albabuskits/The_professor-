/// Exponential backoff with a cap and optional deterministic jitter.
class BackoffPolicy {
  const BackoffPolicy({
    this.base = const Duration(seconds: 2),
    this.max = const Duration(minutes: 15),
    this.multiplier = 2,
    this.jitterFraction = 0.0,
  });

  final Duration base;
  final Duration max;
  final double multiplier;
  final double jitterFraction;

  /// Delay before attempt number [attempts] (1-based; 1 = first retry).
  Duration delayFor(int attempts) {
    final n = attempts < 1 ? 1 : attempts;
    var millis = base.inMilliseconds * _pow(multiplier, n - 1);
    if (millis > max.inMilliseconds) millis = max.inMilliseconds.toDouble();
    if (jitterFraction > 0) {
      // Deterministic jitter derived from the attempt number so tests and
      // logs are reproducible while avoiding retry stampedes.
      final pseudo = ((n * 1103515245 + 12345) % 1000) / 1000.0;
      final factor = 1 - jitterFraction + (2 * jitterFraction * pseudo);
      millis = millis * factor;
    }
    if (millis < 0) millis = 0;
    if (millis > max.inMilliseconds) millis = max.inMilliseconds.toDouble();
    return Duration(milliseconds: millis.round());
  }

  static double _pow(double base, int exp) {
    var result = 1.0;
    for (var i = 0; i < exp; i++) {
      result *= base;
      if (result > 1e15) break;
    }
    return result;
  }
}
