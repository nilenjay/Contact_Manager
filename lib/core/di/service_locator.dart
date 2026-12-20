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

final GetIt getIt = GetIt.instance;

Future<void> configureDependencies() async {
  await getIt.reset();
  _registerNetwork();
  _registerDatabase();
  _registerContacts();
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
    ),
  );
}

void _registerRouting() {
  getIt.registerLazySingleton<GoRouter>(
    () => createRouter(contactsRepository: () => getIt<ContactsRepository>()),
  );
}
