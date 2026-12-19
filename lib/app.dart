import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'package:contact_manager/core/constants/app_constants.dart';
import 'package:contact_manager/core/theme/app_theme.dart';

class App extends StatelessWidget {
  const App({super.key, required this.router});

  final GoRouter router;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      themeMode: ThemeMode.light,
      routerConfig: router,
    );
  }
}
