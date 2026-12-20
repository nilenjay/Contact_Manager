import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/core/di/service_locator.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_dao.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_local_data_source.dart';
import 'package:contact_manager/features/contacts/data/datasources/remote/contacts_remote_data_source.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/sync/data/datasources/local/sync_queue_dao.dart';
import 'package:contact_manager/features/sync/data/datasources/remote/sync_remote_data_source.dart';
import 'package:contact_manager/features/sync/domain/services/connectivity_monitor.dart';
import 'package:contact_manager/features/sync/domain/services/retry_backoff_policy.dart';
import 'package:contact_manager/features/sync/domain/services/sync_coordinator.dart';
import 'package:contact_manager/features/sync/domain/services/sync_worker.dart';

void main() {
  setUp(() async {
    await configureDependencies();
  });

  tearDown(() async {
    await getIt.reset();
  });

  test('registers the core dependencies', () {
    expect(getIt.isRegistered<Dio>(), isTrue);
    expect(getIt.isRegistered<AppDatabase>(), isTrue);
    expect(getIt.isRegistered<ContactsDao>(), isTrue);
    expect(getIt.isRegistered<SyncQueueDao>(), isTrue);
    expect(getIt.isRegistered<ContactsRemoteDataSource>(), isTrue);
    expect(getIt.isRegistered<ContactsLocalDataSource>(), isTrue);
    expect(getIt.isRegistered<ContactsRepository>(), isTrue);
    expect(getIt.isRegistered<SyncRemoteDataSource>(), isTrue);
    expect(getIt.isRegistered<ConnectivityMonitor>(), isTrue);
    expect(getIt.isRegistered<RetryBackoffPolicy>(), isTrue);
    expect(getIt.isRegistered<SyncWorker>(), isTrue);
    expect(getIt.isRegistered<SyncCoordinator>(), isTrue);
    expect(getIt.isRegistered<GoRouter>(), isTrue);
  });

  test('resolves lazy singletons to the same instance', () {
    expect(identical(getIt<Dio>(), getIt<Dio>()), isTrue);
    expect(identical(getIt<GoRouter>(), getIt<GoRouter>()), isTrue);
    expect(
      identical(getIt<SyncQueueDao>(), getIt<AppDatabase>().syncQueueDao),
      isTrue,
    );
    expect(
      identical(getIt<ContactsDao>().attachedDatabase, getIt<AppDatabase>()),
      isTrue,
    );
  });
}
