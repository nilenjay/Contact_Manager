import 'dart:math' as math;

class RetryBackoffPolicy {
  const RetryBackoffPolicy({
    this.baseDelay = const Duration(seconds: 30),
    this.multiplier = 2,
    this.maxDelay = const Duration(minutes: 30),
  }) : assert(multiplier > 1);

  final Duration baseDelay;
  final int multiplier;
  final Duration maxDelay;

  Duration delayForAttempt(int attempts) {
    final maxMicros = math.max(0, maxDelay.inMicroseconds);
    final baseMicros = math.min(
      math.max(0, baseDelay.inMicroseconds),
      maxMicros,
    );
    if (attempts <= 1 || baseMicros == 0 || maxMicros == 0) {
      return Duration(microseconds: baseMicros);
    }

    var delayMicros = baseMicros;
    for (var attempt = 1; attempt < attempts; attempt++) {
      if (delayMicros >= maxMicros) break;
      if (delayMicros > maxMicros ~/ multiplier) {
        delayMicros = maxMicros;
        break;
      }
      delayMicros *= multiplier;
    }

    return Duration(microseconds: math.min(delayMicros, maxMicros));
  }
}
