import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/features/contacts/presentation/bloc/contacts_bloc.dart';
import 'package:contact_manager/features/contacts/presentation/bloc/contacts_state.dart';

void main() {
  test('starts in the initial state', () async {
    final bloc = ContactsBloc();
    addTearDown(bloc.close);

    expect(bloc.state, isA<ContactsInitial>());
  });
}
