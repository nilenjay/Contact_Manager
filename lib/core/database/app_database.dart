import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'package:contact_manager/core/constants/app_constants.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_dao.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/tables/contacts_table.dart';
import 'package:contact_manager/features/sync/data/datasources/local/sync_queue_dao.dart';
import 'package:contact_manager/features/sync/data/datasources/local/tables/sync_queue_table.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: [Contacts, SyncQueue], daos: [ContactsDao, SyncQueueDao])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  static QueryExecutor _openConnection() {
    return driftDatabase(name: AppConstants.databaseName);
  }

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      onCreate: (m) async {
        await m.createAll();
        await _createSyncQueueIndexes();
      },
      onUpgrade: (m, from, to) async {
        if (from < 2) {
          await m.createTable(contacts);
        }
        if (from < 3) {
          await m.createTable(syncQueue);
          await _createSyncQueueIndexes();
        }
      },
    );
  }

  Future<void> _createSyncQueueIndexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_sync_queue_status_created_at_id '
      'ON sync_queue (status, created_at, id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_sync_queue_contact_id '
      'ON sync_queue (contact_id)',
    );
  }
}
