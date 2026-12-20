import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_page.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/contacts/presentation/bloc/contacts_bloc.dart';
import 'package:contact_manager/features/contacts/presentation/bloc/contacts_event.dart';
import 'package:contact_manager/features/contacts/presentation/bloc/contacts_state.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_handler.dart';

class MockContactsRepository extends Mock implements ContactsRepository {}

Contact contact(int id) {
  return Contact(
    id: 'remote_$id',
    remoteId: id,
    firstName: 'User',
    lastName: '$id',
  );
}

List<Contact> contactsRange({required int start, required int count}) {
  return List.generate(count, (index) => contact(start + index));
}

Future<ContactsState> waitForState(
  ContactsBloc bloc,
  bool Function(ContactsState state) predicate,
) async {
  if (predicate(bloc.state)) return bloc.state;
  return bloc.stream.firstWhere(predicate).timeout(const Duration(seconds: 2));
}

Future<ContactsLoaded> loadInitialPage({
  required ContactsBloc bloc,
  required MockContactsRepository repository,
  required StreamController<List<Contact>> localStream,
  required List<Contact> contacts,
  int total = 100,
}) async {
  when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
    _,
  ) async {
    localStream.add(contacts);
    return ContactPage(contacts: contacts, total: total, skip: 0, limit: 20);
  });

  bloc.add(const ContactsLoadRequested());

  final state = await waitForState(
    bloc,
    (state) =>
        state is ContactsLoaded &&
        !state.isRefreshing &&
        state.contacts.length == contacts.length,
  );

  return state as ContactsLoaded;
}

