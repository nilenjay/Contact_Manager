import 'package:drift/drift.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/features/sync/data/datasources/local/tables/sync_queue_table.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';

part 'sync_queue_dao.g.dart';

@DriftAccessor(tables: [SyncQueue])
class SyncQueueDao extends DatabaseAccessor<AppDatabase>
    with _$SyncQueueDaoMixin {
  SyncQueueDao(super.db);

  Future<void> insertOperation(SyncQueueCompanion operation) {
    return into(syncQueue).insert(operation);
  }

  Future<List<SyncQueueRow>> getPendingOperations() {
    return (select(syncQueue)
          ..where(
            (table) => table.status.equals(SyncOperationStatus.pending.name),
          )
          ..orderBy([
            (table) => OrderingTerm.asc(table.createdAt),
            (table) => OrderingTerm.asc(table.id),
          ]))
        .get();
  }

  Future<List<SyncQueueRow>> getOperationsForContact(String contactId) {
    return (select(syncQueue)
          ..where((table) => table.contactId.equals(contactId))
          ..orderBy([
            (table) => OrderingTerm.asc(table.createdAt),
            (table) => OrderingTerm.asc(table.id),
          ]))
        .get();
  }

  Future<List<SyncQueueRow>> getOperationsForContactWithType(
    String contactId,
    SyncOperationType operationType,
  ) {
    return (select(syncQueue)
          ..where(
            (table) =>
                table.contactId.equals(contactId) &
                table.operationType.equals(operationType.name),
          )
          ..orderBy([
            (table) => OrderingTerm.asc(table.createdAt),
            (table) => OrderingTerm.asc(table.id),
          ]))
        .get();
  }

  Future<SyncQueueRow?> getOperationById(String id) {
    return (select(
      syncQueue,
    )..where((table) => table.id.equals(id))).getSingleOrNull();
  }

  Future<bool> updateOperationRetryMetadata(
    String id, {
    required SyncOperationStatus status,
    required int attempts,
    DateTime? nextRetryAt,
    String? lastError,
    DateTime? updatedAt,
  }) async {
    final rowsAffected =
        await (update(syncQueue)..where((table) => table.id.equals(id))).write(
          SyncQueueCompanion(
            status: Value(status.name),
            attempts: Value(attempts),
            nextRetryAt: Value(nextRetryAt),
            lastError: Value(lastError),
            updatedAt: Value(updatedAt ?? DateTime.now()),
          ),
        );
    return rowsAffected > 0;
  }

  Future<bool> replaceOperationPayload(
    String id, {
    required String payload,
    required DateTime updatedAt,
  }) async {
    final rowsAffected =
        await (update(syncQueue)..where((table) => table.id.equals(id))).write(
          SyncQueueCompanion(
            payload: Value(payload),
            status: Value(SyncOperationStatus.pending.name),
            attempts: const Value(0),
            nextRetryAt: const Value<DateTime?>(null),
            lastError: const Value<String?>(null),
            updatedAt: Value(updatedAt),
          ),
        );
    return rowsAffected > 0;
  }

  Future<bool> deleteOperationById(String id) async {
    final rowsAffected = await (delete(
      syncQueue,
    )..where((table) => table.id.equals(id))).go();
    return rowsAffected > 0;
  }

  Future<int> deleteOperationsForContactWithType(
    String contactId,
    SyncOperationType operationType,
  ) {
    return (delete(syncQueue)..where(
          (table) =>
              table.contactId.equals(contactId) &
              table.operationType.equals(operationType.name),
        ))
        .go();
  }

  Future<int> countPendingOperations() async {
    final countExpression = syncQueue.id.count();
    final query = selectOnly(syncQueue)
      ..addColumns([countExpression])
      ..where(syncQueue.status.equals(SyncOperationStatus.pending.name));
    final row = await query.getSingle();
    return row.read(countExpression) ?? 0;
  }
}
