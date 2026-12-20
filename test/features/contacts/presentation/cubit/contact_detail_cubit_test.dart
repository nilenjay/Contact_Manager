import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/contacts/presentation/cubit/contact_detail_cubit.dart';
import 'package:contact_manager/features/contacts/presentation/cubit/contact_detail_state.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_handler.dart';

class MockContactsRepository extends Mock implements ContactsRepository {}

Future<ContactDetailLoaded> waitForLoaded(
  ContactDetailCubit cubit,
  bool Function(ContactDetailLoaded state) predicate,
) async {
  final current = cubit.state;
  if (current is ContactDetailLoaded && predicate(current)) return current;
  return cubit.stream
      .firstWhere((state) => state is ContactDetailLoaded && predicate(state))
      .then((state) => state as ContactDetailLoaded)
      .timeout(const Duration(seconds: 2));
}

void main() {
  late MockContactsRepository repository;

  setUp(() {
    repository = MockContactsRepository();
    when(
      () => repository.watchContactSyncStatus(any()),
    ).thenAnswer((_) => Stream.value(const ContactSyncStatus.synced()));
  });

  test('loads contact successfully by local id', () async {
    const contact = Contact(
      id: 'remote_1',
      remoteId: 1,
      firstName: 'Ada',
      lastName: 'Lovelace',
      email: 'ada@example.com',
      phone: '+1 555 0100',
    );
    when(
      () => repository.getContactById('remote_1'),
    ).thenAnswer((_) async => contact);

    final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
    addTearDown(cubit.close);

    expect(cubit.state, isA<ContactDetailInitial>());

    final streamExpectation = expectLater(
      cubit.stream,
      emitsInOrder([isA<ContactDetailLoading>(), isA<ContactDetailLoaded>()]),
    );

    await cubit.loadContact();
    await streamExpectation;

    expect((cubit.state as ContactDetailLoaded).contact, same(contact));
    verify(() => repository.getContactById('remote_1')).called(1);
  });

  test('emits not found when contact does not exist', () async {
    when(
      () => repository.getContactById('missing-id'),
    ).thenAnswer((_) async => null);

    final cubit = ContactDetailCubit(repository, contactId: 'missing-id');
    addTearDown(cubit.close);

    await cubit.loadContact();

    expect(cubit.state, isA<ContactDetailNotFound>());
    verify(() => repository.getContactById('missing-id')).called(1);
  });

  test('emits error on repository failure and retries', () async {
    const contact = Contact(
      id: 'local-uuid',
      firstName: 'Grace',
      lastName: 'Hopper',
      isLocallyCreated: true,
    );
    var attempts = 0;
    when(() => repository.getContactById('local-uuid')).thenAnswer((_) async {
      attempts++;
      if (attempts == 1) {
        throw const CacheFailure('Local read failed');
      }
      return contact;
    });

    final cubit = ContactDetailCubit(repository, contactId: 'local-uuid');
    addTearDown(cubit.close);

    await cubit.loadContact();
    expect(cubit.state, isA<ContactDetailError>());
    expect(
      (cubit.state as ContactDetailError).failure.message,
      'Local read failed',
    );

    await cubit.retry();
    expect(cubit.state, isA<ContactDetailLoaded>());
    expect((cubit.state as ContactDetailLoaded).contact, same(contact));
    expect(attempts, 2);
  });

  test('emits not found immediately for blank contact id', () async {
    final cubit = ContactDetailCubit(repository, contactId: '   ');
    addTearDown(cubit.close);

    await cubit.loadContact();

    expect(cubit.state, isA<ContactDetailNotFound>());
    verifyZeroInteractions(repository);
  });

  group('deleteContact', () {
    const existing = Contact(
      id: 'remote_1',
      remoteId: 1,
      firstName: 'Ada',
      lastName: 'Lovelace',
    );

    test('deletes contact and emits deleting then deleted state', () async {
      when(
        () => repository.getContactById('remote_1'),
      ).thenAnswer((_) async => existing);
      when(
        () => repository.deleteContact('remote_1'),
      ).thenAnswer((_) async => true);

      final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
      addTearDown(cubit.close);
      await cubit.loadContact();

      final expectation = expectLater(
        cubit.stream,
        emitsInOrder([
          isA<ContactDetailLoaded>().having(
            (s) => s.isDeleting,
            'isDeleting',
            isTrue,
          ),
          isA<ContactDetailDeleted>(),
        ]),
      );

      await cubit.deleteContact();
      await expectation;
      verify(() => repository.deleteContact('remote_1')).called(1);
    });

    test(
      'preserves loaded contact with deleteFailure when delete fails',
      () async {
        when(
          () => repository.getContactById('remote_1'),
        ).thenAnswer((_) async => existing);
        when(
          () => repository.deleteContact('remote_1'),
        ).thenThrow(const CacheFailure('Delete failed'));

        final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
        addTearDown(cubit.close);
        await cubit.loadContact();

        await cubit.deleteContact();

        expect(cubit.state, isA<ContactDetailLoaded>());
        final loaded = cubit.state as ContactDetailLoaded;
        expect(loaded.contact, same(existing));
        expect(loaded.isDeleting, isFalse);
        expect(loaded.deleteFailure?.message, 'Delete failed');
      },
    );

    test('prevents duplicate concurrent delete requests', () async {
      final completer = Completer<bool>();
      when(
        () => repository.getContactById('remote_1'),
      ).thenAnswer((_) async => existing);
      when(
        () => repository.deleteContact('remote_1'),
      ).thenAnswer((_) => completer.future);

      final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
      addTearDown(cubit.close);
      await cubit.loadContact();

      final first = cubit.deleteContact();
      await cubit.deleteContact();

      verify(() => repository.deleteContact('remote_1')).called(1);

      completer.complete(true);
      await first;
      expect(cubit.state, isA<ContactDetailDeleted>());
    });

    test('emits not found when contact is already missing', () async {
      when(
        () => repository.getContactById('remote_1'),
      ).thenAnswer((_) async => existing);
      when(
        () => repository.deleteContact('remote_1'),
      ).thenAnswer((_) async => false);

      final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
      addTearDown(cubit.close);
      await cubit.loadContact();

      await cubit.deleteContact();

      expect(cubit.state, isA<ContactDetailNotFound>());
    });

    test('does not emit after cubit is closed', () async {
      final completer = Completer<bool>();
      when(
        () => repository.getContactById('remote_1'),
      ).thenAnswer((_) async => existing);
      when(
        () => repository.deleteContact('remote_1'),
      ).thenAnswer((_) => completer.future);

      final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
      await cubit.loadContact();

      final deleteFuture = cubit.deleteContact();
      await cubit.close();

      completer.complete(true);
      await deleteFuture;
      expect(cubit.isClosed, isTrue);
    });
  });

  group('sync status and retry', () {
    const existing = Contact(
      id: 'remote_1',
      remoteId: 1,
      firstName: 'Ada',
      lastName: 'Lovelace',
    );
    final failedStatus = ContactSyncStatus(
      state: ContactSyncState.failed,
      operationType: SyncOperationType.update,
      attempts: 2,
      lastError: 'Server unavailable.',
      nextRetryAt: DateTime(2026, 2, 1, 12, 2),
    );

    test('updates the loaded state from the sync status stream', () async {
      final syncStream = StreamController<ContactSyncStatus>();
      addTearDown(syncStream.close);
      when(
        () => repository.getContactById('remote_1'),
      ).thenAnswer((_) async => existing);
      when(
        () => repository.watchContactSyncStatus('remote_1'),
      ).thenAnswer((_) => syncStream.stream);
      final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
      addTearDown(cubit.close);

      await cubit.loadContact();
      expect(
        (cubit.state as ContactDetailLoaded).syncStatus.state,
        ContactSyncState.synced,
      );

      syncStream.add(failedStatus);
      final failed = await waitForLoaded(
        cubit,
        (state) => state.syncStatus.isFailed,
      );
      expect(failed.syncStatus, failedStatus);

      syncStream.add(
        const ContactSyncStatus(
          state: ContactSyncState.pending,
          operationType: SyncOperationType.update,
        ),
      );
      final pending = await waitForLoaded(
        cubit,
        (state) => state.syncStatus.isPending,
      );
      expect(pending.syncStatus.operationType, SyncOperationType.update);

      syncStream.add(const ContactSyncStatus.synced());
      final synced = await waitForLoaded(
        cubit,
        (state) => state.syncStatus.isSynced,
      );
      expect(synced.syncStatus.isSynced, isTrue);
    });

    test('reloading the same contact preserves its sync status', () async {
      when(
        () => repository.getContactById('remote_1'),
      ).thenAnswer((_) async => existing);
      when(
        () => repository.watchContactSyncStatus('remote_1'),
      ).thenAnswer((_) => Stream.value(failedStatus));
      final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
      addTearDown(cubit.close);
      await cubit.loadContact();
      final first = await waitForLoaded(
        cubit,
        (state) => state.syncStatus.isFailed,
      );
      expect(first.syncStatus, failedStatus);

      await cubit.retry();
      final reloaded = await waitForLoaded(cubit, (state) => !state.isDeleting);

      expect(reloaded.contact, same(existing));
      expect(reloaded.syncStatus, failedStatus);
      verify(() => repository.getContactById('remote_1')).called(2);
      verify(() => repository.watchContactSyncStatus('remote_1')).called(2);
    });

    test(
      'manual retry is ignored unless the contact has failed sync',
      () async {
        when(
          () => repository.getContactById('remote_1'),
        ).thenAnswer((_) async => existing);
        when(() => repository.watchContactSyncStatus('remote_1')).thenAnswer(
          (_) => Stream.value(
            const ContactSyncStatus(
              state: ContactSyncState.pending,
              operationType: SyncOperationType.update,
            ),
          ),
        );
        final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
        addTearDown(cubit.close);
        await cubit.loadContact();
        await waitForLoaded(cubit, (state) => state.syncStatus.isPending);

        await cubit.retrySync();

        verifyNever(() => repository.retrySyncForContact('remote_1'));
        final state = cubit.state as ContactDetailLoaded;
        expect(state.isRetryingSync, isFalse);
        expect(state.syncRetryFeedback, isNull);
      },
    );

    test(
      'manual retry emits progress, blocks duplicates, and records feedback',
      () async {
        final retryCompleter = Completer<SyncRetryOutcome>();
        final syncStream = StreamController<ContactSyncStatus>();
        addTearDown(syncStream.close);
        when(
          () => repository.getContactById('remote_1'),
        ).thenAnswer((_) async => existing);
        when(
          () => repository.watchContactSyncStatus('remote_1'),
        ).thenAnswer((_) => syncStream.stream);
        when(
          () => repository.retrySyncForContact('remote_1'),
        ).thenAnswer((_) => retryCompleter.future);
        final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
        addTearDown(cubit.close);
        await cubit.loadContact();
        syncStream.add(failedStatus);
        await waitForLoaded(cubit, (state) => state.syncStatus.isFailed);

        final firstRetry = cubit.retrySync();
        final retrying = await waitForLoaded(
          cubit,
          (state) => state.isRetryingSync,
        );
        expect(retrying.syncStatus, failedStatus);
        await cubit.retrySync();
        verify(() => repository.retrySyncForContact('remote_1')).called(1);

        retryCompleter.complete(SyncRetryOutcome.retried);
        await firstRetry;
        final completed = await waitForLoaded(
          cubit,
          (state) => state.syncRetryFeedback != null,
        );
        expect(completed.isRetryingSync, isFalse);
        expect(completed.syncRetryFeedback?.contactId, 'remote_1');
        expect(completed.syncRetryFeedback?.outcome, SyncRetryOutcome.retried);
        expect(completed.syncRetryFeedback?.revision, 1);

        syncStream.add(const ContactSyncStatus.synced());
        final synced = await waitForLoaded(
          cubit,
          (state) => state.syncStatus.isSynced,
        );
        expect(synced.syncRetryFeedback?.revision, 1);
      },
    );

    test(
      'manual retry preserves failed status on offline or error outcomes',
      () async {
        when(
          () => repository.getContactById('remote_1'),
        ).thenAnswer((_) async => existing);
        when(
          () => repository.watchContactSyncStatus('remote_1'),
        ).thenAnswer((_) => Stream.value(failedStatus));
        when(
          () => repository.retrySyncForContact('remote_1'),
        ).thenAnswer((_) async => SyncRetryOutcome.offline);
        final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
        addTearDown(cubit.close);
        await cubit.loadContact();
        await waitForLoaded(cubit, (state) => state.syncStatus.isFailed);

        await cubit.retrySync();
        final offline = await waitForLoaded(
          cubit,
          (state) => state.syncRetryFeedback != null,
        );
        expect(offline.syncRetryFeedback?.outcome, SyncRetryOutcome.offline);
        expect(offline.syncStatus, failedStatus);

        when(
          () => repository.retrySyncForContact('remote_1'),
        ).thenAnswer((_) async => throw Exception('boom'));
        await cubit.retrySync();
        final errored = await waitForLoaded(
          cubit,
          (state) => state.syncRetryFeedback?.revision == 2,
        );
        expect(
          errored.syncRetryFeedback?.outcome,
          SyncRetryOutcome.unavailable,
        );
        expect(errored.isRetryingSync, isFalse);
        expect(errored.syncStatus, failedStatus);
      },
    );

    test('deleting or closing the cubit cancels the status watch', () async {
      var statusCancelled = false;
      final syncStream = StreamController<ContactSyncStatus>(
        onCancel: () => statusCancelled = true,
      );
      addTearDown(syncStream.close);
      when(
        () => repository.getContactById('remote_1'),
      ).thenAnswer((_) async => existing);
      when(
        () => repository.deleteContact('remote_1'),
      ).thenAnswer((_) async => true);
      when(
        () => repository.watchContactSyncStatus('remote_1'),
      ).thenAnswer((_) => syncStream.stream);
      final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
      await cubit.loadContact();
      expect(syncStream.hasListener, isTrue);

      await cubit.deleteContact();
      await pumpEventQueue();

      expect(cubit.state, isA<ContactDetailDeleted>());
      expect(statusCancelled, isTrue);
      expect(syncStream.hasListener, isFalse);
      await cubit.close();
    });

    test('closing the cubit while retry is in flight does not emit', () async {
      final retryCompleter = Completer<SyncRetryOutcome>();
      when(
        () => repository.getContactById('remote_1'),
      ).thenAnswer((_) async => existing);
      when(
        () => repository.watchContactSyncStatus('remote_1'),
      ).thenAnswer((_) => Stream.value(failedStatus));
      when(
        () => repository.retrySyncForContact('remote_1'),
      ).thenAnswer((_) => retryCompleter.future);
      final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
      await cubit.loadContact();
      await waitForLoaded(cubit, (state) => state.syncStatus.isFailed);

      final retrying = cubit.retrySync();
      await waitForLoaded(cubit, (state) => state.isRetryingSync);
      await cubit.close();
      retryCompleter.complete(SyncRetryOutcome.retried);
      await retrying;

      expect(cubit.isClosed, isTrue);
    });
  });
}
