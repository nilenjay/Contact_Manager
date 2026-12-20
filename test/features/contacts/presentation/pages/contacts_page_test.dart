import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/app.dart';
import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/core/router/app_router.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_handler.dart';

import '../../../../helpers/fake_contacts_repository.dart';

Contact _contact(
  int id, {
  String firstName = 'User',
  String? lastName,
  String? email,
  String? phone,
  String? imageUrl,
}) {
  return Contact(
    id: 'remote_$id',
    remoteId: id,
    firstName: firstName,
    lastName: lastName ?? '$id',
    email: email,
    phone: phone,
    imageUrl: imageUrl,
  );
}

Future<void> _pumpContactsApp(
  WidgetTester tester,
  FakeContactsRepository repository,
) async {
  addTearDown(repository.dispose);
  final router = createRouter(contactsRepository: () => repository);
  addTearDown(router.dispose);

  await tester.pumpWidget(App(router: router));
  await tester.pumpAndSettle();
}

final Uint8List _transparentPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQAB'
  'DQottAAAAABJRU5ErkJggg==',
);

class _TestHttpClient extends Fake implements HttpClient {
  _TestHttpClient({this.bytes, this.statusCode = HttpStatus.ok});

  final List<int>? bytes;
  final int statusCode;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    return _TestHttpRequest(bytes: bytes, statusCode: statusCode);
  }

  @override
  void close({bool force = false}) {}
}

class _TestHttpRequest extends Fake implements HttpClientRequest {
  _TestHttpRequest({this.bytes, this.statusCode = HttpStatus.ok});

  final List<int>? bytes;
  final int statusCode;

  @override
  HttpHeaders get headers => _TestHttpHeaders();

  @override
  Future<HttpClientResponse> close() async {
    return _TestHttpResponse(bytes: bytes, statusCode: statusCode);
  }
}

class _TestHttpHeaders extends Fake implements HttpHeaders {
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _TestHttpResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _TestHttpResponse({this.bytes, this.statusCode = HttpStatus.ok});

  final List<int>? bytes;

  @override
  final int statusCode;

  @override
  int get contentLength => bytes?.length ?? 0;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final data = bytes;
    final stream = data == null
        ? const Stream<List<int>>.empty()
        : Stream<List<int>>.value(data);
    return stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pumpWithHttp(
  WidgetTester tester,
  FakeContactsRepository repository, {
  List<int>? bytes,
  int statusCode = HttpStatus.ok,
}) async {
  final previousProvider = debugNetworkImageHttpClientProvider;
  debugNetworkImageHttpClientProvider = () =>
      _TestHttpClient(bytes: bytes, statusCode: statusCode);

  try {
    await _pumpContactsApp(tester, repository);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  } finally {
    debugNetworkImageHttpClientProvider = previousProvider;
  }
}

void main() {
  setUp(() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });

