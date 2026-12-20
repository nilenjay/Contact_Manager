import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_local_data_source.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/sync/data/mappers/sync_operation_mapper.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';

Contact buildContact({
  required String id,
  int? remoteId,
  String firstName = 'Ada',
  String lastName = 'Lovelace',
  String? email = 'ada@example.com',
  String? phone = '+1 555 0100',
  String? imageUrl = 'https://example.com/ada.png',
  bool isLocallyCreated = false,
  DateTime? createdAt,
  DateTime? updatedAt,
}) {
  return Contact(
    id: id,
    remoteId: remoteId,
    firstName: firstName,
    lastName: lastName,
    email: email,
    phone: phone,
    imageUrl: imageUrl,
    isLocallyCreated: isLocallyCreated,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );
}

void main() {
  late AppDatabase database;
  late ContactsLocalDataSource dataSource;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    dataSource = ContactsLocalDataSource(database.contactsDao);
  });

  tearDown(() async {
    await database.close();
  });

  Future<List<SyncOperation>> operationsFor(String contactId) async {
    final rows = await database.syncQueueDao.getOperationsForContact(contactId);
    return rows.map((row) => SyncOperationMapper.toDomain(row)).toList();
  }

  Future<void> dropTrigger(String name) {
    return database.customStatement('DROP TRIGGER IF EXISTS $name');
  }

  group('create contact sync queue', () {
    test('inserts a contact and one pending create operation', () async {
      final now = DateTime(2026, 1, 1, 10);
      final contact = await dataSource.createContact(
        buildContact(
          id: 'local-1',
          isLocallyCreated: true,
          createdAt: now,
          updatedAt: now,
        ),
      );

      expect(await dataSource.getContactById('local-1'), isNotNull);

      final operations = await operationsFor(contact.id);
      expect(operations, hasLength(1));
      final operation = operations.single;
      expect(operation.contactId, 'local-1');
      expect(operation.operationType, SyncOperationType.create);
      expect(operation.status, SyncOperationStatus.pending);
      expect(operation.attempts, 0);
      expect(operation.nextRetryAt, isNull);
      expect(operation.lastError, isNull);
      expect(operation.payload, {
        'firstName': 'Ada',
        'lastName': 'Lovelace',
        'email': 'ada@example.com',
        'phone': '+1 555 0100',
        'image': 'https://example.com/ada.png',
      });
      expect(await database.syncQueueDao.countPendingOperations(), 1);
    });

    test('does not overwrite queue records on duplicate creation', () async {
      await dataSource.createContact(
        buildContact(id: 'local-1', firstName: 'Ada', isLocallyCreated: true),
      );
      final original = (await operationsFor('local-1')).single;

      await expectLater(
        dataSource.createContact(
          buildContact(
            id: 'local-1',
            firstName: 'Different',
            isLocallyCreated: true,
          ),
        ),
        throwsA(isA<Exception>()),
      );

      final operations = await operationsFor('local-1');
      expect(operations, hasLength(1));
      expect(operations.single.id, original.id);
      expect(operations.single.payload!['firstName'], 'Ada');
      final contact = await dataSource.getContactById('local-1');
      expect(contact!.firstName, 'Ada');
    });

    test('rolls back contact when queue write fails', () async {
      await database.customStatement(
        "CREATE TRIGGER fail_queue_insert BEFORE INSERT ON sync_queue "
        "BEGIN SELECT RAISE(ABORT, 'queue write failed'); END;",
      );
      addTearDown(() => dropTrigger('fail_queue_insert'));

      await expectLater(
        dataSource.createContact(
          buildContact(id: 'local-1', isLocallyCreated: true),
        ),
        throwsA(isA<Exception>()),
      );

      expect(await dataSource.getContactById('local-1'), isNull);
      expect(
        await database.syncQueueDao.getOperationsForContact('local-1'),
        isEmpty,
      );
    });

    test('rolls back queue when contact update fails', () async {
      await dataSource.createContact(
        buildContact(id: 'local-1', firstName: 'Ada', isLocallyCreated: true),
      );
      final original = (await operationsFor('local-1')).single;

      await database.customStatement(
        "CREATE TRIGGER fail_contact_update BEFORE UPDATE ON contacts "
        "BEGIN SELECT RAISE(ABORT, 'contact update failed'); END;",
      );
      addTearDown(() => dropTrigger('fail_contact_update'));

      await expectLater(
        dataSource.updateContact(
          buildContact(
            id: 'local-1',
            firstName: 'Changed',
            isLocallyCreated: true,
          ),
        ),
        throwsA(isA<Exception>()),
      );

      final contact = await dataSource.getContactById('local-1');
      expect(contact!.firstName, 'Ada');
      final operations = await operationsFor('local-1');
      expect(operations, hasLength(1));
      expect(operations.single.payload, original.payload);
    });
  });

  group('update contact sync queue', () {
    test(
      'editing a locally created contact updates its create payload',
      () async {
        await dataSource.createContact(
          buildContact(id: 'local-1', firstName: 'Ada', isLocallyCreated: true),
        );
        final original = (await operationsFor('local-1')).single;
        final retryAt = DateTime(2026, 1, 2, 10);
        await database.syncQueueDao.updateOperationRetryMetadata(
          original.id,
          status: SyncOperationStatus.failed,
          attempts: 3,
          nextRetryAt: retryAt,
          lastError: 'timeout',
        );

        final updated = await dataSource.updateContact(
          buildContact(
            id: 'local-1',
            firstName: 'Grace',
            lastName: 'Hopper',
            email: 'grace@example.com',
            phone: '+1 555 0101',
            imageUrl: 'https://example.com/grace.png',
            isLocallyCreated: true,
          ),
        );

        expect(updated, isNotNull);
        final operations = await operationsFor('local-1');
        expect(operations, hasLength(1));
        final operation = operations.single;
        expect(operation.id, original.id);
        expect(operation.createdAt, original.createdAt);
        expect(operation.operationType, SyncOperationType.create);
        expect(operation.status, SyncOperationStatus.pending);
        expect(operation.attempts, 0);
        expect(operation.nextRetryAt, isNull);
        expect(operation.lastError, isNull);
        expect(operation.payload, {
          'firstName': 'Grace',
          'lastName': 'Hopper',
          'email': 'grace@example.com',
          'phone': '+1 555 0101',
          'image': 'https://example.com/grace.png',
        });
      },
    );

    test(
      'editing a remote contact without an update queues one update',
      () async {
        await dataSource.saveContacts([
          buildContact(
            id: 'remote_1',
            remoteId: 1,
            firstName: 'Ada',
            isLocallyCreated: false,
          ),
        ]);

        await dataSource.updateContact(
          buildContact(
            id: 'remote_1',
            remoteId: 1,
            firstName: 'Augusta',
            isLocallyCreated: false,
          ),
        );

        final operations = await operationsFor('remote_1');
        expect(operations, hasLength(1));
        final operation = operations.single;
        expect(operation.operationType, SyncOperationType.update);
        expect(operation.status, SyncOperationStatus.pending);
        expect(operation.attempts, 0);
        expect(operation.nextRetryAt, isNull);
        expect(operation.lastError, isNull);
        expect(operation.payload, {
          'id': 1,
          'firstName': 'Augusta',
          'lastName': 'Lovelace',
          'email': 'ada@example.com',
          'phone': '+1 555 0100',
          'image': 'https://example.com/ada.png',
        });
      },
    );

    test(
      'editing a contact with a pending update replaces its payload',
      () async {
        await dataSource.saveContacts([
          buildContact(id: 'remote_1', remoteId: 1, firstName: 'Ada'),
        ]);
        await dataSource.updateContact(
          buildContact(id: 'remote_1', remoteId: 1, firstName: 'First'),
        );
        final original = (await operationsFor('remote_1')).single;
        await database.syncQueueDao.updateOperationRetryMetadata(
          original.id,
          status: SyncOperationStatus.failed,
          attempts: 2,
          nextRetryAt: DateTime(2026, 1, 3),
          lastError: 'offline',
        );

        await dataSource.updateContact(
          buildContact(id: 'remote_1', remoteId: 1, firstName: 'Second'),
        );

        final operations = await operationsFor('remote_1');
        expect(operations, hasLength(1));
        final operation = operations.single;
        expect(operation.id, original.id);
        expect(operation.createdAt, original.createdAt);
        expect(operation.operationType, SyncOperationType.update);
        expect(operation.status, SyncOperationStatus.pending);
        expect(operation.attempts, 0);
        expect(operation.nextRetryAt, isNull);
        expect(operation.lastError, isNull);
        expect(operation.payload!['firstName'], 'Second');
      },
    );

    test('rejects editing a contact with a pending delete', () async {
      await dataSource.saveContacts([
        buildContact(id: 'remote_1', remoteId: 1, firstName: 'Ada'),
      ]);
      await database.syncQueueDao.insertOperation(
        SyncQueueCompanion(
          id: const Value('delete-op'),
          contactId: const Value('remote_1'),
          operationType: const Value('delete'),
          payload: const Value('{"id":1}'),
        ),
      );

      await expectLater(
        dataSource.updateContact(
          buildContact(id: 'remote_1', remoteId: 1, firstName: 'Changed'),
        ),
        throwsA(isA<ContactPendingDeleteException>()),
      );

      final contact = await dataSource.getContactById('remote_1');
      expect(contact!.firstName, 'Ada');
      final operations = await operationsFor('remote_1');
      expect(operations, hasLength(1));
      expect(operations.single.operationType, SyncOperationType.delete);
    });
  });

  group('delete contact sync queue', () {
    test(
      'deleting an unsynced local contact removes its create operation',
      () async {
        await dataSource.createContact(
          buildContact(id: 'local-1', isLocallyCreated: true),
        );
        final created = (await operationsFor('local-1')).single;
        await database.syncQueueDao.updateOperationRetryMetadata(
          created.id,
          status: SyncOperationStatus.failed,
          attempts: 1,
          lastError: 'offline',
        );

        expect(await dataSource.deleteContact('local-1'), isTrue);

        expect(await dataSource.getContactById('local-1'), isNull);
        expect(await operationsFor('local-1'), isEmpty);
        expect(await database.syncQueueDao.countPendingOperations(), 0);
      },
    );

    test(
      'deleting a remote contact removes pending update and queues delete with remote id',
      () async {
        await dataSource.saveContacts([
          buildContact(id: 'remote_42', remoteId: 42, firstName: 'Ada'),
        ]);
        await dataSource.updateContact(
          buildContact(id: 'remote_42', remoteId: 42, firstName: 'Grace'),
        );
        expect(
          (await operationsFor('remote_42')).single.operationType,
          SyncOperationType.update,
        );

        expect(await dataSource.deleteContact('remote_42'), isTrue);

        expect(await dataSource.getContactById('remote_42'), isNull);
        final operations = await operationsFor('remote_42');
        expect(operations, hasLength(1));
        final operation = operations.single;
        expect(operation.operationType, SyncOperationType.delete);
        expect(operation.status, SyncOperationStatus.pending);
        expect(operation.attempts, 0);
        expect(operation.nextRetryAt, isNull);
        expect(operation.lastError, isNull);
        expect(operation.payload, {
          'id': 42,
          'firstName': 'Grace',
          'lastName': 'Lovelace',
          'email': 'ada@example.com',
          'phone': '+1 555 0100',
          'image': 'https://example.com/ada.png',
        });
      },
    );

    test('duplicate delete does not enqueue another operation', () async {
      await dataSource.saveContacts([
        buildContact(id: 'remote_42', remoteId: 42),
      ]);

      expect(await dataSource.deleteContact('remote_42'), isTrue);
      expect(await dataSource.deleteContact('remote_42'), isFalse);

      final operations = await operationsFor('remote_42');
      expect(operations, hasLength(1));
      expect(operations.single.operationType, SyncOperationType.delete);
    });

    test('rolls back queue changes when contact deletion fails', () async {
      await dataSource.saveContacts([
        buildContact(id: 'remote_42', remoteId: 42),
      ]);
      await dataSource.updateContact(
        buildContact(id: 'remote_42', remoteId: 42, firstName: 'Updated'),
      );
      final update = (await operationsFor('remote_42')).single;

      await database.customStatement(
        "CREATE TRIGGER fail_contact_delete BEFORE DELETE ON contacts "
        "BEGIN SELECT RAISE(ABORT, 'contact delete failed'); END;",
      );
      addTearDown(() => dropTrigger('fail_contact_delete'));

      await expectLater(
        dataSource.deleteContact('remote_42'),
        throwsA(isA<Exception>()),
      );

      final contact = await dataSource.getContactById('remote_42');
      expect(contact, isNotNull);
      final operations = await operationsFor('remote_42');
      expect(operations, hasLength(1));
      expect(operations.single.id, update.id);
      expect(operations.single.operationType, SyncOperationType.update);
    });
  });

  test('stream and search reflect contact mutations', () async {
    await dataSource.createContact(
      buildContact(id: 'local-1', firstName: 'Ada', isLocallyCreated: true),
    );

    expect((await dataSource.searchContacts('Ada')).single.id, 'local-1');
    expect(await dataSource.watchContacts().first, hasLength(1));

    await dataSource.updateContact(
      buildContact(
        id: 'local-1',
        firstName: 'Grace',
        email: 'grace@example.com',
        isLocallyCreated: true,
      ),
    );

    expect(await dataSource.searchContacts('Ada'), isEmpty);
    expect((await dataSource.searchContacts('Grace')).single.id, 'local-1');

    await dataSource.deleteContact('local-1');

    expect(await dataSource.searchContacts('Grace'), isEmpty);
    expect(await dataSource.watchContacts().first, isEmpty);
  });
}
