import 'package:flutter/foundation.dart';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';

@immutable
sealed class ContactFormState {
  const ContactFormState();
}

final class ContactFormInitial extends ContactFormState {
  const ContactFormInitial();
}

final class ContactFormLoading extends ContactFormState {
  const ContactFormLoading();
}

final class ContactFormNotFound extends ContactFormState {
  const ContactFormNotFound();
}

final class ContactFormLoadError extends ContactFormState {
  const ContactFormLoadError(this.failure);

  final Failure failure;
}

final class ContactFormReady extends ContactFormState {
  const ContactFormReady({
    this.initialContact,
    this.isSaving = false,
    this.saveFailure,
  });

  final Contact? initialContact;
  final bool isSaving;
  final Failure? saveFailure;

  bool get isEditMode => initialContact != null;
}

final class ContactFormSuccess extends ContactFormState {
  const ContactFormSuccess(this.contact);

  final Contact contact;
}
