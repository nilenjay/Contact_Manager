import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/contacts/presentation/cubit/contact_detail_state.dart';

class ContactDetailCubit extends Cubit<ContactDetailState> {
  ContactDetailCubit(this._repository, {required this.contactId})
    : super(const ContactDetailInitial());

  final ContactsRepository _repository;
  final String contactId;

  Future<void> loadContact() async {
    final normalizedId = contactId.trim();
    if (normalizedId.isEmpty) {
      emit(const ContactDetailNotFound());
      return;
    }

    emit(const ContactDetailLoading());

    try {
      final contact = await _repository.getContactById(normalizedId);
      if (isClosed) return;

      if (contact == null) {
        emit(const ContactDetailNotFound());
      } else {
        emit(ContactDetailLoaded(contact));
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

    emit(ContactDetailLoaded(currentState.contact, isDeleting: true));

    try {
      final deleted = await _repository.deleteContact(currentState.contact.id);
      if (isClosed) return;

      if (deleted) {
        emit(const ContactDetailDeleted());
      } else {
        emit(const ContactDetailNotFound());
      }
    } on Failure catch (failure) {
      if (isClosed) return;
      emit(
        ContactDetailLoaded(
          currentState.contact,
          isDeleting: false,
          deleteFailure: failure,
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
        ),
      );
    }
  }
}
