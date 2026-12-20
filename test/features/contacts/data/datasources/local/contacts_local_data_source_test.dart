import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_local_data_source.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';

Contact buildContact({
  required String id,
  int? remoteId,
  String firstName = 'Ada',
  String lastName = 'Lovelace',
  String? email,
  String? phone,
  String? imageUrl,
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

  test('persists a batch of contacts', () async {
    await dataSource.saveContacts([
      buildContact(
        id: 'remote_1',
        remoteId: 1,
        firstName: 'Ada',
        lastName: 'Lovelace',
        email: 'ada@example.com',
        phone: '+1 555 0100',
        imageUrl: 'https://example.com/ada.png',
      ),
      buildContact(
        id: 'remote_2',
        remoteId: 2,
        firstName: 'Grace',
        lastName: 'Hopper',
      ),
      buildContact(
        id: 'remote_3',
        remoteId: 3,
        firstName: 'Alan',
        lastName: 'Turing',
      ),
    ]);

    expect(await dataSource.countContacts(), 3);
    expect(
      (await dataSource.getContacts(limit: 10)).map((contact) => contact.id),
      ['remote_2', 'remote_1', 'remote_3'],
    );
  });

  test('retrieves a paginated collection', () async {
    await dataSource.saveContacts([
      buildContact(id: 'id-5', firstName: 'Dan', lastName: 'Davis'),
      buildContact(id: 'id-3', firstName: 'Alice', lastName: 'Brown'),
      buildContact(id: 'id-1', firstName: 'Amy', lastName: 'Adams'),
      buildContact(id: 'id-4', firstName: 'Cara', lastName: 'Clark'),
      buildContact(id: 'id-2', firstName: 'Bob', lastName: 'Brown'),
    ]);

    final firstPage = await dataSource.getContacts(limit: 2, offset: 0);
    final secondPage = await dataSource.getContacts(limit: 2, offset: 2);
    final thirdPage = await dataSource.getContacts(limit: 2, offset: 4);
    final pastEnd = await dataSource.getContacts(limit: 2, offset: 6);

    expect(firstPage.map((contact) => contact.id), ['id-1', 'id-3']);
    expect(secondPage.map((contact) => contact.id), ['id-2', 'id-4']);
    expect(thirdPage.map((contact) => contact.id), ['id-5']);
    expect(pastEnd, isEmpty);
  });

  test('retrieves an individual contact by local id', () async {
    await dataSource.saveContacts([
      buildContact(
        id: 'remote_7',
        remoteId: 7,
        firstName: 'Grace',
        lastName: 'Hopper',
        email: 'grace@example.com',
        phone: '+1 555 0101',
        imageUrl: 'https://example.com/grace.png',
      ),
    ]);

    final contact = await dataSource.getContactById('remote_7');

    expect(contact, isNotNull);
    expect(contact!.id, 'remote_7');
    expect(contact.remoteId, 7);
    expect(contact.firstName, 'Grace');
    expect(contact.lastName, 'Hopper');
    expect(contact.email, 'grace@example.com');
    expect(contact.phone, '+1 555 0101');
    expect(contact.imageUrl, 'https://example.com/grace.png');
    expect(contact.isLocallyCreated, isFalse);
    expect(contact.createdAt, isA<DateTime>());
    expect(contact.updatedAt, isA<DateTime>());
    expect(await dataSource.getContactById('missing-id'), isNull);
  });

  test('watches contacts and emits updates', () async {
    expect(await dataSource.watchContacts().first, isEmpty);

    final addedEmission = dataSource.watchContacts().firstWhere(
      (contacts) => contacts.isNotEmpty,
    );
    await dataSource.saveContacts([
      buildContact(id: 'local-1', firstName: 'First', isLocallyCreated: true),
    ]);

    final afterInsert = await addedEmission.timeout(const Duration(seconds: 2));
    expect(afterInsert, hasLength(1));
    expect(afterInsert.single.id, 'local-1');
    expect(afterInsert.single.firstName, 'First');

    final updatedEmission = dataSource.watchContacts().firstWhere(
      (contacts) =>
          contacts.isNotEmpty && contacts.single.firstName == 'Updated',
    );
    await dataSource.saveContacts([
      buildContact(id: 'local-1', firstName: 'Updated', isLocallyCreated: true),
    ]);

    final afterUpdate = await updatedEmission.timeout(
      const Duration(seconds: 2),
    );
    expect(afterUpdate.single.firstName, 'Updated');
  });

  test('preserves local ids when updating a local contact', () async {
    const localId = '550e8400-e29b-41d4-a716-446655440000';

    await dataSource.saveContacts([
      buildContact(id: localId, firstName: 'Original', isLocallyCreated: true),
    ]);
    await dataSource.saveContacts([
      buildContact(id: localId, firstName: 'Updated', isLocallyCreated: true),
    ]);

    final contact = await dataSource.getContactById(localId);

    expect(await dataSource.countContacts(), 1);
    expect(contact, isNotNull);
    expect(contact!.id, localId);
    expect(contact.remoteId, isNull);
    expect(contact.firstName, 'Updated');
    expect(contact.isLocallyCreated, isTrue);
  });

  test('persists duplicate remote contacts only once', () async {
    await dataSource.saveContacts([
      buildContact(id: 'remote_1', remoteId: 1, firstName: 'Original'),
    ]);
    await dataSource.saveContacts([
      buildContact(id: 'remote_1', remoteId: 1, firstName: 'Updated'),
      buildContact(id: 'remote_1', remoteId: 1, firstName: 'Updated'),
    ]);

    expect(await dataSource.countContacts(), 1);
    final contact = await dataSource.getContactById('remote_1');
    expect(contact, isNotNull);
    expect(contact!.id, 'remote_1');
    expect(contact.remoteId, 1);
    expect(contact.firstName, 'Updated');
  });

  group('searchContacts', () {
    test('maps matching rows into domain Contact entities', () async {
      await dataSource.saveContacts([
        buildContact(
          id: 'remote_1',
          remoteId: 1,
          firstName: 'Ada',
          lastName: 'Lovelace',
          email: 'ada@example.com',
          phone: '+1 555 0100',
          imageUrl: 'https://example.com/ada.png',
        ),
        buildContact(
          id: 'remote_2',
          remoteId: 2,
          firstName: 'Grace',
          lastName: 'Hopper',
          email: 'grace@example.com',
        ),
      ]);

      final results = await dataSource.searchContacts('ada');

      expect(results, hasLength(1));
      expect(results.single, isA<Contact>());
      expect(results.single.id, 'remote_1');
      expect(results.single.remoteId, 1);
      expect(results.single.firstName, 'Ada');
      expect(results.single.lastName, 'Lovelace');
      expect(results.single.email, 'ada@example.com');
      expect(results.single.phone, '+1 555 0100');
      expect(results.single.imageUrl, 'https://example.com/ada.png');
    });

    test('supports paginated search results', () async {
      await dataSource.saveContacts([
        buildContact(id: 'id-3', firstName: 'Cara', lastName: 'Brown'),
        buildContact(id: 'id-1', firstName: 'Alice', lastName: 'Brown'),
        buildContact(id: 'id-2', firstName: 'Bob', lastName: 'Brown'),
      ]);

      final firstPage = await dataSource.searchContacts(
        'Brown',
        limit: 2,
        offset: 0,
      );
      final secondPage = await dataSource.searchContacts(
        'Brown',
        limit: 2,
        offset: 2,
      );

      expect(firstPage.map((contact) => contact.id), ['id-1', 'id-2']);
      expect(secondPage.map((contact) => contact.id), ['id-3']);
    });

    test('maps search results with their stored timestamps', () async {
      final now = DateTime(2026, 1, 1);
      await dataSource.saveContacts([
        buildContact(
          id: 'remote_1',
          remoteId: 1,
          firstName: 'Ada',
          lastName: 'Lovelace',
          createdAt: now,
          updatedAt: now,
        ),
      ]);

      final results = await dataSource.searchContacts(
        'ada',
        limit: 10,
        offset: 0,
      );

      expect(results, hasLength(1));
      expect(results.single.id, 'remote_1');
      expect(results.single.createdAt, now);
    });
  });

  group('createContact and updateContact', () {
    test('creates and updates contacts with proper entity mapping', () async {
      final createdAt = DateTime(2026, 2, 1, 9, 0);
      final updatedAt = DateTime(2026, 2, 2, 10, 0);

      final created = await dataSource.createContact(
        Contact(
          id: 'local-1',
          firstName: 'Ada',
          lastName: 'Lovelace',
          email: 'ada@example.com',
          phone: '+1 555 0100',
          isLocallyCreated: true,
          createdAt: createdAt,
          updatedAt: createdAt,
        ),
      );

      expect(created.id, 'local-1');
      expect(created.isLocallyCreated, isTrue);
      expect(created.remoteId, isNull);

      final updated = await dataSource.updateContact(
        Contact(
          id: 'local-1',
          firstName: 'Ada',
          lastName: 'Byron',
          email: 'ada.byron@example.com',
          phone: '+1 555 0199',
          updatedAt: updatedAt,
        ),
      );

      expect(updated, isNotNull);
      expect(updated!.id, 'local-1');
      expect(updated.lastName, 'Byron');
      expect(updated.email, 'ada.byron@example.com');
      expect(updated.isLocallyCreated, isTrue);
      expect(updated.createdAt, createdAt);
      expect(updated.updatedAt, updatedAt);

      expect(
        await dataSource.updateContact(
          const Contact(id: 'missing', firstName: 'None'),
        ),
        isNull,
      );
    });

    test(
      'persists create and update operations through the database',
      () async {
        final now = DateTime(2026, 2, 1);
        final created = await dataSource.createContact(
          buildContact(
            id: 'local-1',
            firstName: 'Ada',
            lastName: 'Lovelace',
            email: 'ada@example.com',
            phone: '+1 555 0100',
            isLocallyCreated: true,
            createdAt: now,
            updatedAt: now,
          ),
        );
        expect(created.id, 'local-1');

        final updated = await dataSource.updateContact(created);
        expect(updated, isNotNull);
        expect(await dataSource.countContacts(), 1);
        expect(await database.contactsDao.getContactById('local-1'), isNotNull);
      },
    );
  });

  group('deleteContact', () {
    test('returns true and false for existing and missing contacts', () async {
      await dataSource.saveContacts([
        buildContact(id: 'local-1', firstName: 'Ada', isLocallyCreated: true),
      ]);

      expect(await dataSource.deleteContact('local-1'), isTrue);
      expect(await dataSource.deleteContact('missing'), isFalse);
      expect(await dataSource.getContactById('local-1'), isNull);
    });
  });
}
