import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/core/database/app_database.dart';

void main() {
  test(
    'opens an in-memory database with the contacts and sync queue schema',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);

      final result = await database
          .customSelect('SELECT 1 AS value')
          .getSingle();

      expect(database.schemaVersion, 3);
      expect(
        database.allTables.map((table) => table.actualTableName),
        containsAll(['contacts', 'sync_queue']),
      );
      expect(database.contactsDao, isNotNull);
      expect(database.syncQueueDao, isNotNull);
      expect(result.data['value'], 1);

      final indexes = await database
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
    },
  );
}
