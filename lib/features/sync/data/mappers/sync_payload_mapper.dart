import 'package:contact_manager/features/contacts/domain/entities/contact.dart';

abstract final class SyncPayloadMapper {
  static Map<String, dynamic> fromContact(Contact contact) {
    return {
      if (contact.remoteId != null) 'id': contact.remoteId,
      'firstName': contact.firstName,
      'lastName': contact.lastName,
      'email': contact.email,
      'phone': contact.phone,
      'image': contact.imageUrl,
    };
  }
}
