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

  test('reads pending and failed operations in FIFO order', () async {
    await dao.insertOperation(
      buildOperation(
        id: 'op-2',
        status: 'failed',
        createdAt: DateTime(2026, 1, 1, 10, 0, 2),
        updatedAt: DateTime(2026, 1, 1, 10, 0, 2),
      ),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-1',
        status: 'pending',
        createdAt: DateTime(2026, 1, 1, 10, 0, 1),
        updatedAt: DateTime(2026, 1, 1, 10, 0, 1),
      ),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-3',
        status: 'pending',
        createdAt: DateTime(2026, 1, 1, 10, 0, 3),
        updatedAt: DateTime(2026, 1, 1, 10, 0, 3),
      ),
    );

    final operations = await dao.getProcessableOperations();
    expect(operations.map((row) => row.id), ['op-1', 'op-2', 'op-3']);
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

  test(
    'deletes an operation only when its sent version is unchanged',
    () async {
      final updatedAt = DateTime(2026, 1, 1, 10);
      await dao.insertOperation(
        buildOperation(
          id: 'op-1',
          operationType: 'update',
          payload: '{"id":1,"firstName":"Ada"}',
          createdAt: updatedAt,
          updatedAt: updatedAt,
        ),
      );

      await dao.replaceOperationPayload(
        'op-1',
        payload: '{"id":1,"firstName":"Grace"}',
        updatedAt: updatedAt,
      );

      expect(
        await dao.deleteOperationIfUnchanged(
          id: 'op-1',
          operationType: 'update',
          payload: '{"id":1,"firstName":"Ada"}',
          updatedAt: updatedAt,
        ),
        isFalse,
      );
      final retained = await dao.getOperationById('op-1');
      expect(retained, isNotNull);
      expect(retained!.payload, '{"id":1,"firstName":"Grace"}');

      expect(
        await dao.deleteOperationIfUnchanged(
          id: 'op-1',
          operationType: 'update',
          payload: '{"id":1,"firstName":"Grace"}',
          updatedAt: updatedAt,
        ),
        isTrue,
      );
      expect(await dao.getOperationById('op-1'), isNull);
    },
  );

  test('converts a retained create operation to an update', () async {
    await dao.insertOperation(
      buildOperation(
        id: 'op-1',
        contactId: 'local-1',
        operationType: 'create',
        payload: '{"firstName":"Grace"}',
      ),
    );
    final updatedAt = DateTime(2026, 1, 2, 10);

    final converted = await dao.convertCreateOperationToUpdate(
      'op-1',
      payload: '{"id":7,"firstName":"Grace"}',
      updatedAt: updatedAt,
    );

    expect(converted, isTrue);
    final stored = await dao.getOperationById('op-1');
    expect(stored, isNotNull);
    expect(stored!.operationType, 'update');
    expect(stored.status, 'pending');
    expect(stored.payload, '{"id":7,"firstName":"Grace"}');
    expect(stored.updatedAt, updatedAt);
    expect(
      await dao.convertCreateOperationToUpdate(
        'op-1',
        payload: '{"id":7,"firstName":"Grace"}',
        updatedAt: updatedAt,
      ),
      isFalse,
    );
  });

  test('excludes failed operations until their retry deadline', () async {
    final now = DateTime(2026, 2, 1, 12);
    await dao.insertOperation(
      buildOperation(
        id: 'op-pending',
        contactId: 'contact-1',
        createdAt: DateTime(2026, 2, 1, 11, 0, 1),
      ),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-due',
        contactId: 'contact-2',
        status: 'failed',
        attempts: 1,
        nextRetryAt: now,
        createdAt: DateTime(2026, 2, 1, 11, 0, 2),
      ),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-future',
        contactId: 'contact-3',
        status: 'failed',
        attempts: 1,
        nextRetryAt: now.add(const Duration(seconds: 30)),
        createdAt: DateTime(2026, 2, 1, 11, 0, 3),
      ),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-overdue',
        contactId: 'contact-4',
        status: 'failed',
        attempts: 2,
        nextRetryAt: now.subtract(const Duration(minutes: 1)),
        createdAt: DateTime(2026, 2, 1, 11, 0, 4),
      ),
    );

    final operations = await dao.getProcessableOperations(now: now);

    expect(operations.map((row) => row.id), [
      'op-pending',
      'op-due',
      'op-overdue',
    ]);
  });

  test(
    'treats failed operations without a retry deadline as due now',
    () async {
      final now = DateTime(2026, 2, 1, 12);
      await dao.insertOperation(
        buildOperation(id: 'op-failed', status: 'failed', attempts: 2),
      );

      final operations = await dao.getProcessableOperations(now: now);

      expect(operations.map((row) => row.id), ['op-failed']);
    },
  );

  test(
    'blocks later same-contact operations behind a failed future retry',
    () async {
      final now = DateTime(2026, 2, 1, 12);
      await dao.insertOperation(
        buildOperation(
          id: 'op-failed',
          contactId: 'contact-1',
          operationType: 'update',
          status: 'failed',
          attempts: 1,
          nextRetryAt: now.add(const Duration(seconds: 30)),
          createdAt: DateTime(2026, 2, 1, 11, 0, 1),
        ),
      );
      await dao.insertOperation(
        buildOperation(
          id: 'op-pending',
          contactId: 'contact-1',
          operationType: 'delete',
          createdAt: DateTime(2026, 2, 1, 11, 0, 2),
        ),
      );

      final operations = await dao.getProcessableOperations(now: now);

      expect(operations, isEmpty);
    },
  );

  test(
    'processes a failed same-contact operation before later pending work when due',
    () async {
      final now = DateTime(2026, 2, 1, 12);
      await dao.insertOperation(
        buildOperation(
          id: 'op-failed',
          contactId: 'contact-1',
          operationType: 'update',
          status: 'failed',
          attempts: 1,
          nextRetryAt: now,
          createdAt: DateTime(2026, 2, 1, 11, 0, 1),
        ),
      );
      await dao.insertOperation(
        buildOperation(
          id: 'op-pending',
          contactId: 'contact-1',
          operationType: 'delete',
          createdAt: DateTime(2026, 2, 1, 11, 0, 2),
        ),
      );

      final beforeDeadline = await dao.getProcessableOperations(
        now: now.subtract(const Duration(seconds: 1)),
      );
      expect(beforeDeadline, isEmpty);

      final atDeadline = await dao.getProcessableOperations(now: now);
      expect(atDeadline.map((row) => row.id), ['op-failed', 'op-pending']);
    },
  );

  test(
    'allows unrelated contacts to proceed while one contact is blocked',
    () async {
      final now = DateTime(2026, 2, 1, 12);
      await dao.insertOperation(
        buildOperation(
          id: 'op-failed',
          contactId: 'contact-1',
          status: 'failed',
          attempts: 1,
          nextRetryAt: now.add(const Duration(seconds: 30)),
          createdAt: DateTime(2026, 2, 1, 11, 0, 1),
        ),
      );
      await dao.insertOperation(
        buildOperation(
          id: 'op-blocked-pending',
          contactId: 'contact-1',
          createdAt: DateTime(2026, 2, 1, 11, 0, 2),
        ),
      );
      await dao.insertOperation(
        buildOperation(
          id: 'op-contact-2',
          contactId: 'contact-2',
          createdAt: DateTime(2026, 2, 1, 11, 0, 3),
        ),
      );
      await dao.insertOperation(
        buildOperation(
          id: 'op-contact-3',
          contactId: 'contact-3',
          createdAt: DateTime(2026, 2, 1, 11, 0, 4),
        ),
      );

      final operations = await dao.getProcessableOperations(now: now);

      expect(operations.map((row) => row.id), ['op-contact-2', 'op-contact-3']);
    },
  );

  test('returns the earliest persisted retry time', () async {
    final now = DateTime(2026, 2, 1, 12);
    expect(await dao.getNextRetryAt(now), isNull);

    await dao.insertOperation(
      buildOperation(id: 'op-pending', status: 'pending'),
    );
    expect(await dao.getNextRetryAt(now), isNull);

    final earliest = now.add(const Duration(seconds: 30));
    final later = now.add(const Duration(minutes: 2));
    await dao.insertOperation(
      buildOperation(id: 'op-later', status: 'failed', nextRetryAt: later),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-earliest',
        status: 'failed',
        nextRetryAt: earliest,
      ),
    );

    expect(await dao.getNextRetryAt(now), earliest);
  });

  test('treats any failed operation without a deadline as due now', () async {
    final now = DateTime(2026, 2, 1, 12);
    await dao.insertOperation(
      buildOperation(
        id: 'op-future',
        status: 'failed',
        nextRetryAt: now.add(const Duration(minutes: 5)),
      ),
    );
    await dao.insertOperation(buildOperation(id: 'op-due', status: 'failed'));

    expect(await dao.getNextRetryAt(now), now);
  });

  test('returns a past retry deadline without clamping it', () async {
    final now = DateTime(2026, 2, 1, 12);
    final past = now.subtract(const Duration(minutes: 1));
    await dao.insertOperation(
      buildOperation(id: 'op-past', status: 'failed', nextRetryAt: past),
    );

    expect(await dao.getNextRetryAt(now), past);
  });

  test('makes only failed operations for a contact due', () async {
    final failedAt = DateTime(2026, 2, 1, 12);
    final updatedAt = DateTime(2026, 2, 1, 12, 5);
    await dao.insertOperation(
      buildOperation(
        id: 'op-failed',
        contactId: 'contact-1',
        status: 'failed',
        attempts: 3,
        nextRetryAt: failedAt.add(const Duration(minutes: 4)),
        lastError: 'Offline',
      ),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-pending',
        contactId: 'contact-1',
        status: 'pending',
        attempts: 0,
      ),
    );
    await dao.insertOperation(
      buildOperation(
        id: 'op-other',
        contactId: 'contact-2',
        status: 'failed',
        attempts: 2,
        nextRetryAt: failedAt.add(const Duration(minutes: 2)),
        lastError: 'Server error',
      ),
    );

    final changed = await dao.makeFailedOperationsDueForContact(
      'contact-1',
      updatedAt: updatedAt,
    );

    expect(changed, isTrue);
    final failed = await dao.getOperationById('op-failed');
    expect(failed!.nextRetryAt, isNull);
    expect(failed.updatedAt, updatedAt);
    expect(failed.status, 'failed');
    expect(failed.attempts, 3);
    expect(failed.lastError, 'Offline');

    final pending = await dao.getOperationById('op-pending');
    expect(pending!.updatedAt, isNot(updatedAt));
    final other = await dao.getOperationById('op-other');
    expect(other!.nextRetryAt, failedAt.add(const Duration(minutes: 2)));
  });

  test('returns false when a contact has no failed operations', () async {
    expect(
      await dao.makeFailedOperationsDueForContact(
        'missing',
        updatedAt: DateTime(2026, 2, 1, 12),
      ),
      isFalse,
    );
  });

  test('watches all operations and per-contact operations', () async {
    final allEmissions = <List<String>>[];
    final contactEmissions = <List<String>>[];
    final allSubscription = dao.watchAllOperations().listen(
      (rows) => allEmissions.add(rows.map((row) => row.id).toList()),
    );
    final contactSubscription = dao
        .watchOperationsForContact('contact-1')
        .listen(
          (rows) => contactEmissions.add(rows.map((row) => row.id).toList()),
        );
    addTearDown(allSubscription.cancel);
    addTearDown(contactSubscription.cancel);

    await dao.insertOperation(
      buildOperation(id: 'op-2', contactId: 'contact-2'),
    );
    await dao.insertOperation(
      buildOperation(id: 'op-1', contactId: 'contact-1'),
    );
    await pumpEventQueue();

    expect(allEmissions.last, ['op-1', 'op-2']);
    expect(contactEmissions.last, ['op-1']);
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
