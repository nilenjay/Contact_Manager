import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/core/errors/api_exception.dart';
import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_local_data_source.dart';
import 'package:contact_manager/features/contacts/data/datasources/remote/contacts_remote_data_source.dart';
import 'package:contact_manager/features/contacts/data/models/contact_model.dart';
import 'package:contact_manager/features/contacts/data/models/contact_page_model.dart';
import 'package:contact_manager/features/contacts/data/repositories/contacts_repository_impl.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';

class MockContactsRemoteDataSource extends Mock
    implements ContactsRemoteDataSource {}

class MockContactsLocalDataSource extends Mock
    implements ContactsLocalDataSource {}

Contact buildContact({
  required String id,
  int? remoteId,
  String firstName = 'Ada',
  String lastName = 'Lovelace',
  bool isLocallyCreated = false,
}) {
  return Contact(
    id: id,
    remoteId: remoteId,
    firstName: firstName,
    lastName: lastName,
    isLocallyCreated: isLocallyCreated,
  );
}

void main() {
  setUpAll(() {
    registerFallbackValue(<Contact>[]);
    registerFallbackValue(const Contact(id: 'fallback'));
  });

  const ada = ContactModel(
    id: 1,
    firstName: 'Ada',
    lastName: 'Lovelace',
    email: 'ada@example.com',
    phone: '+1 555 0100',
    image: 'https://example.com/ada.png',
  );
  const grace = ContactModel(id: 2, firstName: 'Grace', lastName: 'Hopper');
  const page = ContactPageModel(
    users: [ada, grace],
    total: 2,
    skip: 0,
    limit: 10,
  );
  const emptyPage = ContactPageModel(users: [], total: 0, skip: 0, limit: 10);

  group('with a mocked local data source', () {
    late MockContactsRemoteDataSource remoteDataSource;
    late MockContactsLocalDataSource localDataSource;
    late ContactsRepositoryImpl repository;

    setUp(() {
      remoteDataSource = MockContactsRemoteDataSource();
      localDataSource = MockContactsLocalDataSource();
      repository = ContactsRepositoryImpl(remoteDataSource, localDataSource);
    });

    test('persists fetched contacts before completing', () async {
      final saveCompleter = Completer<void>();

      when(
        () => remoteDataSource.getContacts(limit: 10, skip: 0),
      ).thenAnswer((_) async => page);
      when(
        () => localDataSource.saveContacts(any()),
      ).thenAnswer((_) => saveCompleter.future);

      var completed = false;
      final resultFuture = repository.fetchContacts(limit: 10, skip: 0);
      unawaited(resultFuture.then((_) => completed = true));

      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);

      saveCompleter.complete();
      final result = await resultFuture;
      await Future<void>.delayed(Duration.zero);

      expect(completed, isTrue);
      expect(result.contacts, hasLength(2));
      expect(result.contacts.first, isA<Contact>());
      expect(result.contacts.first.id, 'remote_1');
      expect(result.contacts.first.remoteId, 1);
      expect(result.contacts.first.email, 'ada@example.com');
      expect(result.contacts.first.isLocallyCreated, isFalse);
      expect(result.total, 2);
      expect(result.skip, 0);
      expect(result.limit, 10);
      expect(result.hasMore, isFalse);

      final saved =
          verify(
                () => localDataSource.saveContacts(captureAny()),
              ).captured.single
              as List<Contact>;

      expect(saved.map((contact) => contact.id), ['remote_1', 'remote_2']);
      expect(saved.first, isA<Contact>());
    });

    test('delegates the local stream with pagination', () async {
      const contact = Contact(id: 'remote_1', remoteId: 1);

      when(
        () => localDataSource.watchContacts(limit: 10, offset: 5),
      ).thenAnswer((_) => Stream.value([contact]));

      final contacts = await repository
          .watchContacts(limit: 10, offset: 5)
          .first;

      expect(contacts, hasLength(1));
      expect(contacts.single, same(contact));
      verify(
        () => localDataSource.watchContacts(limit: 10, offset: 5),
      ).called(1);
    });

    test('retrieves a contact and count from the local data source', () async {
      const contact = Contact(id: 'remote_1', remoteId: 1);

      when(
        () => localDataSource.getContactById('remote_1'),
      ).thenAnswer((_) async => contact);
      when(() => localDataSource.countContacts()).thenAnswer((_) async => 4);

      expect(await repository.getContactById('remote_1'), same(contact));
      expect(await repository.getContactCount(), 4);
    });

    test('handles empty remote results', () async {
      when(
        () => remoteDataSource.getContacts(limit: 10, skip: 0),
      ).thenAnswer((_) async => emptyPage);
      when(() => localDataSource.saveContacts(any())).thenAnswer((_) async {});

      final result = await repository.fetchContacts(limit: 10, skip: 0);

      expect(result.contacts, isEmpty);
      expect(result.total, 0);
      expect(result.hasMore, isFalse);

      final saved =
          verify(
                () => localDataSource.saveContacts(captureAny()),
              ).captured.single
              as List<Contact>;

      expect(saved, isEmpty);
    });

    test(
      'translates local persistence exceptions into CacheFailure with cause',
      () async {
        final exception = Exception('disk full');
        when(
          () => remoteDataSource.getContacts(limit: 10, skip: 0),
        ).thenAnswer((_) async => page);
        when(() => localDataSource.saveContacts(any())).thenThrow(exception);

        await expectLater(
          repository.fetchContacts(limit: 10, skip: 0),
          throwsA(
            isA<CacheFailure>()
                .having(
                  (failure) => failure.message,
                  'message',
                  contains('saved locally'),
                )
                .having((failure) => failure.cause, 'cause', same(exception)),
          ),
        );
      },
    );

    test('does not catch programming errors from local persistence', () async {
      final error = StateError('programming error');
      when(
        () => remoteDataSource.getContacts(limit: 10, skip: 0),
      ).thenAnswer((_) async => page);
      when(() => localDataSource.saveContacts(any())).thenThrow(error);

      await expectLater(
        repository.fetchContacts(limit: 10, skip: 0),
        throwsA(same(error)),
      );
    });

    test(
      'translates local read exceptions into CacheFailure with cause',
      () async {
        final exception = Exception('database unavailable');
        when(
          () => localDataSource.getContactById('remote_1'),
        ).thenThrow(exception);
        when(() => localDataSource.countContacts()).thenThrow(exception);

        await expectLater(
          repository.getContactById('remote_1'),
          throwsA(
            isA<CacheFailure>().having(
              (failure) => failure.cause,
              'cause',
              same(exception),
            ),
          ),
        );
        await expectLater(
          repository.getContactCount(),
          throwsA(
            isA<CacheFailure>().having(
              (failure) => failure.cause,
              'cause',
              same(exception),
            ),
          ),
        );
      },
    );

    test(
      'translates local stream exceptions into CacheFailure with cause',
      () async {
        final exception = Exception('read failed');
        when(
          () => localDataSource.watchContacts(limit: null, offset: 0),
        ).thenAnswer((_) => Stream<List<Contact>>.error(exception));

        await expectLater(
          repository.watchContacts(),
          emitsError(
            isA<CacheFailure>()
                .having(
                  (failure) => failure.message,
                  'message',
                  contains('loaded from local storage'),
                )
                .having((failure) => failure.cause, 'cause', same(exception)),
          ),
        );
      },
    );

    test(
      'translates synchronous local stream exceptions into stream errors',
      () async {
        final exception = Exception('read failed immediately');
        when(
          () => localDataSource.watchContacts(limit: null, offset: 0),
        ).thenThrow(exception);

        await expectLater(
          repository.watchContacts(),
          emitsError(
            isA<CacheFailure>().having(
              (failure) => failure.cause,
              'cause',
              same(exception),
            ),
          ),
        );
      },
    );

    test(
      'searchContacts delegates to local data source without remote calls',
      () async {
        const contact = Contact(
          id: 'remote_1',
          remoteId: 1,
          firstName: 'Ada',
          lastName: 'Lovelace',
        );
        when(
          () => localDataSource.searchContacts('ada', limit: 15, offset: 5),
        ).thenAnswer((_) async => [contact]);

        final results = await repository.searchContacts(
          'ada',
          limit: 15,
          offset: 5,
        );

        expect(results, [same(contact)]);
        verify(
          () => localDataSource.searchContacts('ada', limit: 15, offset: 5),
        ).called(1);
        verifyZeroInteractions(remoteDataSource);
      },
    );

    test(
      'searchContacts translates local exceptions into CacheFailure with cause',
      () async {
        final exception = Exception('search failed');
        when(
          () => localDataSource.searchContacts('ada', limit: 20, offset: 0),
        ).thenThrow(exception);

        await expectLater(
          repository.searchContacts('ada'),
          throwsA(
            isA<CacheFailure>()
                .having(
                  (failure) => failure.message,
                  'message',
                  contains('searched in local storage'),
                )
                .having((failure) => failure.cause, 'cause', same(exception)),
          ),
        );
        verifyZeroInteractions(remoteDataSource);
      },
    );

    test(
      'searchContacts does not catch programming errors from local storage',
      () async {
        final error = StateError('programming error');
        when(
          () => localDataSource.searchContacts('ada', limit: 20, offset: 0),
        ).thenThrow(error);

        await expectLater(
          repository.searchContacts('ada'),
          throwsA(same(error)),
        );
        verifyZeroInteractions(remoteDataSource);
      },
    );
  });

  group('with a real local data source', () {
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

    test('persists a successful remote page locally', () async {
      when(
        () => remoteDataSource.getContacts(limit: 10, skip: 0),
      ).thenAnswer((_) async => page);

      final result = await repository.fetchContacts(limit: 10, skip: 0);

      expect(await localDataSource.countContacts(), 2);

      final stored = await localDataSource.getContactById('remote_1');
      expect(stored, isNotNull);
      expect(stored!.id, 'remote_1');
      expect(stored.remoteId, 1);
      expect(stored.firstName, 'Ada');
      expect(stored.lastName, 'Lovelace');
      expect(stored.email, 'ada@example.com');
      expect(stored.phone, '+1 555 0100');
      expect(stored.imageUrl, 'https://example.com/ada.png');
      expect(stored.isLocallyCreated, isFalse);

      expect(result.contacts, hasLength(2));
      expect(result.contacts.first, isA<Contact>());
      expect(result.contacts.first.id, 'remote_1');
      expect(result.contacts.first.remoteId, 1);
    });

    test('remote failure preserves existing contacts', () async {
      await localDataSource.saveContacts([
        buildContact(
          id: 'local-1',
          firstName: 'Existing',
          isLocallyCreated: true,
        ),
      ]);

      when(() => remoteDataSource.getContacts(limit: 10, skip: 0)).thenAnswer(
        (_) async => throw const ApiException(
          message: 'offline',
          type: ApiErrorType.network,
        ),
      );

      await expectLater(
        repository.fetchContacts(limit: 10, skip: 0),
        throwsA(
          isA<NetworkFailure>().having(
            (failure) => failure.message,
            'message',
            'offline',
          ),
        ),
      );

      expect(await localDataSource.countContacts(), 1);
      final existing = await localDataSource.getContactById('local-1');
      expect(existing, isNotNull);
      expect(existing!.firstName, 'Existing');
    });

    test('re-fetching the same page does not create duplicates', () async {
      when(
        () => remoteDataSource.getContacts(limit: 10, skip: 0),
      ).thenAnswer((_) async => page);

      await repository.fetchContacts(limit: 10, skip: 0);
      await repository.fetchContacts(limit: 10, skip: 0);

      expect(await localDataSource.countContacts(), 2);

      final contacts = await localDataSource.getContacts(limit: 10);
      expect(
        contacts.map((contact) => contact.id),
        unorderedEquals(['remote_1', 'remote_2']),
      );
    });

    test('exposes stored contacts through the local stream', () async {
      when(
        () => remoteDataSource.getContacts(limit: 10, skip: 0),
      ).thenAnswer((_) async => page);

      await repository.fetchContacts(limit: 10, skip: 0);

      final contacts = await repository.watchContacts().first;

      expect(contacts, hasLength(2));
      expect(contacts, everyElement(isA<Contact>()));
      expect(contacts, everyElement(isNot(isA<ContactModel>())));
      expect(
        contacts.map((contact) => contact.id),
        unorderedEquals(['remote_1', 'remote_2']),
      );
    });

    test('searches stored contacts locally without calling remote', () async {
      await localDataSource.saveContacts([
        buildContact(
          id: 'remote_1',
          remoteId: 1,
          firstName: 'Ada',
          lastName: 'Lovelace',
        ),
        buildContact(
          id: 'remote_2',
          remoteId: 2,
          firstName: 'Grace',
          lastName: 'Hopper',
        ),
      ]);

      final results = await repository.searchContacts('grace');

      expect(results.map((contact) => contact.id), ['remote_2']);
      verifyZeroInteractions(remoteDataSource);
    });

    test(
      'createContact generates UUID v4 local contact and persists locally',
      () async {
        final created = await repository.createContact(
          firstName: '  Ada  ',
          lastName: '  Lovelace ',
          email: ' ada@example.com ',
          phone: ' +1 555 0100 ',
        );

        expect(created.id, isNotEmpty);
        expect(created.remoteId, isNull);
        expect(created.isLocallyCreated, isTrue);
        expect(created.firstName, 'Ada');
        expect(created.lastName, 'Lovelace');
        expect(created.email, 'ada@example.com');
        expect(created.phone, '+1 555 0100');
        expect(created.createdAt, isNotNull);
        expect(created.updatedAt, isNotNull);

        final stored = await localDataSource.getContactById(created.id);
        expect(stored, isNotNull);
        expect(stored!.id, created.id);
        verifyZeroInteractions(remoteDataSource);
      },
    );

    test(
      'updateContact preserves remote metadata and updates fields locally',
      () async {
        final createdAt = DateTime(2026, 1, 1, 8, 0);
        await localDataSource.saveContacts([
          Contact(
            id: 'remote_1',
            remoteId: 1,
            firstName: 'Ada',
            lastName: 'Lovelace',
            email: 'ada@example.com',
            phone: '+1 555 0100',
            isLocallyCreated: false,
            createdAt: createdAt,
            updatedAt: createdAt,
          ),
        ]);

        final updated = await repository.updateContact(
          const Contact(
            id: 'remote_1',
            remoteId: 999,
            firstName: '  Ada  ',
            lastName: '  Byron ',
            email: ' ada.byron@example.com ',
            phone: ' +1 555 0199 ',
            isLocallyCreated: true,
          ),
        );

        expect(updated.id, 'remote_1');
        expect(updated.remoteId, 1);
        expect(updated.isLocallyCreated, isFalse);
        expect(updated.createdAt, createdAt);
        expect(updated.updatedAt!.isAfter(createdAt), isTrue);
        expect(updated.lastName, 'Byron');
        verifyZeroInteractions(remoteDataSource);
      },
    );

    test(
      'createContact generates UUID v4 local contact and persists locally',
      () async {
        final created = await repository.createContact(
          firstName: '  Ada  ',
          lastName: '  Lovelace ',
          email: ' ada@example.com ',
          phone: ' +1 555 0100 ',
        );

        expect(created.id, isNotEmpty);
        expect(created.remoteId, isNull);
        expect(created.isLocallyCreated, isTrue);
        expect(created.firstName, 'Ada');
        expect(created.lastName, 'Lovelace');
        expect(created.email, 'ada@example.com');
        expect(created.phone, '+1 555 0100');
        expect(created.createdAt, isNotNull);
        expect(created.updatedAt, isNotNull);

        final stored = await localDataSource.getContactById(created.id);
        expect(stored, isNotNull);
        expect(stored!.id, created.id);
        verifyZeroInteractions(remoteDataSource);
      },
    );

    test(
      'updateContact preserves remote metadata and updates fields locally',
      () async {
        final createdAt = DateTime(2026, 1, 1, 8, 0);
        await localDataSource.saveContacts([
          Contact(
            id: 'remote_1',
            remoteId: 1,
            firstName: 'Ada',
            lastName: 'Lovelace',
            email: 'ada@example.com',
            phone: '+1 555 0100',
            isLocallyCreated: false,
            createdAt: createdAt,
            updatedAt: createdAt,
          ),
        ]);

        final updated = await repository.updateContact(
          const Contact(
            id: 'remote_1',
            remoteId: 999,
            firstName: '  Ada  ',
            lastName: '  Byron ',
            email: ' ada.byron@example.com ',
            phone: ' +1 555 0199 ',
            isLocallyCreated: true,
          ),
        );

        expect(updated.id, 'remote_1');
        expect(updated.remoteId, 1);
        expect(updated.isLocallyCreated, isFalse);
        expect(updated.createdAt, createdAt);
        expect(updated.updatedAt!.isAfter(createdAt), isTrue);
        expect(updated.lastName, 'Byron');
        verifyZeroInteractions(remoteDataSource);
      },
    );
  });

  group('createContact and updateContact failure handling', () {
    late MockContactsRemoteDataSource remoteDataSource;
    late MockContactsLocalDataSource localDataSource;
    late ContactsRepositoryImpl repository;

    setUp(() {
      remoteDataSource = MockContactsRemoteDataSource();
      localDataSource = MockContactsLocalDataSource();
      repository = ContactsRepositoryImpl(remoteDataSource, localDataSource);
    });

    test(
      'createContact translates local exception into CacheFailure',
      () async {
        final exception = Exception('insert failed');
        when(() => localDataSource.createContact(any())).thenThrow(exception);

        await expectLater(
          repository.createContact(
            firstName: 'Ada',
            email: 'ada@example.com',
            phone: '+1 555 0100',
          ),
          throwsA(
            isA<CacheFailure>().having(
              (f) => f.cause,
              'cause',
              same(exception),
            ),
          ),
        );
        verifyZeroInteractions(remoteDataSource);
      },
    );

    test(
      'updateContact translates local exception into CacheFailure',
      () async {
        final exception = Exception('update failed');
        when(
          () => localDataSource.getContactById('remote_1'),
        ).thenThrow(exception);

        await expectLater(
          repository.updateContact(
            const Contact(id: 'remote_1', firstName: 'Ada'),
          ),
          throwsA(
            isA<CacheFailure>().having(
              (f) => f.cause,
              'cause',
              same(exception),
            ),
          ),
        );
        verifyZeroInteractions(remoteDataSource);
      },
    );
  });

  group('createContact and updateContact failure handling', () {
    late MockContactsRemoteDataSource remoteDataSource;
    late MockContactsLocalDataSource localDataSource;
    late ContactsRepositoryImpl repository;

    setUp(() {
      remoteDataSource = MockContactsRemoteDataSource();
      localDataSource = MockContactsLocalDataSource();
      repository = ContactsRepositoryImpl(remoteDataSource, localDataSource);
    });

    test(
      'createContact translates local exception into CacheFailure',
      () async {
        final exception = Exception('insert failed');
        when(() => localDataSource.createContact(any())).thenThrow(exception);

        await expectLater(
          repository.createContact(
            firstName: 'Ada',
            email: 'ada@example.com',
            phone: '+1 555 0100',
          ),
          throwsA(
            isA<CacheFailure>().having(
              (f) => f.cause,
              'cause',
              same(exception),
            ),
          ),
        );
        verifyZeroInteractions(remoteDataSource);
      },
    );

    test(
      'updateContact translates local exception into CacheFailure',
      () async {
        final exception = Exception('update failed');
        when(
          () => localDataSource.getContactById('remote_1'),
        ).thenThrow(exception);

        await expectLater(
          repository.updateContact(
            const Contact(id: 'remote_1', firstName: 'Ada'),
          ),
          throwsA(
            isA<CacheFailure>().having(
              (f) => f.cause,
              'cause',
              same(exception),
            ),
          ),
        );
        verifyZeroInteractions(remoteDataSource);
      },
    );

    test(
      'deleteContact translates local exception into CacheFailure',
      () async {
        final exception = Exception('delete failed');
        when(
          () => localDataSource.deleteContact('remote_1'),
        ).thenThrow(exception);

        await expectLater(
          repository.deleteContact('remote_1'),
          throwsA(
            isA<CacheFailure>().having(
              (f) => f.cause,
              'cause',
              same(exception),
            ),
          ),
        );
        verifyZeroInteractions(remoteDataSource);
      },
    );
  });
}
