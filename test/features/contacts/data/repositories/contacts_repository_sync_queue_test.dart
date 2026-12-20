import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_local_data_source.dart';
import 'package:contact_manager/features/contacts/data/datasources/remote/contacts_remote_data_source.dart';
import 'package:contact_manager/features/contacts/data/repositories/contacts_repository_impl.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/sync/data/mappers/sync_operation_mapper.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';

class MockContactsRemoteDataSource extends Mock
    implements ContactsRemoteDataSource {}

void main() {
  late MockContactsRemoteDataSource remoteDataSource;
  late AppDatabase database;
  late ContactsLocalDataSource localDataSource;
  late ContactsRepositoryImpl repository;

  setUp(() {
    remoteDataSource = MockContactsRemoteDataSource();
    database = AppDatabase(NativeDatabase.memory());
    localDataSource = ContactsLocalDataSource(database.contactsDao);
    repository = ContactsRepositoryImpl(remoteDataSource, localDataSource);
  });

  tearDown(() async {
    await database.close();
  });

  Future<List<SyncOperation>> operationsFor(String contactId) async {
    final rows = await database.syncQueueDao.getOperationsForContact(contactId);
    return rows.map((row) => SyncOperationMapper.toDomain(row)).toList();
  }

  test('createContact persists a pending create queue operation', () async {
    final created = await repository.createContact(
      firstName: '  Ada ',
      lastName: ' Lovelace ',
      email: ' ada@example.com ',
      phone: ' +1 555 0100 ',
    );

    final operations = await operationsFor(created.id);
    expect(operations, hasLength(1));
    final operation = operations.single;
    expect(operation.operationType, SyncOperationType.create);
    expect(operation.status, SyncOperationStatus.pending);
    expect(operation.payload, {
      'firstName': 'Ada',
      'lastName': 'Lovelace',
      'email': 'ada@example.com',
      'phone': '+1 555 0100',
      'image': null,
    });
    verifyZeroInteractions(remoteDataSource);
  });

  test('updateContact coalesces a local pending create operation', () async {
    final created = await repository.createContact(
      firstName: 'Ada',
      lastName: 'Lovelace',
      email: 'ada@example.com',
      phone: '+1 555 0100',
    );
    final original = (await operationsFor(created.id)).single;

    final updated = await repository.updateContact(
      Contact(
        id: created.id,
        firstName: 'Grace',
        lastName: 'Hopper',
        email: 'grace@example.com',
        phone: '+1 555 0101',
      ),
    );

    expect(updated.firstName, 'Grace');
    final operations = await operationsFor(created.id);
    expect(operations, hasLength(1));
    expect(operations.single.id, original.id);
    expect(operations.single.createdAt, original.createdAt);
    expect(operations.single.operationType, SyncOperationType.create);
    expect(operations.single.payload!['firstName'], 'Grace');
    verifyZeroInteractions(remoteDataSource);
  });

  test('updateContact queues an update for a remote contact', () async {
    await localDataSource.saveContacts([
      const Contact(
        id: 'remote_1',
        remoteId: 1,
        firstName: 'Ada',
        lastName: 'Lovelace',
        email: 'ada@example.com',
        phone: '+1 555 0100',
      ),
    ]);

    await repository.updateContact(
      const Contact(
        id: 'remote_1',
        firstName: 'Augusta',
        lastName: 'King',
        email: 'augusta@example.com',
        phone: '+1 555 0199',
      ),
    );

    final operations = await operationsFor('remote_1');
    expect(operations, hasLength(1));
    expect(operations.single.operationType, SyncOperationType.update);
    expect(operations.single.payload, {
      'id': 1,
      'firstName': 'Augusta',
      'lastName': 'King',
      'email': 'augusta@example.com',
      'phone': '+1 555 0199',
      'image': null,
    });
    verifyZeroInteractions(remoteDataSource);
  });

  test(
    'updateContact is rejected with CacheFailure after pending delete',
    () async {
      await localDataSource.saveContacts([
        const Contact(id: 'remote_1', remoteId: 1, firstName: 'Ada'),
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
        repository.updateContact(
          const Contact(id: 'remote_1', firstName: 'Changed'),
        ),
        throwsA(isA<CacheFailure>()),
      );

      final stored = await localDataSource.getContactById('remote_1');
      expect(stored!.firstName, 'Ada');
      final operations = await operationsFor('remote_1');
      expect(operations, hasLength(1));
      expect(operations.single.operationType, SyncOperationType.delete);
    },
  );

  test(
    'deleteContact queues delete for remote and not for local contacts',
    () async {
      final local = await repository.createContact(
        firstName: 'Local',
        email: 'local@example.com',
        phone: '1',
      );
      await localDataSource.saveContacts([
        const Contact(id: 'remote_42', remoteId: 42, firstName: 'Remote'),
      ]);

      expect(await repository.deleteContact(local.id), isTrue);
      expect(await operationsFor(local.id), isEmpty);

      expect(await repository.deleteContact('remote_42'), isTrue);
      final operations = await operationsFor('remote_42');
      expect(operations, hasLength(1));
      expect(operations.single.operationType, SyncOperationType.delete);
      expect(operations.single.payload!['id'], 42);
      expect(await repository.deleteContact('remote_42'), isFalse);
      expect(await operationsFor('remote_42'), hasLength(1));
      verifyZeroInteractions(remoteDataSource);
    },
  );
}
