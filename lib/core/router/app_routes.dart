abstract final class AppRoutes {
  static const String contacts = '/contacts';
  static const String contactsName = 'contacts';
  static const String contactCreatePath = 'new';
  static const String contactCreateName = 'contact-create';
  static const String contactDetailPath = ':contactId';
  static const String contactDetailName = 'contact-detail';
  static const String contactEditPath = 'edit';
  static const String contactEditName = 'contact-edit';

  static const String contactCreateLocation = '$contacts/$contactCreatePath';

  static String contactDetailLocation(String contactId) =>
      '$contacts/${Uri.encodeComponent(contactId)}';

  static String contactEditLocation(String contactId) =>
      '${contactDetailLocation(contactId)}/$contactEditPath';
}
