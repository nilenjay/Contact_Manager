import 'package:drift/drift.dart' show Value;
import 'package:uuid/uuid.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_dao.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/sync/data/mappers/sync_operation_mapper.dart';
import 'package:contact_manager/features/sync/data/mappers/sync_payload_mapper.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';

class ContactPendingDeleteException implements Exception {
  const ContactPendingDeleteException(this.contactId);

  final String contactId;

  @override
  String toString() =>
      'ContactPendingDeleteException: contact "$contactId" has a pending delete.';
}

class ContactsLocalDataSource {
  ContactsLocalDataSource(ContactsDao contactsDao, {Uuid? uuid})
    : _database = contactsDao.attachedDatabase,
      _uuid = uuid ?? const Uuid();

  ContactsLocalDataSource.fromDatabase(AppDatabase database, {Uuid? uuid})
    : this(database.contactsDao, uuid: uuid);

  final AppDatabase _database;
  final Uuid _uuid;

  Future<void> saveContacts(List<Contact> contacts) {
    if (contacts.isEmpty) return Future<void>.value();

    return _database.transaction(() async {
      final protectedContactIds = await _database.syncQueueDao
          .getContactIdsWithOutstandingOperations();
      await _database.contactsDao.upsertContacts(
        contacts.map(_toCompanion).toList(),
        protectedContactIds: protectedContactIds,
      );
    });
  }

  Future<Contact> createContact(Contact contact) {
    return _database.transaction(() async {
      await _database.contactsDao.insertContact(_toCompanion(contact));
      final row = await _database.contactsDao.getContactById(contact.id);
      final saved = row == null ? contact : _toEntity(row);
      final now = DateTime.now();
      final operation = _buildOperation(
        contact: saved,
        operationType: SyncOperationType.create,
        timestamp: now,
      );
      await _database.syncQueueDao.insertOperation(
        SyncOperationMapper.toCompanion(operation),
      );
      return saved;
    });
  }

  Future<Contact?> updateContact(Contact contact) {
    return _database.transaction(() async {
      final operations = await _operationsForContact(contact.id);
      if (operations.any(
        (operation) => operation.operationType == SyncOperationType.delete,
      )) {
        throw ContactPendingDeleteException(contact.id);
      }

      final updated = await _database.contactsDao.updateContactById(
        contact.id,
        _toUpdateCompanion(contact),
      );
      if (!updated) return null;

      final row = await _database.contactsDao.getContactById(contact.id);
      if (row == null) return null;
      final saved = _toEntity(row);
      await _coalesceUpdateOperation(
        contact: saved,
        operations: operations,
        timestamp: DateTime.now(),
      );
      return saved;
    });
  }

  Future<List<Contact>> getContacts({int limit = 20, int offset = 0}) async {
    final rows = await _database.contactsDao.getContacts(
      limit: limit,
      offset: offset,
    );
    return rows.map(_toEntity).toList(growable: false);
  }

  Future<List<Contact>> searchContacts(
    String? query, {
    int limit = 20,
    int offset = 0,
  }) async {
    final rows = await _database.contactsDao.searchContacts(
      query,
      limit: limit,
      offset: offset,
    );
    return rows.map(_toEntity).toList(growable: false);
  }

  Stream<List<Contact>> watchContacts({int? limit, int offset = 0}) {
    return _database.contactsDao
        .watchContacts(limit: limit, offset: offset)
        .map((rows) => rows.map(_toEntity).toList(growable: false));
  }

  Stream<Map<String, ContactSyncStatus>> watchSyncStatuses() {
    return _database.syncQueueDao.watchAllOperations().map(_groupSyncStatuses);
  }

  Stream<ContactSyncStatus> watchContactSyncStatus(String contactId) {
    return _database.syncQueueDao
        .watchOperationsForContact(contactId)
        .map(_syncStatusForRows);
  }

  Future<Contact?> getContactById(String id) async {
    final row = await _database.contactsDao.getContactById(id);
    return row == null ? null : _toEntity(row);
  }

  Future<int> countContacts() {
    return _database.contactsDao.countContacts();
  }

  Future<bool> deleteContact(String id) {
    return _database.transaction(() async {
      final row = await _database.contactsDao.getContactById(id);
      if (row == null) return false;

      final contact = _toEntity(row);
      final operations = await _operationsForContact(id);
      final deleteOperations = operations
          .where(
            (operation) => operation.operationType == SyncOperationType.delete,
          )
          .toList(growable: false);
      final createOperations = operations
          .where(
            (operation) => operation.operationType == SyncOperationType.create,
          )
          .toList(growable: false);

      if (deleteOperations.isNotEmpty) {
        for (final extra in deleteOperations.skip(1)) {
          await _database.syncQueueDao.deleteOperationById(extra.id);
        }
        await _database.syncQueueDao.deleteOperationsForContactWithType(
          id,
          SyncOperationType.update,
        );
        await _database.syncQueueDao.deleteOperationsForContactWithType(
          id,
          SyncOperationType.create,
        );
        return _deleteContactRow(id);
      }

      if (createOperations.isNotEmpty || contact.remoteId == null) {
        await _database.syncQueueDao.deleteOperationsForContactWithType(
          id,
          SyncOperationType.create,
        );
        await _database.syncQueueDao.deleteOperationsForContactWithType(
          id,
          SyncOperationType.update,
        );
        return _deleteContactRow(id);
      }

      await _database.syncQueueDao.deleteOperationsForContactWithType(
        id,
        SyncOperationType.update,
      );
      final operation = _buildOperation(
        contact: contact,
        operationType: SyncOperationType.delete,
        timestamp: DateTime.now(),
      );
      await _database.syncQueueDao.insertOperation(
        SyncOperationMapper.toCompanion(operation),
      );
      return _deleteContactRow(id);
    });
  }

