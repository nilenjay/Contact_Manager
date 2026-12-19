import 'package:go_router/go_router.dart';

import 'package:contact_manager/core/router/app_routes.dart';
import 'package:contact_manager/features/contacts/presentation/pages/contacts_page.dart';

GoRouter createRouter() {
  return GoRouter(
    initialLocation: AppRoutes.contacts,
    routes: [
      GoRoute(
        path: AppRoutes.contacts,
        name: AppRoutes.contactsName,
        builder: (context, state) => const ContactsPage(),
      ),
    ],
  );
}
