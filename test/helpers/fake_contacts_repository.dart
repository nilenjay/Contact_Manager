import 'dart:async';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_page.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_handler.dart';

class FakeContactsRepository implements ContactsRepository {
  FakeContactsRepository({
    List<Contact> contacts = const [],
    List<Contact>? remoteContacts,
    this.failFetchCount = 0,
    this.failure = const NetworkFailure('Offline'),
  }) : _contacts = List<Contact>.of(contacts),
       _remoteContacts = List<Contact>.of(remoteContacts ?? contacts);

  final List<Contact> _contacts;
  final List<Contact> _remoteContacts;
  final StreamController<List<Contact>> _controller =
      StreamController<List<Contact>>.broadcast();
  final StreamController<Map<String, ContactSyncStatus>> _syncStatusController =
      StreamController<Map<String, ContactSyncStatus>>.broadcast();
  Map<String, ContactSyncStatus> _syncStatuses = const {};

  int failFetchCount;
  Failure failure;
  int failSearchCount = 0;
  Failure searchFailure = const CacheFailure('Search failed.');
  Completer<void>? searchGate;
  int failGetByIdCount = 0;
  Failure getByIdFailure = const CacheFailure('Contact read failed.');
  Completer<void>? getByIdGate;
  int failSaveCount = 0;
  Failure saveFailure = const CacheFailure('Contact save failed.');
  Completer<void>? saveGate;
  int failDeleteCount = 0;
  Failure deleteFailure = const CacheFailure('Contact delete failed.');
  Completer<void>? deleteGate;
  int _localIdCounter = 0;
  final List<({int limit, int skip})> fetchCalls = [];
  final List<({String? query, int limit, int offset})> searchCalls = [];
  final List<String> getByIdCalls = [];
  final List<String> deleteCalls = [];
  final List<String> retrySyncCalls = [];
  SyncRetryOutcome retrySyncOutcome = SyncRetryOutcome.retried;
  ContactSyncStatus? retryResultStatus;
  Completer<void>? retrySyncGate;
  bool throwOnRetrySync = false;

  List<Contact> get contacts => List<Contact>.unmodifiable(_contacts);

  @override
  Future<ContactPage> fetchContacts({int limit = 20, int skip = 0}) async {
    fetchCalls.add((limit: limit, skip: skip));

    if (failFetchCount > 0) {
      failFetchCount--;
      throw failure;
    }

    final pageContacts = _remoteContacts
        .skip(skip)
        .take(limit)
        .toList(growable: false);
    _persist(pageContacts);

    return ContactPage(
      contacts: pageContacts,
      total: _remoteContacts.length,
      skip: skip,
      limit: limit,
    );
  }

  @override
  Stream<List<Contact>> watchContacts({int? limit, int offset = 0}) async* {
    yield List<Contact>.unmodifiable(_contacts);
    yield* _controller.stream;
  }

  @override
  Future<Contact?> getContactById(String id) async {
    getByIdCalls.add(id);
    if (getByIdGate != null) {
      await getByIdGate!.future;
    }
    if (failGetByIdCount > 0) {
      failGetByIdCount--;
      throw getByIdFailure;
    }
    for (final contact in _contacts) {
      if (contact.id == id) return contact;
    }
    return null;
  }

  @override
  Future<List<Contact>> searchContacts(
    String? query, {
    int limit = 20,
    int offset = 0,
  }) async {
    searchCalls.add((query: query, limit: limit, offset: offset));
    if (searchGate != null) {
      await searchGate!.future;
    }
    if (failSearchCount > 0) {
      failSearchCount--;
      throw searchFailure;
    }

    final trimmed = query?.trim().toLowerCase() ?? '';
    if (trimmed.isEmpty) {
      return const [];
    }

    final matches =
        _contacts
            .where((contact) {
              final firstName = contact.firstName.toLowerCase();
              final lastName = contact.lastName.toLowerCase();
              final fullName = '$firstName $lastName';
              final email = contact.email?.toLowerCase() ?? '';
              return firstName.contains(trimmed) ||
                  lastName.contains(trimmed) ||
                  fullName.contains(trimmed) ||
                  email.contains(trimmed);
            })
            .toList(growable: false)
          ..sort((a, b) {
            final lastCompare = a.lastName.compareTo(b.lastName);
            if (lastCompare != 0) return lastCompare;
            final firstCompare = a.firstName.compareTo(b.firstName);
            if (firstCompare != 0) return firstCompare;
            return a.id.compareTo(b.id);
          });

    return matches.skip(offset).take(limit).toList(growable: false);
  }

