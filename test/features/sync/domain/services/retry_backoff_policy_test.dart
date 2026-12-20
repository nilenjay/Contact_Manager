import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/features/sync/domain/services/retry_backoff_policy.dart';

void main() {
  test('uses the base delay for the first attempt', () {
    const policy = RetryBackoffPolicy();

    expect(policy.delayForAttempt(1), const Duration(seconds: 30));
    expect(policy.delayForAttempt(0), const Duration(seconds: 30));
  });

  test('grows exponentially with each consecutive failure', () {
    const policy = RetryBackoffPolicy();

    expect(policy.delayForAttempt(1), const Duration(seconds: 30));
    expect(policy.delayForAttempt(2), const Duration(minutes: 1));
    expect(policy.delayForAttempt(3), const Duration(minutes: 2));
    expect(policy.delayForAttempt(4), const Duration(minutes: 4));
    expect(policy.delayForAttempt(5), const Duration(minutes: 8));
    expect(policy.delayForAttempt(6), const Duration(minutes: 16));
  });

  test('caps the delay at the configured maximum', () {
    const policy = RetryBackoffPolicy();

    expect(policy.delayForAttempt(7), const Duration(minutes: 30));
    expect(policy.delayForAttempt(100), const Duration(minutes: 30));
  });

  test('supports custom delays and multiplier', () {
    const policy = RetryBackoffPolicy(
      baseDelay: Duration(seconds: 5),
      multiplier: 3,
      maxDelay: Duration(seconds: 100),
    );

    expect(policy.delayForAttempt(1), const Duration(seconds: 5));
    expect(policy.delayForAttempt(2), const Duration(seconds: 15));
    expect(policy.delayForAttempt(3), const Duration(seconds: 45));
    expect(policy.delayForAttempt(4), const Duration(seconds: 100));
  });

  test('clamps a base delay larger than the maximum', () {
    const policy = RetryBackoffPolicy(
      baseDelay: Duration(minutes: 5),
      maxDelay: Duration(minutes: 1),
    );

    expect(policy.delayForAttempt(1), const Duration(minutes: 1));
    expect(policy.delayForAttempt(4), const Duration(minutes: 1));
  });

  test('handles zero delays without looping', () {
    const policy = RetryBackoffPolicy(
      baseDelay: Duration.zero,
      maxDelay: Duration(minutes: 1),
    );

    expect(policy.delayForAttempt(1000000), Duration.zero);
  });
}
