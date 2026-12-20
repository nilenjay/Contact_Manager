import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:contact_manager/app.dart';
import 'package:contact_manager/core/di/service_locator.dart';
import 'package:contact_manager/core/utils/app_bloc_observer.dart';
import 'package:contact_manager/features/sync/domain/services/sync_coordinator.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Bloc.observer = const AppBlocObserver();
  await configureDependencies();
  unawaited(getIt<SyncCoordinator>().start());
  runApp(App(router: getIt<GoRouter>()));
}
