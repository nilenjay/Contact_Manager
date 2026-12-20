import 'package:flutter/foundation.dart';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/contacts/presentation/models/contact_sync_retry_feedback.dart';

@immutable
sealed class ContactDetailState {
  const ContactDetailState();
}

final class ContactDetailInitial extends ContactDetailState {
  const ContactDetailInitial();
}

final class ContactDetailLoading extends ContactDetailState {
  const ContactDetailLoading();
}

final class ContactDetailLoaded extends ContactDetailState {
  const ContactDetailLoaded(
    this.contact, {
    this.isDeleting = false,
    this.deleteFailure,
    this.syncStatus = const ContactSyncStatus.synced(),
    this.isRetryingSync = false,
    this.syncRetryFeedback,
  });

  final Contact contact;
  final bool isDeleting;
  final Failure? deleteFailure;
  final ContactSyncStatus syncStatus;
  final bool isRetryingSync;
  final ContactSyncRetryFeedback? syncRetryFeedback;
}

final class ContactDetailDeleted extends ContactDetailState {
  const ContactDetailDeleted();
}

final class ContactDetailNotFound extends ContactDetailState {
  const ContactDetailNotFound();
}

final class ContactDetailError extends ContactDetailState {
  const ContactDetailError(this.failure);

  final Failure failure;
}
