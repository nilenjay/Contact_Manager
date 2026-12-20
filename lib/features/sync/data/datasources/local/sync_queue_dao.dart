import 'package:drift/drift.dart';

import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/features/sync/data/datasources/local/tables/sync_queue_table.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_queue.dart';

part 'sync_queue_dao.g.dart';

@DriftAccessor(tables: [SyncQueue])
class SyncQueueDao extends DatabaseAccessor<AppDatabase>
    with _$SyncQueueDaoMixin
    implements SyncRetryQueue {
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

  Future<List<SyncQueueRow>> getProcessableOperations({DateTime? now}) async {
    final effectiveNow = now ?? DateTime.now();
    final rows =
        await (select(syncQueue)..orderBy([
              (table) => OrderingTerm.asc(table.createdAt),
              (table) => OrderingTerm.asc(table.id),
            ]))
            .get();

    final processable = <SyncQueueRow>[];
    final blockedContactIds = <String>{};
    for (final row in rows) {
      if (blockedContactIds.contains(row.contactId)) continue;

      if (row.status == SyncOperationStatus.pending.name) {
        processable.add(row);
        continue;
      }

      if (row.status == SyncOperationStatus.failed.name) {
        final nextRetryAt = row.nextRetryAt;
        if (nextRetryAt == null || !nextRetryAt.isAfter(effectiveNow)) {
          processable.add(row);
        } else {
          blockedContactIds.add(row.contactId);
        }
        continue;
      }

      blockedContactIds.add(row.contactId);
    }

    return processable;
  }

  Future<Set<String>> getContactIdsWithOutstandingOperations() async {
    final rows =
        await (selectOnly(syncQueue, distinct: true)
              ..addColumns([syncQueue.contactId])
              ..where(
                syncQueue.status.equals(SyncOperationStatus.pending.name) |
                    syncQueue.status.equals(SyncOperationStatus.failed.name),
              ))
            .get();
    return rows
        .map((row) => row.read(syncQueue.contactId))
        .whereType<String>()
        .toSet();
  }

  Stream<List<SyncQueueRow>> watchAllOperations() {
    return (select(syncQueue)..orderBy([
          (table) => OrderingTerm.asc(table.createdAt),
          (table) => OrderingTerm.asc(table.id),
        ]))
        .watch();
  }

  Stream<List<SyncQueueRow>> watchOperationsForContact(String contactId) {
    return (select(syncQueue)
          ..where((table) => table.contactId.equals(contactId))
          ..orderBy([
            (table) => OrderingTerm.asc(table.createdAt),
            (table) => OrderingTerm.asc(table.id),
          ]))
        .watch();
  }

  @override
  Future<DateTime?> getNextRetryAt(DateTime now) async {
    final failedRows =
        await (select(syncQueue)..where(
              (table) => table.status.equals(SyncOperationStatus.failed.name),
            ))
            .get();
    if (failedRows.isEmpty) return null;

    DateTime? earliest;
    for (final row in failedRows) {
      final nextRetryAt = row.nextRetryAt;
      if (nextRetryAt == null) return now;
      if (earliest == null || nextRetryAt.isBefore(earliest)) {
        earliest = nextRetryAt;
      }
    }
    return earliest;
  }

  @override
  Future<bool> makeFailedOperationsDueForContact(
    String contactId, {
    required DateTime updatedAt,
  }) async {
    final rowsAffected =
        await (update(syncQueue)..where(
              (table) =>
                  table.contactId.equals(contactId) &
                  table.status.equals(SyncOperationStatus.failed.name),
            ))
            .write(
              SyncQueueCompanion(
                nextRetryAt: const Value<DateTime?>(null),
                updatedAt: Value(updatedAt),
              ),
            );
    return rowsAffected > 0;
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

  Future<bool> deleteOperationIfUnchanged({
    required String id,
    required String operationType,
    required String? payload,
    required DateTime updatedAt,
  }) async {
    final rowsAffected =
        await (delete(syncQueue)..where(
              (table) =>
                  table.id.equals(id) &
                  table.operationType.equals(operationType) &
                  table.payload.equalsNullable(payload) &
                  table.updatedAt.equals(updatedAt),
            ))
            .go();
    return rowsAffected > 0;
  }

  Future<bool> convertCreateOperationToUpdate(
    String id, {
    required String payload,
    required DateTime updatedAt,
  }) async {
    final rowsAffected =
        await (update(syncQueue)..where(
              (table) =>
                  table.id.equals(id) &
                  table.operationType.equals(SyncOperationType.create.name),
            ))
            .write(
              SyncQueueCompanion(
                operationType: Value(SyncOperationType.update.name),
                payload: Value(payload),
                status: Value(SyncOperationStatus.pending.name),
                updatedAt: Value(updatedAt),
              ),
            );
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