  Future<bool> _deleteContactRow(String id) async {
    final deleted = await _database.contactsDao.deleteContactById(id);
    if (!deleted) {
      throw Exception('Contact could not be deleted locally.');
    }
    return true;
  }

  Future<List<SyncOperation>> _operationsForContact(String contactId) async {
    final rows = await _database.syncQueueDao.getOperationsForContact(
      contactId,
    );
    return rows.map(SyncOperationMapper.toDomain).toList(growable: false);
  }

  Future<void> _coalesceUpdateOperation({
    required Contact contact,
    required List<SyncOperation> operations,
    required DateTime timestamp,
  }) async {
    final createOperations = operations
        .where(
          (operation) => operation.operationType == SyncOperationType.create,
        )
        .toList(growable: false);
    final updateOperations = operations
        .where(
          (operation) => operation.operationType == SyncOperationType.update,
        )
        .toList(growable: false);
    final payload = SyncOperationMapper.encodePayload(
      SyncPayloadMapper.fromContact(contact),
    )!;

    if (createOperations.isNotEmpty) {
      final primary = createOperations.first;
      await _database.syncQueueDao.replaceOperationPayload(
        primary.id,
        payload: payload,
        updatedAt: timestamp,
      );
      for (final extra in createOperations.skip(1)) {
        await _database.syncQueueDao.deleteOperationById(extra.id);
      }
      await _database.syncQueueDao.deleteOperationsForContactWithType(
        contact.id,
        SyncOperationType.update,
      );
      return;
    }

    if (updateOperations.isNotEmpty) {
      final primary = updateOperations.first;
      await _database.syncQueueDao.replaceOperationPayload(
        primary.id,
        payload: payload,
        updatedAt: timestamp,
      );
      for (final extra in updateOperations.skip(1)) {
        await _database.syncQueueDao.deleteOperationById(extra.id);
      }
      return;
    }

    final operation = _buildOperation(
      contact: contact,
      operationType: SyncOperationType.update,
      timestamp: timestamp,
    );
    await _database.syncQueueDao.insertOperation(
      SyncOperationMapper.toCompanion(operation),
    );
  }

  SyncOperation _buildOperation({
    required Contact contact,
    required SyncOperationType operationType,
    required DateTime timestamp,
  }) {
    return SyncOperation(
      id: _uuid.v4(),
      contactId: contact.id,
      operationType: operationType,
      payload: SyncPayloadMapper.fromContact(contact),
      status: SyncOperationStatus.pending,
      attempts: 0,
      createdAt: timestamp,
      updatedAt: timestamp,
    );
  }

  Map<String, ContactSyncStatus> _groupSyncStatuses(List<SyncQueueRow> rows) {
    final grouped = <String, List<SyncQueueRow>>{};
    for (final row in rows) {
      grouped.putIfAbsent(row.contactId, () => []).add(row);
    }

    return Map<String, ContactSyncStatus>.unmodifiable({
      for (final entry in grouped.entries)
        entry.key: _syncStatusForRows(entry.value),
    });
  }

  ContactSyncStatus _syncStatusForRows(List<SyncQueueRow> rows) {
    if (rows.isEmpty) return const ContactSyncStatus.synced();

    SyncQueueRow? failed;
    SyncQueueRow? pending;
    for (final row in rows) {
      if (row.status == SyncOperationStatus.failed.name) {
        failed ??= row;
      } else if (row.status == SyncOperationStatus.pending.name) {
        pending ??= row;
      }
    }

    final primary = failed ?? pending;
    if (primary == null) return const ContactSyncStatus.synced();

    return ContactSyncStatus(
      state: failed != null
          ? ContactSyncState.failed
          : ContactSyncState.pending,
      operationType: _parseOperationType(primary.operationType),
      attempts: primary.attempts,
      lastError: primary.lastError,
      nextRetryAt: primary.nextRetryAt,
    );
  }

  SyncOperationType? _parseOperationType(String raw) {
    for (final type in SyncOperationType.values) {
      if (type.name == raw) return type;
    }
    return null;
  }

  Contact _toEntity(ContactRow row) {
    return Contact(
      id: row.id,
      remoteId: row.remoteId,
      firstName: row.firstName,
      lastName: row.lastName,
      email: row.email,
      phone: row.phone,
      imageUrl: row.imageUrl,
      isLocallyCreated: row.isLocallyCreated,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
    );
  }

  ContactsCompanion _toCompanion(Contact contact) {
    return ContactsCompanion(
      id: Value(contact.id),
      remoteId: Value(contact.remoteId),
      firstName: Value(contact.firstName),
      lastName: Value(contact.lastName),
      email: Value(contact.email),
      phone: Value(contact.phone),
      imageUrl: Value(contact.imageUrl),
      isLocallyCreated: Value(contact.isLocallyCreated),
      createdAt: contact.createdAt == null
          ? const Value.absent()
          : Value(contact.createdAt!),
      updatedAt: contact.updatedAt == null
          ? const Value.absent()
          : Value(contact.updatedAt!),
    );
  }

  ContactsCompanion _toUpdateCompanion(Contact contact) {
    return ContactsCompanion(
      firstName: Value(contact.firstName),
      lastName: Value(contact.lastName),
      email: Value(contact.email),
      phone: Value(contact.phone),
      imageUrl: Value(contact.imageUrl),
      updatedAt: contact.updatedAt == null
          ? const Value.absent()
          : Value(contact.updatedAt!),
    );
  }
}
