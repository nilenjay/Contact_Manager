import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/contacts/presentation/cubit/contact_detail_state.dart';
import 'package:contact_manager/features/contacts/presentation/models/contact_sync_retry_feedback.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_handler.dart';

class ContactDetailCubit extends Cubit<ContactDetailState> {
  ContactDetailCubit(this._repository, {required this.contactId})
    : super(const ContactDetailInitial());

  final ContactsRepository _repository;
  final String contactId;

  StreamSubscription<ContactSyncStatus>? _syncStatusSubscription;
  int _syncStatusGeneration = 0;
  String? _watchedContactId;
  ContactSyncStatus _syncStatus = const ContactSyncStatus.synced();
  bool _isRetryingSync = false;
  ContactSyncRetryFeedback? _syncRetryFeedback;
  int _syncRetryRevision = 0;

  Future<void> loadContact() async {
    final normalizedId = contactId.trim();
    if (normalizedId.isEmpty) {
      _stopSyncStatusWatch();
      emit(const ContactDetailNotFound());
      return;
    }

    emit(const ContactDetailLoading());

    try {
      final contact = await _repository.getContactById(normalizedId);
      if (isClosed) return;

      if (contact == null) {
        _stopSyncStatusWatch();
        _watchedContactId = null;
        emit(const ContactDetailNotFound());
      } else {
        if (_watchedContactId != normalizedId) {
          _watchedContactId = normalizedId;
          _syncStatus = const ContactSyncStatus.synced();
          _isRetryingSync = false;
        }
        _subscribeToSyncStatus(normalizedId);
        emit(
          ContactDetailLoaded(
            contact,
            syncStatus: _syncStatus,
            isRetryingSync: _isRetryingSync,
            syncRetryFeedback: _syncRetryFeedback,
          ),
        );
      }
    } on Failure catch (failure) {
      if (isClosed) return;
      emit(ContactDetailError(failure));
    } on Exception catch (error) {
      if (isClosed) return;
      emit(
        ContactDetailError(
          CacheFailure(
            'Contact could not be loaded from local storage.',
            error,
          ),
        ),
      );
    }
  }

  Future<void> retry() => loadContact();

  Future<void> deleteContact() async {
    final currentState = state;
    if (currentState is! ContactDetailLoaded || currentState.isDeleting) {
      return;
    }

    emit(
      ContactDetailLoaded(
        currentState.contact,
        isDeleting: true,
        syncStatus: _syncStatus,
        isRetryingSync: _isRetryingSync,
        syncRetryFeedback: currentState.syncRetryFeedback,
      ),
    );

    try {
      final deleted = await _repository.deleteContact(currentState.contact.id);
      if (isClosed) return;

      if (deleted) {
        _stopSyncStatusWatch();
        _watchedContactId = null;
        _isRetryingSync = false;
        emit(const ContactDetailDeleted());
      } else {
        _stopSyncStatusWatch();
        _watchedContactId = null;
        emit(const ContactDetailNotFound());
      }
    } on Failure catch (failure) {
      if (isClosed) return;
      emit(
        ContactDetailLoaded(
          currentState.contact,
          isDeleting: false,
          deleteFailure: failure,
          syncStatus: _syncStatus,
          isRetryingSync: _isRetryingSync,
          syncRetryFeedback: currentState.syncRetryFeedback,
        ),
      );
    } on Exception catch (error) {
      if (isClosed) return;
      emit(
        ContactDetailLoaded(
          currentState.contact,
          isDeleting: false,
          deleteFailure: CacheFailure(
            'Contact could not be deleted from local storage.',
            error,
          ),
          syncStatus: _syncStatus,
          isRetryingSync: _isRetryingSync,
          syncRetryFeedback: currentState.syncRetryFeedback,
        ),
      );
    }
  }

  Future<void> retrySync() async {
    final currentState = state;
    if (currentState is! ContactDetailLoaded ||
        currentState.isDeleting ||
        _isRetryingSync ||
        !currentState.syncStatus.isFailed) {
      return;
    }

    _isRetryingSync = true;
    _emitLoadedState();

    SyncRetryOutcome outcome;
    try {
      outcome = await _repository.retrySyncForContact(currentState.contact.id);
    } on Failure {
      outcome = SyncRetryOutcome.unavailable;
    } on Exception {
      outcome = SyncRetryOutcome.unavailable;
    }
    if (isClosed) return;

    _isRetryingSync = false;
    _syncRetryFeedback = ContactSyncRetryFeedback(
      contactId: currentState.contact.id,
      outcome: outcome,
      revision: ++_syncRetryRevision,
    );
    _emitLoadedState();
  }

  void _subscribeToSyncStatus(String contactId) {
    _syncStatusGeneration++;
    final generation = _syncStatusGeneration;
    final previous = _syncStatusSubscription;
    _syncStatusSubscription = null;
    unawaited(previous?.cancel());

    try {
      final subscription = _repository.watchContactSyncStatus(contactId).listen(
        (status) {
          if (isClosed || generation != _syncStatusGeneration) return;
          if (_syncStatus == status) return;
          _syncStatus = status;
          _emitLoadedState();
        },
        onError: (Object _, StackTrace _) {},
      );
      if (generation == _syncStatusGeneration) {
        _syncStatusSubscription = subscription;
      } else {
        unawaited(subscription.cancel());
      }
    } on Object {
      if (generation == _syncStatusGeneration) {
        _syncStatusSubscription = null;
      }
    }
  }

  void _stopSyncStatusWatch() {
    _syncStatusGeneration++;
    final subscription = _syncStatusSubscription;
    _syncStatusSubscription = null;
    unawaited(subscription?.cancel());
  }

  void _emitLoadedState() {
    final currentState = state;
    if (isClosed || currentState is! ContactDetailLoaded) return;
    emit(
      ContactDetailLoaded(
        currentState.contact,
        isDeleting: currentState.isDeleting,
        deleteFailure: currentState.deleteFailure,
        syncStatus: _syncStatus,
        isRetryingSync: _isRetryingSync,
        syncRetryFeedback: _syncRetryFeedback,
      ),
    );
  }

  @override
  Future<void> close() async {
    _stopSyncStatusWatch();
    await super.close();
  }
}
