import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/contacts/presentation/cubit/contact_form_cubit.dart';
import 'package:contact_manager/features/contacts/presentation/cubit/contact_form_state.dart';

class MockContactsRepository extends Mock implements ContactsRepository {}

void main() {
  late MockContactsRepository repository;

  setUpAll(() {
    registerFallbackValue(const Contact(id: 'fallback'));
  });

  setUp(() {
    repository = MockContactsRepository();
  });

  test(
    'create flow initializes ready state and saves trimmed contact',
    () async {
      const created = Contact(
        id: 'local-1',
        firstName: 'Ada',
        lastName: 'Lovelace',
        email: 'ada@example.com',
        phone: '+1 555 0100',
        isLocallyCreated: true,
      );
      when(
        () => repository.createContact(
          firstName: 'Ada',
          lastName: 'Lovelace',
          email: 'ada@example.com',
          phone: '+1 555 0100',
        ),
      ).thenAnswer((_) async => created);

      final cubit = ContactFormCubit(repository);
      addTearDown(cubit.close);

      await cubit.initialize();
      expect(cubit.state, isA<ContactFormReady>());
      expect((cubit.state as ContactFormReady).isEditMode, isFalse);

      final streamExpectation = expectLater(
        cubit.stream,
        emitsInOrder([
          isA<ContactFormReady>().having((s) => s.isSaving, 'isSaving', isTrue),
          isA<ContactFormSuccess>().having(
            (s) => s.contact,
            'contact',
            created,
          ),
        ]),
      );

      await cubit.save(
        firstName: '  Ada  ',
        lastName: '  Lovelace ',
        email: ' ada@example.com ',
        phone: ' +1 555 0100 ',
      );
      await streamExpectation;
    },
  );

  test('edit flow loads existing contact and saves updates', () async {
    const existing = Contact(
      id: 'remote_1',
      remoteId: 1,
      firstName: 'Ada',
      lastName: 'Lovelace',
      email: 'ada@example.com',
      phone: '+1 555 0100',
    );
    const updated = Contact(
      id: 'remote_1',
      remoteId: 1,
      firstName: 'Ada',
      lastName: 'Byron',
      email: 'ada.byron@example.com',
      phone: '+1 555 0199',
    );
    when(
      () => repository.getContactById('remote_1'),
    ).thenAnswer((_) async => existing);
    when(
      () => repository.updateContact(any()),
    ).thenAnswer((_) async => updated);

    final cubit = ContactFormCubit(repository, contactId: 'remote_1');
    addTearDown(cubit.close);

    await cubit.initialize();
    expect(cubit.state, isA<ContactFormReady>());
    expect((cubit.state as ContactFormReady).initialContact, same(existing));

    await cubit.save(
      firstName: 'Ada',
      lastName: 'Byron',
      email: 'ada.byron@example.com',
      phone: '+1 555 0199',
    );

    expect(cubit.state, isA<ContactFormSuccess>());
    expect((cubit.state as ContactFormSuccess).contact, same(updated));
  });

  test('emits not found when editing a missing contact', () async {
    when(
      () => repository.getContactById('missing-id'),
    ).thenAnswer((_) async => null);

    final cubit = ContactFormCubit(repository, contactId: 'missing-id');
    addTearDown(cubit.close);

    await cubit.initialize();
    expect(cubit.state, isA<ContactFormNotFound>());
  });

  test('emits load error and retries loading contact', () async {
    const existing = Contact(id: 'local-1', firstName: 'Ada');
    var attempts = 0;
    when(() => repository.getContactById('local-1')).thenAnswer((_) async {
      attempts++;
      if (attempts == 1) throw const CacheFailure('Read failed');
      return existing;
    });

    final cubit = ContactFormCubit(repository, contactId: 'local-1');
    addTearDown(cubit.close);

    await cubit.initialize();
    expect(cubit.state, isA<ContactFormLoadError>());

    await cubit.retryLoad();
    expect(cubit.state, isA<ContactFormReady>());
    expect((cubit.state as ContactFormReady).initialContact, same(existing));
  });

  test('failed save preserves ready state with failure', () async {
    const existing = Contact(id: 'local-1', firstName: 'Ada');
    when(
      () => repository.getContactById('local-1'),
    ).thenAnswer((_) async => existing);
    when(
      () => repository.updateContact(any()),
    ).thenThrow(const CacheFailure('Disk full'));

    final cubit = ContactFormCubit(repository, contactId: 'local-1');
    addTearDown(cubit.close);

    await cubit.initialize();
    await cubit.save(
      firstName: 'Ada',
      lastName: 'Lovelace',
      email: 'ada@example.com',
      phone: '+1 555 0100',
    );

    expect(cubit.state, isA<ContactFormReady>());
    final ready = cubit.state as ContactFormReady;
    expect(ready.isSaving, isFalse);
    expect(ready.initialContact, same(existing));
    expect(ready.saveFailure?.message, 'Disk full');
  });

  test('prevents duplicate submissions while saving', () async {
    final completer = Completer<Contact>();
    when(
      () => repository.createContact(
        firstName: any(named: 'firstName'),
        lastName: any(named: 'lastName'),
        email: any(named: 'email'),
        phone: any(named: 'phone'),
      ),
    ).thenAnswer((_) => completer.future);

    final cubit = ContactFormCubit(repository);
    addTearDown(cubit.close);
    await cubit.initialize();

    final firstSave = cubit.save(
      firstName: 'Ada',
      email: 'ada@example.com',
      phone: '+1 555 0100',
    );
    await cubit.save(
      firstName: 'Grace',
      email: 'grace@example.com',
      phone: '+1 555 0101',
    );

    verify(
      () => repository.createContact(
        firstName: 'Ada',
        lastName: '',
        email: 'ada@example.com',
        phone: '+1 555 0100',
      ),
    ).called(1);

    completer.complete(const Contact(id: 'local-1', firstName: 'Ada'));
    await firstSave;
    expect(cubit.state, isA<ContactFormSuccess>());
  });

  test('does not emit after cubit is closed', () async {
    final completer = Completer<Contact>();
    when(
      () => repository.createContact(
        firstName: any(named: 'firstName'),
        lastName: any(named: 'lastName'),
        email: any(named: 'email'),
        phone: any(named: 'phone'),
      ),
    ).thenAnswer((_) => completer.future);

    final cubit = ContactFormCubit(repository);
    await cubit.initialize();

    final saveFuture = cubit.save(
      firstName: 'Ada',
      email: 'ada@example.com',
      phone: '+1 555 0100',
    );
    await cubit.close();

    completer.complete(const Contact(id: 'local-1', firstName: 'Ada'));
    await saveFuture;
    expect(cubit.isClosed, isTrue);
  });
}
