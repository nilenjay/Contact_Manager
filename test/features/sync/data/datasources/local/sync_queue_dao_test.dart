import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/features/sync/data/datasources/local/sync_queue_dao.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';

SyncQueueCompanion buildOperation({
  required String id,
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
  return SyncQueueCompanion(
    id: Value(id),
    contactId: Value(contactId),
    operationType: Value(operationType),
    payload: Value(payload),
    status: Value(status),
    attempts: Value(attempts),
    nextRetryAt: Value(nextRetryAt),
    lastError: Value(lastError),
    createdAt: createdAt == null ? const Value.absent() : Value(createdAt),
    updatedAt: updatedAt == null ? const Value.absent() : Value(updatedAt),
  );
}

void main() {
  late AppDatabase database;
  late SyncQueueDao dao;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    dao = database.syncQueueDao;
  });

  tearDown(() async {
    await database.close();
  });

  test('inserts a queue operation', () async {
    final createdAt = DateTime(2026, 1, 1, 10);
    await dao.insertOperation(
      buildOperation(
        id: 'op-1',
        contactId: 'contact-1',
        operationType: 'update',
        payload: '{"firstName":"Ada"}',
        status: 'failed',
        attempts: 2,
        nextRetryAt: DateTime(2026, 1, 1, 11),
        lastError: 'timeout',
        createdAt: createdAt,
        updatedAt: createdAt,
      ),
    );

    final stored = await dao.getOperationById('op-1');
    expect(stored, isNotNull);
    expect(stored!.id, 'op-1');
    expect(stored.contactId, 'contact-1');
    expect(stored.operationType, 'update');
    expect(stored.payload, '{"firstName":"Ada"}');
    expect(stored.status, 'failed');
    expect(stored.attempts, 2);
    expect(stored.nextRetryAt, DateTime(2026, 1, 1, 11));
    expect(stored.lastError, 'timeout');
    expect(stored.createdAt, createdAt);
    expect(stored.updatedAt, createdAt);
  });

  test('does not overwrite an operation with the same id', () async {
    await dao.insertOperation(buildOperation(id: 'op-1', contactId: 'a'));

    await expectLater(
      dao.insertOperation(buildOperation(id: 'op-1', contactId: 'b')),
      throwsA(isA<Exception>()),
    );

    final stored = await dao.getOperationById('op-1');
    expect(stored, isNotNull);
    expect(stored!.contactId, 'a');
  });

  test('reads pending operations in FIFO order', () async {
    await dao.insertOperation(
      buildOperation(
        id: 'op-2',
        createdAt: DateTime(2026, 1, 1, 10, 0, 2),
        updatedAt: DateTime(2026, 1, 1, 10, 0, 2),
      ),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-1',
        createdAt: DateTime(2026, 1, 1, 10, 0, 1),
        updatedAt: DateTime(2026, 1, 1, 10, 0, 1),
      ),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-3',
        status: 'failed',
        createdAt: DateTime(2026, 1, 1, 10, 0, 3),
        updatedAt: DateTime(2026, 1, 1, 10, 0, 3),
      ),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-4',
        createdAt: DateTime(2026, 1, 1, 10, 0, 4),
        updatedAt: DateTime(2026, 1, 1, 10, 0, 4),
      ),
    );

    final pending = await dao.getPendingOperations();
    expect(pending.map((row) => row.id), ['op-1', 'op-2', 'op-4']);
  });

  test('orders operations with equal timestamps deterministically', () async {
    final sameTime = DateTime(2026, 1, 1, 12);
    for (final id in ['op-c', 'op-a', 'op-b']) {
      await dao.insertOperation(
        buildOperation(id: id, createdAt: sameTime, updatedAt: sameTime),
      );
    }

    final pending = await dao.getPendingOperations();
    expect(pending.map((row) => row.id), ['op-a', 'op-b', 'op-c']);
  });

  test('retrieves operations for a contact in deterministic order', () async {
    await dao.insertOperation(
      buildOperation(
        id: 'op-2',
        contactId: 'contact-1',
        createdAt: DateTime(2026, 1, 1, 10, 0, 2),
        updatedAt: DateTime(2026, 1, 1, 10, 0, 2),
      ),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-1',
        contactId: 'contact-1',
        createdAt: DateTime(2026, 1, 1, 10, 0, 1),
        updatedAt: DateTime(2026, 1, 1, 10, 0, 1),
      ),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-3',
        contactId: 'contact-2',
        createdAt: DateTime(2026, 1, 1, 10, 0, 3),
        updatedAt: DateTime(2026, 1, 1, 10, 0, 3),
      ),
    );

    final operations = await dao.getOperationsForContact('contact-1');
    expect(operations.map((row) => row.id), ['op-1', 'op-2']);
    expect(await dao.getOperationsForContact('missing'), isEmpty);
  });

  test('updates status and retry metadata', () async {
    await dao.insertOperation(buildOperation(id: 'op-1'));
    final updatedAt = DateTime(2026, 2, 1, 9, 30);

    final updated = await dao.updateOperationRetryMetadata(
      'op-1',
      status: SyncOperationStatus.failed,
      attempts: 3,
      nextRetryAt: DateTime(2026, 2, 1, 10),
      lastError: 'network unavailable',
      updatedAt: updatedAt,
    );

    expect(updated, isTrue);
    final stored = await dao.getOperationById('op-1');
    expect(stored, isNotNull);
    expect(stored!.status, 'failed');
    expect(stored.attempts, 3);
    expect(stored.nextRetryAt, DateTime(2026, 2, 1, 10));
    expect(stored.lastError, 'network unavailable');
    expect(stored.updatedAt, updatedAt);
  });

  test('returns false when updating a missing operation id', () async {
    final updated = await dao.updateOperationRetryMetadata(
      'missing-id',
      status: SyncOperationStatus.failed,
      attempts: 1,
    );

    expect(updated, isFalse);
  });

  test('deletes a completed operation', () async {
    await dao.insertOperation(buildOperation(id: 'op-1'));
    await dao.insertOperation(buildOperation(id: 'op-2'));

    final deleted = await dao.deleteOperationById('op-1');

    expect(deleted, isTrue);
    expect(await dao.getOperationById('op-1'), isNull);
    expect(await dao.getOperationById('op-2'), isNotNull);
  });

  test('returns false when deleting a missing operation id', () async {
    expect(await dao.deleteOperationById('missing-id'), isFalse);
  });

  test('counts only pending operations', () async {
    expect(await dao.countPendingOperations(), 0);

    await dao.insertOperation(buildOperation(id: 'op-1', status: 'pending'));
    await dao.insertOperation(buildOperation(id: 'op-2', status: 'pending'));
    await dao.insertOperation(buildOperation(id: 'op-3', status: 'failed'));

    expect(await dao.countPendingOperations(), 2);
  });

  test('keeps queued delete operations after the contact is deleted', () async {
    final contactsDao = database.contactsDao;
    await contactsDao.insertContact(
      ContactsCompanion(id: Value('local-1'), isLocallyCreated: Value(true)),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-delete',
        contactId: 'local-1',
        operationType: 'delete',
      ),
    );

    expect(await contactsDao.deleteContactById('local-1'), isTrue);

    final stored = await dao.getOperationById('op-delete');
    expect(stored, isNotNull);
    expect(stored!.contactId, 'local-1');
    expect(stored.operationType, 'delete');
  });
}
