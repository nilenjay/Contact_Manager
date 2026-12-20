import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_dao.dart';

ContactsCompanion buildContact({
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
  return ContactsCompanion(
    id: Value(id),
    remoteId: Value(remoteId),
    firstName: Value(firstName),
    lastName: Value(lastName),
    email: Value(email),
    phone: Value(phone),
    imageUrl: Value(imageUrl),
    isLocallyCreated: Value(isLocallyCreated),
    createdAt: createdAt == null ? const Value.absent() : Value(createdAt),
    updatedAt: updatedAt == null ? const Value.absent() : Value(updatedAt),
  );
}

void main() {
  late AppDatabase database;
  late ContactsDao dao;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    dao = database.contactsDao;
  });

  tearDown(() async {
    await database.close();
  });

  test('inserts a single contact', () async {
    final id = await dao.upsertContact(
      buildContact(
        id: 'remote_1',
        remoteId: 1,
        firstName: 'Ada',
        lastName: 'Lovelace',
        email: 'ada@example.com',
        phone: '+1 555 0100',
        imageUrl: 'https://example.com/ada.png',
      ),
    );

    expect(id, 'remote_1');
    expect(await dao.countContacts(), 1);

    final contact = await dao.getContactById('remote_1');
    expect(contact, isNotNull);
    expect(contact!.id, 'remote_1');
    expect(contact.remoteId, 1);
    expect(contact.firstName, 'Ada');
    expect(contact.lastName, 'Lovelace');
    expect(contact.email, 'ada@example.com');
    expect(contact.phone, '+1 555 0100');
    expect(contact.imageUrl, 'https://example.com/ada.png');
    expect(contact.isLocallyCreated, isFalse);
    expect(contact.createdAt, isA<DateTime>());
    expect(contact.updatedAt, isA<DateTime>());
  });

  test('inserts a batch of contacts and ignores repeated pages', () async {
    final batch = [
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
      buildContact(
        id: 'remote_3',
        remoteId: 3,
        firstName: 'Alan',
        lastName: 'Turing',
      ),
    ];

    await dao.upsertContacts(batch);

    expect(await dao.countContacts(), 3);
    expect((await dao.getContacts(limit: 10)).map((contact) => contact.id), [
      'remote_2',
      'remote_1',
      'remote_3',
    ]);

    await dao.upsertContacts(batch);

    expect(await dao.countContacts(), 3);
  });

  test(
    'updates a remote contact by remote id without creating duplicates',
    () async {
      await dao.upsertContact(
        buildContact(
          id: 'remote_7',
          remoteId: 7,
          firstName: 'Old',
          lastName: 'Name',
        ),
      );

      final id = await dao.upsertContact(
        buildContact(
          id: 'another-local-id',
          remoteId: 7,
          firstName: 'New',
          lastName: 'Name',
        ),
      );

      expect(id, 'remote_7');
      expect(await dao.countContacts(), 1);

      final updated = await dao.getContactById('remote_7');
      expect(updated, isNotNull);
      expect(updated!.remoteId, 7);
      expect(updated.firstName, 'New');
      expect(await dao.getContactById('another-local-id'), isNull);
    },
  );

  test(
    'updates a local contact in place without creating duplicates',
    () async {
      final localId = '550e8400-e29b-41d4-a716-446655440000';

      await dao.upsertContact(
        buildContact(
          id: localId,
          firstName: 'Original',
          isLocallyCreated: true,
        ),
      );
      await dao.upsertContact(
        buildContact(id: localId, firstName: 'Updated', isLocallyCreated: true),
      );

      expect(await dao.countContacts(), 1);
      final contact = await dao.getContactById(localId);
      expect(contact, isNotNull);
      expect(contact!.firstName, 'Updated');
      expect(contact.isLocallyCreated, isTrue);
      expect(contact.remoteId, isNull);
    },
  );

  test('retrieves contacts with deterministic pagination', () async {
    await dao.upsertContacts([
      buildContact(id: 'id-5', firstName: 'Dan', lastName: 'Davis'),
      buildContact(id: 'id-3', firstName: 'Alice', lastName: 'Brown'),
      buildContact(id: 'id-1', firstName: 'Amy', lastName: 'Adams'),
      buildContact(id: 'id-4', firstName: 'Cara', lastName: 'Clark'),
      buildContact(id: 'id-2', firstName: 'Bob', lastName: 'Brown'),
    ]);

    final firstPage = await dao.getContacts(limit: 2, offset: 0);
    final secondPage = await dao.getContacts(limit: 2, offset: 2);
    final thirdPage = await dao.getContacts(limit: 2, offset: 4);
    final pastEnd = await dao.getContacts(limit: 2, offset: 6);

    expect(firstPage.map((contact) => contact.id), ['id-1', 'id-3']);
    expect(secondPage.map((contact) => contact.id), ['id-2', 'id-4']);
    expect(thirdPage.map((contact) => contact.id), ['id-5']);
    expect(pastEnd, isEmpty);
  });

  test('returns null when a contact cannot be found by local id', () async {
    expect(await dao.getContactById('missing-id'), isNull);
  });

  test('watches contacts and emits updates after database changes', () async {
    expect(await dao.watchContacts().first, isEmpty);

    final addedEmission = dao.watchContacts().firstWhere(
      (contacts) => contacts.isNotEmpty,
    );
    await dao.upsertContact(
      buildContact(id: 'local-1', firstName: 'First', isLocallyCreated: true),
    );
    final afterInsert = await addedEmission.timeout(const Duration(seconds: 2));
    expect(afterInsert, hasLength(1));
    expect(afterInsert.single.firstName, 'First');

    final updatedEmission = dao.watchContacts().firstWhere(
      (contacts) =>
          contacts.isNotEmpty && contacts.single.firstName == 'Updated',
    );
    await dao.upsertContact(
      buildContact(id: 'local-1', firstName: 'Updated', isLocallyCreated: true),
    );
    final afterUpdate = await updatedEmission.timeout(
      const Duration(seconds: 2),
    );
    expect(afterUpdate.single.firstName, 'Updated');

    final clearedEmission = dao.watchContacts().firstWhere(
      (contacts) => contacts.isEmpty,
    );
    await dao.clearContacts();
    expect(await clearedEmission.timeout(const Duration(seconds: 2)), isEmpty);
  });

  test('handles an empty database', () async {
    expect(await dao.countContacts(), 0);
    expect(await dao.getContacts(), isEmpty);
    expect(await dao.getContactById('missing-id'), isNull);
    expect(await dao.watchContacts().first, isEmpty);
    expect(await dao.clearContacts(), 0);
  });

  test('keeps remote and locally created identifiers separate', () async {
    const firstLocalId = '550e8400-e29b-41d4-a716-446655440000';
    const secondLocalId = '8c1f26b4-6c4f-4c6a-9f6d-0d9c7b2a1f11';

    await dao.upsertContacts([
      buildContact(
        id: firstLocalId,
        firstName: 'Local',
        lastName: 'One',
        isLocallyCreated: true,
      ),
      buildContact(
        id: secondLocalId,
        firstName: 'Local',
        lastName: 'Two',
        isLocallyCreated: true,
      ),
      buildContact(
        id: 'remote_1',
        remoteId: 1,
        firstName: 'Remote',
        lastName: 'User',
      ),
    ]);

    expect(await dao.countContacts(), 3);
    expect(firstLocalId, isNot('remote_1'));

    final local = await dao.getContactById(firstLocalId);
    expect(local, isNotNull);
    expect(local!.remoteId, isNull);
    expect(local.isLocallyCreated, isTrue);

    final secondLocal = await dao.getContactById(secondLocalId);
    expect(secondLocal, isNotNull);
    expect(secondLocal!.remoteId, isNull);

    final remote = await dao.getContactById('remote_1');
    expect(remote, isNotNull);
    expect(remote!.remoteId, 1);
    expect(remote.isLocallyCreated, isFalse);
  });

  group('searchContacts', () {
    setUp(() async {
      await dao.upsertContacts([
        buildContact(
          id: 'id-1',
          firstName: 'Ada',
          lastName: 'Lovelace',
          email: 'ada.lovelace@example.com',
        ),
        buildContact(
          id: 'id-2',
          firstName: 'Grace',
          lastName: 'Hopper',
          email: 'grace@navy.mil',
        ),
        buildContact(
          id: 'id-3',
          firstName: 'Alan',
          lastName: 'Turing',
          email: 'alan_turing@bletchley.org',
        ),
        buildContact(
          id: 'id-4',
          firstName: 'Alice',
          lastName: 'Brown',
          email: 'alice@100percent.com',
        ),
        buildContact(
          id: 'id-5',
          firstName: 'Bob',
          lastName: 'Brown',
          email: null,
        ),
        buildContact(
          id: 'id-0',
          firstName: 'Bob',
          lastName: 'Brown',
          email: 'bob0@example.com',
        ),
      ]);
    });

    test('matches by first name', () async {
      final results = await dao.searchContacts('Grace');
      expect(results.map((contact) => contact.id), ['id-2']);
    });

    test('matches by last name', () async {
      final results = await dao.searchContacts('Turing');
      expect(results.map((contact) => contact.id), ['id-3']);
    });

    test('matches by full name across first and last name', () async {
      final results = await dao.searchContacts('Ada Lovelace');
      expect(results.map((contact) => contact.id), ['id-1']);

      final partialFullName = await dao.searchContacts('ada love');
      expect(partialFullName.map((contact) => contact.id), ['id-1']);
    });

    test('matches partial substrings', () async {
      final results = await dao.searchContacts('ov');
      expect(results.map((contact) => contact.id), ['id-1']);
    });

    test('matches full and partial email addresses', () async {
      final fullEmail = await dao.searchContacts('grace@navy.mil');
      expect(fullEmail.map((contact) => contact.id), ['id-2']);

      final partialEmail = await dao.searchContacts('@bletchley');
      expect(partialEmail.map((contact) => contact.id), ['id-3']);
    });

    test('performs case-insensitive matching', () async {
      final results = await dao.searchContacts('aDa LoVeLaCe');
      expect(results.map((contact) => contact.id), ['id-1']);
    });

    test('returns empty list when there are no matches', () async {
      final results = await dao.searchContacts('Nonexistent');
      expect(results, isEmpty);
    });

    test(
      'returns empty list for null, empty, and whitespace queries',
      () async {
        expect(await dao.searchContacts(null), isEmpty);
        expect(await dao.searchContacts(''), isEmpty);
        expect(await dao.searchContacts('   \t\n  '), isEmpty);
      },
    );

    test('escapes SQL LIKE wildcard characters safely', () async {
      await dao.upsertContact(
        buildContact(
          id: 'id-pct',
          firstName: '100% Real',
          lastName: 'User_Name',
          email: 'test_user@example.com',
        ),
      );

      final percentMatches = await dao.searchContacts('%');
      expect(percentMatches.map((contact) => contact.id), ['id-pct']);

      final underscoreMatches = await dao.searchContacts('User_Name');
      expect(underscoreMatches.map((contact) => contact.id), ['id-pct']);
    });

    test(
      'preserves deterministic ordering by lastName, firstName, id',
      () async {
        final results = await dao.searchContacts('Brown');
        expect(results.map((contact) => contact.id), ['id-4', 'id-0', 'id-5']);
      },
    );

    test('supports pagination with limit and offset', () async {
      final firstPage = await dao.searchContacts('Brown', limit: 2, offset: 0);
      final secondPage = await dao.searchContacts('Brown', limit: 2, offset: 2);
      final pastEnd = await dao.searchContacts('Brown', limit: 2, offset: 4);

      expect(firstPage.map((contact) => contact.id), ['id-4', 'id-0']);
      expect(secondPage.map((contact) => contact.id), ['id-5']);
      expect(pastEnd, isEmpty);
    });
  });

  group('insertContact and updateContactById', () {
    test('inserts a new contact', () async {
      await dao.insertContact(
        buildContact(
          id: 'local-uuid-1',
          firstName: 'Ada',
          lastName: 'Lovelace',
          email: 'ada@example.com',
          phone: '+1 555 0100',
          isLocallyCreated: true,
        ),
      );

      expect(await dao.countContacts(), 1);
      final stored = await dao.getContactById('local-uuid-1');
      expect(stored, isNotNull);
      expect(stored!.remoteId, isNull);
      expect(stored.isLocallyCreated, isTrue);
    });

    test(
      'updates an existing contact while preserving metadata and avoiding duplicates',
      () async {
        final createdAt = DateTime(2026, 1, 1, 10, 0);
        final initialUpdatedAt = DateTime(2026, 1, 1, 10, 0);
        final newUpdatedAt = DateTime(2026, 1, 2, 12, 30);

        await dao.insertContact(
          buildContact(
            id: 'remote_7',
            remoteId: 7,
            firstName: 'Old',
            lastName: 'Name',
            email: 'old@example.com',
            phone: '111-111-1111',
            isLocallyCreated: false,
            createdAt: createdAt,
            updatedAt: initialUpdatedAt,
          ),
        );

        final updated = await dao.updateContactById(
          'remote_7',
          ContactsCompanion(
            id: const Value('wrong-id-ignored'),
            remoteId: const Value(999),
            firstName: const Value('New'),
            lastName: const Value('Name'),
            email: const Value('new@example.com'),
            phone: const Value('222-222-2222'),
            isLocallyCreated: const Value(true),
            createdAt: Value(DateTime(2030, 1, 1)),
            updatedAt: Value(newUpdatedAt),
          ),
        );

        expect(updated, isTrue);
        expect(await dao.countContacts(), 1);

        final stored = await dao.getContactById('remote_7');
        expect(stored, isNotNull);
        expect(stored!.id, 'remote_7');
        expect(stored.remoteId, 7);
        expect(stored.isLocallyCreated, isFalse);
        expect(stored.createdAt, createdAt);
        expect(stored.updatedAt, newUpdatedAt);
        expect(stored.firstName, 'New');
        expect(stored.email, 'new@example.com');
        expect(stored.phone, '222-222-2222');
      },
    );

    test(
      'returns false and does not insert when updating a nonexistent id',
      () async {
        final updated = await dao.updateContactById(
          'missing-id',
          const ContactsCompanion(
            firstName: Value('Ghost'),
            lastName: Value('User'),
          ),
        );

        expect(updated, isFalse);
        expect(await dao.countContacts(), 0);
      },
    );
  });

  group('deleteContactById', () {
    test('deletes only the targeted contact by local id', () async {
      await dao.upsertContacts([
        buildContact(id: 'local-1', firstName: 'Ada', isLocallyCreated: true),
        buildContact(id: 'remote_2', remoteId: 2, firstName: 'Grace'),
      ]);

      final deleted = await dao.deleteContactById('local-1');

      expect(deleted, isTrue);
      expect(await dao.getContactById('local-1'), isNull);
      expect(await dao.getContactById('remote_2'), isNotNull);
      expect(await dao.countContacts(), 1);
    });

    test('returns false when deleting a nonexistent id', () async {
      await dao.upsertContact(
        buildContact(id: 'remote_1', remoteId: 1, firstName: 'Ada'),
      );

      final deleted = await dao.deleteContactById('missing-id');

      expect(deleted, isFalse);
      expect(await dao.countContacts(), 1);
    });
  });
}