  @override
  Future<Contact> createContact({
    required String firstName,
    String lastName = '',
    required String email,
    required String phone,
  }) async {
    if (saveGate != null) {
      await saveGate!.future;
    }
    if (failSaveCount > 0) {
      failSaveCount--;
      throw saveFailure;
    }

    _localIdCounter++;
    final now = DateTime.now();
    final created = Contact(
      id: 'local-$_localIdCounter',
      remoteId: null,
      firstName: firstName.trim(),
      lastName: lastName.trim(),
      email: email.trim(),
      phone: phone.trim(),
      isLocallyCreated: true,
      createdAt: now,
      updatedAt: now,
    );
    _contacts.add(created);
    _controller.add(List<Contact>.unmodifiable(_contacts));
    return created;
  }

  @override
  Future<Contact> updateContact(Contact contact) async {
    if (saveGate != null) {
      await saveGate!.future;
    }
    if (failSaveCount > 0) {
      failSaveCount--;
      throw saveFailure;
    }

    final index = _contacts.indexWhere((item) => item.id == contact.id);
    if (index == -1) {
      throw const CacheFailure('Contact not found.');
    }

    final existing = _contacts[index];
    final updated = Contact(
      id: existing.id,
      remoteId: existing.remoteId,
      firstName: contact.firstName.trim(),
      lastName: contact.lastName.trim(),
      email: contact.email?.trim(),
      phone: contact.phone?.trim(),
      imageUrl: existing.imageUrl,
      isLocallyCreated: existing.isLocallyCreated,
      createdAt: existing.createdAt,
      updatedAt: DateTime.now(),
    );
    _contacts[index] = updated;
    _controller.add(List<Contact>.unmodifiable(_contacts));
    return updated;
  }

  @override
  Future<bool> deleteContact(String id) async {
    deleteCalls.add(id);
    if (deleteGate != null) {
      await deleteGate!.future;
    }
    if (failDeleteCount > 0) {
      failDeleteCount--;
      throw deleteFailure;
    }

    final index = _contacts.indexWhere((item) => item.id == id);
    if (index == -1) return false;

    _contacts.removeAt(index);
    _controller.add(List<Contact>.unmodifiable(_contacts));
    return true;
  }

  @override
  Future<int> getContactCount() async => _contacts.length;

  @override
  Stream<Map<String, ContactSyncStatus>> watchSyncStatuses() async* {
    yield Map<String, ContactSyncStatus>.unmodifiable(_syncStatuses);
    yield* _syncStatusController.stream;
  }

  @override
  Stream<ContactSyncStatus> watchContactSyncStatus(String contactId) async* {
    ContactSyncStatus current() =>
        _syncStatuses[contactId] ?? const ContactSyncStatus.synced();

    yield current();
    await for (final statuses in _syncStatusController.stream) {
      yield statuses[contactId] ?? const ContactSyncStatus.synced();
    }
  }

  @override
  Future<SyncRetryOutcome> retrySyncForContact(String contactId) async {
    retrySyncCalls.add(contactId);
    if (retrySyncGate != null) {
      await retrySyncGate!.future;
    }
    if (throwOnRetrySync) {
      throw const CacheFailure('Sync retry failed.');
    }
    if (retrySyncOutcome == SyncRetryOutcome.retried) {
      setContactSyncStatus(
        contactId,
        retryResultStatus ?? const ContactSyncStatus.synced(),
      );
    }
    return retrySyncOutcome;
  }

  void setSyncStatuses(Map<String, ContactSyncStatus> statuses) {
    _syncStatuses = Map<String, ContactSyncStatus>.of(statuses);
    if (!_syncStatusController.isClosed) {
      _syncStatusController.add(
        Map<String, ContactSyncStatus>.unmodifiable(_syncStatuses),
      );
    }
  }

  void setContactSyncStatus(String contactId, ContactSyncStatus status) {
    final next = Map<String, ContactSyncStatus>.of(_syncStatuses);
    if (status.isSynced) {
      next.remove(contactId);
    } else {
      next[contactId] = status;
    }
    setSyncStatuses(next);
  }

  void _persist(List<Contact> fetchedContacts) {
    var changed = false;

    for (final fetched in fetchedContacts) {
      final index = _contacts.indexWhere((contact) => contact.id == fetched.id);
      if (index == -1) {
        _contacts.add(fetched);
        changed = true;
      } else if (!identical(_contacts[index], fetched)) {
        _contacts[index] = fetched;
        changed = true;
      }
    }

    if (changed) {
      _controller.add(List<Contact>.unmodifiable(_contacts));
    }
  }

  Future<void> dispose() async {
    await _controller.close();
    await _syncStatusController.close();
  }
}
