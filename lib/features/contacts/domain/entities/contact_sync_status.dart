import 'package:flutter/foundation.dart';

import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';

enum ContactSyncState { synced, pending, failed }

@immutable
class ContactSyncStatus {
  const ContactSyncStatus({
    required this.state,
    this.operationType,
    this.attempts = 0,
    this.lastError,
    this.nextRetryAt,
  });

  const ContactSyncStatus.synced()
    : state = ContactSyncState.synced,
      operationType = null,
      attempts = 0,
      lastError = null,
      nextRetryAt = null;

  final ContactSyncState state;
  final SyncOperationType? operationType;
  final int attempts;
  final String? lastError;
  final DateTime? nextRetryAt;

  bool get isSynced => state == ContactSyncState.synced;
  bool get isPending => state == ContactSyncState.pending;
  bool get isFailed => state == ContactSyncState.failed;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ContactSyncStatus &&
            other.state == state &&
            other.operationType == operationType &&
            other.attempts == attempts &&
            other.lastError == lastError &&
            other.nextRetryAt == nextRetryAt;
  }

  @override
  int get hashCode =>
      Object.hash(state, operationType, attempts, lastError, nextRetryAt);
}
