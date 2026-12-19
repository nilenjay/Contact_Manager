import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'package:contact_manager/core/constants/app_constants.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: [])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _openConnection());

  static QueryExecutor _openConnection() {
    return driftDatabase(name: AppConstants.databaseName);
  }

  @override
  int get schemaVersion => 1;
}
