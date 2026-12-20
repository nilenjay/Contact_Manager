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
}
