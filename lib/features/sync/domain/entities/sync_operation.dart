import 'package:flutter/foundation.dart';

enum SyncOperationType { create, update, delete }

enum SyncOperationStatus { pending, failed }

@immutable
class SyncOperation {
  const SyncOperation({
    required this.id,
    required this.contactId,
    required this.operationType,
    required this.status,
    required this.attempts,
    required this.createdAt,
    required this.updatedAt,
    this.payload,
    this.nextRetryAt,
    this.lastError,
  });

  final String id;
  final String contactId;
  final SyncOperationType operationType;
  final Map<String, dynamic>? payload;
  final SyncOperationStatus status;
  final int attempts;
  final DateTime? nextRetryAt;
  final String? lastError;
  final DateTime createdAt;
  final DateTime updatedAt;
}
