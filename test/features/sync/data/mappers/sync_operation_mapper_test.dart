import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/features/sync/data/mappers/sync_operation_mapper.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';

SyncQueueRow buildRow({
  String id = 'op-1',
  String contactId = 'contact-1',
  String operationType = 'create',
  String? payload,
  String status = 'pending',
  int attempts = 0,
  DateTime? nextRetryAt,
  String? lastError,
  DateTime? createdAt,
  DateTime? updatedAt,
}) {
  final timestamp = DateTime(2026, 1, 1, 10);
  return SyncQueueRow(
    id: id,
    contactId: contactId,
    operationType: operationType,
    payload: payload,
    status: status,
    attempts: attempts,
    nextRetryAt: nextRetryAt,
    lastError: lastError,
    createdAt: createdAt ?? timestamp,
    updatedAt: updatedAt ?? timestamp,
  );
}

void main() {
  group('toDomain', () {
    test('converts a database row to a domain entity', () {
      final createdAt = DateTime(2026, 1, 1, 10);
      final updatedAt = DateTime(2026, 1, 1, 11);
      final nextRetryAt = DateTime(2026, 1, 1, 12);
      final row = buildRow(
        id: 'op-1',
        contactId: 'contact-1',
        operationType: 'update',
        payload: '{"firstName":"Ada","lastName":"Lovelace"}',
        status: 'failed',
        attempts: 2,
        nextRetryAt: nextRetryAt,
        lastError: 'timeout',
        createdAt: createdAt,
        updatedAt: updatedAt,
      );

      final operation = SyncOperationMapper.toDomain(row);

      expect(operation.id, 'op-1');
      expect(operation.contactId, 'contact-1');
      expect(operation.operationType, SyncOperationType.update);
      expect(operation.payload, {'firstName': 'Ada', 'lastName': 'Lovelace'});
      expect(operation.status, SyncOperationStatus.failed);
      expect(operation.attempts, 2);
      expect(operation.nextRetryAt, nextRetryAt);
      expect(operation.lastError, 'timeout');
      expect(operation.createdAt, createdAt);
      expect(operation.updatedAt, updatedAt);
    });

    test('converts every operation type and status', () {
      for (final type in SyncOperationType.values) {
        final operation = SyncOperationMapper.toDomain(
          buildRow(operationType: type.name),
        );
        expect(operation.operationType, type);
      }
      for (final status in SyncOperationStatus.values) {
        final operation = SyncOperationMapper.toDomain(
          buildRow(status: status.name),
        );
        expect(operation.status, status);
      }
    });

    test('allows a null payload', () {
      final operation = SyncOperationMapper.toDomain(buildRow(payload: null));
      expect(operation.payload, isNull);
    });

    test('throws a typed error for malformed JSON payload', () {
      expect(
        () => SyncOperationMapper.toDomain(buildRow(payload: '{not-json')),
        throwsA(isA<SyncOperationMappingException>()),
      );
    });

    test('throws a typed error when payload is not a JSON object', () {
      expect(
        () => SyncOperationMapper.toDomain(buildRow(payload: '[1,2,3]')),
        throwsA(isA<SyncOperationMappingException>()),
      );
    });

    test('throws a typed error for an unknown operation type', () {
      expect(
        () => SyncOperationMapper.toDomain(buildRow(operationType: 'upsert')),
        throwsA(isA<SyncOperationMappingException>()),
      );
    });

    test('throws a typed error for an unknown status', () {
      expect(
        () => SyncOperationMapper.toDomain(buildRow(status: 'completed')),
        throwsA(isA<SyncOperationMappingException>()),
      );
    });
  });

  group('toCompanion', () {
    test('converts a domain entity to a companion with encoded payload', () {
      final timestamp = DateTime(2026, 1, 1, 10);
      final operation = SyncOperation(
        id: 'op-1',
        contactId: 'contact-1',
        operationType: SyncOperationType.delete,
        payload: {'id': 'contact-1'},
        status: SyncOperationStatus.pending,
        attempts: 0,
        createdAt: timestamp,
        updatedAt: timestamp,
      );

      final companion = SyncOperationMapper.toCompanion(operation);

      expect(companion.id.value, 'op-1');
      expect(companion.contactId.value, 'contact-1');
      expect(companion.operationType.value, 'delete');
      expect(companion.payload.value, '{"id":"contact-1"}');
      expect(companion.status.value, 'pending');
      expect(companion.attempts.value, 0);
      expect(companion.createdAt.value, timestamp);
      expect(companion.updatedAt.value, timestamp);
    });
  });
}
