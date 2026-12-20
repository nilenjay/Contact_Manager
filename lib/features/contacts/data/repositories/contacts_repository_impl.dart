import 'package:uuid/uuid.dart';

import 'package:contact_manager/core/errors/api_exception.dart';
import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_local_data_source.dart';
import 'package:contact_manager/features/contacts/data/datasources/remote/contacts_remote_data_source.dart';
import 'package:contact_manager/features/contacts/data/models/contact_page_model.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_page.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_handler.dart';

class ContactsRepositoryImpl implements ContactsRepository {
  ContactsRepositoryImpl(
    this._remoteDataSource,
    this._localDataSource, {
    Uuid? uuid,
    this.syncRetryHandler,
    this.onLocalMutation,
  }) : _uuid = uuid ?? const Uuid();

  final ContactsRemoteDataSource _remoteDataSource;
  final ContactsLocalDataSource _localDataSource;
  final Uuid _uuid;
  final SyncRetryHandler? syncRetryHandler;
  final void Function()? onLocalMutation;

  @override
  Future<ContactPage> fetchContacts({int limit = 20, int skip = 0}) async {
    final ContactPageModel page;
    try {
      page = await _remoteDataSource.getContacts(limit: limit, skip: skip);
    } on ApiException catch (exception) {
      throw _toFailure(exception);
    }

    final contacts = page.users
        .map((user) => user.toEntity())
        .toList(growable: false);

    await _runLocal(
      () => _localDataSource.saveContacts(contacts),
      message: 'Contacts could not be saved locally.',
    );

    return ContactPage(
      contacts: contacts,
      total: page.total,
      skip: page.skip,
      limit: page.limit,
    );
  }

  @override
  Stream<List<Contact>> watchContacts({int? limit, int offset = 0}) {
    try {
      return _localDataSource
          .watchContacts(limit: limit, offset: offset)
          .handleError((Object error, StackTrace stackTrace) {
            if (error is Exception) {
              Error.throwWithStackTrace(
                CacheFailure(
                  'Contacts could not be loaded from local storage.',
                  error,
                ),
                stackTrace,
              );
            }
            Error.throwWithStackTrace(error, stackTrace);
          });
    } on Exception catch (error, stackTrace) {
      return Stream<List<Contact>>.error(
        CacheFailure('Contacts could not be loaded from local storage.', error),
        stackTrace,
      );
    }
  }

  @override
  Future<Contact?> getContactById(String id) {
    return _runLocal(
      () => _localDataSource.getContactById(id),
      message: 'Contact could not be loaded from local storage.',
    );
  }

  @override
  Future<Contact> createContact({
    required String firstName,
    String lastName = '',
    required String email,
    required String phone,
  }) async {
    final now = DateTime.now();
    final contact = Contact(
      id: _uuid.v4(),
      remoteId: null,
      firstName: firstName.trim(),
      lastName: lastName.trim(),
      email: email.trim(),
      phone: phone.trim(),
      isLocallyCreated: true,
      createdAt: now,
      updatedAt: now,
    );

    final created = await _runLocal(
      () => _localDataSource.createContact(contact),
      message: 'Contact could not be saved locally.',
    );
    onLocalMutation?.call();
    return created;
  }

  @override
  Future<Contact> updateContact(Contact contact) async {
    final updated = await _runLocal(() async {
      final existing = await _localDataSource.getContactById(contact.id);
      if (existing == null) {
        throw const CacheFailure(
          'Contact could not be found in local storage.',
        );
      }

      final updatedContact = Contact(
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

      final saved = await _localDataSource.updateContact(updatedContact);
      if (saved == null) {
        throw const CacheFailure('Contact could not be updated locally.');
      }
      return saved;
    }, message: 'Contact could not be updated locally.');
    onLocalMutation?.call();
    return updated;
  }

  @override
  Future<bool> deleteContact(String id) async {
    final deleted = await _runLocal(
      () => _localDataSource.deleteContact(id),
      message: 'Contact could not be deleted from local storage.',
    );
    if (deleted) {
      onLocalMutation?.call();
    }
    return deleted;
  }

  @override
  Future<List<Contact>> searchContacts(
    String? query, {
    int limit = 20,
    int offset = 0,
  }) {
    return _runLocal(
      () =>
          _localDataSource.searchContacts(query, limit: limit, offset: offset),
      message: 'Contacts could not be searched in local storage.',
    );
  }

  @override
  Future<int> getContactCount() {
    return _runLocal(
      _localDataSource.countContacts,
      message: 'Contacts could not be loaded from local storage.',
    );
  }

  @override
  Stream<Map<String, ContactSyncStatus>> watchSyncStatuses() {
    try {
      return _localDataSource.watchSyncStatuses().handleError((
        Object error,
        StackTrace stackTrace,
      ) {
        if (error is Exception) {
          Error.throwWithStackTrace(
            CacheFailure(
              'Sync status could not be loaded from local storage.',
              error,
            ),
            stackTrace,
          );
        }
        Error.throwWithStackTrace(error, stackTrace);
      });
    } on Exception catch (error, stackTrace) {
      return Stream<Map<String, ContactSyncStatus>>.error(
        CacheFailure(
          'Sync status could not be loaded from local storage.',
          error,
        ),
        stackTrace,
      );
    }
  }

  @override
  Stream<ContactSyncStatus> watchContactSyncStatus(String contactId) {
    try {
      return _localDataSource.watchContactSyncStatus(contactId).handleError((
        Object error,
        StackTrace stackTrace,
      ) {
        if (error is Exception) {
          Error.throwWithStackTrace(
            CacheFailure(
              'Sync status could not be loaded from local storage.',
              error,
            ),
            stackTrace,
          );
        }
        Error.throwWithStackTrace(error, stackTrace);
      });
    } on Exception catch (error, stackTrace) {
      return Stream<ContactSyncStatus>.error(
        CacheFailure(
          'Sync status could not be loaded from local storage.',
          error,
        ),
        stackTrace,
      );
    }
  }

  @override
  Future<SyncRetryOutcome> retrySyncForContact(String contactId) async {
    final handler = syncRetryHandler;
    if (handler == null) return SyncRetryOutcome.unavailable;

    try {
      return await handler.retryContact(contactId);
    } on Failure {
      return SyncRetryOutcome.unavailable;
    } on Exception {
      return SyncRetryOutcome.unavailable;
    }
  }

  Future<T> _runLocal<T>(
    Future<T> Function() operation, {
    required String message,
  }) async {
    try {
      return await operation();
    } on Exception catch (error, stackTrace) {
      Error.throwWithStackTrace(CacheFailure(message, error), stackTrace);
    }
  }

  Failure _toFailure(ApiException exception) {
    switch (exception.type) {
      case ApiErrorType.timeout:
      case ApiErrorType.network:
      case ApiErrorType.cancelled:
        return NetworkFailure(exception.message);
      case ApiErrorType.badResponse:
        return ServerFailure(exception.message);
      case ApiErrorType.unknown:
        return UnknownFailure(exception.message);
    }
  }
}
