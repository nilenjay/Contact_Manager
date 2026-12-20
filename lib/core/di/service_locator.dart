import 'package:dio/dio.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/core/network/dio_client.dart';
import 'package:contact_manager/core/router/app_router.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_dao.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_local_data_source.dart';
import 'package:contact_manager/features/contacts/data/datasources/remote/contacts_remote_data_source.dart';
import 'package:contact_manager/features/contacts/data/repositories/contacts_repository_impl.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/sync/data/datasources/local/sync_queue_dao.dart';
import 'package:contact_manager/features/sync/data/datasources/remote/sync_remote_data_source.dart';
import 'package:contact_manager/features/sync/data/services/connectivity_plus_monitor.dart';
import 'package:contact_manager/features/sync/data/services/sync_worker_impl.dart';
import 'package:contact_manager/features/sync/domain/services/connectivity_monitor.dart';
import 'package:contact_manager/features/sync/domain/services/retry_backoff_policy.dart';
import 'package:contact_manager/features/sync/domain/services/sync_coordinator.dart';
import 'package:contact_manager/features/sync/domain/services/sync_worker.dart';

final GetIt getIt = GetIt.instance;

Future<void> configureDependencies() async {
  await getIt.reset();
  _registerNetwork();
  _registerDatabase();
  _registerContacts();
  _registerSync();
  _registerRouting();
}

void _registerNetwork() {
  getIt.registerLazySingleton<Dio>(createDio);
}

void _registerDatabase() {
  getIt.registerLazySingleton<AppDatabase>(AppDatabase.new);
  getIt.registerLazySingleton<ContactsDao>(
    () => getIt<AppDatabase>().contactsDao,
  );
  getIt.registerLazySingleton<SyncQueueDao>(
    () => getIt<AppDatabase>().syncQueueDao,
  );
}

void _registerContacts() {
  getIt.registerLazySingleton<ContactsRemoteDataSource>(
    () => ContactsRemoteDataSource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<ContactsLocalDataSource>(
    () => ContactsLocalDataSource(getIt<ContactsDao>()),
  );
  getIt.registerLazySingleton<ContactsRepository>(
    () => ContactsRepositoryImpl(
      getIt<ContactsRemoteDataSource>(),
      getIt<ContactsLocalDataSource>(),
      syncRetryHandler: getIt<SyncCoordinator>(),
      onLocalMutation: () => getIt<SyncCoordinator>().notifyQueueChanged(),
    ),
  );
}

void _registerSync() {
  getIt.registerLazySingleton<SyncRemoteDataSource>(
    () => SyncRemoteDataSource(getIt<Dio>()),
  );
  getIt.registerLazySingleton<ConnectivityMonitor>(ConnectivityPlusMonitor.new);
  getIt.registerLazySingleton<RetryBackoffPolicy>(
    () => const RetryBackoffPolicy(),
  );
  getIt.registerLazySingleton<SyncWorker>(
    () => SyncWorkerImpl(
      getIt<SyncQueueDao>(),
      getIt<ContactsDao>(),
      getIt<SyncRemoteDataSource>(),
      retryPolicy: getIt<RetryBackoffPolicy>(),
    ),
  );
  getIt.registerLazySingleton<SyncCoordinator>(
    () => SyncCoordinator(
      getIt<ConnectivityMonitor>(),
      getIt<SyncWorker>(),
      retryQueue: getIt<SyncQueueDao>(),
    ),
    dispose: (coordinator) => coordinator.dispose(),
  );
}

void _registerRouting() {
  getIt.registerLazySingleton<GoRouter>(
    () => createRouter(contactsRepository: () => getIt<ContactsRepository>()),
  );
}
