import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/features/contacts/domain/entities/contact.dart';

void main() {
  group('Contact.fullName', () {
    test('combines first and last name', () {
      const contact = Contact(
        id: 'local-1',
        firstName: 'Ada',
        lastName: 'Lovelace',
      );

      expect(contact.fullName, 'Ada Lovelace');
    });

    test('handles whitespace-only and empty name components safely', () {
      const onlyFirst = Contact(id: 'local-1', firstName: ' Ada ');
      const onlyLast = Contact(id: 'local-2', lastName: ' Lovelace ');
      const bothWithWhitespace = Contact(
        id: 'local-3',
        firstName: '  ',
        lastName: 'Lovelace',
      );
      const empty = Contact(id: 'local-4');

      expect(onlyFirst.fullName, 'Ada');
      expect(onlyLast.fullName, 'Lovelace');
      expect(bothWithWhitespace.fullName, 'Lovelace');
      expect(empty.fullName, '');
    });
  });
}
