import 'dart:async';

import 'package:contact_manager/features/sync/domain/services/connectivity_monitor.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_handler.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_queue.dart';
import 'package:contact_manager/features/sync/domain/services/sync_worker.dart';

class SyncCoordinator implements SyncRetryHandler {
  SyncCoordinator(
    this._connectivityMonitor,
    this._syncWorker, {
    this.retryQueue,
    DateTime Function()? now,
    Timer Function(Duration duration, void Function() callback)? createTimer,
  }) : _now = now ?? DateTime.now,
       _createTimer = createTimer ?? Timer.new;

  final ConnectivityMonitor _connectivityMonitor;
  final SyncWorker _syncWorker;
  final SyncRetryQueue? retryQueue;
  final DateTime Function() _now;
  final Timer Function(Duration duration, void Function() callback)
  _createTimer;

  StreamSubscription<bool>? _subscription;
  Timer? _retryTimer;
  Future<void>? _activeSync;
  int _scheduleGeneration = 0;
  bool _resyncRequested = false;
  bool _isConnected = false;
  bool _started = false;
  bool _disposed = false;

  void notifyQueueChanged() {
    if (_disposed || !_started || !_isConnected) return;
    if (_activeSync != null) {
      _resyncRequested = true;
      return;
    }
    _triggerSync();
  }

  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;

    _subscription = _connectivityMonitor.onConnectivityChanged.listen(
      _handleConnectivityChange,
      onError: (Object _, StackTrace _) {},
    );

    final bool isConnected;
    try {
      isConnected = await _connectivityMonitor.checkConnectivity();
    } catch (_) {
      return;
    }

    if (_disposed) return;
    _isConnected = isConnected;
    if (isConnected) {
      _triggerSync();
    }
  }

  void _handleConnectivityChange(bool isConnected) {
    if (_disposed) return;
    if (!isConnected) {
      _isConnected = false;
      _cancelRetryTimer();
      return;
    }

    _isConnected = true;
    _triggerSync();
  }

  Future<void>? _triggerSync() {
    if (_disposed) return null;
    final activeSync = _activeSync;
    if (activeSync != null) return activeSync;

    _cancelRetryTimer();

    late final Future<void> tracked;
    tracked = _runSyncLoop().whenComplete(() {
      if (identical(_activeSync, tracked)) {
        _activeSync = null;
      }
    });
    _activeSync = tracked;
    unawaited(tracked.then<void>((_) {}, onError: (Object _, StackTrace _) {}));
    return tracked;
  }

  Future<void> _runSyncLoop() async {
    try {
      do {
        _resyncRequested = false;
        await _syncWorker.processQueue();
      } while (!_disposed && _isConnected && _resyncRequested);
    } finally {
      _resyncRequested = false;
      await _refreshRetrySchedule();
    }
  }

  Future<void> _refreshRetrySchedule() async {
    _cancelRetryTimer();
    final retryQueue = this.retryQueue;
    if (_disposed || !_isConnected || retryQueue == null) return;

    final generation = _scheduleGeneration;
    final currentTime = _now();
    final DateTime? nextRetryAt;
    try {
      nextRetryAt = await retryQueue.getNextRetryAt(currentTime);
    } catch (_) {
      return;
    }

    if (_disposed ||
        !_isConnected ||
        generation != _scheduleGeneration ||
        nextRetryAt == null) {
      return;
    }

    final delay = nextRetryAt.isAfter(currentTime)
        ? nextRetryAt.difference(currentTime)
        : Duration.zero;
    _retryTimer = _createTimer(delay, () {
      if (_disposed || !_isConnected || generation != _scheduleGeneration) {
        return;
      }
      _retryTimer = null;
      _triggerSync();
    });
  }

  void _cancelRetryTimer() {
    _scheduleGeneration++;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  @override
  Future<SyncRetryOutcome> retryContact(String contactId) async {
    if (_disposed) return SyncRetryOutcome.unavailable;
    final retryQueue = this.retryQueue;
    if (retryQueue == null) return SyncRetryOutcome.unavailable;

    final normalizedId = contactId.trim();
    if (normalizedId.isEmpty) return SyncRetryOutcome.nothingToRetry;

    final bool isConnected;
    try {
      isConnected = await _connectivityMonitor.checkConnectivity();
    } catch (_) {
      return SyncRetryOutcome.offline;
    }
    if (_disposed) return SyncRetryOutcome.unavailable;
    if (!isConnected) {
      _isConnected = false;
      _cancelRetryTimer();
      return SyncRetryOutcome.offline;
    }
    _isConnected = true;

    final bool madeDue;
    try {
      madeDue = await retryQueue.makeFailedOperationsDueForContact(
        normalizedId,
        updatedAt: _now(),
      );
    } catch (_) {
      return SyncRetryOutcome.unavailable;
    }
    if (_disposed) return SyncRetryOutcome.unavailable;
    if (!madeDue) {
      await _refreshRetrySchedule();
      return SyncRetryOutcome.nothingToRetry;
    }

    final activeSync = _activeSync;
    if (activeSync != null) {
      try {
        await activeSync;
      } catch (_) {}
    }
    if (_disposed) return SyncRetryOutcome.unavailable;

    final pass = _triggerSync();
    if (pass != null) {
      try {
        await pass;
      } catch (_) {}
    }
    if (_disposed) return SyncRetryOutcome.unavailable;
    return SyncRetryOutcome.retried;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _cancelRetryTimer();

    await _subscription?.cancel();
    _subscription = null;

    final activeSync = _activeSync;
    if (activeSync != null) {
      try {
        await activeSync;
      } catch (_) {}
    }

    await _syncWorker.dispose();
  }
}
