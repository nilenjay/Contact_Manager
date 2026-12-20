import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_local_data_source.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/sync/data/mappers/sync_operation_mapper.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';

void main() {
  test('queued operations survive reopening a file-backed database', () async {
    final tempDirectory = await Directory.systemTemp.createTemp(
      'contact_manager_sync_persistence_test_',
    );
    addTearDown(() async {
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    });
    final databaseFile = File(
      '${tempDirectory.path}${Platform.pathSeparator}contacts.sqlite',
    );

    final first = AppDatabase(NativeDatabase(databaseFile));
    final firstDataSource = ContactsLocalDataSource(first.contactsDao);
    await firstDataSource.createContact(
      const Contact(
        id: 'local-persisted',
        firstName: 'Persisted',
        isLocallyCreated: true,
      ),
    );
    final original = await first.syncQueueDao.getOperationsForContact(
      'local-persisted',
    );
    expect(original, hasLength(1));
    await first.close();

    final reopened = AppDatabase(NativeDatabase(databaseFile));
    addTearDown(reopened.close);
    final reopenedDataSource = ContactsLocalDataSource(reopened.contactsDao);

    final contact = await reopenedDataSource.getContactById('local-persisted');
    expect(contact, isNotNull);
    expect(contact!.firstName, 'Persisted');

    final rows = await reopened.syncQueueDao.getOperationsForContact(
      'local-persisted',
    );
    expect(rows, hasLength(1));
    final operation = SyncOperationMapper.toDomain(rows.single);
    expect(operation.id, original.single.id);
    expect(operation.operationType, SyncOperationType.create);
    expect(operation.status, SyncOperationStatus.pending);
    expect(operation.payload!['firstName'], 'Persisted');
  });

  test(
    'sync status and retry metadata survive reopening the database',
    () async {
      final tempDirectory = await Directory.systemTemp.createTemp(
        'contact_manager_sync_status_persistence_test_',
      );
      addTearDown(() async {
        if (await tempDirectory.exists()) {
          await tempDirectory.delete(recursive: true);
        }
      });
      final databaseFile = File(
        '${tempDirectory.path}${Platform.pathSeparator}contacts.sqlite',
      );
      final failedAt = DateTime(2026, 2, 1, 12);
      final nextRetryAt = failedAt.add(const Duration(minutes: 2));

      final first = AppDatabase(NativeDatabase(databaseFile));
      final firstDataSource = ContactsLocalDataSource(first.contactsDao);
      await firstDataSource.createContact(
        const Contact(
          id: 'local-persisted',
          firstName: 'Persisted',
          isLocallyCreated: true,
        ),
      );
      final queued = await first.syncQueueDao.getOperationsForContact(
        'local-persisted',
      );
      await first.syncQueueDao.updateOperationRetryMetadata(
        queued.single.id,
        status: SyncOperationStatus.failed,
        attempts: 2,
        lastError: 'Server unavailable.',
        nextRetryAt: nextRetryAt,
        updatedAt: failedAt,
      );
      final pendingStatus = await firstDataSource
          .watchContactSyncStatus('local-persisted')
          .first;
      expect(pendingStatus.state.name, 'failed');
      await first.close();

      final reopened = AppDatabase(NativeDatabase(databaseFile));
      addTearDown(reopened.close);
      final reopenedDataSource = ContactsLocalDataSource(reopened.contactsDao);

      final status = await reopenedDataSource
          .watchContactSyncStatus('local-persisted')
          .first;
      expect(status.state.name, 'failed');
      expect(status.operationType, SyncOperationType.create);
      expect(status.attempts, 2);
      expect(status.lastError, 'Server unavailable.');
      expect(status.nextRetryAt, nextRetryAt);

      final allStatuses = await reopenedDataSource.watchSyncStatuses().first;
      expect(allStatuses['local-persisted']?.state.name, 'failed');
      expect(await reopened.syncQueueDao.getNextRetryAt(failedAt), nextRetryAt);
    },
  );
}
