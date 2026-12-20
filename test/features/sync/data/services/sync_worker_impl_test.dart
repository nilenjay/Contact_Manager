import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/core/errors/api_exception.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_local_data_source.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/sync/data/datasources/remote/sync_remote_data_source.dart';
import 'package:contact_manager/features/sync/data/mappers/sync_operation_mapper.dart';
import 'package:contact_manager/features/sync/data/services/sync_worker_impl.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';
import 'package:contact_manager/features/sync/domain/services/retry_backoff_policy.dart';

class MockSyncRemoteDataSource extends Mock implements SyncRemoteDataSource {}

void main() {
  late AppDatabase database;
  late MockSyncRemoteDataSource remote;
  late SyncWorkerImpl worker;
  late DateTime now;

  setUpAll(() {
    registerFallbackValue(<String, dynamic>{});
  });

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    remote = MockSyncRemoteDataSource();
    now = DateTime(2026, 2, 1, 12);
    worker = SyncWorkerImpl(
      database.syncQueueDao,
      database.contactsDao,
      remote,
      now: () => now,
    );
  });

  tearDown(() async {
    await worker.dispose();
    await database.close();
  });

  Future<void> insertContact({
    String id = 'local-1',
    int? remoteId,
    String firstName = 'Ada',
    String lastName = 'Lovelace',
    bool isLocallyCreated = true,
  }) {
    return database.contactsDao.insertContact(
      ContactsCompanion(
        id: Value(id),
        remoteId: Value(remoteId),
        firstName: Value(firstName),
        lastName: Value(lastName),
        isLocallyCreated: Value(isLocallyCreated),
      ),
    );
  }

  Future<void> insertOperation({
    required String id,
    required String contactId,
    required SyncOperationType type,
    required Map<String, dynamic> payload,
    SyncOperationStatus status = SyncOperationStatus.pending,
    int attempts = 0,
    String? lastError,
    DateTime? nextRetryAt,
    DateTime? createdAt,
  }) {
    final timestamp = createdAt ?? DateTime(2026, 1, 1, 10);
    final operation = SyncOperation(
      id: id,
      contactId: contactId,
      operationType: type,
      payload: payload,
      status: status,
      attempts: attempts,
      lastError: lastError,
      nextRetryAt: nextRetryAt,
      createdAt: timestamp,
      updatedAt: timestamp,
    );
    return database.syncQueueDao.insertOperation(
      SyncOperationMapper.toCompanion(operation),
    );
  }

  test('processes create, update, and delete in FIFO order', () async {
    final createPayload = <String, dynamic>{
      'firstName': 'Ada',
      'lastName': 'Lovelace',
      'email': 'ada@example.com',
      'phone': '+1 555 0100',
      'image': null,
    };
    final updatePayload = <String, dynamic>{
      'id': 42,
      'firstName': 'Grace',
      'lastName': 'Hopper',
      'email': 'grace@example.com',
      'phone': '+1 555 0101',
      'image': null,
    };
    final deletePayload = <String, dynamic>{
      'id': 43,
      'firstName': 'Alan',
      'lastName': 'Turing',
      'email': null,
      'phone': null,
      'image': null,
    };

    await insertContact(id: 'local-1');
    await insertOperation(
      id: 'op-1',
      contactId: 'local-1',
      type: SyncOperationType.create,
      payload: createPayload,
      createdAt: DateTime(2026, 1, 1, 10, 0, 1),
    );
    await insertOperation(
      id: 'op-2',
      contactId: 'remote_42',
      type: SyncOperationType.update,
      payload: updatePayload,
      createdAt: DateTime(2026, 1, 1, 10, 0, 2),
    );
    await insertOperation(
      id: 'op-3',
      contactId: 'remote_43',
      type: SyncOperationType.delete,
      payload: deletePayload,
      createdAt: DateTime(2026, 1, 1, 10, 0, 3),
    );

    when(
      () => remote.createContact(createPayload),
    ).thenAnswer((_) async => 209);
    when(
      () => remote.updateContact(42, updatePayload),
    ).thenAnswer((_) async {});
    when(() => remote.deleteContact(43)).thenAnswer((_) async {});

    await worker.processQueue();

    verifyInOrder([
      () => remote.createContact(createPayload),
      () => remote.updateContact(42, updatePayload),
      () => remote.deleteContact(43),
    ]);
    expect(await database.syncQueueDao.getOperationById('op-1'), isNull);
    expect(await database.syncQueueDao.getOperationById('op-2'), isNull);
    expect(await database.syncQueueDao.getOperationById('op-3'), isNull);
  });

  test(
    'keeps local identity and contact data after create acknowledgement',
    () async {
      await insertContact(
        id: 'local-1',
        firstName: 'Ada',
        lastName: 'Lovelace',
        isLocallyCreated: true,
      );
      final payload = <String, dynamic>{
        'firstName': 'Ada',
        'lastName': 'Lovelace',
        'email': null,
        'phone': null,
        'image': null,
      };
      await insertOperation(
        id: 'op-1',
        contactId: 'local-1',
        type: SyncOperationType.create,
        payload: payload,
      );
      when(() => remote.createContact(payload)).thenAnswer((_) async => 209);

      await worker.processQueue();

      final contact = await database.contactsDao.getContactById('local-1');
      expect(contact, isNotNull);
      expect(contact!.id, 'local-1');
      expect(contact.remoteId, 209);
      expect(contact.firstName, 'Ada');
      expect(contact.lastName, 'Lovelace');
      expect(contact.isLocallyCreated, isTrue);
      expect(await database.syncQueueDao.getOperationById('op-1'), isNull);
    },
  );

  test('uses the acknowledged remote id for a subsequent update', () async {
    final localDataSource = ContactsLocalDataSource(database.contactsDao);
    final timestamp = DateTime(2026, 1, 1, 10);
    final created = await localDataSource.createContact(
      Contact(
        id: 'local-1',
        firstName: 'Ada',
        lastName: 'Lovelace',
        email: 'ada@example.com',
        phone: '+1 555 0100',
        isLocallyCreated: true,
        createdAt: timestamp,
        updatedAt: timestamp,
      ),
    );
    when(() => remote.createContact(any())).thenAnswer((_) async => 209);

    await worker.processQueue();

    final synced = await localDataSource.getContactById(created.id);
    expect(synced!.remoteId, 209);

    await localDataSource.updateContact(
      Contact(
        id: created.id,
        remoteId: 209,
        firstName: 'Grace',
        lastName: 'Hopper',
        email: 'grace@example.com',
        phone: '+1 555 0101',
        isLocallyCreated: true,
      ),
    );
    final queued = await database.syncQueueDao.getOperationsForContact(
      created.id,
    );
    expect(queued, hasLength(1));
    expect(queued.single.operationType, 'update');

    final updatePayload = <String, dynamic>{
      'id': 209,
      'firstName': 'Grace',
      'lastName': 'Hopper',
      'email': 'grace@example.com',
      'phone': '+1 555 0101',
      'image': null,
    };
    when(
      () => remote.updateContact(209, updatePayload),
    ).thenAnswer((_) async {});

    await worker.processQueue();

    verify(() => remote.updateContact(209, updatePayload)).called(1);
    expect(
      await database.syncQueueDao.getOperationById(queued.single.id),
      isNull,
    );
  });

  test('dispatches update operations and removes them on success', () async {
    final payload = <String, dynamic>{
      'id': 42,
      'firstName': 'Grace',
      'lastName': 'Hopper',
      'email': null,
      'phone': null,
      'image': null,
    };
    await insertOperation(
      id: 'op-update',
      contactId: 'remote_42',
      type: SyncOperationType.update,
      payload: payload,
    );
    when(() => remote.updateContact(42, payload)).thenAnswer((_) async {});

    await worker.processQueue();

    verify(() => remote.updateContact(42, payload)).called(1);
    expect(await database.syncQueueDao.getOperationById('op-update'), isNull);
  });

  test('dispatches delete operations and removes them on success', () async {
    await insertOperation(
      id: 'op-delete',
      contactId: 'remote_42',
      type: SyncOperationType.delete,
      payload: {'id': 42, 'firstName': 'Ada'},
    );
    when(() => remote.deleteContact(42)).thenAnswer((_) async {});

    await worker.processQueue();

    verify(() => remote.deleteContact(42)).called(1);
    expect(await database.syncQueueDao.getOperationById('op-delete'), isNull);
  });

  test(
    'does not acknowledge an update modified while its request is in flight',
    () async {
      final localDataSource = ContactsLocalDataSource(database.contactsDao);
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
      await localDataSource.updateContact(
        const Contact(
          id: 'remote_1',
          remoteId: 1,
          firstName: 'Original',
          lastName: 'Lovelace',
          email: 'ada@example.com',
          phone: '+1 555 0100',
        ),
      );
      final queued = (await database.syncQueueDao.getOperationsForContact(
        'remote_1',
      )).single;
      final originalPayload = <String, dynamic>{
        'id': 1,
        'firstName': 'Original',
        'lastName': 'Lovelace',
        'email': 'ada@example.com',
        'phone': '+1 555 0100',
        'image': null,
      };
      final request = Completer<void>();
      when(
        () => remote.updateContact(1, originalPayload),
      ).thenAnswer((_) => request.future);

      final processing = worker.processQueue();
      await pumpEventQueue();
      verify(() => remote.updateContact(1, originalPayload)).called(1);

      await localDataSource.updateContact(
        const Contact(
          id: 'remote_1',
          remoteId: 1,
          firstName: 'Newer',
          lastName: 'Edited',
          email: 'newer@example.com',
          phone: '+1 555 0199',
        ),
      );
      request.complete();
      await processing;

      final retained = await database.syncQueueDao.getOperationById(queued.id);
      expect(retained, isNotNull);
      expect(retained!.id, queued.id);
      expect(retained.status, SyncOperationStatus.pending.name);
      final newerPayload = <String, dynamic>{
        'id': 1,
        'firstName': 'Newer',
        'lastName': 'Edited',
        'email': 'newer@example.com',
        'phone': '+1 555 0199',
        'image': null,
      };
      expect(SyncOperationMapper.toDomain(retained).payload, newerPayload);

      when(
        () => remote.updateContact(1, newerPayload),
      ).thenAnswer((_) async {});
      await worker.processQueue();

      verify(() => remote.updateContact(1, newerPayload)).called(1);
      expect(await database.syncQueueDao.getOperationById(queued.id), isNull);
    },
  );

  test(
    'keeps a newer create payload after an in-flight create is edited',
    () async {
      final localDataSource = ContactsLocalDataSource(database.contactsDao);
      await localDataSource.createContact(
        const Contact(
          id: 'local-1',
          firstName: 'Original',
          lastName: 'Lovelace',
          isLocallyCreated: true,
        ),
      );
      final queued = (await database.syncQueueDao.getOperationsForContact(
        'local-1',
      )).single;
      final originalPayload = <String, dynamic>{
        'firstName': 'Original',
        'lastName': 'Lovelace',
        'email': null,
        'phone': null,
        'image': null,
      };
      final request = Completer<int>();
      when(
        () => remote.createContact(originalPayload),
      ).thenAnswer((_) => request.future);

      final processing = worker.processQueue();
      await pumpEventQueue();
      verify(() => remote.createContact(originalPayload)).called(1);

      await localDataSource.updateContact(
        const Contact(
          id: 'local-1',
          firstName: 'Edited',
          lastName: 'Hopper',
          email: 'edited@example.com',
          isLocallyCreated: true,
        ),
      );
      request.complete(209);
      await processing;

      final contact = await localDataSource.getContactById('local-1');
      expect(contact, isNotNull);
      expect(contact!.remoteId, 209);
      expect(contact.firstName, 'Edited');

      final retained = await database.syncQueueDao.getOperationById(queued.id);
      expect(retained, isNotNull);
      expect(retained!.operationType, SyncOperationType.update.name);
      expect(retained.status, SyncOperationStatus.pending.name);
      final retainedPayload = <String, dynamic>{
        'id': 209,
        'firstName': 'Edited',
        'lastName': 'Hopper',
        'email': 'edited@example.com',
        'phone': null,
        'image': null,
      };
      expect(SyncOperationMapper.toDomain(retained).payload, retainedPayload);

      when(
        () => remote.updateContact(209, retainedPayload),
      ).thenAnswer((_) async {});
      await worker.processQueue();

      verify(() => remote.updateContact(209, retainedPayload)).called(1);
      verifyNever(() => remote.createContact(any()));
      expect(await database.syncQueueDao.getOperationById(queued.id), isNull);
    },
  );

  test(
    'acknowledges and removes an unchanged operation after its request completes',
    () async {
      final payload = <String, dynamic>{
        'id': 42,
        'firstName': 'Grace',
        'lastName': 'Hopper',
        'email': null,
        'phone': null,
        'image': null,
      };
      await insertOperation(
        id: 'op-update',
        contactId: 'remote_42',
        type: SyncOperationType.update,
        payload: payload,
      );
      final request = Completer<void>();
      when(
        () => remote.updateContact(42, payload),
      ).thenAnswer((_) => request.future);

      final processing = worker.processQueue();
      await pumpEventQueue();
      verify(() => remote.updateContact(42, payload)).called(1);
      expect(
        await database.syncQueueDao.getOperationById('op-update'),
        isNotNull,
      );

      request.complete();
      await processing;

      expect(await database.syncQueueDao.getOperationById('op-update'), isNull);
    },
  );

  test('processes remote operations one at a time in order', () async {
    await insertOperation(
      id: 'op-1',
      contactId: 'remote_1',
      type: SyncOperationType.delete,
      payload: {'id': 1},
      createdAt: DateTime(2026, 1, 1, 10, 0, 1),
    );
    await insertOperation(
      id: 'op-2',
      contactId: 'remote_2',
      type: SyncOperationType.delete,
      payload: {'id': 2},
      createdAt: DateTime(2026, 1, 1, 10, 0, 2),
    );
    final firstRequest = Completer<void>();
    when(() => remote.deleteContact(1)).thenAnswer((_) => firstRequest.future);
    when(() => remote.deleteContact(2)).thenAnswer((_) async {});

    final processing = worker.processQueue();
    await pumpEventQueue();

    verify(() => remote.deleteContact(1)).called(1);
    verifyNever(() => remote.deleteContact(2));

    firstRequest.complete();
    await processing;

    verify(() => remote.deleteContact(2)).called(1);
  });

  test(
    'keeps a failed operation and stops processing later operations',
    () async {
      await insertOperation(
        id: 'op-1',
        contactId: 'remote_1',
        type: SyncOperationType.update,
        payload: {'id': 1},
        createdAt: DateTime(2026, 1, 1, 10, 0, 1),
      );
      await insertOperation(
        id: 'op-2',
        contactId: 'remote_2',
        type: SyncOperationType.delete,
        payload: {'id': 2},
        createdAt: DateTime(2026, 1, 1, 10, 0, 2),
      );
      when(() => remote.updateContact(1, any())).thenThrow(
        const ApiException(
          message: 'Request failed with status 500.',
          type: ApiErrorType.badResponse,
          statusCode: 500,
        ),
      );
      when(() => remote.deleteContact(2)).thenAnswer((_) async {});

      await worker.processQueue();

      final failed = await database.syncQueueDao.getOperationById('op-1');
      expect(failed, isNotNull);
      expect(failed!.status, SyncOperationStatus.failed.name);
      expect(failed.attempts, 1);
      expect(failed.lastError, 'Request failed with status 500.');
      expect(failed.nextRetryAt, now.add(const Duration(seconds: 30)));
      expect(failed.updatedAt, now);
      final later = await database.syncQueueDao.getOperationById('op-2');
      expect(later!.status, SyncOperationStatus.pending.name);
      expect(later.attempts, 0);
      verifyNever(() => remote.deleteContact(2));
    },
  );

  test('handles an empty queue without remote calls', () async {
    await worker.processQueue();

    verifyZeroInteractions(remote);
    expect(await database.syncQueueDao.getProcessableOperations(), isEmpty);
  });

  test('concurrent triggers return the active processing pass', () async {
    await insertOperation(
      id: 'op-1',
      contactId: 'remote_1',
      type: SyncOperationType.delete,
      payload: {'id': 1},
    );
    final request = Completer<void>();
    when(() => remote.deleteContact(1)).thenAnswer((_) => request.future);

    final first = worker.processQueue();
    final second = worker.processQueue();
    expect(identical(first, second), isTrue);
    await pumpEventQueue();
    verify(() => remote.deleteContact(1)).called(1);

    request.complete();
    await Future.wait([first, second]);

    expect(await database.syncQueueDao.getOperationById('op-1'), isNull);
    verifyNever(() => remote.deleteContact(1));
  });

  test('a later trigger retries a previously failed operation', () async {
    await insertOperation(
      id: 'op-1',
      contactId: 'remote_42',
      type: SyncOperationType.delete,
      payload: {'id': 42},
    );
    var failNext = true;
    when(() => remote.deleteContact(42)).thenAnswer((_) async {
      if (failNext) {
        failNext = false;
        throw const ApiException(
          message: 'Unable to reach the server. Check your connection.',
          type: ApiErrorType.network,
        );
      }
    });

    await worker.processQueue();
    final failed = await database.syncQueueDao.getOperationById('op-1');
    expect(failed!.status, SyncOperationStatus.failed.name);
    expect(failed.attempts, 1);
    expect(failed.nextRetryAt, now.add(const Duration(seconds: 30)));

    now = now.add(const Duration(seconds: 30));
    await worker.processQueue();

    expect(await database.syncQueueDao.getOperationById('op-1'), isNull);
    verify(() => remote.deleteContact(42)).called(2);
  });

  test(
    'skips failed operations before their retry deadline but processes due work',
    () async {
      await insertOperation(
        id: 'op-future',
        contactId: 'remote_1',
        type: SyncOperationType.delete,
        payload: {'id': 1},
        status: SyncOperationStatus.failed,
        attempts: 1,
        lastError: 'Temporary failure',
        nextRetryAt: now.add(const Duration(seconds: 30)),
        createdAt: DateTime(2026, 1, 1, 10, 0, 1),
      );
      await insertOperation(
        id: 'op-pending',
        contactId: 'remote_2',
        type: SyncOperationType.delete,
        payload: {'id': 2},
        createdAt: DateTime(2026, 1, 1, 10, 0, 2),
      );
      when(() => remote.deleteContact(2)).thenAnswer((_) async {});

      await worker.processQueue();

      verifyNever(() => remote.deleteContact(1));
      verify(() => remote.deleteContact(2)).called(1);
      final failed = await database.syncQueueDao.getOperationById('op-future');
      expect(failed!.status, SyncOperationStatus.failed.name);
      expect(failed.attempts, 1);
      expect(failed.nextRetryAt, now.add(const Duration(seconds: 30)));
      expect(
        await database.syncQueueDao.getOperationById('op-pending'),
        isNull,
      );
    },
  );

  test(
    'blocks later pending operations for the same contact behind a future retry deadline',
    () async {
      final updatePayload = <String, dynamic>{'id': 1, 'firstName': 'First'};
      await insertOperation(
        id: 'op-failed',
        contactId: 'remote_1',
        type: SyncOperationType.update,
        payload: updatePayload,
        status: SyncOperationStatus.failed,
        attempts: 1,
        lastError: 'Temporary failure',
        nextRetryAt: now.add(const Duration(seconds: 30)),
        createdAt: DateTime(2026, 1, 1, 10, 0, 1),
      );
      await insertOperation(
        id: 'op-pending-same',
        contactId: 'remote_1',
        type: SyncOperationType.delete,
        payload: {'id': 1},
        createdAt: DateTime(2026, 1, 1, 10, 0, 2),
      );
      when(
        () => remote.updateContact(1, updatePayload),
      ).thenAnswer((_) async {});
      when(() => remote.deleteContact(1)).thenAnswer((_) async {});

      await worker.processQueue();

      verifyNever(() => remote.updateContact(1, updatePayload));
      verifyNever(() => remote.deleteContact(1));

      now = now.add(const Duration(seconds: 30));
      await worker.processQueue();

      verifyInOrder([
        () => remote.updateContact(1, updatePayload),
        () => remote.deleteContact(1),
      ]);
      expect(await database.syncQueueDao.getOperationById('op-failed'), isNull);
      expect(
        await database.syncQueueDao.getOperationById('op-pending-same'),
        isNull,
      );
    },
  );

  test(
    'applies exponential backoff on consecutive failures and waits for the deadline',
    () async {
      await insertOperation(
        id: 'op-1',
        contactId: 'remote_42',
        type: SyncOperationType.delete,
        payload: {'id': 42},
      );
      when(() => remote.deleteContact(42)).thenThrow(
        const ApiException(
          message: 'Server unavailable.',
          type: ApiErrorType.network,
        ),
      );

      await worker.processQueue();
      var failed = await database.syncQueueDao.getOperationById('op-1');
      expect(failed!.attempts, 1);
      expect(failed.nextRetryAt, now.add(const Duration(seconds: 30)));
      expect(failed.lastError, 'Server unavailable.');

      await worker.processQueue();
      failed = await database.syncQueueDao.getOperationById('op-1');
      expect(failed!.attempts, 1);
      verify(() => remote.deleteContact(42)).called(1);

      now = now.add(const Duration(seconds: 30));
      await worker.processQueue();
      failed = await database.syncQueueDao.getOperationById('op-1');
      expect(failed!.attempts, 2);
      expect(failed.nextRetryAt, now.add(const Duration(minutes: 1)));
      verify(() => remote.deleteContact(42)).called(1);

      now = now.add(const Duration(seconds: 59));
      await worker.processQueue();
      verifyNever(() => remote.deleteContact(42));

      now = now.add(const Duration(seconds: 1));
      await worker.processQueue();
      failed = await database.syncQueueDao.getOperationById('op-1');
      expect(failed!.attempts, 3);
      expect(failed.nextRetryAt, now.add(const Duration(minutes: 2)));
      verify(() => remote.deleteContact(42)).called(1);
    },
  );

  test('uses the configured retry policy and caps the delay', () async {
    await worker.dispose();
    worker = SyncWorkerImpl(
      database.syncQueueDao,
      database.contactsDao,
      remote,
      retryPolicy: const RetryBackoffPolicy(
        baseDelay: Duration(seconds: 5),
        multiplier: 3,
        maxDelay: Duration(seconds: 20),
      ),
      now: () => now,
    );
    await insertOperation(
      id: 'op-1',
      contactId: 'remote_42',
      type: SyncOperationType.delete,
      payload: {'id': 42},
    );
    when(() => remote.deleteContact(42)).thenThrow(
      const ApiException(message: 'Offline', type: ApiErrorType.network),
    );

    await worker.processQueue();
    var failed = await database.syncQueueDao.getOperationById('op-1');
    expect(failed!.nextRetryAt, now.add(const Duration(seconds: 5)));

    now = now.add(const Duration(seconds: 5));
    await worker.processQueue();
    failed = await database.syncQueueDao.getOperationById('op-1');
    expect(failed!.nextRetryAt, now.add(const Duration(seconds: 15)));

    now = now.add(const Duration(seconds: 15));
    await worker.processQueue();
    failed = await database.syncQueueDao.getOperationById('op-1');
    expect(failed!.nextRetryAt, now.add(const Duration(seconds: 20)));
  });

  test('records unexpected exceptions on the failed operation', () async {
    await insertOperation(
      id: 'op-1',
      contactId: 'remote_42',
      type: SyncOperationType.delete,
      payload: {'id': 42},
    );
    when(() => remote.deleteContact(42)).thenThrow(StateError('boom'));

    await worker.processQueue();

    final failed = await database.syncQueueDao.getOperationById('op-1');
    expect(failed!.status, SyncOperationStatus.failed.name);
    expect(failed.attempts, 1);
    expect(failed.lastError, contains('boom'));
  });

  test(
    'records malformed queued rows as failed without remote calls',
    () async {
      await database.syncQueueDao.insertOperation(
        SyncQueueCompanion(
          id: const Value('op-bad'),
          contactId: const Value('remote_42'),
          operationType: const Value('upsert'),
          payload: const Value('{"id":42}'),
          status: const Value('pending'),
        ),
      );

      await worker.processQueue();

      final failed = await database.syncQueueDao.getOperationById('op-bad');
      expect(failed!.status, SyncOperationStatus.failed.name);
      expect(failed.attempts, 1);
      expect(failed.lastError, contains('Unknown sync operation type'));
      verifyZeroInteractions(remote);
    },
  );

  test(
    'fails operations missing a valid remote id without remote calls',
    () async {
      await insertOperation(
        id: 'op-1',
        contactId: 'remote_42',
        type: SyncOperationType.update,
        payload: {'firstName': 'Ada'},
      );

      await worker.processQueue();

      final failed = await database.syncQueueDao.getOperationById('op-1');
      expect(failed!.status, SyncOperationStatus.failed.name);
      expect(failed.lastError, 'Sync payload is missing a valid remote id.');
      verifyZeroInteractions(remote);
    },
  );

  test('disposal waits for the active operation and stops the pass', () async {
    await insertOperation(
      id: 'op-1',
      contactId: 'remote_1',
      type: SyncOperationType.delete,
      payload: {'id': 1},
      createdAt: DateTime(2026, 1, 1, 10, 0, 1),
    );
    await insertOperation(
      id: 'op-2',
      contactId: 'remote_2',
      type: SyncOperationType.delete,
      payload: {'id': 2},
      createdAt: DateTime(2026, 1, 1, 10, 0, 2),
    );
    final request = Completer<void>();
    when(() => remote.deleteContact(1)).thenAnswer((_) => request.future);
    when(() => remote.deleteContact(2)).thenAnswer((_) async {});

    final processing = worker.processQueue();
    await pumpEventQueue();
    verify(() => remote.deleteContact(1)).called(1);

    final disposing = worker.dispose();
    request.complete();
    await processing;
    await disposing;

    verifyNever(() => remote.deleteContact(2));
    expect(await database.syncQueueDao.getOperationById('op-1'), isNull);
    expect(await database.syncQueueDao.getOperationById('op-2'), isNotNull);
    await worker.processQueue();
    verifyNever(() => remote.deleteContact(2));
  });
}
