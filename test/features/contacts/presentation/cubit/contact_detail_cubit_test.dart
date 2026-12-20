import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/contacts/presentation/cubit/contact_detail_cubit.dart';
import 'package:contact_manager/features/contacts/presentation/cubit/contact_detail_state.dart';

class MockContactsRepository extends Mock implements ContactsRepository {}

void main() {
  late MockContactsRepository repository;

  setUp(() {
    repository = MockContactsRepository();
  });

  test('loads contact successfully by local id', () async {
    const contact = Contact(
      id: 'remote_1',
      remoteId: 1,
      firstName: 'Ada',
      lastName: 'Lovelace',
      email: 'ada@example.com',
      phone: '+1 555 0100',
    );
    when(
      () => repository.getContactById('remote_1'),
    ).thenAnswer((_) async => contact);

    final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
    addTearDown(cubit.close);

    expect(cubit.state, isA<ContactDetailInitial>());

    final streamExpectation = expectLater(
      cubit.stream,
      emitsInOrder([isA<ContactDetailLoading>(), isA<ContactDetailLoaded>()]),
    );

    await cubit.loadContact();
    await streamExpectation;

    expect((cubit.state as ContactDetailLoaded).contact, same(contact));
    verify(() => repository.getContactById('remote_1')).called(1);
  });

  test('emits not found when contact does not exist', () async {
    when(
      () => repository.getContactById('missing-id'),
    ).thenAnswer((_) async => null);

    final cubit = ContactDetailCubit(repository, contactId: 'missing-id');
    addTearDown(cubit.close);

    await cubit.loadContact();

    expect(cubit.state, isA<ContactDetailNotFound>());
    verify(() => repository.getContactById('missing-id')).called(1);
  });

  test('emits error on repository failure and retries', () async {
    const contact = Contact(
      id: 'local-uuid',
      firstName: 'Grace',
      lastName: 'Hopper',
      isLocallyCreated: true,
    );
    var attempts = 0;
    when(() => repository.getContactById('local-uuid')).thenAnswer((_) async {
      attempts++;
      if (attempts == 1) {
        throw const CacheFailure('Local read failed');
      }
      return contact;
    });

    final cubit = ContactDetailCubit(repository, contactId: 'local-uuid');
    addTearDown(cubit.close);

    await cubit.loadContact();
    expect(cubit.state, isA<ContactDetailError>());
    expect(
      (cubit.state as ContactDetailError).failure.message,
      'Local read failed',
    );

    await cubit.retry();
    expect(cubit.state, isA<ContactDetailLoaded>());
    expect((cubit.state as ContactDetailLoaded).contact, same(contact));
    expect(attempts, 2);
  });

  test('emits not found immediately for blank contact id', () async {
    final cubit = ContactDetailCubit(repository, contactId: '   ');
    addTearDown(cubit.close);

    await cubit.loadContact();

    expect(cubit.state, isA<ContactDetailNotFound>());
    verifyZeroInteractions(repository);
  });

  group('deleteContact', () {
    const existing = Contact(
      id: 'remote_1',
      remoteId: 1,
      firstName: 'Ada',
      lastName: 'Lovelace',
    );

    test('deletes contact and emits deleting then deleted state', () async {
      when(
        () => repository.getContactById('remote_1'),
      ).thenAnswer((_) async => existing);
      when(
        () => repository.deleteContact('remote_1'),
      ).thenAnswer((_) async => true);

      final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
      addTearDown(cubit.close);
      await cubit.loadContact();

      final expectation = expectLater(
        cubit.stream,
        emitsInOrder([
          isA<ContactDetailLoaded>().having(
            (s) => s.isDeleting,
            'isDeleting',
            isTrue,
          ),
          isA<ContactDetailDeleted>(),
        ]),
      );

      await cubit.deleteContact();
      await expectation;
      verify(() => repository.deleteContact('remote_1')).called(1);
    });

    test(
      'preserves loaded contact with deleteFailure when delete fails',
      () async {
        when(
          () => repository.getContactById('remote_1'),
        ).thenAnswer((_) async => existing);
        when(
          () => repository.deleteContact('remote_1'),
        ).thenThrow(const CacheFailure('Delete failed'));

        final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
        addTearDown(cubit.close);
        await cubit.loadContact();

        await cubit.deleteContact();

        expect(cubit.state, isA<ContactDetailLoaded>());
        final loaded = cubit.state as ContactDetailLoaded;
        expect(loaded.contact, same(existing));
        expect(loaded.isDeleting, isFalse);
        expect(loaded.deleteFailure?.message, 'Delete failed');
      },
    );

    test('prevents duplicate concurrent delete requests', () async {
      final completer = Completer<bool>();
      when(
        () => repository.getContactById('remote_1'),
      ).thenAnswer((_) async => existing);
      when(
        () => repository.deleteContact('remote_1'),
      ).thenAnswer((_) => completer.future);

      final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
      addTearDown(cubit.close);
      await cubit.loadContact();

      final first = cubit.deleteContact();
      await cubit.deleteContact();

      verify(() => repository.deleteContact('remote_1')).called(1);

      completer.complete(true);
      await first;
      expect(cubit.state, isA<ContactDetailDeleted>());
    });

    test('emits not found when contact is already missing', () async {
      when(
        () => repository.getContactById('remote_1'),
      ).thenAnswer((_) async => existing);
      when(
        () => repository.deleteContact('remote_1'),
      ).thenAnswer((_) async => false);

      final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
      addTearDown(cubit.close);
      await cubit.loadContact();

      await cubit.deleteContact();

      expect(cubit.state, isA<ContactDetailNotFound>());
    });

    test('does not emit after cubit is closed', () async {
      final completer = Completer<bool>();
      when(
        () => repository.getContactById('remote_1'),
      ).thenAnswer((_) async => existing);
      when(
        () => repository.deleteContact('remote_1'),
      ).thenAnswer((_) => completer.future);

      final cubit = ContactDetailCubit(repository, contactId: 'remote_1');
      await cubit.loadContact();

      final deleteFuture = cubit.deleteContact();
      await cubit.close();

      completer.complete(true);
      await deleteFuture;
      expect(cubit.isClosed, isTrue);
    });
  });
}