void main() {
  late MockContactsRepository repository;
  late ContactsBloc bloc;
  late StreamController<List<Contact>> localStream;
  late bool localStreamCancelled;

  setUp(() {
    localStreamCancelled = false;
    repository = MockContactsRepository();
    localStream = StreamController<List<Contact>>(
      onCancel: () => localStreamCancelled = true,
    );
    when(
      () => repository.watchContacts(),
    ).thenAnswer((_) => localStream.stream);
    when(
      () => repository.watchSyncStatuses(),
    ).thenAnswer((_) => Stream<Map<String, ContactSyncStatus>>.empty());
    bloc = ContactsBloc(repository);
  });

  tearDown(() async {
    if (!bloc.isClosed) await bloc.close();
    if (!localStream.isClosed) unawaited(localStream.close());
  });

  test('starts in the initial state', () {
    expect(bloc.state, isA<ContactsInitial>());
  });

  test(
    'initial load subscribes to local stream and exposes cached contacts',
    () async {
      final firstPageCompleter = Completer<ContactPage>();
      when(
        () => repository.fetchContacts(limit: 20, skip: 0),
      ).thenAnswer((_) => firstPageCompleter.future);

      bloc.add(const ContactsLoadRequested());

      await waitForState(bloc, (state) => state is ContactsInitialLoading);
      verify(() => repository.watchContacts()).called(1);

      final cached = contactsRange(start: 1, count: 2);
      localStream.add(cached);

      final loadingWithCache =
          await waitForState(
                bloc,
                (state) => state is ContactsLoaded && state.isRefreshing,
              )
              as ContactsLoaded;

      expect(loadingWithCache.contacts.map((item) => item.id), [
        'remote_1',
        'remote_2',
      ]);
      expect(loadingWithCache.hasMore, isFalse);

      firstPageCompleter.complete(
        ContactPage(contacts: cached, total: 2, skip: 0, limit: 20),
      );

      final settled =
          await waitForState(
                bloc,
                (state) => state is ContactsLoaded && !state.isRefreshing,
              )
              as ContactsLoaded;

      expect(settled.contacts.map((item) => item.id), ['remote_1', 'remote_2']);
    },
  );

  test('remote success updates contacts through the local stream', () async {
    final remoteContacts = contactsRange(start: 1, count: 2);
    when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
      _,
    ) async {
      localStream.add(remoteContacts);
      return ContactPage(
        contacts: remoteContacts,
        total: 2,
        skip: 0,
        limit: 20,
      );
    });

    bloc.add(const ContactsLoadRequested());

    final loaded =
        await waitForState(
              bloc,
              (state) =>
                  state is ContactsLoaded &&
                  !state.isRefreshing &&
                  state.contacts.length == 2,
            )
            as ContactsLoaded;

    expect(loaded.contacts.map((item) => item.id), ['remote_1', 'remote_2']);
    expect(loaded.hasMore, isFalse);
    expect(loaded.refreshFailure, isNull);
  });

  test('does not populate contacts directly from a remote response', () async {
    when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
      _,
    ) async {
      return ContactPage(contacts: [contact(1)], total: 1, skip: 0, limit: 20);
    });

    bloc.add(const ContactsLoadRequested());

    final state = await waitForState(
      bloc,
      (state) => state is ContactsEmpty && !state.isRefreshing,
    );

    expect(state, isA<ContactsEmpty>());
  });

  test('emits an empty state after an empty initial page', () async {
    when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
      _,
    ) async {
      localStream.add([]);
      return const ContactPage(contacts: [], total: 0, skip: 0, limit: 20);
    });

    bloc.add(const ContactsLoadRequested());

    final state = await waitForState(
      bloc,
      (state) => state is ContactsEmpty && !state.isRefreshing,
    );

    expect(state, isA<ContactsEmpty>());
  });

  test('cached contacts remain visible when the API fails', () async {
    final firstPageCompleter = Completer<ContactPage>();
    when(
      () => repository.fetchContacts(limit: 20, skip: 0),
    ).thenAnswer((_) => firstPageCompleter.future);

    final cached = contactsRange(start: 1, count: 2);
    bloc.add(const ContactsLoadRequested());

    await waitForState(bloc, (state) => state is ContactsInitialLoading);
    localStream.add(cached);

    await waitForState(
      bloc,
      (state) => state is ContactsLoaded && state.isRefreshing,
    );

    firstPageCompleter.completeError(const NetworkFailure('offline'));

    final failed =
        await waitForState(
              bloc,
              (state) => state is ContactsLoaded && !state.isRefreshing,
            )
            as ContactsLoaded;

    expect(failed.contacts.map((item) => item.id), ['remote_1', 'remote_2']);
    expect(failed.refreshFailure, isA<NetworkFailure>());
    expect(failed.refreshFailure!.message, 'offline');
  });

  test('initial API failure with no cache emits retryable error', () async {
    when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
      _,
    ) async {
      throw const NetworkFailure('offline');
    });

    bloc.add(const ContactsLoadRequested());

    final error =
        await waitForState(bloc, (state) => state is ContactsInitialError)
            as ContactsInitialError;

    expect(error.failure, isA<NetworkFailure>());
    expect(error.failure.message, 'offline');
  });

  test('refresh retains existing contacts while loading', () async {
    final initialContacts = contactsRange(start: 1, count: 2);
    final initial = await loadInitialPage(
      bloc: bloc,
      repository: repository,
      localStream: localStream,
      contacts: initialContacts,
      total: 2,
    );

    final refreshCompleter = Completer<ContactPage>();
    when(
      () => repository.fetchContacts(limit: 20, skip: 0),
    ).thenAnswer((_) => refreshCompleter.future);

    bloc.add(const ContactsRefreshRequested());

    final refreshing =
        await waitForState(
              bloc,
              (state) => state is ContactsLoaded && state.isRefreshing,
            )
            as ContactsLoaded;

    expect(refreshing.contacts.map((item) => item.id), [
      'remote_1',
      'remote_2',
    ]);
    expect(refreshing.hasMore, initial.hasMore);
    verify(() => repository.fetchContacts(limit: 20, skip: 0)).called(2);

    final updatedContacts = [...initialContacts, contact(3)];
    refreshCompleter.complete(
      ContactPage(contacts: updatedContacts, total: 3, skip: 0, limit: 20),
    );
    localStream.add(updatedContacts);

    final refreshed =
        await waitForState(
              bloc,
              (state) =>
                  state is ContactsLoaded &&
                  !state.isRefreshing &&
                  state.contacts.length == 3,
            )
            as ContactsLoaded;

    expect(refreshed.hasMore, isFalse);
    expect(refreshed.refreshFailure, isNull);
  });

  test('background refresh failure retains cached contacts', () async {
    final initialContacts = contactsRange(start: 1, count: 2);
    await loadInitialPage(
      bloc: bloc,
      repository: repository,
      localStream: localStream,
      contacts: initialContacts,
      total: 2,
    );

    when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
      _,
    ) async {
      throw const ServerFailure('refresh failed');
    });

    bloc.add(const ContactsRefreshRequested());

    final failed =
        await waitForState(
              bloc,
              (state) =>
                  state is ContactsLoaded &&
                  !state.isRefreshing &&
                  state.refreshFailure != null,
            )
            as ContactsLoaded;

    expect(failed.contacts.map((item) => item.id), ['remote_1', 'remote_2']);
    expect(failed.refreshFailure, isA<ServerFailure>());
  });

  test('pagination requests the next skip based on remote records', () async {
    final initialContacts = contactsRange(start: 1, count: 20);
    await loadInitialPage(
      bloc: bloc,
      repository: repository,
      localStream: localStream,
      contacts: initialContacts,
      total: 100,
    );

    final nextContacts = contactsRange(start: 21, count: 20);
    when(() => repository.fetchContacts(limit: 20, skip: 20)).thenAnswer((
      _,
    ) async {
      localStream.add([...initialContacts, ...nextContacts]);
      return ContactPage(
        contacts: nextContacts,
        total: 100,
        skip: 20,
        limit: 20,
      );
    });

    bloc.add(const ContactsLoadNextPageRequested());

    final loaded =
        await waitForState(
              bloc,
              (state) =>
                  state is ContactsLoaded &&
                  !state.isLoadingMore &&
                  state.contacts.length == 40,
            )
            as ContactsLoaded;

    verify(() => repository.fetchContacts(limit: 20, skip: 20)).called(1);
    expect(loaded.hasMore, isTrue);
  });

  test(
    'duplicate pagination events do not create concurrent requests',
    () async {
      final initialContacts = contactsRange(start: 1, count: 20);
      await loadInitialPage(
        bloc: bloc,
        repository: repository,
        localStream: localStream,
        contacts: initialContacts,
        total: 100,
      );

      final nextPageCompleter = Completer<ContactPage>();
      when(
        () => repository.fetchContacts(limit: 20, skip: 20),
      ).thenAnswer((_) => nextPageCompleter.future);

      bloc.add(const ContactsLoadNextPageRequested());
      bloc.add(const ContactsLoadNextPageRequested());

      await waitForState(
        bloc,
        (state) => state is ContactsLoaded && state.isLoadingMore,
      );
      await Future<void>.delayed(Duration.zero);

      verify(() => repository.fetchContacts(limit: 20, skip: 20)).called(1);
      verifyNever(() => repository.fetchContacts(limit: 20, skip: 40));

      nextPageCompleter.complete(
        ContactPage(
          contacts: contactsRange(start: 21, count: 20),
          total: 100,
          skip: 20,
          limit: 20,
        ),
      );

      await waitForState(
        bloc,
        (state) => state is ContactsLoaded && !state.isLoadingMore,
      );
    },
  );

  test('pagination failure retains existing contacts', () async {
    final initialContacts = contactsRange(start: 1, count: 20);
    await loadInitialPage(
      bloc: bloc,
      repository: repository,
      localStream: localStream,
      contacts: initialContacts,
      total: 100,
    );

    when(() => repository.fetchContacts(limit: 20, skip: 20)).thenAnswer((
      _,
    ) async {
      throw const ServerFailure('page failed');
    });

    bloc.add(const ContactsLoadNextPageRequested());

    final failed =
        await waitForState(
              bloc,
              (state) =>
                  state is ContactsLoaded &&
                  !state.isLoadingMore &&
                  state.loadMoreFailure != null,
            )
            as ContactsLoaded;

    expect(failed.contacts.length, 20);
    expect(failed.contacts.map((item) => item.id), [
      for (var id = 1; id <= 20; id++) 'remote_$id',
    ]);
    expect(failed.hasMore, isTrue);
    expect(failed.loadMoreFailure, isA<ServerFailure>());
  });

  test(
    'retry after a pagination failure requests the same next page',
    () async {
      final initialContacts = contactsRange(start: 1, count: 20);
      await loadInitialPage(
        bloc: bloc,
        repository: repository,
        localStream: localStream,
        contacts: initialContacts,
        total: 100,
      );

      when(() => repository.fetchContacts(limit: 20, skip: 20)).thenAnswer((
        _,
      ) async {
        throw const ServerFailure('page failed');
      });

      bloc.add(const ContactsLoadNextPageRequested());
      await waitForState(
        bloc,
        (state) => state is ContactsLoaded && state.loadMoreFailure != null,
      );

      final nextContacts = contactsRange(start: 21, count: 20);
      when(() => repository.fetchContacts(limit: 20, skip: 20)).thenAnswer((
        _,
      ) async {
        localStream.add([...initialContacts, ...nextContacts]);
        return ContactPage(
          contacts: nextContacts,
          total: 100,
          skip: 20,
          limit: 20,
        );
      });

      bloc.add(const ContactsRetryRequested());

      final recovered =
          await waitForState(
                bloc,
                (state) =>
                    state is ContactsLoaded &&
                    !state.isLoadingMore &&
                    state.contacts.length == 40,
              )
              as ContactsLoaded;

      expect(recovered.loadMoreFailure, isNull);
      verify(() => repository.fetchContacts(limit: 20, skip: 20)).called(2);
    },
  );

  test('empty remote pages stop further pagination', () async {
    final initialContacts = contactsRange(start: 1, count: 20);
    final initial = await loadInitialPage(
      bloc: bloc,
      repository: repository,
      localStream: localStream,
      contacts: initialContacts,
      total: 100,
    );
    expect(initial.hasMore, isTrue);

    when(() => repository.fetchContacts(limit: 20, skip: 20)).thenAnswer((
      _,
    ) async {
      return const ContactPage(contacts: [], total: 100, skip: 20, limit: 20);
    });

    bloc.add(const ContactsLoadNextPageRequested());

    final stopped =
        await waitForState(
              bloc,
              (state) =>
                  state is ContactsLoaded &&
                  !state.isLoadingMore &&
                  !state.hasMore,
            )
            as ContactsLoaded;

    expect(stopped.contacts.length, 20);
    verify(() => repository.fetchContacts(limit: 20, skip: 20)).called(1);

    bloc.add(const ContactsLoadNextPageRequested());
    await Future<void>.delayed(Duration.zero);

    verifyNever(() => repository.fetchContacts(limit: 20, skip: 40));
    verifyNever(() => repository.fetchContacts(limit: 20, skip: 20));
  });

  test('retry works after an initial failure', () async {
    when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
      _,
    ) async {
      throw const NetworkFailure('offline');
    });

    bloc.add(const ContactsLoadRequested());
    await waitForState(bloc, (state) => state is ContactsInitialError);

    final recoveredContacts = contactsRange(start: 1, count: 2);
    when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
      _,
    ) async {
      localStream.add(recoveredContacts);
      return ContactPage(
        contacts: recoveredContacts,
        total: 2,
        skip: 0,
        limit: 20,
      );
    });

    bloc.add(const ContactsRetryRequested());

    final loaded =
        await waitForState(
              bloc,
              (state) =>
                  state is ContactsLoaded &&
                  !state.isRefreshing &&
                  state.contacts.length == 2,
            )
            as ContactsLoaded;

    expect(loaded.refreshFailure, isNull);
    verify(() => repository.fetchContacts(limit: 20, skip: 0)).called(2);
  });

  test('maps raw local exceptions to CacheFailure without escaping', () async {
    final exception = Exception('save failed');
    when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
      _,
    ) async {
      throw exception;
    });

    bloc.add(const ContactsLoadRequested());

    final error =
        await waitForState(bloc, (state) => state is ContactsInitialError)
            as ContactsInitialError;

    expect(error.failure, isA<CacheFailure>());
    expect(error.failure.cause, same(exception));
  });

  test('retry after an initial cache failure loads contacts', () async {
    when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
      _,
    ) async {
      throw const CacheFailure('save failed');
    });

    bloc.add(const ContactsLoadRequested());

    final error =
        await waitForState(bloc, (state) => state is ContactsInitialError)
            as ContactsInitialError;

    expect(error.failure, isA<CacheFailure>());
    expect(error.failure.message, 'save failed');

    final recoveredContacts = contactsRange(start: 1, count: 2);
    when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
      _,
    ) async {
      localStream.add(recoveredContacts);
      return ContactPage(
        contacts: recoveredContacts,
        total: 2,
        skip: 0,
        limit: 20,
      );
    });

    bloc.add(const ContactsRetryRequested());

    final loaded =
        await waitForState(
              bloc,
              (state) =>
                  state is ContactsLoaded &&
                  !state.isRefreshing &&
                  state.contacts.length == 2,
            )
            as ContactsLoaded;

    expect(loaded.refreshFailure, isNull);
    verify(() => repository.fetchContacts(limit: 20, skip: 0)).called(2);
  });

  test('refresh cache failure retains contacts and retry recovers', () async {
    final initialContacts = contactsRange(start: 1, count: 20);
    await loadInitialPage(
      bloc: bloc,
      repository: repository,
      localStream: localStream,
      contacts: initialContacts,
      total: 100,
    );

    when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
      _,
    ) async {
      throw const CacheFailure('cache write failed');
    });

    bloc.add(const ContactsRefreshRequested());

    final failed =
        await waitForState(
              bloc,
              (state) =>
                  state is ContactsLoaded &&
                  !state.isRefreshing &&
                  state.refreshFailure != null,
            )
            as ContactsLoaded;

    expect(failed.contacts.length, 20);
    expect(failed.refreshFailure, isA<CacheFailure>());

    final updatedContacts = [...initialContacts, contact(21)];
    when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
      _,
    ) async {
      localStream.add(updatedContacts);
      return ContactPage(
        contacts: updatedContacts,
        total: 21,
        skip: 0,
        limit: 20,
      );
    });

    bloc.add(const ContactsRetryRequested());

    final recovered =
        await waitForState(
              bloc,
              (state) =>
                  state is ContactsLoaded &&
                  !state.isRefreshing &&
                  state.contacts.length == 21,
            )
            as ContactsLoaded;

    expect(recovered.refreshFailure, isNull);
    verify(() => repository.fetchContacts(limit: 20, skip: 0)).called(3);
  });

  test(
    'pagination cache failure retains contacts and retry recovers',
    () async {
      final initialContacts = contactsRange(start: 1, count: 20);
      await loadInitialPage(
        bloc: bloc,
        repository: repository,
        localStream: localStream,
        contacts: initialContacts,
        total: 100,
      );

      when(() => repository.fetchContacts(limit: 20, skip: 20)).thenAnswer((
        _,
      ) async {
        throw const CacheFailure('cache write failed');
      });

      bloc.add(const ContactsLoadNextPageRequested());

      final failed =
          await waitForState(
                bloc,
                (state) =>
                    state is ContactsLoaded &&
                    !state.isLoadingMore &&
                    state.loadMoreFailure != null,
              )
              as ContactsLoaded;

      expect(failed.contacts.length, 20);
      expect(failed.hasMore, isTrue);
      expect(failed.loadMoreFailure, isA<CacheFailure>());

      final nextContacts = contactsRange(start: 21, count: 20);
      when(() => repository.fetchContacts(limit: 20, skip: 20)).thenAnswer((
        _,
      ) async {
        localStream.add([...initialContacts, ...nextContacts]);
        return ContactPage(
          contacts: nextContacts,
          total: 100,
          skip: 20,
          limit: 20,
        );
      });

      bloc.add(const ContactsRetryRequested());

      final recovered =
          await waitForState(
                bloc,
                (state) =>
                    state is ContactsLoaded &&
                    !state.isLoadingMore &&
                    state.contacts.length == 40,
              )
              as ContactsLoaded;

      expect(recovered.loadMoreFailure, isNull);
      verify(() => repository.fetchContacts(limit: 20, skip: 20)).called(2);
    },
  );

  test(
    'local stream failure emits CacheFailure and retry resubscribes',
    () async {
      final streamException = Exception('read failed');
      final recoveredContacts = contactsRange(start: 1, count: 2);
      var watchCalls = 0;

      when(() => repository.watchContacts()).thenAnswer((_) {
        watchCalls++;
        if (watchCalls == 1) {
          return Stream<List<Contact>>.error(streamException);
        }
        return Stream<List<Contact>>.value(recoveredContacts);
      });
      when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
        _,
      ) async {
        return ContactPage(
          contacts: [contact(1)],
          total: 1,
          skip: 0,
          limit: 20,
        );
      });

      bloc.add(const ContactsLoadRequested());

      final error =
          await waitForState(bloc, (state) => state is ContactsInitialError)
              as ContactsInitialError;

      expect(error.failure, isA<CacheFailure>());
      expect(error.failure.cause, same(streamException));
      expect(watchCalls, 1);

      bloc.add(const ContactsRetryRequested());

      final loaded =
          await waitForState(
                bloc,
                (state) =>
                    state is ContactsLoaded &&
                    !state.isRefreshing &&
                    state.contacts.length == 2,
              )
              as ContactsLoaded;

      expect(loaded.contacts.length, 2);
      expect(watchCalls, 2);
    },
  );

  test('cancels the local stream subscription when closed', () async {
    when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
      _,
    ) async {
      return const ContactPage(contacts: [], total: 0, skip: 0, limit: 20);
    });

    bloc.add(const ContactsLoadRequested());
    await waitForState(bloc, (state) => state is ContactsEmpty);

    expect(localStreamCancelled, isFalse);
    await bloc.close();
    expect(localStreamCancelled, isTrue);
  });

  group('search', () {
    test('debounce delays search execution by ~350ms', () async {
      await loadInitialPage(
        bloc: bloc,
        repository: repository,
        localStream: localStream,
        contacts: contactsRange(start: 1, count: 2),
      );
      clearInteractions(repository);
      when(
        () => repository.searchContacts('ada', limit: 20, offset: 0),
      ).thenAnswer((_) async => [contact(1)]);

      bloc.add(const ContactsSearchQueryChanged('  ada  '));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      verifyNever(
        () => repository.searchContacts(
          any(),
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
        ),
      );

      final loaded =
          await waitForState(
                bloc,
                (state) =>
                    state is ContactsLoaded &&
                    !state.isSearching &&
                    state.searchQuery == 'ada' &&
                    state.contacts.length == 1,
              )
              as ContactsLoaded;

      expect(loaded.contacts.single.id, 'remote_1');
      verify(
        () => repository.searchContacts('ada', limit: 20, offset: 0),
      ).called(1);
      verifyNoMoreInteractions(repository);
    });

    test('rapid query changes only execute the latest query', () async {
      final fastBloc = ContactsBloc(
        repository,
        searchDebounceDuration: const Duration(milliseconds: 25),
      );
      addTearDown(fastBloc.close);

      await loadInitialPage(
        bloc: fastBloc,
        repository: repository,
        localStream: localStream,
        contacts: contactsRange(start: 1, count: 3),
      );
      when(
        () => repository.searchContacts('alex', limit: 20, offset: 0),
      ).thenAnswer((_) async => [contact(2)]);

      fastBloc.add(const ContactsSearchQueryChanged('a'));
      fastBloc.add(const ContactsSearchQueryChanged('al'));
      fastBloc.add(const ContactsSearchQueryChanged('alex'));

      final loaded =
          await waitForState(
                fastBloc,
                (state) =>
                    state is ContactsLoaded &&
                    !state.isSearching &&
                    state.searchQuery == 'alex' &&
                    state.contacts.length == 1,
              )
              as ContactsLoaded;

      expect(loaded.contacts.single.id, 'remote_2');
      verifyNever(
        () => repository.searchContacts(
          'a',
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
        ),
      );
      verifyNever(
        () => repository.searchContacts(
          'al',
          limit: any(named: 'limit'),
          offset: any(named: 'offset'),
        ),
      );
      verify(
        () => repository.searchContacts('alex', limit: 20, offset: 0),
      ).called(1);
    });

    test(
      'older in-flight search response cannot overwrite newer results',
      () async {
        final fastBloc = ContactsBloc(
          repository,
          searchDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(fastBloc.close);

        await loadInitialPage(
          bloc: fastBloc,
          repository: repository,
          localStream: localStream,
          contacts: contactsRange(start: 1, count: 3),
        );

        final firstCompleter = Completer<List<Contact>>();
        final secondCompleter = Completer<List<Contact>>();
        when(
          () => repository.searchContacts('a', limit: 20, offset: 0),
        ).thenAnswer((_) => firstCompleter.future);
        when(
          () => repository.searchContacts('alex', limit: 20, offset: 0),
        ).thenAnswer((_) => secondCompleter.future);

        fastBloc.add(const ContactsSearchQueryChanged('a'));
        await waitForState(
          fastBloc,
          (state) =>
              state is ContactsLoaded &&
              state.isSearching &&
              state.searchQuery == 'a',
        );

        fastBloc.add(const ContactsSearchQueryChanged('alex'));
        await waitForState(
          fastBloc,
          (state) =>
              state is ContactsLoaded &&
              state.isSearching &&
              state.searchQuery == 'alex',
        );

        secondCompleter.complete([contact(3)]);
        final alexLoaded =
            await waitForState(
                  fastBloc,
                  (state) =>
                      state is ContactsLoaded &&
                      !state.isSearching &&
                      state.searchQuery == 'alex' &&
                      state.contacts.length == 1,
                )
                as ContactsLoaded;

        expect(alexLoaded.contacts.single.id, 'remote_3');

        firstCompleter.complete([contact(1), contact(2)]);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final current = fastBloc.state as ContactsLoaded;
        expect(current.searchQuery, 'alex');
        expect(current.contacts.map((c) => c.id), ['remote_3']);
      },
    );

    test(
      'clearing search cancels pending debounce and restores normal contacts',
      () async {
        final fastBloc = ContactsBloc(
          repository,
          searchDebounceDuration: const Duration(milliseconds: 40),
        );
        addTearDown(fastBloc.close);

        final initial = contactsRange(start: 1, count: 3);
        await loadInitialPage(
          bloc: fastBloc,
          repository: repository,
          localStream: localStream,
          contacts: initial,
        );

        fastBloc.add(const ContactsSearchQueryChanged('ada'));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        fastBloc.add(const ContactsSearchCleared());

        await Future<void>.delayed(const Duration(milliseconds: 60));

        verifyNever(
          () => repository.searchContacts(
            any(),
            limit: any(named: 'limit'),
            offset: any(named: 'offset'),
          ),
        );
        final restored = fastBloc.state as ContactsLoaded;
        expect(restored.searchQuery, isEmpty);
        expect(restored.isSearchActive, isFalse);
        expect(restored.contacts.map((c) => c.id), [
          'remote_1',
          'remote_2',
          'remote_3',
        ]);
      },
    );

    test('search loading state preserves usable contacts', () async {
      final fastBloc = ContactsBloc(
        repository,
        searchDebounceDuration: const Duration(milliseconds: 10),
      );
      addTearDown(fastBloc.close);

      final initial = contactsRange(start: 1, count: 2);
      await loadInitialPage(
        bloc: fastBloc,
        repository: repository,
        localStream: localStream,
        contacts: initial,
      );

      final completer = Completer<List<Contact>>();
      when(
        () => repository.searchContacts('ada', limit: 20, offset: 0),
      ).thenAnswer((_) => completer.future);

      fastBloc.add(const ContactsSearchQueryChanged('ada'));

      final searching =
          await waitForState(
                fastBloc,
                (state) => state is ContactsLoaded && state.isSearching,
              )
              as ContactsLoaded;

      expect(searching.contacts.map((c) => c.id), ['remote_1', 'remote_2']);
      completer.complete([contact(1)]);
      await waitForState(
        fastBloc,
        (state) => state is ContactsLoaded && !state.isSearching,
      );
    });

    test('empty search results emit ContactsEmpty with active query', () async {
      final fastBloc = ContactsBloc(
        repository,
        searchDebounceDuration: const Duration(milliseconds: 10),
      );
      addTearDown(fastBloc.close);

      await loadInitialPage(
        bloc: fastBloc,
        repository: repository,
        localStream: localStream,
        contacts: contactsRange(start: 1, count: 2),
      );
      when(
        () => repository.searchContacts('zzz', limit: 20, offset: 0),
      ).thenAnswer((_) async => const []);

      fastBloc.add(const ContactsSearchQueryChanged('zzz'));

      final empty =
          await waitForState(
                fastBloc,
                (state) => state is ContactsEmpty && !state.isSearching,
              )
              as ContactsEmpty;

      expect(empty.searchQuery, 'zzz');
      expect(empty.searchFailure, isNull);
    });

    test(
      'search failure preserves usable contacts and retries with active query',
      () async {
        final fastBloc = ContactsBloc(
          repository,
          searchDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(fastBloc.close);

        await loadInitialPage(
          bloc: fastBloc,
          repository: repository,
          localStream: localStream,
          contacts: contactsRange(start: 1, count: 2),
        );

        var attempts = 0;
        when(
          () => repository.searchContacts('ada', limit: 20, offset: 0),
        ).thenAnswer((_) async {
          attempts++;
          if (attempts == 1) {
            throw const CacheFailure('Search read failed');
          }
          return [contact(1)];
        });

        fastBloc.add(const ContactsSearchQueryChanged('ada'));

        final failed =
            await waitForState(
                  fastBloc,
                  (state) =>
                      state is ContactsLoaded && state.searchFailure != null,
                )
                as ContactsLoaded;

        expect(failed.contacts.map((c) => c.id), ['remote_1', 'remote_2']);
        expect(failed.searchFailure!.message, 'Search read failed');

        fastBloc.add(const ContactsRetryRequested());

        final recovered =
            await waitForState(
                  fastBloc,
                  (state) =>
                      state is ContactsLoaded &&
                      !state.isSearching &&
                      state.searchFailure == null &&
                      state.contacts.length == 1,
                )
                as ContactsLoaded;

        expect(recovered.contacts.single.id, 'remote_1');
        expect(attempts, 2);
      },
    );

    test(
      'search pagination appends results, prevents duplicates, and resets on query change',
      () async {
        final fastBloc = ContactsBloc(
          repository,
          searchDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(fastBloc.close);

        await loadInitialPage(
          bloc: fastBloc,
          repository: repository,
          localStream: localStream,
          contacts: contactsRange(start: 1, count: 20),
        );

        final firstSearchPage = contactsRange(start: 1, count: 20);
        final secondSearchPage = contactsRange(start: 21, count: 5);
        final page2Completer = Completer<List<Contact>>();

        when(
          () => repository.searchContacts('user', limit: 20, offset: 0),
        ).thenAnswer((_) async => firstSearchPage);
        when(
          () => repository.searchContacts('user', limit: 20, offset: 20),
        ).thenAnswer((_) => page2Completer.future);
        when(
          () => repository.searchContacts('other', limit: 20, offset: 0),
        ).thenAnswer((_) async => [contact(99)]);

        fastBloc.add(const ContactsSearchQueryChanged('user'));

        final page1 =
            await waitForState(
                  fastBloc,
                  (state) =>
                      state is ContactsLoaded &&
                      !state.isSearching &&
                      state.searchQuery == 'user' &&
                      state.hasMore,
                )
                as ContactsLoaded;
        expect(page1.contacts.length, 20);

        fastBloc.add(const ContactsLoadNextPageRequested());
        fastBloc.add(const ContactsLoadNextPageRequested());

        await waitForState(
          fastBloc,
          (state) => state is ContactsLoaded && state.isLoadingMore,
        );
        verify(
          () => repository.searchContacts('user', limit: 20, offset: 20),
        ).called(1);

        page2Completer.complete(secondSearchPage);

        final page2 =
            await waitForState(
                  fastBloc,
                  (state) =>
                      state is ContactsLoaded &&
                      !state.isLoadingMore &&
                      state.contacts.length == 25,
                )
                as ContactsLoaded;
        expect(page2.hasMore, isFalse);

        fastBloc.add(const ContactsSearchQueryChanged('other'));
        final reset =
            await waitForState(
                  fastBloc,
                  (state) =>
                      state is ContactsLoaded &&
                      !state.isSearching &&
                      state.searchQuery == 'other' &&
                      state.contacts.length == 1,
                )
                as ContactsLoaded;
        expect(reset.contacts.single.id, 'remote_99');
      },
    );

    test(
      'old-query pagination response is ignored when query changes',
      () async {
        final fastBloc = ContactsBloc(
          repository,
          searchDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(fastBloc.close);

        await loadInitialPage(
          bloc: fastBloc,
          repository: repository,
          localStream: localStream,
          contacts: contactsRange(start: 1, count: 20),
        );

        final page2Completer = Completer<List<Contact>>();
        when(
          () => repository.searchContacts('user', limit: 20, offset: 0),
        ).thenAnswer((_) async => contactsRange(start: 1, count: 20));
        when(
          () => repository.searchContacts('user', limit: 20, offset: 20),
        ).thenAnswer((_) => page2Completer.future);
        when(
          () => repository.searchContacts('new', limit: 20, offset: 0),
        ).thenAnswer((_) async => [contact(50)]);

        fastBloc.add(const ContactsSearchQueryChanged('user'));
        await waitForState(
          fastBloc,
          (state) =>
              state is ContactsLoaded &&
              !state.isSearching &&
              state.searchQuery == 'user' &&
              state.hasMore,
        );

        fastBloc.add(const ContactsLoadNextPageRequested());
        await waitForState(
          fastBloc,
          (state) => state is ContactsLoaded && state.isLoadingMore,
        );

        fastBloc.add(const ContactsSearchQueryChanged('new'));
        await waitForState(
          fastBloc,
          (state) =>
              state is ContactsLoaded &&
              !state.isSearching &&
              state.searchQuery == 'new' &&
              state.contacts.length == 1,
        );

        page2Completer.complete(contactsRange(start: 21, count: 5));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final current = fastBloc.state as ContactsLoaded;
        expect(current.searchQuery, 'new');
        expect(current.contacts.map((c) => c.id), ['remote_50']);
      },
    );

    test(
      'refresh preserves active search query and refreshes local search results',
      () async {
        final fastBloc = ContactsBloc(
          repository,
          searchDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(fastBloc.close);

        await loadInitialPage(
          bloc: fastBloc,
          repository: repository,
          localStream: localStream,
          contacts: contactsRange(start: 1, count: 2),
        );

        var searchCalls = 0;
        when(
          () => repository.searchContacts('ada', limit: 20, offset: 0),
        ).thenAnswer((_) async {
          searchCalls++;
          return searchCalls == 1 ? [contact(1)] : [contact(1), contact(99)];
        });

        fastBloc.add(const ContactsSearchQueryChanged('ada'));
        await waitForState(
          fastBloc,
          (state) =>
              state is ContactsLoaded &&
              !state.isSearching &&
              state.searchQuery == 'ada' &&
              state.contacts.length == 1,
        );

        when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
          _,
        ) async {
          localStream.add([contact(1), contact(2), contact(99)]);
          return ContactPage(
            contacts: [contact(1), contact(2), contact(99)],
            total: 3,
            skip: 0,
            limit: 20,
          );
        });

        fastBloc.add(const ContactsRefreshRequested());
        final refreshed =
            await waitForState(
                  fastBloc,
                  (state) =>
                      state is ContactsLoaded &&
                      !state.isRefreshing &&
                      state.contacts.length == 2,
                )
                as ContactsLoaded;

        expect(refreshed.searchQuery, 'ada');
        expect(refreshed.contacts.map((c) => c.id), ['remote_1', 'remote_99']);
      },
    );

    test(
      'emits loading state immediately during debounce and avoids empty state on empty local contacts',
      () async {
        when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
          _,
        ) async {
          localStream.add(const []);
          return const ContactPage(contacts: [], total: 0, skip: 0, limit: 20);
        });
        when(
          () => repository.searchContacts('ada', limit: 20, offset: 0),
        ).thenAnswer((_) async => const []);

        bloc.add(const ContactsLoadRequested());
        await waitForState(
          bloc,
          (state) => state is ContactsEmpty && !state.isRefreshing,
        );

        bloc.add(const ContactsSearchQueryChanged('ada'));

        final duringDebounce =
            await waitForState(
                  bloc,
                  (state) => state is ContactsEmpty && state.isSearching,
                )
                as ContactsEmpty;

        expect(duringDebounce.searchQuery, 'ada');
        expect(duringDebounce.isSearching, isTrue);
        verifyNever(
          () => repository.searchContacts(
            any(),
            limit: any(named: 'limit'),
            offset: any(named: 'offset'),
          ),
        );

        final settled =
            await waitForState(
                  bloc,
                  (state) => state is ContactsEmpty && !state.isSearching,
                )
                as ContactsEmpty;

        expect(settled.searchQuery, 'ada');
        expect(settled.isSearching, isFalse);
        verify(
          () => repository.searchContacts('ada', limit: 20, offset: 0),
        ).called(1);
      },
    );

    test(
      'clearing search during debounce clears isSearching and restores normal state',
      () async {
        final initial = contactsRange(start: 1, count: 2);
        await loadInitialPage(
          bloc: bloc,
          repository: repository,
          localStream: localStream,
          contacts: initial,
        );

        bloc.add(const ContactsSearchQueryChanged('ada'));
        final duringDebounce =
            await waitForState(
                  bloc,
                  (state) => state is ContactsLoaded && state.isSearching,
                )
                as ContactsLoaded;
        expect(duringDebounce.contacts.map((c) => c.id), [
          'remote_1',
          'remote_2',
        ]);

        bloc.add(const ContactsSearchCleared());
        final restored =
            await waitForState(
                  bloc,
                  (state) =>
                      state is ContactsLoaded &&
                      !state.isSearching &&
                      state.searchQuery.isEmpty,
                )
                as ContactsLoaded;

        expect(restored.contacts.map((c) => c.id), ['remote_1', 'remote_2']);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        verifyNever(
          () => repository.searchContacts(
            any(),
            limit: any(named: 'limit'),
            offset: any(named: 'offset'),
          ),
        );
      },
    );

    test(
      'refresh-triggered search supersedes older in-flight search for the same query',
      () async {
        final fastBloc = ContactsBloc(
          repository,
          searchDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(fastBloc.close);

        await loadInitialPage(
          bloc: fastBloc,
          repository: repository,
          localStream: localStream,
          contacts: contactsRange(start: 1, count: 2),
        );

        final olderSearchCompleter = Completer<List<Contact>>();
        final refreshSearchCompleter = Completer<List<Contact>>();
        var searchAttempt = 0;

        when(
          () => repository.searchContacts('ada', limit: 20, offset: 0),
        ).thenAnswer((_) {
          searchAttempt++;
          return searchAttempt == 1
              ? olderSearchCompleter.future
              : refreshSearchCompleter.future;
        });

        when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
          _,
        ) async {
          localStream.add([contact(1), contact(2), contact(99)]);
          return ContactPage(
            contacts: [contact(1), contact(2), contact(99)],
            total: 3,
            skip: 0,
            limit: 20,
          );
        });

        fastBloc.add(const ContactsSearchQueryChanged('ada'));
        await Future<void>.delayed(const Duration(milliseconds: 25));
        expect(searchAttempt, 1);

        fastBloc.add(const ContactsRefreshRequested());
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(searchAttempt, 2);

        // Complete the newer refresh-triggered search first.
        refreshSearchCompleter.complete([contact(99)]);
        final afterRefreshSearch =
            await waitForState(
                  fastBloc,
                  (state) =>
                      state is ContactsLoaded &&
                      !state.isRefreshing &&
                      !state.isSearching &&
                      state.contacts.length == 1 &&
                      state.contacts.single.id == 'remote_99',
                )
                as ContactsLoaded;

        expect(afterRefreshSearch.searchQuery, 'ada');
        expect(afterRefreshSearch.searchFailure, isNull);

        // Complete the older search afterward; it must not overwrite results,
        // loading state, or failure state.
        olderSearchCompleter.completeError(const CacheFailure('Stale failure'));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final finalState = fastBloc.state as ContactsLoaded;
        expect(finalState.searchQuery, 'ada');
        expect(finalState.isSearching, isFalse);
        expect(finalState.searchFailure, isNull);
        expect(finalState.contacts.map((c) => c.id), ['remote_99']);
      },
    );

    test(
      'refresh-triggered search emits loading state while preserving previous results',
      () async {
        final fastBloc = ContactsBloc(
          repository,
          searchDebounceDuration: const Duration(milliseconds: 10),
        );
        addTearDown(fastBloc.close);

        await loadInitialPage(
          bloc: fastBloc,
          repository: repository,
          localStream: localStream,
          contacts: contactsRange(start: 1, count: 2),
        );

        final refreshSearchCompleter = Completer<List<Contact>>();
        var searchCalls = 0;

        when(
          () => repository.searchContacts('ada', limit: 20, offset: 0),
        ).thenAnswer((_) {
          searchCalls++;
          if (searchCalls == 1) {
            return Future.value([contact(1)]);
          }
          return refreshSearchCompleter.future;
        });

        fastBloc.add(const ContactsSearchQueryChanged('ada'));
        await waitForState(
          fastBloc,
          (state) =>
              state is ContactsLoaded &&
              !state.isSearching &&
              state.searchQuery == 'ada' &&
              state.contacts.length == 1,
        );

        when(() => repository.fetchContacts(limit: 20, skip: 0)).thenAnswer((
          _,
        ) async {
          localStream.add([contact(1), contact(2), contact(99)]);
          return ContactPage(
            contacts: [contact(1), contact(2), contact(99)],
            total: 3,
            skip: 0,
            limit: 20,
          );
        });

        fastBloc.add(const ContactsRefreshRequested());

        final loadingDuringRefreshSearch =
            await waitForState(
                  fastBloc,
                  (state) =>
                      state is ContactsLoaded &&
                      state.isSearching &&
                      state.searchQuery == 'ada',
                )
                as ContactsLoaded;

        expect(loadingDuringRefreshSearch.contacts.map((c) => c.id), [
          'remote_1',
        ]);
        expect(loadingDuringRefreshSearch.searchFailure, isNull);

        refreshSearchCompleter.complete([contact(1), contact(99)]);

        final settled =
            await waitForState(
                  fastBloc,
                  (state) =>
                      state is ContactsLoaded &&
                      !state.isSearching &&
                      !state.isRefreshing &&
                      state.contacts.length == 2,
                )
                as ContactsLoaded;

        expect(settled.searchQuery, 'ada');
        expect(settled.contacts.map((c) => c.id), ['remote_1', 'remote_99']);
      },
    );

    test('propagates sync status stream changes into loaded state', () async {
      final syncStream = StreamController<Map<String, ContactSyncStatus>>();
      addTearDown(syncStream.close);
      when(
        () => repository.watchSyncStatuses(),
      ).thenAnswer((_) => syncStream.stream);
      final loaded = await loadInitialPage(
        bloc: bloc,
        repository: repository,
        localStream: localStream,
        contacts: contactsRange(start: 1, count: 2),
      );
      expect(loaded.syncStatuses, isEmpty);

      final failedStatus = ContactSyncStatus(
        state: ContactSyncState.failed,
        operationType: SyncOperationType.update,
        attempts: 2,
        lastError: 'Server unavailable.',
        nextRetryAt: DateTime(2026, 2, 1, 12, 2),
      );
      syncStream.add({'remote_1': failedStatus});
      final failedState =
          await waitForState(
                bloc,
                (state) =>
                    state is ContactsLoaded &&
                    state.syncStatuses.containsKey('remote_1'),
              )
              as ContactsLoaded;
      expect(failedState.syncStatuses['remote_1'], failedStatus);

      syncStream.add(const {});
      final clearedState =
          await waitForState(
                bloc,
                (state) =>
                    state is ContactsLoaded && state.syncStatuses.isEmpty,
              )
              as ContactsLoaded;
      expect(clearedState.syncStatuses, isEmpty);

      syncStream.add({'remote_1': failedStatus});
      await waitForState(
        bloc,
        (state) =>
            state is ContactsLoaded &&
            state.syncStatuses.containsKey('remote_1'),
      );
      syncStream.addError(StateError('status watcher failed'));
      final erroredState =
          await waitForState(
                bloc,
                (state) =>
                    state is ContactsLoaded && state.syncStatuses.isEmpty,
              )
              as ContactsLoaded;
      expect(erroredState.syncStatuses, isEmpty);
    });

    test('closing the bloc cancels the sync status subscription', () async {
      var statusCancelled = false;
      final syncStream = StreamController<Map<String, ContactSyncStatus>>(
        onCancel: () => statusCancelled = true,
      );
      addTearDown(syncStream.close);
      when(
        () => repository.watchSyncStatuses(),
      ).thenAnswer((_) => syncStream.stream);
      await loadInitialPage(
        bloc: bloc,
        repository: repository,
        localStream: localStream,
        contacts: contactsRange(start: 1, count: 1),
      );
      expect(syncStream.hasListener, isTrue);

      await bloc.close();

      expect(statusCancelled, isTrue);
      expect(syncStream.hasListener, isFalse);
    });

    test(
      'manual sync retry exposes in-flight state and revisioned feedback',
      () async {
        final retryCompleter = Completer<SyncRetryOutcome>();
        when(
          () => repository.retrySyncForContact('remote_1'),
        ).thenAnswer((_) => retryCompleter.future);
        await loadInitialPage(
          bloc: bloc,
          repository: repository,
          localStream: localStream,
          contacts: contactsRange(start: 1, count: 2),
        );

        bloc.add(const ContactsSyncRetryRequested('remote_1'));
        final retrying =
            await waitForState(
                  bloc,
                  (state) =>
                      state is ContactsLoaded &&
                      state.retryingContactIds.contains('remote_1'),
                )
                as ContactsLoaded;
        expect(retrying.retryingContactIds, {'remote_1'});
        expect(retrying.syncRetryFeedback, isNull);

        bloc.add(const ContactsSyncRetryRequested('remote_1'));
        bloc.add(const ContactsSyncRetryRequested('  remote_1  '));
        await pumpEventQueue();
        verify(() => repository.retrySyncForContact('remote_1')).called(1);

        retryCompleter.complete(SyncRetryOutcome.retried);
        final completed =
            await waitForState(
                  bloc,
                  (state) =>
                      state is ContactsLoaded &&
                      state.syncRetryFeedback?.revision == 1,
                )
                as ContactsLoaded;
        expect(completed.retryingContactIds, isEmpty);
        expect(completed.syncRetryFeedback?.contactId, 'remote_1');
        expect(completed.syncRetryFeedback?.outcome, SyncRetryOutcome.retried);

        when(
          () => repository.retrySyncForContact('remote_1'),
        ).thenAnswer((_) async => SyncRetryOutcome.offline);
        bloc.add(const ContactsSyncRetryRequested('remote_1'));
        final secondFeedback =
            await waitForState(
                  bloc,
                  (state) =>
                      state is ContactsLoaded &&
                      state.syncRetryFeedback?.revision == 2,
                )
                as ContactsLoaded;
        expect(secondFeedback.retryingContactIds, isEmpty);
        expect(
          secondFeedback.syncRetryFeedback?.outcome,
          SyncRetryOutcome.offline,
        );
        verify(() => repository.retrySyncForContact('remote_1')).called(1);
      },
    );

    test(
      'manual sync retry maps repository errors to unavailable feedback',
      () async {
        when(
          () => repository.retrySyncForContact('remote_1'),
        ).thenAnswer((_) async => throw Exception('storage failure'));
        await loadInitialPage(
          bloc: bloc,
          repository: repository,
          localStream: localStream,
          contacts: contactsRange(start: 1, count: 1),
        );

        bloc.add(const ContactsSyncRetryRequested('remote_1'));
        final state =
            await waitForState(
                  bloc,
                  (state) =>
                      state is ContactsLoaded &&
                      state.syncRetryFeedback != null,
                )
                as ContactsLoaded;

        expect(state.retryingContactIds, isEmpty);
        expect(state.syncRetryFeedback?.outcome, SyncRetryOutcome.unavailable);
      },
    );

    test('manual sync retry ignores blank contact ids', () async {
      await loadInitialPage(
        bloc: bloc,
        repository: repository,
        localStream: localStream,
        contacts: contactsRange(start: 1, count: 1),
      );

      bloc.add(const ContactsSyncRetryRequested('   '));
      await pumpEventQueue();

      verifyNever(() => repository.retrySyncForContact(any()));
      final state = bloc.state as ContactsLoaded;
      expect(state.retryingContactIds, isEmpty);
      expect(state.syncRetryFeedback, isNull);
    });

    test(
      'closing the bloc while a retry is in flight does not crash',
      () async {
        final retryCompleter = Completer<SyncRetryOutcome>();
        when(
          () => repository.retrySyncForContact('remote_1'),
        ).thenAnswer((_) => retryCompleter.future);
        await loadInitialPage(
          bloc: bloc,
          repository: repository,
          localStream: localStream,
          contacts: contactsRange(start: 1, count: 1),
        );
        bloc.add(const ContactsSyncRetryRequested('remote_1'));
        await waitForState(
          bloc,
          (state) =>
              state is ContactsLoaded &&
              state.retryingContactIds.contains('remote_1'),
        );

        await bloc.close();
        retryCompleter.complete(SyncRetryOutcome.retried);
        await pumpEventQueue();

        expect(bloc.isClosed, isTrue);
      },
    );
  });
}
