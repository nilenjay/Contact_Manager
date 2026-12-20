import 'dart:async';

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
import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/sync/data/datasources/remote/sync_remote_data_source.dart';
import 'package:contact_manager/features/sync/data/mappers/sync_operation_mapper.dart';
import 'package:contact_manager/features/sync/data/services/sync_worker_impl.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';
import 'package:contact_manager/features/sync/domain/services/connectivity_monitor.dart';
import 'package:contact_manager/features/sync/domain/services/sync_coordinator.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_handler.dart';

class MockContactsRemoteDataSource extends Mock
    implements ContactsRemoteDataSource {}

class MockSyncRetryHandler extends Mock implements SyncRetryHandler {}

class MockSyncRemoteDataSource extends Mock implements SyncRemoteDataSource {}

class MockConnectivityMonitor extends Mock implements ConnectivityMonitor {}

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

  test(
    'coalescing a failed local create resets retry metadata to pending',
    () async {
      final created = await repository.createContact(
        firstName: 'Ada',
        email: 'ada@example.com',
        phone: '1',
      );
      final operation = (await operationsFor(created.id)).single;
      await database.syncQueueDao.updateOperationRetryMetadata(
        operation.id,
        status: SyncOperationStatus.failed,
        attempts: 3,
        nextRetryAt: DateTime(2026, 2, 1, 12, 10),
        lastError: 'Server unavailable.',
        updatedAt: DateTime(2026, 2, 1, 12),
      );

      await repository.updateContact(
        Contact(id: created.id, firstName: 'Grace', email: 'grace@example.com'),
      );

      final operations = await operationsFor(created.id);
      expect(operations, hasLength(1));
      final updated = operations.single;
      expect(updated.id, operation.id);
      expect(updated.operationType, SyncOperationType.create);
      expect(updated.status, SyncOperationStatus.pending);
      expect(updated.attempts, 0);
      expect(updated.nextRetryAt, isNull);
      expect(updated.lastError, isNull);
      expect(updated.payload!['firstName'], 'Grace');
    },
  );

  test('derives contact sync status from queue rows until recovery', () async {
    final created = await repository.createContact(
      firstName: 'Ada',
      email: 'ada@example.com',
      phone: '1',
    );
    final emissions = <ContactSyncStatus>[];
    final subscription = repository
        .watchContactSyncStatus(created.id)
        .listen(emissions.add);
    addTearDown(subscription.cancel);
    await pumpEventQueue();

    expect(emissions.last.state, ContactSyncState.pending);
    expect(emissions.last.operationType, SyncOperationType.create);
    expect(emissions.last.attempts, 0);
    final globalPending = await repository.watchSyncStatuses().first;
    expect(globalPending[created.id]?.state, ContactSyncState.pending);

    final operation = (await operationsFor(created.id)).single;
    final retryAt = DateTime(2026, 2, 1, 12, 2);
    await database.syncQueueDao.updateOperationRetryMetadata(
      operation.id,
      status: SyncOperationStatus.failed,
      attempts: 2,
      nextRetryAt: retryAt,
      lastError: 'Server unavailable.',
      updatedAt: DateTime(2026, 2, 1, 12),
    );
    await pumpEventQueue();

    expect(emissions.last.state, ContactSyncState.failed);
    expect(emissions.last.attempts, 2);
    expect(emissions.last.lastError, 'Server unavailable.');
    expect(emissions.last.nextRetryAt, retryAt);
    final globalFailed = await repository.watchSyncStatuses().first;
    expect(globalFailed[created.id]?.state, ContactSyncState.failed);

    await database.syncQueueDao.deleteOperationById(operation.id);
    await pumpEventQueue();

    expect(emissions.last.state, ContactSyncState.synced);
    expect(emissions.last.operationType, isNull);
    expect(await repository.watchSyncStatuses().first, isEmpty);
    final detailSynced = await repository
        .watchContactSyncStatus(created.id)
        .first;
    expect(detailSynced.state, ContactSyncState.synced);
  });

  test('global sync statuses group rows for multiple contacts', () async {
    final first = await repository.createContact(
      firstName: 'Ada',
      email: 'ada@example.com',
      phone: '1',
    );
    final second = await repository.createContact(
      firstName: 'Grace',
      email: 'grace@example.com',
      phone: '2',
    );
    final secondOperation = (await operationsFor(second.id)).single;
    await database.syncQueueDao.updateOperationRetryMetadata(
      secondOperation.id,
      status: SyncOperationStatus.failed,
      attempts: 1,
      lastError: 'Temporary failure.',
      nextRetryAt: DateTime(2026, 2, 1, 12, 0, 30),
      updatedAt: DateTime(2026, 2, 1, 12),
    );

    final statuses = await repository.watchSyncStatuses().first;

    expect(statuses.keys, containsAll([first.id, second.id]));
    expect(statuses[first.id]?.state, ContactSyncState.pending);
    expect(statuses[second.id]?.state, ContactSyncState.failed);
    expect(statuses[second.id]?.operationType, SyncOperationType.create);
  });

  test('reports manual retry as unavailable without a handler', () async {
    expect(
      await repository.retrySyncForContact('local-1'),
      SyncRetryOutcome.unavailable,
    );
  });

  test('delegates manual retry to the sync retry handler', () async {
    final handler = MockSyncRetryHandler();
    final retryRepository = ContactsRepositoryImpl(
      remoteDataSource,
      localDataSource,
      syncRetryHandler: handler,
    );
    when(
      () => handler.retryContact('local-1'),
    ).thenAnswer((_) async => SyncRetryOutcome.retried);
    when(
      () => handler.retryContact('local-2'),
    ).thenAnswer((_) async => SyncRetryOutcome.offline);
    when(
      () => handler.retryContact('local-3'),
    ).thenAnswer((_) async => SyncRetryOutcome.nothingToRetry);

    expect(
      await retryRepository.retrySyncForContact('local-1'),
      SyncRetryOutcome.retried,
    );
    expect(
      await retryRepository.retrySyncForContact('local-2'),
      SyncRetryOutcome.offline,
    );
    expect(
      await retryRepository.retrySyncForContact('local-3'),
      SyncRetryOutcome.nothingToRetry,
    );
    verify(() => handler.retryContact('local-1')).called(1);
    verify(() => handler.retryContact('local-2')).called(1);
    verify(() => handler.retryContact('local-3')).called(1);
  });

  test('maps retry handler errors to an unavailable outcome', () async {
    final handler = MockSyncRetryHandler();
    final retryRepository = ContactsRepositoryImpl(
      remoteDataSource,
      localDataSource,
      syncRetryHandler: handler,
    );
    when(
      () => handler.retryContact('local-1'),
    ).thenAnswer((_) async => throw const CacheFailure('failed'));
    when(
      () => handler.retryContact('local-2'),
    ).thenAnswer((_) async => throw Exception('boom'));

    expect(
      await retryRepository.retrySyncForContact('local-1'),
      SyncRetryOutcome.unavailable,
    );
    expect(
      await retryRepository.retrySyncForContact('local-2'),
      SyncRetryOutcome.unavailable,
    );
  });

  group('online mutation sync trigger integration', () {
    late MockSyncRemoteDataSource syncRemote;
    late MockConnectivityMonitor monitor;
    late StreamController<bool> connectivityEvents;
    late DateTime now;
    late SyncWorkerImpl worker;
    late SyncCoordinator coordinator;
    late ContactsRepositoryImpl wiredRepository;

    setUpAll(() {
      registerFallbackValue(<String, dynamic>{});
    });

    setUp(() {
      syncRemote = MockSyncRemoteDataSource();
      monitor = MockConnectivityMonitor();
      connectivityEvents = StreamController<bool>();
      now = DateTime(2026, 2, 1, 12);
      when(
        () => monitor.onConnectivityChanged,
      ).thenAnswer((_) => connectivityEvents.stream);
      worker = SyncWorkerImpl(
        database.syncQueueDao,
        database.contactsDao,
        syncRemote,
        now: () => now,
      );
      coordinator = SyncCoordinator(
        monitor,
        worker,
        retryQueue: database.syncQueueDao,
        now: () => now,
        createTimer: (_, _) => Timer(Duration.zero, () {}),
      );
      wiredRepository = ContactsRepositoryImpl(
        remoteDataSource,
        localDataSource,
        syncRetryHandler: coordinator,
        onLocalMutation: coordinator.notifyQueueChanged,
      );
    });

    tearDown(() async {
      await coordinator.dispose();
      await connectivityEvents.close();
    });

    test(
      'create, update, and delete while online trigger synchronization',
      () async {
        when(monitor.checkConnectivity).thenAnswer((_) async => true);
        when(
          () => syncRemote.createContact(any()),
        ).thenAnswer((_) async => 209);
        when(
          () => syncRemote.updateContact(209, any()),
        ).thenAnswer((_) async {});
        when(() => syncRemote.deleteContact(209)).thenAnswer((_) async {});

        await coordinator.start();
        await pumpEventQueue();
        verifyZeroInteractions(syncRemote);

        final created = await wiredRepository.createContact(
          firstName: 'Ada',
          lastName: 'Lovelace',
          email: 'ada@example.com',
          phone: '+1 555 0100',
        );
        await pumpEventQueue();

        verify(() => syncRemote.createContact(any())).called(1);
        final afterCreate = await wiredRepository.getContactById(created.id);
        expect(afterCreate!.remoteId, 209);

        await wiredRepository.updateContact(
          Contact(
            id: created.id,
            firstName: 'Ada',
            lastName: 'Byron',
            email: 'ada.byron@example.com',
            phone: '+1 555 0199',
          ),
        );
        await pumpEventQueue();

        verify(() => syncRemote.updateContact(209, any())).called(1);

        expect(await wiredRepository.deleteContact(created.id), isTrue);
        await pumpEventQueue();

        verify(() => syncRemote.deleteContact(209)).called(1);
        expect(await operationsFor(created.id), isEmpty);
      },
    );

    test(
      'offline mutations do not hit remote until connectivity is restored',
      () async {
        when(monitor.checkConnectivity).thenAnswer((_) async => false);
        when(
          () => syncRemote.createContact(any()),
        ).thenAnswer((_) async => 210);
        when(
          () => syncRemote.updateContact(42, any()),
        ).thenAnswer((_) async {});
        when(() => syncRemote.deleteContact(43)).thenAnswer((_) async {});

        await localDataSource.saveContacts([
          const Contact(id: 'remote_42', remoteId: 42, firstName: 'Grace'),
          const Contact(id: 'remote_43', remoteId: 43, firstName: 'Alan'),
        ]);
        await coordinator.start();
        await pumpEventQueue();

        final created = await wiredRepository.createContact(
          firstName: 'Ada',
          email: 'ada@example.com',
          phone: '+1 555 0100',
        );
        await wiredRepository.updateContact(
          const Contact(id: 'remote_42', firstName: 'Grace Edited'),
        );
        await wiredRepository.deleteContact('remote_43');
        await pumpEventQueue();

        verifyZeroInteractions(syncRemote);

        connectivityEvents.add(true);
        await pumpEventQueue();

        verify(() => syncRemote.createContact(any())).called(1);
        verify(() => syncRemote.updateContact(42, any())).called(1);
        verify(() => syncRemote.deleteContact(43)).called(1);
        expect(await operationsFor(created.id), isEmpty);
        expect(await operationsFor('remote_42'), isEmpty);
        expect(await operationsFor('remote_43'), isEmpty);
      },
    );

    test(
      'mutation queued during an active pass runs in a sequential follow-up pass',
      () async {
        when(monitor.checkConnectivity).thenAnswer((_) async => true);
        final firstRequest = Completer<int>();
        var activeRequests = 0;
        var maxConcurrentRequests = 0;

        when(() => syncRemote.createContact(any())).thenAnswer((_) async {
          activeRequests++;
          if (activeRequests > maxConcurrentRequests) {
            maxConcurrentRequests = activeRequests;
          }
          try {
            if (!firstRequest.isCompleted) {
              return await firstRequest.future;
            }
            return 212;
          } finally {
            activeRequests--;
          }
        });
        when(
          () => syncRemote.updateContact(10, any()),
        ).thenAnswer((_) async {});

        await localDataSource.saveContacts([
          const Contact(id: 'remote_10', remoteId: 10, firstName: 'Grace'),
        ]);
        await coordinator.start();
        await pumpEventQueue();

        final first = await wiredRepository.createContact(
          firstName: 'First',
          email: 'first@example.com',
          phone: '+1 555 0101',
        );
        await pumpEventQueue();
        verify(() => syncRemote.createContact(any())).called(1);

        // Rapidly queue both an update and a second create while pass 1 is in flight.
        await wiredRepository.updateContact(
          const Contact(id: 'remote_10', firstName: 'Grace Updated'),
        );
        final second = await wiredRepository.createContact(
          firstName: 'Second',
          email: 'second@example.com',
          phone: '+1 555 0102',
        );
        await pumpEventQueue();

        // No overlapping request starts while firstRequest is still pending.
        verifyNever(() => syncRemote.updateContact(10, any()));
        verifyNever(() => syncRemote.createContact(any()));

        firstRequest.complete(211);
        await pumpEventQueue();

        expect(maxConcurrentRequests, 1);
        verify(() => syncRemote.updateContact(10, any())).called(1);
        verify(() => syncRemote.createContact(any())).called(1);
        expect(await operationsFor(first.id), isEmpty);
        expect(await operationsFor('remote_10'), isEmpty);
        expect(await operationsFor(second.id), isEmpty);
      },
    );

    test(
      'online mutation does not bypass failed retry deadlines or per-contact FIFO order',
      () async {
        when(monitor.checkConnectivity).thenAnswer((_) async => true);
        await localDataSource.saveContacts([
          const Contact(id: 'remote_1', remoteId: 1, firstName: 'Ada'),
          const Contact(id: 'remote_2', remoteId: 2, firstName: 'Grace'),
        ]);
        await database.syncQueueDao.insertOperation(
          SyncQueueCompanion(
            id: const Value('op-failed-1'),
            contactId: const Value('remote_1'),
            operationType: Value(SyncOperationType.update.name),
            payload: const Value('{"id":1,"firstName":"FailedEdit"}'),
            status: Value(SyncOperationStatus.failed.name),
            attempts: const Value(1),
            lastError: const Value('Server error'),
            nextRetryAt: Value(now.add(const Duration(seconds: 30))),
            createdAt: Value(now.subtract(const Duration(minutes: 2))),
            updatedAt: Value(now.subtract(const Duration(minutes: 2))),
          ),
        );
        await database.syncQueueDao.insertOperation(
          SyncQueueCompanion(
            id: const Value('op-pending-1'),
            contactId: const Value('remote_1'),
            operationType: Value(SyncOperationType.delete.name),
            payload: const Value('{"id":1}'),
            status: Value(SyncOperationStatus.pending.name),
            createdAt: Value(now.subtract(const Duration(minutes: 1))),
            updatedAt: Value(now.subtract(const Duration(minutes: 1))),
          ),
        );
        when(() => syncRemote.updateContact(2, any())).thenAnswer((_) async {});

        await coordinator.start();
        await pumpEventQueue();
        verifyNever(() => syncRemote.updateContact(1, any()));
        verifyNever(() => syncRemote.deleteContact(1));

        // Queue a new update for an unrelated contact while online.
        await wiredRepository.updateContact(
          const Contact(id: 'remote_2', firstName: 'Grace Updated'),
        );
        await pumpEventQueue();

        // Unrelated contact syncs immediately, while failed remote_1 and its later pending op wait.
        verify(() => syncRemote.updateContact(2, any())).called(1);
        verifyNever(() => syncRemote.updateContact(1, any()));
        verifyNever(() => syncRemote.deleteContact(1));
        expect(await operationsFor('remote_1'), hasLength(2));
        expect(await operationsFor('remote_2'), isEmpty);
      },
    );
  });
}
