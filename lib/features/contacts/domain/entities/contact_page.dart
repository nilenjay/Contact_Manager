import 'package:flutter/foundation.dart';

import 'package:contact_manager/features/contacts/domain/entities/contact.dart';

@immutable
class ContactPage {
  const ContactPage({
    required this.contacts,
    required this.total,
    required this.skip,
    required this.limit,
  });

  final List<Contact> contacts;
  final int total;
  final int skip;
  final int limit;

  bool get hasMore => skip + contacts.length < total;
}
