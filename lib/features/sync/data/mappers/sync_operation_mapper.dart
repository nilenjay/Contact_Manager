import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';

class SyncOperationMappingException implements Exception {
  const SyncOperationMappingException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => 'SyncOperationMappingException: $message';
}

abstract final class SyncOperationMapper {
  static SyncOperation toDomain(SyncQueueRow row) {
    return SyncOperation(
      id: row.id,
      contactId: row.contactId,
      operationType: _parseOperationType(row.operationType),
      payload: _decodePayload(row.payload),
      status: _parseStatus(row.status),
      attempts: row.attempts,
      nextRetryAt: row.nextRetryAt,
      lastError: row.lastError,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
    );
  }

  static SyncQueueCompanion toCompanion(SyncOperation operation) {
    return SyncQueueCompanion(
      id: Value(operation.id),
      contactId: Value(operation.contactId),
      operationType: Value(operation.operationType.name),
      payload: Value(_encodePayload(operation.payload)),
      status: Value(operation.status.name),
      attempts: Value(operation.attempts),
      nextRetryAt: Value(operation.nextRetryAt),
      lastError: Value(operation.lastError),
      createdAt: Value(operation.createdAt),
      updatedAt: Value(operation.updatedAt),
    );
  }

  static String? encodePayload(Map<String, dynamic>? payload) {
    return _encodePayload(payload);
  }

  static SyncOperationType _parseOperationType(String raw) {
    for (final type in SyncOperationType.values) {
      if (type.name == raw) return type;
    }
    throw SyncOperationMappingException('Unknown sync operation type "$raw".');
  }

  static SyncOperationStatus _parseStatus(String raw) {
    for (final status in SyncOperationStatus.values) {
      if (status.name == raw) return status;
    }
    throw SyncOperationMappingException(
      'Unknown sync operation status "$raw".',
    );
  }

  static Map<String, dynamic>? _decodePayload(String? raw) {
    if (raw == null) return null;

    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (error) {
      throw SyncOperationMappingException(
        'Malformed sync payload JSON.',
        cause: error,
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw const SyncOperationMappingException(
        'Sync payload must decode to a JSON object.',
      );
    }

    return decoded;
  }

  static String? _encodePayload(Map<String, dynamic>? payload) {
    if (payload == null) return null;
    try {
      return jsonEncode(payload);
    } on JsonUnsupportedObjectError catch (error) {
      throw SyncOperationMappingException(
        'Sync payload could not be encoded as JSON.',
        cause: error,
      );
    }
  }
}
