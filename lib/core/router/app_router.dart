import 'package:go_router/go_router.dart';

import 'package:contact_manager/core/router/app_routes.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/contacts/presentation/pages/contact_detail_page.dart';
import 'package:contact_manager/features/contacts/presentation/pages/contact_form_page.dart';
import 'package:contact_manager/features/contacts/presentation/pages/contacts_page.dart';

GoRouter createRouter({
  required ContactsRepository Function() contactsRepository,
}) {
  return GoRouter(
    initialLocation: AppRoutes.contacts,
    routes: [
      GoRoute(
        path: AppRoutes.contacts,
        name: AppRoutes.contactsName,
        builder: (context, state) =>
            ContactsPage(repository: contactsRepository()),
        routes: [
          GoRoute(
            path: AppRoutes.contactCreatePath,
            name: AppRoutes.contactCreateName,
            builder: (context, state) =>
                ContactFormPage(repository: contactsRepository()),
          ),
          GoRoute(
            path: AppRoutes.contactDetailPath,
            name: AppRoutes.contactDetailName,
            builder: (context, state) {
              final contactId = state.pathParameters['contactId'] ?? '';
              return ContactDetailPage(
                contactId: contactId,
                repository: contactsRepository(),
              );
            },
            routes: [
              GoRoute(
                path: AppRoutes.contactEditPath,
                name: AppRoutes.contactEditName,
                builder: (context, state) {
                  final contactId = state.pathParameters['contactId'] ?? '';
                  return ContactFormPage(
                    contactId: contactId,
                    repository: contactsRepository(),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