  testWidgets('renders contacts persisted to the local stream', (tester) async {
    final repository = FakeContactsRepository(
      contacts: const [],
      remoteContacts: [
        _contact(
          1,
          firstName: 'Ada',
          lastName: 'Lovelace',
          email: 'ada@example.com',
        ),
        _contact(
          2,
          firstName: 'Grace',
          lastName: 'Hopper',
          phone: '+1 555 0100',
        ),
      ],
    );

    await _pumpContactsApp(tester, repository);

    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.text('Grace Hopper'), findsOneWidget);
    expect(find.text('ada@example.com'), findsOneWidget);
    expect(find.text('No contacts yet'), findsNothing);
    expect(repository.contacts.length, 2);
    expect(repository.fetchCalls.single.limit, 20);
    expect(repository.fetchCalls.single.skip, 0);
  });

  testWidgets('displays a network avatar image when imageUrl is present', (
    tester,
  ) async {
    const imageUrl = 'https://example.com/ada-avatar.png';
    final repository = FakeContactsRepository(
      contacts: const [],
      remoteContacts: [
        _contact(1, firstName: 'Ada', lastName: 'Lovelace', imageUrl: imageUrl),
      ],
    );

    await _pumpWithHttp(tester, repository, bytes: _transparentPng);

    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<NetworkImage>());
    expect((image.image as NetworkImage).url, imageUrl);
    expect(find.byType(RawImage), findsOneWidget);
    expect(find.text('AL'), findsNothing);
  });

  testWidgets('shows initials when imageUrl is missing or blank', (
    tester,
  ) async {
    final repository = FakeContactsRepository(
      contacts: const [],
      remoteContacts: [
        _contact(1, firstName: 'Ada', lastName: 'Lovelace'),
        _contact(2, firstName: 'Grace', lastName: 'Hopper', imageUrl: '   '),
      ],
    );

    await _pumpContactsApp(tester, repository);

    expect(find.text('AL'), findsOneWidget);
    expect(find.text('GH'), findsOneWidget);
    expect(find.byType(RawImage), findsNothing);
  });

  testWidgets('falls back to initials when an avatar image fails to load', (
    tester,
  ) async {
    final repository = FakeContactsRepository(
      contacts: const [],
      remoteContacts: [
        _contact(
          1,
          firstName: 'Ada',
          lastName: 'Lovelace',
          imageUrl: 'https://example.com/broken-avatar.png',
        ),
      ],
    );

    await _pumpWithHttp(tester, repository, statusCode: HttpStatus.notFound);

    expect(find.byType(RawImage), findsNothing);
    expect(find.text('AL'), findsOneWidget);
  });

  testWidgets('shows an initial error and retries through the BLoC', (
    tester,
  ) async {
    final repository = FakeContactsRepository(
      contacts: const [],
      remoteContacts: [_contact(1, firstName: 'Ada', lastName: 'Lovelace')],
      failFetchCount: 1,
      failure: const NetworkFailure('No network'),
    );

    await _pumpContactsApp(tester, repository);

    expect(find.text("Couldn't load contacts"), findsOneWidget);
    expect(find.text('No network'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    expect(find.text('Ada Lovelace'), findsNothing);

    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.text("Couldn't load contacts"), findsNothing);
    expect(repository.fetchCalls.length, 2);
    expect(repository.fetchCalls.last.skip, 0);
  });

  testWidgets('keeps cached contacts on refresh failure and retries', (
    tester,
  ) async {
    final cached = [_contact(1, firstName: 'Ada', lastName: 'Lovelace')];
    final repository = FakeContactsRepository(
      contacts: cached,
      remoteContacts: cached,
    );

    await _pumpContactsApp(tester, repository);
    expect(find.text('Ada Lovelace'), findsOneWidget);

    repository
      ..failFetchCount = 1
      ..failure = const ServerFailure('Refresh failed');

    await tester.tap(find.byTooltip('Refresh contacts'));
    await tester.pumpAndSettle();

    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.text('Refresh failed'), findsOneWidget);
    expect(repository.fetchCalls.length, 2);
    expect(repository.fetchCalls.last.skip, 0);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.text('Refresh failed'), findsNothing);
    expect(repository.fetchCalls.length, 3);
  });

  testWidgets('shows an initial cache error and retries through the BLoC', (
    tester,
  ) async {
    final repository = FakeContactsRepository(
      contacts: const [],
      remoteContacts: [_contact(1, firstName: 'Ada', lastName: 'Lovelace')],
      failFetchCount: 1,
      failure: const CacheFailure('Local cache unavailable'),
    );

    await _pumpContactsApp(tester, repository);

    expect(find.text("Couldn't load contacts"), findsOneWidget);
    expect(find.text('Local cache unavailable'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.text("Couldn't load contacts"), findsNothing);
    expect(repository.fetchCalls.length, 2);
  });

  testWidgets('lazily builds contact rows as they scroll into view', (
    tester,
  ) async {
    final contacts = List.generate(30, (index) => _contact(index + 1));
    final repository = FakeContactsRepository(
      contacts: contacts,
      remoteContacts: contacts,
    );

    await _pumpContactsApp(tester, repository);

    expect(find.text('User 1'), findsOneWidget);
    expect(find.text('User 30'), findsNothing);
    expect(find.byType(ListTile).evaluate().length, lessThan(30));

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -4000));
    await tester.pumpAndSettle();

    expect(find.text('User 30'), findsOneWidget);
  });

  testWidgets('loads the next page when scrolled near the bottom', (
    tester,
  ) async {
    final repository = FakeContactsRepository(
      contacts: const [],
      remoteContacts: List.generate(25, (index) => _contact(index + 1)),
    );

    await _pumpContactsApp(tester, repository);

    expect(find.text('User 1'), findsOneWidget);
    expect(find.text('User 20'), findsNothing);
    expect(repository.fetchCalls.length, 1);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1600));
    await tester.pumpAndSettle();

    expect(repository.fetchCalls.length, 2);
    expect(repository.fetchCalls.last.limit, 20);
    expect(repository.fetchCalls.last.skip, 20);
    expect(find.text('Load more'), findsNothing);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
    await tester.pumpAndSettle();

    expect(find.text('User 25'), findsOneWidget);
  });

  group('search UI', () {
    testWidgets('displays search field and filters contacts by query', (
      tester,
    ) async {
      final contacts = [
        _contact(
          1,
          firstName: 'Ada',
          lastName: 'Lovelace',
          email: 'ada@example.com',
        ),
        _contact(
          2,
          firstName: 'Grace',
          lastName: 'Hopper',
          email: 'grace@example.com',
        ),
      ];
      final repository = FakeContactsRepository(
        contacts: contacts,
        remoteContacts: contacts,
      );

      await _pumpContactsApp(tester, repository);

      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Search contacts'), findsOneWidget);
      expect(find.text('Ada Lovelace'), findsOneWidget);
      expect(find.text('Grace Hopper'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Grace');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('Grace Hopper'), findsOneWidget);
      expect(find.text('Ada Lovelace'), findsNothing);
    });

    testWidgets('clear button clears query and restores normal contacts', (
      tester,
    ) async {
      final contacts = [
        _contact(1, firstName: 'Ada', lastName: 'Lovelace'),
        _contact(2, firstName: 'Grace', lastName: 'Hopper'),
      ];
      final repository = FakeContactsRepository(
        contacts: contacts,
        remoteContacts: contacts,
      );

      await _pumpContactsApp(tester, repository);

      await tester.enterText(find.byType(TextField), 'Grace');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('Ada Lovelace'), findsNothing);
      expect(find.byTooltip('Clear search'), findsOneWidget);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();

      expect(find.text('Ada Lovelace'), findsOneWidget);
      expect(find.text('Grace Hopper'), findsOneWidget);
      expect(find.byTooltip('Clear search'), findsNothing);
    });

    testWidgets('renders friendly empty state when search has no matches', (
      tester,
    ) async {
      final contacts = [_contact(1, firstName: 'Ada', lastName: 'Lovelace')];
      final repository = FakeContactsRepository(
        contacts: contacts,
        remoteContacts: contacts,
      );

      await _pumpContactsApp(tester, repository);

      await tester.enterText(find.byType(TextField), 'Nonexistent');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('No contacts found'), findsOneWidget);
      expect(find.text('Clear search'), findsOneWidget);

      await tester.tap(find.text('Clear search'));
      await tester.pumpAndSettle();

      expect(find.text('Ada Lovelace'), findsOneWidget);
    });

    testWidgets(
      'renders search loading indicator while keeping contacts visible',
      (tester) async {
        final contacts = [_contact(1, firstName: 'Ada', lastName: 'Lovelace')];
        final searchGate = Completer<void>();
        final repository = FakeContactsRepository(
          contacts: contacts,
          remoteContacts: contacts,
        )..searchGate = searchGate;

        await _pumpContactsApp(tester, repository);

        await tester.enterText(find.byType(TextField), 'Ada');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();

        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(find.text('Ada Lovelace'), findsOneWidget);

        searchGate.complete();
        await tester.pumpAndSettle();

        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(find.text('Ada Lovelace'), findsOneWidget);
      },
    );

    testWidgets('renders search error banner and retries with active query', (
      tester,
    ) async {
      final contacts = [
        _contact(1, firstName: 'Ada', lastName: 'Lovelace'),
        _contact(2, firstName: 'Grace', lastName: 'Hopper'),
      ];
      final repository = FakeContactsRepository(
        contacts: contacts,
        remoteContacts: contacts,
      )..failSearchCount = 1;

      await _pumpContactsApp(tester, repository);

      await tester.enterText(find.byType(TextField), 'Grace');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('Search failed.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Ada Lovelace'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(find.text('Search failed.'), findsNothing);
      expect(find.text('Grace Hopper'), findsOneWidget);
      expect(find.text('Ada Lovelace'), findsNothing);
    });

    testWidgets('normal pagination works after clearing search', (
      tester,
    ) async {
      final repository = FakeContactsRepository(
        contacts: const [],
        remoteContacts: List.generate(25, (index) => _contact(index + 1)),
      );

      await _pumpContactsApp(tester, repository);

      await tester.enterText(find.byType(TextField), 'User 1');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1600));
      await tester.pumpAndSettle();

      expect(repository.fetchCalls.length, 2);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
      await tester.pumpAndSettle();

      expect(find.text('User 25'), findsOneWidget);
    });

    testWidgets(
      'shows loading indicator during debounce without flashing empty state',
      (tester) async {
        final repository = FakeContactsRepository(
          contacts: const [],
          remoteContacts: const [],
        );

        await _pumpContactsApp(tester, repository);
        expect(find.text('No contacts yet'), findsOneWidget);

        await tester.enterText(find.byType(TextField), 'Ada');
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(find.text('Searching contacts...'), findsOneWidget);
        expect(find.text('No contacts found'), findsNothing);
        expect(repository.searchCalls, isEmpty);

        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(find.text('No contacts found'), findsOneWidget);
        expect(repository.searchCalls, hasLength(1));
      },
    );
  });

  group('navigation', () {
    testWidgets(
      'tapping a contact card opens detail page using local id and supports back navigation',
      (tester) async {
        const localUuid = '550e8400-e29b-41d4-a716-446655440000';
        final contacts = [
          _contact(
            1,
            firstName: 'Ada',
            lastName: 'Lovelace',
            email: 'ada@example.com',
            phone: '+1 555 0100',
          ),
          const Contact(
            id: localUuid,
            firstName: 'Grace',
            lastName: 'Hopper',
            email: 'grace@example.com',
            isLocallyCreated: true,
          ),
        ];
        final repository = FakeContactsRepository(
          contacts: contacts,
          remoteContacts: contacts,
        );

        await _pumpContactsApp(tester, repository);

        await tester.tap(find.text('Grace Hopper'));
        await tester.pumpAndSettle();

        expect(find.text('Contact details'), findsOneWidget);
        expect(find.text('Grace Hopper'), findsOneWidget);
        expect(find.text('grace@example.com'), findsOneWidget);
        expect(find.text('Phone not available'), findsOneWidget);
        expect(repository.getByIdCalls, [localUuid]);

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();

        expect(find.text('Your contacts'), findsOneWidget);
        expect(find.text('Ada Lovelace'), findsOneWidget);
      },
    );

    testWidgets(
      'search and pagination continue working after returning from detail page',
      (tester) async {
        final contacts = List.generate(
          25,
          (index) => _contact(index + 1, email: 'user${index + 1}@example.com'),
        );
        final repository = FakeContactsRepository(
          contacts: const [],
          remoteContacts: contacts,
        );

        await _pumpContactsApp(tester, repository);

        await tester.enterText(find.byType(TextField), 'User 1');
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(ListTile),
            matching: find.text('User 1'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Contact details'), findsOneWidget);
        expect(repository.getByIdCalls, ['remote_1']);

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();

        expect(find.byTooltip('Clear search'), findsOneWidget);
        await tester.tap(find.byTooltip('Clear search'));
        await tester.pumpAndSettle();

        await tester.drag(
          find.byType(CustomScrollView),
          const Offset(0, -2600),
        );
        await tester.pumpAndSettle();

        expect(repository.fetchCalls.length, 2);
      },
    );
  });

  group('sync status and retry', () {
    testWidgets('renders pending and failed sync status badges', (
      tester,
    ) async {
      final repository = FakeContactsRepository(
        contacts: [
          _contact(1, firstName: 'Ada', lastName: 'Lovelace'),
          _contact(2, firstName: 'Grace', lastName: 'Hopper'),
        ],
      );
      repository.setContactSyncStatus(
        'remote_1',
        ContactSyncStatus(
          state: ContactSyncState.failed,
          operationType: SyncOperationType.update,
          attempts: 2,
          lastError: 'Server unavailable.',
          nextRetryAt: DateTime(2026, 2, 1, 12, 2),
        ),
      );
      repository.setContactSyncStatus(
        'remote_2',
        const ContactSyncStatus(
          state: ContactSyncState.pending,
          operationType: SyncOperationType.create,
        ),
      );

      await _pumpContactsApp(tester, repository);

      expect(find.text('Ada Lovelace'), findsOneWidget);
      expect(find.text('Grace Hopper'), findsOneWidget);
      expect(find.text('Sync failed'), findsOneWidget);
      expect(find.text('Pending sync'), findsOneWidget);
      expect(find.text('Synced'), findsNothing);
      expect(find.byTooltip('Retry sync'), findsOneWidget);
    });

    testWidgets('offline manual retry shows feedback and keeps failed status', (
      tester,
    ) async {
      final repository = FakeContactsRepository(
        contacts: [_contact(1, firstName: 'Ada', lastName: 'Lovelace')],
      );
      repository.setContactSyncStatus(
        'remote_1',
        const ContactSyncStatus(
          state: ContactSyncState.failed,
          operationType: SyncOperationType.update,
          lastError: 'Server unavailable.',
        ),
      );
      repository.retrySyncOutcome = SyncRetryOutcome.offline;

      await _pumpContactsApp(tester, repository);
      await tester.tap(find.byTooltip('Retry sync'));
      await tester.pumpAndSettle();

      expect(repository.retrySyncCalls, ['remote_1']);
      expect(
        find.text("You're offline. Connect to retry syncing."),
        findsOneWidget,
      );
      expect(find.text('Sync failed'), findsOneWidget);
      expect(find.byTooltip('Retry sync'), findsOneWidget);
    });

    testWidgets(
      'in-flight retry shows progress and success updates the badge',
      (tester) async {
        final gate = Completer<void>();
        final repository = FakeContactsRepository(
          contacts: [_contact(1, firstName: 'Ada', lastName: 'Lovelace')],
        );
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

        await _pumpContactsApp(tester, repository);
        await tester.tap(find.byTooltip('Retry sync'));
        await tester.pump();

        expect(find.text('Retrying sync...'), findsOneWidget);
        expect(find.byTooltip('Retry sync'), findsNothing);

        gate.complete();
        await tester.pumpAndSettle();

        expect(repository.retrySyncCalls, ['remote_1']);
        expect(find.text('Sync retry attempted.'), findsOneWidget);
        expect(find.text('Synced'), findsOneWidget);
        expect(find.text('Retrying sync...'), findsNothing);
        expect(find.byTooltip('Retry sync'), findsNothing);
      },
    );
  });
}
