import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/features/contacts/data/models/contact_model.dart';

void main() {
  group('ContactModel.fromJson', () {
    test('maps DummyJSON user fields correctly', () {
      final model = ContactModel.fromJson({
        'id': 42,
        'firstName': 'Ada',
        'lastName': 'Lovelace',
        'email': 'ada@example.com',
        'phone': '+1 555 0100',
        'image': 'https://example.com/ada.png',
      });

      expect(model.id, 42);
      expect(model.firstName, 'Ada');
      expect(model.lastName, 'Lovelace');
      expect(model.email, 'ada@example.com');
      expect(model.phone, '+1 555 0100');
      expect(model.image, 'https://example.com/ada.png');
    });

    test('handles missing, null, and unexpected optional values safely', () {
      final model = ContactModel.fromJson({
        'id': '7',
        'firstName': null,
        'lastName': 123,
        'email': ['not', 'a', 'string'],
        'phone': true,
      });

      expect(model.id, 7);
      expect(model.firstName, '');
      expect(model.lastName, '');
      expect(model.email, '');
      expect(model.phone, '');
      expect(model.image, '');
    });

    test('accepts integer, integral numeric, and numeric string IDs', () {
      expect(ContactModel.fromJson({'id': 42}).id, 42);
      expect(ContactModel.fromJson({'id': 42.0}).id, 42);
      expect(ContactModel.fromJson({'id': '42'}).id, 42);
      expect(ContactModel.fromJson({'id': ' 42 '}).id, 42);
    });

    test('rejects fractional, non-finite, missing, and invalid IDs', () {
      expect(() => ContactModel.fromJson({}), throwsFormatException);
      expect(() => ContactModel.fromJson({'id': null}), throwsFormatException);
      expect(() => ContactModel.fromJson({'id': ''}), throwsFormatException);
      expect(() => ContactModel.fromJson({'id': '   '}), throwsFormatException);
      expect(
        () => ContactModel.fromJson({'id': 'not-an-id'}),
        throwsFormatException,
      );
      expect(() => ContactModel.fromJson({'id': 42.7}), throwsFormatException);
      expect(
        () => ContactModel.fromJson({'id': '42.7'}),
        throwsFormatException,
      );
      expect(
        () => ContactModel.fromJson({'id': double.infinity}),
        throwsFormatException,
      );
      expect(
        () => ContactModel.fromJson({'id': double.nan}),
        throwsFormatException,
      );
    });
  });

  test('serializes with the expected DummyJSON field names', () {
    const model = ContactModel(
      id: 42,
      firstName: 'Ada',
      lastName: 'Lovelace',
      email: 'ada@example.com',
      phone: '+1 555 0100',
      image: 'https://example.com/ada.png',
    );

    expect(model.toJson(), {
      'id': 42,
      'firstName': 'Ada',
      'lastName': 'Lovelace',
      'email': 'ada@example.com',
      'phone': '+1 555 0100',
      'image': 'https://example.com/ada.png',
    });
  });

  group('ContactModel.toEntity', () {
    test('maps remote data into a domain contact', () {
      const model = ContactModel(
        id: 42,
        firstName: 'Ada',
        lastName: 'Lovelace',
        email: 'ada@example.com',
        phone: '+1 555 0100',
        image: 'https://example.com/ada.png',
      );

      final contact = model.toEntity();

      expect(contact.id, 'remote_42');
      expect(contact.remoteId, 42);
      expect(contact.firstName, 'Ada');
      expect(contact.lastName, 'Lovelace');
      expect(contact.fullName, 'Ada Lovelace');
      expect(contact.email, 'ada@example.com');
      expect(contact.phone, '+1 555 0100');
      expect(contact.imageUrl, 'https://example.com/ada.png');
      expect(contact.isLocallyCreated, isFalse);
    });

    test('maps empty optional fields to null', () {
      const model = ContactModel(id: 7, firstName: 'Grace');

      final contact = model.toEntity();

      expect(contact.id, 'remote_7');
      expect(contact.remoteId, 7);
      expect(contact.email, isNull);
      expect(contact.phone, isNull);
      expect(contact.imageUrl, isNull);
    });
  });
}
