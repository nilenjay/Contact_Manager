import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_page.dart';

abstract interface class ContactsRepository {
  Future<ContactPage> fetchContacts({int limit = 20, int skip = 0});

  Stream<List<Contact>> watchContacts({int? limit, int offset = 0});

  Future<List<Contact>> searchContacts(
    String? query, {
    int limit = 20,
    int offset = 0,
  });

  Future<Contact?> getContactById(String id);

  Future<Contact> createContact({
    required String firstName,
    String lastName = '',
    required String email,
    required String phone,
  });

  Future<Contact> updateContact(Contact contact);

  Future<bool> deleteContact(String id);

  Future<int> getContactCount();
}
