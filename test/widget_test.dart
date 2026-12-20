import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/app.dart';
import 'package:contact_manager/core/router/app_router.dart';
import 'package:contact_manager/core/theme/app_colors.dart';

import 'helpers/fake_contacts_repository.dart';

void main() {
  testWidgets('renders the contacts placeholder screen', (tester) async {
    final repository = FakeContactsRepository();
    addTearDown(repository.dispose);
    final router = createRouter(contactsRepository: () => repository);
    addTearDown(router.dispose);

    await tester.pumpWidget(App(router: router));
    await tester.pumpAndSettle();

    expect(find.text('Contacts'), findsOneWidget);
    expect(find.text('Your contacts'), findsOneWidget);
    expect(find.text('No contacts yet'), findsOneWidget);
  });

  testWidgets('uses the light theme palette', (tester) async {
    final repository = FakeContactsRepository();
    addTearDown(repository.dispose);
    final router = createRouter(contactsRepository: () => repository);
    addTearDown(router.dispose);

    await tester.pumpWidget(App(router: router));
    await tester.pumpAndSettle();

    final context = tester.element(find.byType(Scaffold));
    final theme = Theme.of(context);

    expect(theme.brightness, Brightness.light);
    expect(theme.scaffoldBackgroundColor, AppColors.background);
    expect(theme.colorScheme.primary, AppColors.primary);
    expect(theme.colorScheme.surface, AppColors.surface);
  });

  testWidgets('lays out without overflow on narrow and wide screens', (
    tester,
  ) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;

    for (final size in const [Size(390, 844), Size(1440, 900)]) {
      tester.view.physicalSize = size;
      final repository = FakeContactsRepository();
      addTearDown(repository.dispose);
      final router = createRouter(contactsRepository: () => repository);
      addTearDown(router.dispose);

      await tester.pumpWidget(App(router: router));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('No contacts yet'), findsOneWidget);
    }
  });
}
