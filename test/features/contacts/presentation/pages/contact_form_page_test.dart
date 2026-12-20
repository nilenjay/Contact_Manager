import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/app.dart';
import 'package:contact_manager/core/router/app_router.dart';
import 'package:contact_manager/core/theme/app_theme.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/presentation/pages/contact_form_page.dart';

import '../../../../helpers/fake_contacts_repository.dart';

Future<void> _pumpFormPage(
  WidgetTester tester, {
  required FakeContactsRepository repository,
  String? contactId,
}) async {
  addTearDown(repository.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: ContactFormPage(repository: repository, contactId: contactId),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('renders create form with title, fields, and Save button', (
    tester,
  ) async {
    final repository = FakeContactsRepository();
    await _pumpFormPage(tester, repository: repository);

    expect(find.text('Add contact'), findsOneWidget);
    expect(find.text('First name'), findsOneWidget);
    expect(find.text('Last name (optional)'), findsOneWidget);
    expect(find.text('Email'), findsOneWidget);
    expect(find.text('Phone'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
  });

  testWidgets('edit form prefills existing contact values', (tester) async {
    final repository = FakeContactsRepository(
      contacts: const [
        Contact(
          id: 'remote_1',
          remoteId: 1,
          firstName: 'Ada',
          lastName: 'Lovelace',
          email: 'ada@example.com',
          phone: '+1 (555) 010-0100',
        ),
      ],
    );

    await _pumpFormPage(tester, repository: repository, contactId: 'remote_1');

    expect(find.text('Edit contact'), findsOneWidget);
    expect(find.text('Ada'), findsOneWidget);
    expect(find.text('Lovelace'), findsOneWidget);
    expect(find.text('ada@example.com'), findsOneWidget);
    expect(find.text('+1 (555) 010-0100'), findsOneWidget);
  });

  testWidgets('validates required fields, email format, and phone format', (
    tester,
  ) async {
    final repository = FakeContactsRepository();
    await _pumpFormPage(tester, repository: repository);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('First name is required.'), findsOneWidget);
    expect(find.text('Email is required.'), findsOneWidget);
    expect(find.text('Phone number is required.'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'Ada');
    await tester.enterText(find.byType(TextFormField).at(2), 'not-an-email');
    await tester.enterText(find.byType(TextFormField).at(3), 'abcdefg');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(find.text('Enter a valid phone number.'), findsOneWidget);

    // International format with +, spaces, parentheses, and hyphens is accepted.
    await tester.enterText(find.byType(TextFormField).at(2), 'ada@example.com');
    await tester.enterText(
      find.byType(TextFormField).at(3),
      '+44 (20) 7946-0958',
    );
    await tester.pumpAndSettle();

    expect(find.text('Enter a valid email address.'), findsNothing);
    expect(find.text('Enter a valid phone number.'), findsNothing);
  });

  testWidgets('disables Save button while saving', (tester) async {
    final saveGate = Completer<void>();
    final repository = FakeContactsRepository()..saveGate = saveGate;
    addTearDown(repository.dispose);
    final router = createRouter(contactsRepository: () => repository);
    addTearDown(router.dispose);

    await tester.pumpWidget(App(router: router));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add contact'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'Ada');
    await tester.enterText(find.byType(TextFormField).at(2), 'ada@example.com');
    await tester.enterText(find.byType(TextFormField).at(3), '+1 555 0100');

    await tester.tap(find.text('Save'));
    await tester.pump();

    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNull);
    expect(find.text('Saving...'), findsOneWidget);

    saveGate.complete();
    await tester.pumpAndSettle();

    expect(find.text('Your contacts'), findsOneWidget);
  });

  testWidgets(
    'successful create returns to contacts list and displays new contact',
    (tester) async {
      final repository = FakeContactsRepository(contacts: const []);
      addTearDown(repository.dispose);
      final router = createRouter(contactsRepository: () => repository);
      addTearDown(router.dispose);

      await tester.pumpWidget(App(router: router));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Add contact'));
      await tester.pumpAndSettle();

      expect(find.text('Add contact'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).at(0), 'Ada');
      await tester.enterText(find.byType(TextFormField).at(1), 'Lovelace');
      await tester.enterText(
        find.byType(TextFormField).at(2),
        'ada@example.com',
      );
      await tester.enterText(find.byType(TextFormField).at(3), '+1 555 0100');

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(find.text('Your contacts'), findsOneWidget);
      expect(find.text('Ada Lovelace'), findsOneWidget);
    },
  );

  testWidgets('successful edit returns to detail screen and updates list', (
    tester,
  ) async {
    const initial = Contact(
      id: 'remote_1',
      remoteId: 1,
      firstName: 'Ada',
      lastName: 'Lovelace',
      email: 'ada@example.com',
      phone: '+1 555 0100',
    );
    final repository = FakeContactsRepository(
      contacts: const [initial],
      remoteContacts: const [initial],
    );
    addTearDown(repository.dispose);
    final router = createRouter(contactsRepository: () => repository);
    addTearDown(router.dispose);

    await tester.pumpWidget(App(router: router));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Ada Lovelace'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Edit contact'));
    await tester.pumpAndSettle();

    expect(find.text('Edit contact'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(1), 'Byron');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Contact details'), findsOneWidget);
    expect(find.text('Ada Byron'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    expect(find.text('Ada Byron'), findsOneWidget);
  });

  testWidgets('lays out without overflow on narrow screens and large text', (
    tester,
  ) async {
    final repository = FakeContactsRepository();
    addTearDown(repository.dispose);

    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: MaterialApp(
          theme: AppTheme.light,
          home: ContactFormPage(repository: repository),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Add contact'), findsOneWidget);
  });
}
