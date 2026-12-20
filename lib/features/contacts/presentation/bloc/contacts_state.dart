import 'package:flutter/foundation.dart';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';

@immutable
sealed class ContactsState {
  const ContactsState();

  String get searchQuery => '';
  bool get isSearchActive => searchQuery.isNotEmpty;
}

final class ContactsInitial extends ContactsState {
  const ContactsInitial();
}

final class ContactsInitialLoading extends ContactsState {
  const ContactsInitialLoading();
}

final class ContactsEmpty extends ContactsState {
  const ContactsEmpty({
    this.isRefreshing = false,
    this.searchQuery = '',
    this.isSearching = false,
    this.searchFailure,
  });

  final bool isRefreshing;
  @override
  final String searchQuery;
  final bool isSearching;
  final Failure? searchFailure;
}

final class ContactsLoaded extends ContactsState {
  const ContactsLoaded({
    required this.contacts,
    required this.hasMore,
    this.isRefreshing = false,
    this.isLoadingMore = false,
    this.refreshFailure,
    this.loadMoreFailure,
    this.searchQuery = '',
    this.isSearching = false,
    this.searchFailure,
  });

  final List<Contact> contacts;
  final bool hasMore;
  final bool isRefreshing;
  final bool isLoadingMore;
  final Failure? refreshFailure;
  final Failure? loadMoreFailure;
  @override
  final String searchQuery;
  final bool isSearching;
  final Failure? searchFailure;
}

final class ContactsInitialError extends ContactsState {
  const ContactsInitialError(this.failure);

  final Failure failure;
}
