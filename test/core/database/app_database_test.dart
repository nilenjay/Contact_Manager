import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/core/database/app_database.dart';

void main() {
  test('opens an in-memory database with the current schema version', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);

    final result = await database.customSelect('SELECT 1 AS value').getSingle();

    expect(database.schemaVersion, 1);
    expect(database.allTables, isEmpty);
    expect(result.data['value'], 1);
  });
}
