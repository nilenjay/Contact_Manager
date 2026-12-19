import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:contact_manager/features/contacts/presentation/bloc/contacts_event.dart';
import 'package:contact_manager/features/contacts/presentation/bloc/contacts_state.dart';

class ContactsBloc extends Bloc<ContactsEvent, ContactsState> {
  ContactsBloc() : super(const ContactsInitial());
}
