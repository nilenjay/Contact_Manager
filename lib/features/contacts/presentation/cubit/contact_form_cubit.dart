import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/contacts/presentation/cubit/contact_form_state.dart';

class ContactFormCubit extends Cubit<ContactFormState> {
  ContactFormCubit(this._repository, {this.contactId})
    : super(const ContactFormInitial());

  final ContactsRepository _repository;
  final String? contactId;

  bool get isEditMode => contactId != null;

  Future<void> initialize() async {
    final rawId = contactId;
    if (rawId == null) {
      emit(const ContactFormReady());
      return;
    }

    final normalizedId = rawId.trim();
    if (normalizedId.isEmpty) {
      emit(const ContactFormNotFound());
      return;
    }

    emit(const ContactFormLoading());

    try {
      final contact = await _repository.getContactById(normalizedId);
      if (isClosed) return;

      if (contact == null) {
        emit(const ContactFormNotFound());
      } else {
        emit(ContactFormReady(initialContact: contact));
      }
    } on Failure catch (failure) {
      if (isClosed) return;
      emit(ContactFormLoadError(failure));
    } on Exception catch (error) {
      if (isClosed) return;
      emit(
        ContactFormLoadError(
          CacheFailure(
            'Contact could not be loaded from local storage.',
            error,
          ),
        ),
      );
    }
  }

  Future<void> retryLoad() => initialize();

  Future<void> save({
    required String firstName,
    String lastName = '',
    required String email,
    required String phone,
  }) async {
    final currentState = state;
    if (currentState is! ContactFormReady || currentState.isSaving) {
      return;
    }

    final trimmedFirst = firstName.trim();
    final trimmedLast = lastName.trim();
    final trimmedEmail = email.trim();
    final trimmedPhone = phone.trim();

    emit(
      ContactFormReady(
        initialContact: currentState.initialContact,
        isSaving: true,
      ),
    );

    try {
      final Contact saved;
      final existing = currentState.initialContact;
      if (existing == null) {
        saved = await _repository.createContact(
          firstName: trimmedFirst,
          lastName: trimmedLast,
          email: trimmedEmail,
          phone: trimmedPhone,
        );
      } else {
        saved = await _repository.updateContact(
          Contact(
            id: existing.id,
            remoteId: existing.remoteId,
            firstName: trimmedFirst,
            lastName: trimmedLast,
            email: trimmedEmail,
            phone: trimmedPhone,
            imageUrl: existing.imageUrl,
            isLocallyCreated: existing.isLocallyCreated,
            createdAt: existing.createdAt,
            updatedAt: existing.updatedAt,
          ),
        );
      }

      if (isClosed) return;
      emit(ContactFormSuccess(saved));
    } on Failure catch (failure) {
      if (isClosed) return;
      emit(
        ContactFormReady(
          initialContact: currentState.initialContact,
          isSaving: false,
          saveFailure: failure,
        ),
      );
    } on Exception catch (error) {
      if (isClosed) return;
      emit(
        ContactFormReady(
          initialContact: currentState.initialContact,
          isSaving: false,
          saveFailure: CacheFailure(
            'Contact could not be saved locally.',
            error,
          ),
        ),
      );
    }
  }
}
