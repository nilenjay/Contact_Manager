import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/core/errors/api_exception.dart';
import 'package:contact_manager/features/sync/data/datasources/remote/sync_remote_data_source.dart';
import 'package:contact_manager/features/sync/data/services/sync_worker_impl.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';

class MockSyncRemoteDataSource extends Mock implements SyncRemoteDataSource {}

void main() {
  test('failed retry backoff survives a worker and database restart', () async {
    final tempDirectory = await Directory.systemTemp.createTemp(
      'contact_manager_worker_backoff_persistence_test_',
    );
    addTearDown(() async {
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    });
    final databaseFile = File(
      '${tempDirectory.path}${Platform.pathSeparator}contacts.sqlite',
    );
    var now = DateTime(2026, 2, 1, 12);
    final remote = MockSyncRemoteDataSource();
    var failNext = true;
    when(() => remote.deleteContact(42)).thenAnswer((_) async {
      if (failNext) {
        failNext = false;
        throw const ApiException(
          message: 'Server unavailable.',
          type: ApiErrorType.network,
        );
      }
    });
    final operation = SyncQueueCompanion(
      id: const Value('op-1'),
      contactId: const Value('remote_42'),
      operationType: Value(SyncOperationType.delete.name),
      payload: const Value('{"id":42}'),
      status: Value(SyncOperationStatus.pending.name),
    );

    final first = AppDatabase(NativeDatabase(databaseFile));
    await first.syncQueueDao.insertOperation(operation);
    final firstWorker = SyncWorkerImpl(
      first.syncQueueDao,
      first.contactsDao,
      remote,
      now: () => now,
    );
    await firstWorker.processQueue();
    final failed = await first.syncQueueDao.getOperationById('op-1');
    expect(failed!.status, SyncOperationStatus.failed.name);
    expect(failed.attempts, 1);
    expect(failed.lastError, 'Server unavailable.');
    expect(failed.nextRetryAt, now.add(const Duration(seconds: 30)));
    await firstWorker.dispose();
    await first.close();

    final reopened = AppDatabase(NativeDatabase(databaseFile));
    addTearDown(reopened.close);
    final reopenedWorker = SyncWorkerImpl(
      reopened.syncQueueDao,
      reopened.contactsDao,
      remote,
      now: () => now,
    );
    addTearDown(reopenedWorker.dispose);
    final persisted = await reopened.syncQueueDao.getOperationById('op-1');
    expect(persisted!.status, SyncOperationStatus.failed.name);
    expect(persisted.attempts, 1);
    expect(persisted.nextRetryAt, now.add(const Duration(seconds: 30)));

    await reopenedWorker.processQueue();
    verify(() => remote.deleteContact(42)).called(1);
    expect(await reopened.syncQueueDao.getOperationById('op-1'), isNotNull);
    expect(
      await reopened.syncQueueDao.getNextRetryAt(now),
      now.add(const Duration(seconds: 30)),
    );

    now = now.add(const Duration(seconds: 30));
    await reopenedWorker.processQueue();

    verify(() => remote.deleteContact(42)).called(1);
    expect(await reopened.syncQueueDao.getOperationById('op-1'), isNull);
  });

  test(
    'same-contact FIFO ordering survives a worker and database restart',
    () async {
      final tempDirectory = await Directory.systemTemp.createTemp(
        'contact_manager_worker_fifo_persistence_test_',
      );
      addTearDown(() async {
        if (await tempDirectory.exists()) {
          await tempDirectory.delete(recursive: true);
        }
      });
      final databaseFile = File(
        '${tempDirectory.path}${Platform.pathSeparator}contacts.sqlite',
      );
      var now = DateTime(2026, 2, 1, 12);
      final failedPayload = <String, dynamic>{'id': 1, 'firstName': 'Stale'};
      final remote = MockSyncRemoteDataSource();
      when(
        () => remote.updateContact(1, failedPayload),
      ).thenAnswer((_) async {});
      when(() => remote.deleteContact(1)).thenAnswer((_) async {});
      when(() => remote.deleteContact(2)).thenAnswer((_) async {});

      final first = AppDatabase(NativeDatabase(databaseFile));
      await first.syncQueueDao.insertOperation(
        SyncQueueCompanion(
          id: const Value('op-failed'),
          contactId: const Value('remote_1'),
          operationType: Value(SyncOperationType.update.name),
          payload: const Value('{"id":1,"firstName":"Stale"}'),
          status: Value(SyncOperationStatus.failed.name),
          attempts: const Value(1),
          nextRetryAt: Value(now.add(const Duration(seconds: 30))),
          createdAt: Value(DateTime(2026, 2, 1, 11, 0, 1)),
          updatedAt: Value(DateTime(2026, 2, 1, 11, 0, 1)),
        ),
      );
      await first.syncQueueDao.insertOperation(
        SyncQueueCompanion(
          id: const Value('op-pending-same-contact'),
          contactId: const Value('remote_1'),
          operationType: Value(SyncOperationType.delete.name),
          payload: const Value('{"id":1}'),
          createdAt: Value(DateTime(2026, 2, 1, 11, 0, 2)),
          updatedAt: Value(DateTime(2026, 2, 1, 11, 0, 2)),
        ),
      );
      await first.syncQueueDao.insertOperation(
        SyncQueueCompanion(
          id: const Value('op-other-contact'),
          contactId: const Value('remote_2'),
          operationType: Value(SyncOperationType.delete.name),
          payload: const Value('{"id":2}'),
          createdAt: Value(DateTime(2026, 2, 1, 11, 0, 3)),
          updatedAt: Value(DateTime(2026, 2, 1, 11, 0, 3)),
        ),
      );
      await first.close();

      final reopened = AppDatabase(NativeDatabase(databaseFile));
      addTearDown(reopened.close);
      final reopenedWorker = SyncWorkerImpl(
        reopened.syncQueueDao,
        reopened.contactsDao,
        remote,
        now: () => now,
      );
      addTearDown(reopenedWorker.dispose);

      await reopenedWorker.processQueue();

      verifyNever(() => remote.updateContact(1, failedPayload));
      verifyNever(() => remote.deleteContact(1));

      now = now.add(const Duration(seconds: 30));
      await reopenedWorker.processQueue();

      verifyInOrder([
        () => remote.deleteContact(2),
        () => remote.updateContact(1, failedPayload),
        () => remote.deleteContact(1),
      ]);
      expect(await reopened.syncQueueDao.getOperationById('op-failed'), isNull);
      expect(
        await reopened.syncQueueDao.getOperationById('op-pending-same-contact'),
        isNull,
      );
      expect(
        await reopened.syncQueueDao.getOperationById('op-other-contact'),
        isNull,
      );
    },
  );
}
