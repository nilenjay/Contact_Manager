import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/app.dart';
import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/core/router/app_router.dart';
import 'package:contact_manager/core/router/app_routes.dart';
import 'package:contact_manager/core/theme/app_theme.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/contacts/presentation/pages/contact_detail_page.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_handler.dart';

import '../../../../helpers/fake_contacts_repository.dart';

Future<void> _pumpDetailPage(
  WidgetTester tester, {
  required String contactId,
  required FakeContactsRepository repository,
}) async {
  addTearDown(repository.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: ContactDetailPage(contactId: contactId, repository: repository),
    ),
  );
}

void main() {
  testWidgets('renders contact details with email and phone', (tester) async {
    final repository = FakeContactsRepository(
      contacts: const [
        Contact(
          id: 'remote_1',
          remoteId: 1,
          firstName: 'Ada',
          lastName: 'Lovelace',
          email: 'ada@example.com',
          phone: '+1 555 0100',
        ),
      ],
    );

    await _pumpDetailPage(
      tester,
      contactId: 'remote_1',
      repository: repository,
    );
    await tester.pumpAndSettle();

    expect(find.text('Contact details'), findsOneWidget);
    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.text('AL'), findsOneWidget);
    expect(find.text('ada@example.com'), findsOneWidget);
    expect(find.text('+1 555 0100'), findsOneWidget);
  });

  testWidgets('renders placeholders when email and phone are missing', (
    tester,
  ) async {
    final repository = FakeContactsRepository(
      contacts: const [
        Contact(
          id: 'local-1',
          firstName: 'Grace',
          lastName: 'Hopper',
          email: '  ',
          phone: null,
          isLocallyCreated: true,
        ),
      ],
    );

    await _pumpDetailPage(tester, contactId: 'local-1', repository: repository);
    await tester.pumpAndSettle();

    expect(find.text('Grace Hopper'), findsOneWidget);
    expect(find.text('GH'), findsOneWidget);
    expect(find.text('Email not available'), findsOneWidget);
    expect(find.text('Phone not available'), findsOneWidget);
  });

  testWidgets('renders loading state while fetching contact', (tester) async {
    final gate = Completer<void>();
    final repository = FakeContactsRepository(
      contacts: const [
        Contact(id: 'remote_1', firstName: 'Ada', lastName: 'Lovelace'),
      ],
    )..getByIdGate = gate;

    await _pumpDetailPage(
      tester,
      contactId: 'remote_1',
      repository: repository,
    );
    await tester.pump();

    expect(find.text('Loading contact...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('Ada Lovelace'), findsOneWidget);
  });

  testWidgets('renders not-found state when contact is missing', (
    tester,
  ) async {
    final repository = FakeContactsRepository(contacts: const []);
    addTearDown(repository.dispose);

    final router = createRouter(contactsRepository: () => repository);
    addTearDown(router.dispose);

    await tester.pumpWidget(App(router: router));
    await tester.pumpAndSettle();

    router.go(AppRoutes.contactDetailLocation('missing-id'));
    await tester.pumpAndSettle();

    expect(find.text('Contact not found'), findsOneWidget);
    expect(find.text('Back to contacts'), findsOneWidget);
  });

  testWidgets('renders error state and retries loading contact', (
    tester,
  ) async {
    final repository =
        FakeContactsRepository(
            contacts: const [
              Contact(id: 'remote_1', firstName: 'Ada', lastName: 'Lovelace'),
            ],
          )
          ..failGetByIdCount = 1
          ..getByIdFailure = const CacheFailure('Database read error');

    await _pumpDetailPage(
      tester,
      contactId: 'remote_1',
      repository: repository,
    );
    await tester.pumpAndSettle();

    expect(find.text("Couldn't load contact"), findsOneWidget);
    expect(find.text('Database read error'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(repository.getByIdCalls, ['remote_1', 'remote_1']);
  });

  testWidgets('lays out without overflow on narrow screens and large text', (
    tester,
  ) async {
    final repository = FakeContactsRepository(
      contacts: const [
        Contact(
          id: 'remote_1',
          firstName: 'Alexandria',
          lastName: 'Montgomery-Featherstonehaugh',
          email: 'alexandria.montgomery@very-long-domain-example.com',
          phone: '+1 (555) 123-4567 ext. 8901',
        ),
      ],
    );

    await tester.binding.setSurfaceSize(const Size(320, 568));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    addTearDown(repository.dispose);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: MaterialApp(
          theme: AppTheme.light,
          home: ContactDetailPage(
            contactId: 'remote_1',
            repository: repository,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      find.text('Alexandria Montgomery-Featherstonehaugh'),
      findsOneWidget,
    );
  });

  group('delete contact', () {
    testWidgets('shows confirmation dialog and cancel does not delete', (
      tester,
    ) async {
      const contact = Contact(
        id: 'remote_1',
        remoteId: 1,
        firstName: 'Ada',
        lastName: 'Lovelace',
      );
      final repository = FakeContactsRepository(
        contacts: const [contact],
        remoteContacts: const [contact],
      );
      addTearDown(repository.dispose);
      final router = createRouter(contactsRepository: () => repository);
      addTearDown(router.dispose);

      await tester.pumpWidget(App(router: router));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ada Lovelace'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Delete contact'), findsOneWidget);
      await tester.tap(find.byTooltip('Delete contact'));
      await tester.pumpAndSettle();

      expect(find.text('Delete contact?'), findsOneWidget);
      expect(
        find.text(
          'Are you sure you want to delete this contact? '
          'This action cannot be undone.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Delete contact?'), findsNothing);
      expect(find.text('Contact details'), findsOneWidget);
      expect(repository.deleteCalls, isEmpty);
      expect(repository.contacts, hasLength(1));
    });

    testWidgets('tapping outside dialog does not delete contact', (
      tester,
    ) async {
      const contact = Contact(
        id: 'remote_1',
        remoteId: 1,
        firstName: 'Ada',
        lastName: 'Lovelace',
      );
      final repository = FakeContactsRepository(
        contacts: const [contact],
        remoteContacts: const [contact],
      );
      addTearDown(repository.dispose);
      final router = createRouter(contactsRepository: () => repository);
      addTearDown(router.dispose);

      await tester.pumpWidget(App(router: router));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ada Lovelace'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Delete contact'));
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(find.text('Delete contact?'), findsNothing);
      expect(find.text('Contact details'), findsOneWidget);
      expect(repository.deleteCalls, isEmpty);
    });

    testWidgets(
      'confirming delete removes contact, updates list/search, and returns to contacts',
      (tester) async {
        const ada = Contact(
          id: 'remote_1',
          remoteId: 1,
          firstName: 'Ada',
          lastName: 'Lovelace',
        );
        const grace = Contact(
          id: 'remote_2',
          remoteId: 2,
          firstName: 'Grace',
          lastName: 'Hopper',
        );
        final repository = FakeContactsRepository(
          contacts: const [ada, grace],
          remoteContacts: const [ada, grace],
        );
        addTearDown(repository.dispose);
        final router = createRouter(contactsRepository: () => repository);
        addTearDown(router.dispose);

        await tester.pumpWidget(App(router: router));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Ada Lovelace'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Delete contact'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();

        expect(repository.deleteCalls, ['remote_1']);
        expect(find.text('Your contacts'), findsOneWidget);
        expect(find.text('Ada Lovelace'), findsNothing);
        expect(find.text('Grace Hopper'), findsOneWidget);
      },
    );

    testWidgets(
      'failed delete stays on detail screen, shows error, and allows retry',
      (tester) async {
        const ada = Contact(
          id: 'remote_1',
          remoteId: 1,
          firstName: 'Ada',
          lastName: 'Lovelace',
        );
        final repository =
            FakeContactsRepository(
                contacts: const [ada],
                remoteContacts: const [ada],
              )
              ..failDeleteCount = 1
              ..deleteFailure = const CacheFailure('Could not delete contact');
        addTearDown(repository.dispose);
        final router = createRouter(contactsRepository: () => repository);
        addTearDown(router.dispose);

        await tester.pumpWidget(App(router: router));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Ada Lovelace'));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Delete contact'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();

        expect(find.text('Contact details'), findsOneWidget);
        expect(find.text('Could not delete contact'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);
        expect(repository.contacts, hasLength(1));

        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();

        expect(find.text('Your contacts'), findsOneWidget);
        expect(find.text('Ada Lovelace'), findsNothing);
      },
    );

    testWidgets('repeated taps on Delete do not trigger duplicate requests', (
      tester,
    ) async {
      final gate = Completer<void>();
      const ada = Contact(
        id: 'remote_1',
        remoteId: 1,
        firstName: 'Ada',
        lastName: 'Lovelace',
      );
      final repository = FakeContactsRepository(
        contacts: const [ada],
        remoteContacts: const [ada],
      )..deleteGate = gate;
      addTearDown(repository.dispose);
      final router = createRouter(contactsRepository: () => repository);
      addTearDown(router.dispose);

      await tester.pumpWidget(App(router: router));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ada Lovelace'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Delete contact'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Delete'));
      await tester.pump();
      await tester.tap(find.byType(FilledButton), warnIfMissed: false);
      await tester.pump();

      expect(repository.deleteCalls, ['remote_1']);

      gate.complete();
      await tester.pumpAndSettle();

      expect(find.text('Your contacts'), findsOneWidget);
    });
  });

  group('sync status and retry', () {
    const ada = Contact(
      id: 'remote_1',
      remoteId: 1,
      firstName: 'Ada',
      lastName: 'Lovelace',
    );

    testWidgets('renders synced status by default', (tester) async {
      final repository = FakeContactsRepository(contacts: const [ada]);

      await _pumpDetailPage(
        tester,
        contactId: 'remote_1',
        repository: repository,
      );
      await tester.pumpAndSettle();

      expect(find.text('Synced'), findsOneWidget);
      expect(find.text('This contact is up to date.'), findsOneWidget);
      expect(find.text('Retry now'), findsNothing);
    });

    testWidgets(
      'failed status shows a friendly message and retry feedback without raw errors',
      (tester) async {
        const rawError =
            'DioException [connection error]: SocketException: Failed host lookup';
        final repository = FakeContactsRepository(contacts: const [ada]);
        repository.setContactSyncStatus(
          'remote_1',
          ContactSyncStatus(
            state: ContactSyncState.failed,
            operationType: SyncOperationType.update,
            attempts: 2,
            lastError: rawError,
            nextRetryAt: DateTime(2026, 2, 1, 12, 2, 3),
          ),
        );
        repository.retrySyncOutcome = SyncRetryOutcome.offline;

        await _pumpDetailPage(
          tester,
          contactId: 'remote_1',
          repository: repository,
        );
        await tester.pumpAndSettle();

        expect(find.text('Sync failed'), findsOneWidget);
        expect(find.text('Sync failed — tap to retry'), findsOneWidget);
        expect(find.text(rawError), findsNothing);
        expect(find.textContaining('DioException'), findsNothing);
        expect(find.textContaining('SocketException'), findsNothing);
        expect(find.text('Next retry at 12:02:03.'), findsOneWidget);
        expect(find.text('Retry now'), findsOneWidget);

        await tester.tap(find.text('Retry now'));
        await tester.pumpAndSettle();

        expect(repository.retrySyncCalls, ['remote_1']);
        expect(
          find.text("You're offline. Connect to retry syncing."),
          findsOneWidget,
        );
        expect(find.text('Sync failed'), findsOneWidget);
        expect(find.text('Retry now'), findsOneWidget);
      },
    );

    testWidgets('in-flight retry disables the button and updates on success', (
      tester,
    ) async {
      final gate = Completer<void>();
      final repository = FakeContactsRepository(contacts: const [ada]);
      repository.setContactSyncStatus(
        'remote_1',
        const ContactSyncStatus(
          state: ContactSyncState.failed,
          operationType: SyncOperationType.update,
          lastError: 'Server unavailable.',
        ),
      );
      repository
        ..retrySyncGate = gate
        ..retrySyncOutcome = SyncRetryOutcome.retried;

      await _pumpDetailPage(
        tester,
        contactId: 'remote_1',
        repository: repository,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retry now'));
      await tester.pump();

      expect(find.text('Retrying...'), findsOneWidget);
      expect(find.text('Retry now'), findsNothing);
      final retryingButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Retrying...'),
      );
      expect(retryingButton.onPressed, isNull);

      gate.complete();
      await tester.pumpAndSettle();

      expect(repository.retrySyncCalls, ['remote_1']);
      expect(find.text('Sync retry attempted.'), findsOneWidget);
      expect(find.text('Synced'), findsOneWidget);
      expect(find.text('This contact is up to date.'), findsOneWidget);
      expect(find.text('Retrying...'), findsNothing);
    });
  });
}
