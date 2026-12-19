import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/core/di/service_locator.dart';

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
    expect(getIt.isRegistered<GoRouter>(), isTrue);
  });

  test('resolves lazy singletons to the same instance', () {
    expect(identical(getIt<Dio>(), getIt<Dio>()), isTrue);
    expect(identical(getIt<GoRouter>(), getIt<GoRouter>()), isTrue);
  });
}
