import 'package:dio/dio.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/core/network/dio_client.dart';
import 'package:contact_manager/core/router/app_router.dart';

final GetIt getIt = GetIt.instance;

Future<void> configureDependencies() async {
  await getIt.reset();
  _registerNetwork();
  _registerDatabase();
  _registerRouting();
}

void _registerNetwork() {
  getIt.registerLazySingleton<Dio>(createDio);
}

void _registerDatabase() {
  getIt.registerLazySingleton<AppDatabase>(AppDatabase.new);
}

void _registerRouting() {
  getIt.registerLazySingleton<GoRouter>(createRouter);
}
