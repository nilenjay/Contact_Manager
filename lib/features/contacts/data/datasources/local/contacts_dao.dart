import 'package:drift/drift.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/tables/contacts_table.dart';

part 'contacts_dao.g.dart';

@DriftAccessor(tables: [Contacts])
class ContactsDao extends DatabaseAccessor<AppDatabase>
    with _$ContactsDaoMixin {
  ContactsDao(super.db);

  Future<String> upsertContact(ContactsCompanion contact) {
    return _upsertContact(contact);
  }

  Future<void> insertContact(ContactsCompanion contact) {
    return into(contacts).insert(contact);
  }

  Future<bool> updateContactById(String id, ContactsCompanion contact) async {
    final existing = await getContactById(id);
    if (existing == null) return false;

    final updatedAt = contact.updatedAt.present
        ? contact.updatedAt
        : Value(DateTime.now());

    final rowsAffected =
        await (update(contacts)..where((table) => table.id.equals(id))).write(
          contact.copyWith(
            id: Value(existing.id),
            remoteId: Value(existing.remoteId),
            isLocallyCreated: Value(existing.isLocallyCreated),
            createdAt: Value(existing.createdAt),
            updatedAt: updatedAt,
          ),
        );

    return rowsAffected > 0;
  }

  Future<bool> assignRemoteIdIfAbsent(String id, int remoteId) async {
    final rowsAffected =
        await (update(contacts)
              ..where((table) => table.id.equals(id) & table.remoteId.isNull()))
            .write(ContactsCompanion(remoteId: Value(remoteId)));
    return rowsAffected > 0;
  }

  Future<void> upsertContacts(
    List<ContactsCompanion> contactsToSave, {
    Set<String> protectedContactIds = const {},
  }) async {
    if (contactsToSave.isEmpty) return;

    for (final contact in contactsToSave) {
      await _upsertContact(contact, protectedContactIds: protectedContactIds);
    }
  }

  Future<List<ContactRow>> getContacts({int limit = 20, int offset = 0}) {
    return _orderedContacts(limit: limit, offset: offset).get();
  }

  Future<List<ContactRow>> searchContacts(
    String? query, {
    int limit = 20,
    int offset = 0,
  }) async {
    final trimmedQuery = query?.trim() ?? '';
    if (trimmedQuery.isEmpty) {
      return const [];
    }

    final pattern = '%${_escapeLikePattern(trimmedQuery.toLowerCase())}%';
    final statement = _orderedContacts(limit: limit, offset: offset)
      ..where((table) {
        final fullName = CustomExpression<String>(
          "(${table.firstName.name} || ' ' || ${table.lastName.name})",
        );

        return table.firstName.lower().like(pattern, escapeChar: r'\') |
            table.lastName.lower().like(pattern, escapeChar: r'\') |
            fullName.lower().like(pattern, escapeChar: r'\') |
            table.email.lower().like(pattern, escapeChar: r'\');
      });

    return statement.get();
  }

  Future<ContactRow?> getContactById(String id) {
    return (select(
      contacts,
    )..where((table) => table.id.equals(id))).getSingleOrNull();
  }

  Stream<List<ContactRow>> watchContacts({int? limit, int offset = 0}) {
    final query = _orderedContacts(limit: limit, offset: offset);
    return query.watch();
  }

  Future<int> countContacts() async {
    final countExpression = contacts.id.count();
    final query = selectOnly(contacts)..addColumns([countExpression]);
    final row = await query.getSingle();
    return row.read(countExpression) ?? 0;
  }

  Future<int> clearContacts() => delete(contacts).go();

  Future<bool> deleteContactById(String id) async {
    final deletedCount = await (delete(
      contacts,
    )..where((table) => table.id.equals(id))).go();
    return deletedCount > 0;
  }

  SimpleSelectStatement<$ContactsTable, ContactRow> _orderedContacts({
    int? limit,
    int offset = 0,
  }) {
    final query = select(contacts)
      ..orderBy([
        (table) => OrderingTerm.asc(table.lastName),
        (table) => OrderingTerm.asc(table.firstName),
        (table) => OrderingTerm.asc(table.id),
      ]);

    if (limit != null) {
      query.limit(limit, offset: offset);
    }

    return query;
  }

  Future<String> _upsertContact(
    ContactsCompanion contact, {
    Set<String> protectedContactIds = const {},
  }) async {
    final remoteId = contact.remoteId.present ? contact.remoteId.value : null;

    if (remoteId != null) {
      final existing = await (select(
        contacts,
      )..where((table) => table.remoteId.equals(remoteId))).getSingleOrNull();

      if (existing != null) {
        if (protectedContactIds.contains(existing.id)) return existing.id;

        final updatedAt = contact.updatedAt.present
            ? contact.updatedAt
            : Value(DateTime.now());

        await (update(
          contacts,
        )..where((table) => table.id.equals(existing.id))).write(
          contact.copyWith(
            id: Value(existing.id),
            createdAt: Value(existing.createdAt),
            updatedAt: updatedAt,
          ),
        );
        return existing.id;
      }
    }

    if (contact.id.present && protectedContactIds.contains(contact.id.value)) {
      return contact.id.value;
    }

    await into(contacts).insertOnConflictUpdate(contact);
    return contact.id.value;
  }

  String _escapeLikePattern(String value) {
    return value
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
  }
}
