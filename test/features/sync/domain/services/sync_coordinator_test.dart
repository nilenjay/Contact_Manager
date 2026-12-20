import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:contact_manager/features/sync/domain/services/connectivity_monitor.dart';
import 'package:contact_manager/features/sync/domain/services/sync_coordinator.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_handler.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_queue.dart';
import 'package:contact_manager/features/sync/domain/services/sync_worker.dart';

class MockConnectivityMonitor extends Mock implements ConnectivityMonitor {}

class MockSyncWorker extends Mock implements SyncWorker {}

class MockSyncRetryQueue extends Mock implements SyncRetryQueue {}

class FakeTimer implements Timer {
  FakeTimer(this.duration, this.callback);

  final Duration duration;
  final void Function() callback;
  bool _active = true;
  int _tick = 0;

  @override
  void cancel() {
    _active = false;
  }

  @override
  bool get isActive => _active;

  @override
  int get tick => _tick;

  void fire() {
    if (!_active) return;
    _active = false;
    _tick++;
    callback();
  }
}

void main() {
  late MockConnectivityMonitor monitor;
  late MockSyncWorker worker;
  late MockSyncRetryQueue retryQueue;
  late StreamController<bool> connectivityEvents;
  late DateTime now;
  late List<FakeTimer> timers;

  setUp(() {
    monitor = MockConnectivityMonitor();
    worker = MockSyncWorker();
    retryQueue = MockSyncRetryQueue();
    connectivityEvents = StreamController<bool>();
    now = DateTime(2026, 2, 1, 12);
    timers = [];
    when(
      () => monitor.onConnectivityChanged,
    ).thenAnswer((_) => connectivityEvents.stream);
    when(() => worker.processQueue()).thenAnswer((_) async {});
    when(() => worker.dispose()).thenAnswer((_) async {});
    when(() => retryQueue.getNextRetryAt(now)).thenAnswer((_) async => null);
  });

  tearDown(() async {
    await connectivityEvents.close();
  });

  SyncCoordinator buildCoordinator() {
    return SyncCoordinator(monitor, worker);
  }

  Timer captureTimer(Duration duration, void Function() callback) {
    final timer = FakeTimer(duration, callback);
    timers.add(timer);
    return timer;
  }

  SyncCoordinator buildRetryCoordinator({DateTime Function()? clock}) {
    return SyncCoordinator(
      monitor,
      worker,
      retryQueue: retryQueue,
      now: clock ?? () => now,
      createTimer: captureTimer,
    );
  }

  test('startup triggers sync when initially connected', () async {
    when(monitor.checkConnectivity).thenAnswer((_) async => true);
    final coordinator = buildCoordinator();

    await coordinator.start();
    await pumpEventQueue();

    verify(monitor.checkConnectivity).called(1);
    verify(worker.processQueue).called(1);
    await coordinator.dispose();
  });

  test('startup does not trigger sync when initially disconnected', () async {
    when(monitor.checkConnectivity).thenAnswer((_) async => false);
    final coordinator = buildCoordinator();

    await coordinator.start();
    await pumpEventQueue();

    verify(monitor.checkConnectivity).called(1);
    verifyNever(worker.processQueue);
    await coordinator.dispose();
  });

  test('connectivity restoration triggers sync', () async {
    when(monitor.checkConnectivity).thenAnswer((_) async => false);
    final coordinator = buildCoordinator();
    await coordinator.start();
    await pumpEventQueue();
    verifyNever(worker.processQueue);

    connectivityEvents.add(false);
    await pumpEventQueue();
    verifyNever(worker.processQueue);

    connectivityEvents.add(true);
    await pumpEventQueue();
    verify(worker.processQueue).called(1);

    await coordinator.dispose();
  });

  test('repeated connectivity events do not run concurrent workers', () async {
    when(monitor.checkConnectivity).thenAnswer((_) async => false);
    final request = Completer<void>();
    when(() => worker.processQueue()).thenAnswer((_) => request.future);
    final coordinator = buildCoordinator();
    await coordinator.start();

    connectivityEvents.add(true);
    connectivityEvents.add(true);
    connectivityEvents.add(true);
    await pumpEventQueue();

    verify(worker.processQueue).called(1);

    request.complete();
    await pumpEventQueue();
    await coordinator.dispose();
    verifyNever(worker.processQueue);
  });

  test('startup sync and connectivity event share the active pass', () async {
    final request = Completer<void>();
    when(monitor.checkConnectivity).thenAnswer((_) async => true);
    when(() => worker.processQueue()).thenAnswer((_) => request.future);
    final coordinator = buildCoordinator();

    final starting = coordinator.start();
    connectivityEvents.add(true);
    await starting;
    await pumpEventQueue();

    verify(worker.processQueue).called(1);

    request.complete();
    await pumpEventQueue();
    await coordinator.dispose();
  });

  test('disposal cancels the connectivity subscription', () async {
    when(monitor.checkConnectivity).thenAnswer((_) async => false);
    final coordinator = buildCoordinator();
    await coordinator.start();
    expect(connectivityEvents.hasListener, isTrue);

    await coordinator.dispose();

    expect(connectivityEvents.hasListener, isFalse);
    verify(worker.dispose).called(1);
    connectivityEvents.add(true);
    await pumpEventQueue();
    verifyNever(worker.processQueue);
  });

  test(
    'disposal waits for an active sync pass before disposing the worker',
    () async {
      final request = Completer<void>();
      when(monitor.checkConnectivity).thenAnswer((_) async => false);
      when(() => worker.processQueue()).thenAnswer((_) => request.future);
      final coordinator = buildCoordinator();
      await coordinator.start();

      connectivityEvents.add(true);
      await pumpEventQueue();
      verify(worker.processQueue).called(1);

      var disposed = false;
      final disposing = coordinator.dispose().then((_) => disposed = true);
      await pumpEventQueue();
      expect(disposed, isFalse);
      verifyNever(worker.dispose);

      request.complete();
      await disposing;
      expect(disposed, isTrue);
      verify(worker.dispose).called(1);
    },
  );

  test('startup connectivity lookup failures do not throw', () async {
    when(monitor.checkConnectivity).thenThrow(StateError('platform failure'));
    final coordinator = buildCoordinator();

    await coordinator.start();
    await pumpEventQueue();

    verifyNever(worker.processQueue);
    await coordinator.dispose();
  });

  test('startup schedules the persisted future retry', () async {
    when(monitor.checkConnectivity).thenAnswer((_) async => true);
    when(
      () => retryQueue.getNextRetryAt(now),
    ).thenAnswer((_) async => now.add(const Duration(seconds: 30)));
    final coordinator = buildRetryCoordinator();

    await coordinator.start();
    await pumpEventQueue();

    verify(worker.processQueue).called(1);
    expect(timers, hasLength(1));
    expect(timers.single.duration, const Duration(seconds: 30));
    expect(timers.single.isActive, isTrue);
    await coordinator.dispose();
    expect(timers.single.isActive, isFalse);
  });

  test('schedules due and overdue retries with a zero delay', () async {
    when(monitor.checkConnectivity).thenAnswer((_) async => true);
    when(
      () => retryQueue.getNextRetryAt(now),
    ).thenAnswer((_) async => now.subtract(const Duration(minutes: 1)));
    final coordinator = buildRetryCoordinator();

    await coordinator.start();
    await pumpEventQueue();

    expect(timers, hasLength(1));
    expect(timers.single.duration, Duration.zero);
    await coordinator.dispose();
  });

  test(
    'timer runs a retry pass and schedules the next earliest retry',
    () async {
      when(monitor.checkConnectivity).thenAnswer((_) async => true);
      var lookups = 0;
      when(() => retryQueue.getNextRetryAt(now)).thenAnswer((_) async {
        lookups++;
        return lookups == 1
            ? now.add(const Duration(seconds: 30))
            : now.add(const Duration(minutes: 2));
      });
      final coordinator = buildRetryCoordinator();
      await coordinator.start();
      await pumpEventQueue();
      final firstTimer = timers.single;
      verify(worker.processQueue).called(1);

      firstTimer.fire();
      await pumpEventQueue();

      expect(firstTimer.isActive, isFalse);
      verify(worker.processQueue).called(1);
      expect(timers, hasLength(2));
      expect(timers.last.duration, const Duration(minutes: 2));
      expect(timers.last.isActive, isTrue);
      await coordinator.dispose();
    },
  );

  test(
    'reconnect before the deadline does not execute the retry early',
    () async {
      when(monitor.checkConnectivity).thenAnswer((_) async => true);
      when(
        () => retryQueue.getNextRetryAt(now),
      ).thenAnswer((_) async => now.add(const Duration(seconds: 30)));
      final coordinator = buildRetryCoordinator();
      await coordinator.start();
      await pumpEventQueue();
      final firstTimer = timers.single;

      connectivityEvents.add(false);
      await pumpEventQueue();
      expect(firstTimer.isActive, isFalse);

      connectivityEvents.add(true);
      await pumpEventQueue();

      verify(worker.processQueue).called(2);
      verifyNever(
        () => retryQueue.makeFailedOperationsDueForContact(
          'contact-1',
          updatedAt: now,
        ),
      );
      expect(timers, hasLength(2));
      expect(timers.last.duration, const Duration(seconds: 30));
      await coordinator.dispose();
    },
  );

  test('does not poll or schedule retries while offline', () async {
    when(monitor.checkConnectivity).thenAnswer((_) async => false);
    final coordinator = buildRetryCoordinator();

    await coordinator.start();
    await pumpEventQueue();
    connectivityEvents.add(false);
    await pumpEventQueue();

    verifyNever(() => retryQueue.getNextRetryAt(now));
    verifyNever(worker.processQueue);
    expect(timers, isEmpty);
    await coordinator.dispose();
  });

  test('disconnect cancels the scheduled retry timer', () async {
    when(monitor.checkConnectivity).thenAnswer((_) async => true);
    when(
      () => retryQueue.getNextRetryAt(now),
    ).thenAnswer((_) async => now.add(const Duration(seconds: 30)));
    final coordinator = buildRetryCoordinator();
    await coordinator.start();
    await pumpEventQueue();
    final timer = timers.single;
    expect(timer.isActive, isTrue);

    connectivityEvents.add(false);
    await pumpEventQueue();
    timer.fire();
    await pumpEventQueue();

    expect(timer.isActive, isFalse);
    verify(worker.processQueue).called(1);
    await coordinator.dispose();
  });

  test(
    'a timer firing during an active pass does not start another pass',
    () async {
      when(monitor.checkConnectivity).thenAnswer((_) async => true);
      when(
        () => retryQueue.getNextRetryAt(now),
      ).thenAnswer((_) async => now.add(const Duration(seconds: 30)));
      final coordinator = buildRetryCoordinator();
      await coordinator.start();
      await pumpEventQueue();
      final timer = timers.single;

      final request = Completer<void>();
      when(() => worker.processQueue()).thenAnswer((_) => request.future);
      timer.fire();
      await pumpEventQueue();
      verify(worker.processQueue).called(2);

      connectivityEvents.add(true);
      await pumpEventQueue();
      expect(timers, hasLength(1));

      request.complete();
      await pumpEventQueue();
      verifyNever(worker.processQueue);
      expect(timers, hasLength(2));
      await coordinator.dispose();
    },
  );

  test('disposal cancels the retry timer and prevents retries', () async {
    when(monitor.checkConnectivity).thenAnswer((_) async => true);
    when(
      () => retryQueue.getNextRetryAt(now),
    ).thenAnswer((_) async => now.add(const Duration(seconds: 30)));
    final coordinator = buildRetryCoordinator();
    await coordinator.start();
    await pumpEventQueue();
    final timer = timers.single;

    await coordinator.dispose();
    timer.fire();
    await pumpEventQueue();

    expect(timer.isActive, isFalse);
    verify(worker.processQueue).called(1);
    verify(worker.dispose).called(1);
  });

  test(
    'manual retry reports offline without changing queue metadata',
    () async {
      when(monitor.checkConnectivity).thenAnswer((_) async => false);
      final coordinator = buildRetryCoordinator();
      await coordinator.start();
      await pumpEventQueue();

      final outcome = await coordinator.retryContact('contact-1');

      expect(outcome, SyncRetryOutcome.offline);
      verifyNever(
        () => retryQueue.makeFailedOperationsDueForContact(
          'contact-1',
          updatedAt: now,
        ),
      );
      verifyNever(worker.processQueue);
      await coordinator.dispose();
    },
  );

  test(
    'manual retry makes failed operations due and triggers a pass',
    () async {
      when(monitor.checkConnectivity).thenAnswer((_) async => true);
      when(
        () => retryQueue.makeFailedOperationsDueForContact(
          'contact-1',
          updatedAt: now,
        ),
      ).thenAnswer((_) async => true);
      final coordinator = buildRetryCoordinator();
      await coordinator.start();
      await pumpEventQueue();
      verify(worker.processQueue).called(1);

      final outcome = await coordinator.retryContact('  contact-1  ');

      expect(outcome, SyncRetryOutcome.retried);
      verify(
        () => retryQueue.makeFailedOperationsDueForContact(
          'contact-1',
          updatedAt: now,
        ),
      ).called(1);
      verify(worker.processQueue).called(1);
      await coordinator.dispose();
    },
  );

  test(
    'manual retry reports nothing to retry when no failed rows exist',
    () async {
      when(monitor.checkConnectivity).thenAnswer((_) async => true);
      when(
        () => retryQueue.makeFailedOperationsDueForContact(
          'contact-1',
          updatedAt: now,
        ),
      ).thenAnswer((_) async => false);
      final coordinator = buildRetryCoordinator();
      await coordinator.start();
      await pumpEventQueue();

      final outcome = await coordinator.retryContact('contact-1');

      expect(outcome, SyncRetryOutcome.nothingToRetry);
      verify(worker.processQueue).called(1);
      await coordinator.dispose();
    },
  );

  test(
    'manual retry waits for an active pass before starting a new one',
    () async {
      when(monitor.checkConnectivity).thenAnswer((_) async => true);
      final initialRequest = Completer<void>();
      when(
        () => worker.processQueue(),
      ).thenAnswer((_) => initialRequest.future);
      when(
        () => retryQueue.makeFailedOperationsDueForContact(
          'contact-1',
          updatedAt: now,
        ),
      ).thenAnswer((_) async => true);
      final coordinator = buildRetryCoordinator();
      await coordinator.start();
      await pumpEventQueue();
      verify(worker.processQueue).called(1);

      final retrying = coordinator.retryContact('contact-1');
      await pumpEventQueue();

      verify(
        () => retryQueue.makeFailedOperationsDueForContact(
          'contact-1',
          updatedAt: now,
        ),
      ).called(1);
      verifyNever(worker.processQueue);

      initialRequest.complete();
      expect(await retrying, SyncRetryOutcome.retried);
      verify(worker.processQueue).called(1);
      await coordinator.dispose();
    },
  );

  test('manual retry maps queue and connectivity errors safely', () async {
    when(monitor.checkConnectivity).thenAnswer((_) async => true);
    when(
      () => retryQueue.makeFailedOperationsDueForContact(
        'contact-1',
        updatedAt: now,
      ),
    ).thenThrow(StateError('queue failure'));
    final coordinator = buildRetryCoordinator();
    await coordinator.start();
    await pumpEventQueue();

    expect(
      await coordinator.retryContact('contact-1'),
      SyncRetryOutcome.unavailable,
    );
    await coordinator.dispose();

    final offlineCoordinator = buildRetryCoordinator();
    when(monitor.checkConnectivity).thenThrow(StateError('platform failure'));
    expect(
      await offlineCoordinator.retryContact('contact-1'),
      SyncRetryOutcome.offline,
    );
    await offlineCoordinator.dispose();
  });

  test('manual retry is unavailable after disposal', () async {
    when(monitor.checkConnectivity).thenAnswer((_) async => false);
    final coordinator = buildRetryCoordinator();
    await coordinator.start();
    await coordinator.dispose();

    expect(
      await coordinator.retryContact('contact-1'),
      SyncRetryOutcome.unavailable,
    );
    verifyNever(
      () => retryQueue.makeFailedOperationsDueForContact(
        'contact-1',
        updatedAt: now,
      ),
    );
  });

  group('notifyQueueChanged', () {
    test('triggers sync when online after startup', () async {
      when(monitor.checkConnectivity).thenAnswer((_) async => true);
      final coordinator = buildRetryCoordinator();
      await coordinator.start();
      await pumpEventQueue();
      verify(worker.processQueue).called(1);

      coordinator.notifyQueueChanged();
      await pumpEventQueue();

      verify(worker.processQueue).called(1);
      await coordinator.dispose();
    });

    test('does not trigger sync when offline', () async {
      when(monitor.checkConnectivity).thenAnswer((_) async => false);
      final coordinator = buildRetryCoordinator();
      await coordinator.start();
      await pumpEventQueue();

      coordinator.notifyQueueChanged();
      await pumpEventQueue();

      verifyNever(worker.processQueue);
      await coordinator.dispose();
    });

    test(
      'schedules one follow-up pass without overlap when notified during an active pass',
      () async {
        when(monitor.checkConnectivity).thenAnswer((_) async => true);
        var passCount = 0;
        final firstPass = Completer<void>();
        when(() => worker.processQueue()).thenAnswer((_) {
          passCount++;
          if (passCount == 1) return firstPass.future;
          return Future<void>.value();
        });
        final coordinator = buildRetryCoordinator();
        await coordinator.start();
        await pumpEventQueue();
        expect(passCount, 1);

        coordinator.notifyQueueChanged();
        coordinator.notifyQueueChanged();
        coordinator.notifyQueueChanged();
        await pumpEventQueue();
        expect(passCount, 1);

        firstPass.complete();
        await pumpEventQueue();

        expect(passCount, 2);
        await coordinator.dispose();
      },
    );

    test(
      'does not start a follow-up pass if disconnected before active pass ends',
      () async {
        when(monitor.checkConnectivity).thenAnswer((_) async => true);
        final firstPass = Completer<void>();
        when(() => worker.processQueue()).thenAnswer((_) => firstPass.future);
        final coordinator = buildRetryCoordinator();
        await coordinator.start();
        await pumpEventQueue();
        verify(worker.processQueue).called(1);

        coordinator.notifyQueueChanged();
        connectivityEvents.add(false);
        await pumpEventQueue();

        firstPass.complete();
        await pumpEventQueue();

        verifyNever(worker.processQueue);
        await coordinator.dispose();
      },
    );
  });
}
