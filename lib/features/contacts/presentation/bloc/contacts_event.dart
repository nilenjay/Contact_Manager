sealed class ContactsEvent {
  const ContactsEvent();
}

final class ContactsLoadRequested extends ContactsEvent {
  const ContactsLoadRequested();
}

final class ContactsRefreshRequested extends ContactsEvent {
  const ContactsRefreshRequested();
}

final class ContactsLoadNextPageRequested extends ContactsEvent {
  const ContactsLoadNextPageRequested();
}

final class ContactsRetryRequested extends ContactsEvent {
  const ContactsRetryRequested();
}

final class ContactsSyncRetryRequested extends ContactsEvent {
  const ContactsSyncRetryRequested(this.contactId);

  final String contactId;
}

final class ContactsSyncStatusesChanged extends ContactsEvent {
  const ContactsSyncStatusesChanged();
}

final class ContactsSearchQueryChanged extends ContactsEvent {
  const ContactsSearchQueryChanged(this.query);

  final String query;
}

final class ContactsSearchCleared extends ContactsEvent {
  const ContactsSearchCleared();
}

final class ContactsSearchDebounced extends ContactsEvent {
  const ContactsSearchDebounced({
    required this.query,
    required this.generation,
  });

  final String query;
  final int generation;
}
