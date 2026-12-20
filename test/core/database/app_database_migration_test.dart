import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/core/database/app_database.dart';

class _LegacyV1Database extends drift.GeneratedDatabase {
  _LegacyV1Database(super.executor);

  @override
  int get schemaVersion => 1;

  @override
  Iterable<drift.TableInfo<drift.Table, Object?>> get allTables => const [];

  @override
  List<drift.DatabaseSchemaEntity> get allSchemaEntities => const [];
}

void main() {
  test('migrates from schema version 1 to version 3', () async {
    final tempDirectory = await Directory.systemTemp.createTemp(
      'contact_manager_migration_test_',
    );
    addTearDown(() async {
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    });

    final databaseFile = File(
      '${tempDirectory.path}${Platform.pathSeparator}contacts.sqlite',
    );

    final legacyDatabase = _LegacyV1Database(NativeDatabase(databaseFile));
    await legacyDatabase.customStatement(
      'CREATE TABLE legacy_sentinel ('
      'id INTEGER PRIMARY KEY, '
      'value TEXT NOT NULL'
      ')',
    );
    await legacyDatabase.customStatement(
      "INSERT INTO legacy_sentinel (id, value) VALUES (1, 'preserved')",
    );
    final versionBefore = await legacyDatabase
        .customSelect('PRAGMA user_version')
        .getSingle();
    expect(versionBefore.data['user_version'], 1);
    await legacyDatabase.close();

    final database = AppDatabase(NativeDatabase(databaseFile));
    addTearDown(database.close);

    final versionAfter = await database
        .customSelect('PRAGMA user_version')
        .getSingle();
    expect(versionAfter.data['user_version'], 3);

    final tables = await database
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name IN ('contacts', 'sync_queue')",
        )
        .get();
    expect(
      tables.map((row) => row.data['name']),
      unorderedEquals(['contacts', 'sync_queue']),
    );

    final legacyRow = await database
        .customSelect('SELECT value FROM legacy_sentinel WHERE id = 1')
        .getSingle();
    expect(legacyRow.data['value'], 'preserved');

    expect(await database.contactsDao.countContacts(), 0);
    await database.contactsDao.upsertContact(
      ContactsCompanion(id: drift.Value('remote_1')),
    );
    expect(await database.contactsDao.countContacts(), 1);
  });

  test(
    'migrates from schema version 2 to version 3 preserving existing contacts',
    () async {
      final tempDirectory = await Directory.systemTemp.createTemp(
        'contact_manager_v2_migration_test_',
      );
      addTearDown(() async {
        if (await tempDirectory.exists()) {
          await tempDirectory.delete(recursive: true);
        }
      });

      final databaseFile = File(
        '${tempDirectory.path}${Platform.pathSeparator}contacts.sqlite',
      );

      final database = AppDatabase(NativeDatabase(databaseFile));
      final createdAt = DateTime(2026, 1, 1, 10, 0);
      final updatedAt = DateTime(2026, 1, 2, 11, 30);
      await database.contactsDao.insertContact(
        ContactsCompanion(
          id: const drift.Value('remote_42'),
          remoteId: const drift.Value(42),
          firstName: const drift.Value('Ada'),
          lastName: const drift.Value('Lovelace'),
          email: const drift.Value('ada@example.com'),
          phone: const drift.Value('+1 555 0100'),
          imageUrl: const drift.Value('https://example.com/ada.png'),
          isLocallyCreated: const drift.Value(false),
          createdAt: drift.Value(createdAt),
          updatedAt: drift.Value(updatedAt),
        ),
      );
      await database.customStatement('DROP TABLE sync_queue');
      await database.customStatement('PRAGMA user_version = 2');
      await database.close();

      final upgraded = AppDatabase(NativeDatabase(databaseFile));
      addTearDown(upgraded.close);

      final version = await upgraded
          .customSelect('PRAGMA user_version')
          .getSingle();
      expect(version.data['user_version'], 3);

      final contact = await upgraded.contactsDao.getContactById('remote_42');
      expect(contact, isNotNull);
      expect(contact!.id, 'remote_42');
      expect(contact.remoteId, 42);
      expect(contact.firstName, 'Ada');
      expect(contact.lastName, 'Lovelace');
      expect(contact.email, 'ada@example.com');
      expect(contact.phone, '+1 555 0100');
      expect(contact.imageUrl, 'https://example.com/ada.png');
      expect(contact.isLocallyCreated, isFalse);
      expect(contact.createdAt, createdAt);
      expect(contact.updatedAt, updatedAt);

      final indexes = await upgraded
          .customSelect(
            "SELECT name FROM sqlite_master "
            "WHERE type = 'index' AND tbl_name = 'sync_queue'",
          )
          .get();
      final indexNames = indexes
          .map((row) => row.data['name'] as String)
          .toList();
      expect(indexNames, contains('idx_sync_queue_status_created_at_id'));
      expect(indexNames, contains('idx_sync_queue_contact_id'));

      await upgraded.syncQueueDao.insertOperation(
        SyncQueueCompanion(
          id: const drift.Value('op-1'),
          contactId: const drift.Value('remote_42'),
          operationType: const drift.Value('delete'),
        ),
      );
      expect(await upgraded.syncQueueDao.countPendingOperations(), 1);
    },
  );
}
