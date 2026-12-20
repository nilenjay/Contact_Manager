import 'package:contact_manager/core/database/app_database.dart';
import 'package:contact_manager/core/errors/api_exception.dart';
import 'package:contact_manager/features/contacts/data/datasources/local/contacts_dao.dart';
import 'package:contact_manager/features/sync/data/datasources/local/sync_queue_dao.dart';
import 'package:contact_manager/features/sync/data/datasources/remote/sync_remote_data_source.dart';
import 'package:contact_manager/features/sync/data/mappers/sync_operation_mapper.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';
import 'package:contact_manager/features/sync/domain/services/retry_backoff_policy.dart';
import 'package:contact_manager/features/sync/domain/services/sync_worker.dart';

class _SyncExecutionException implements Exception {
  const _SyncExecutionException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SyncWorkerImpl implements SyncWorker {
  SyncWorkerImpl(
    this._syncQueueDao,
    this._contactsDao,
    this._remoteDataSource, {
    DateTime Function()? now,
    RetryBackoffPolicy? retryPolicy,
  }) : _database = _syncQueueDao.attachedDatabase,
       _now = now ?? DateTime.now,
       _retryPolicy = retryPolicy ?? const RetryBackoffPolicy();

  final AppDatabase _database;
  final SyncQueueDao _syncQueueDao;
  final ContactsDao _contactsDao;
  final SyncRemoteDataSource _remoteDataSource;
  final DateTime Function() _now;
  final RetryBackoffPolicy _retryPolicy;

  Future<void>? _activePass;
  bool _disposed = false;

  @override
  Future<void> processQueue() {
    if (_disposed) return Future<void>.value();

    final activePass = _activePass;
    if (activePass != null) return activePass;

    late final Future<void> pass;
    pass = _runPass().whenComplete(() {
      if (identical(_activePass, pass)) {
        _activePass = null;
      }
    });
    _activePass = pass;
    return pass;
  }

  Future<void> _runPass() async {
    final rows = await _syncQueueDao.getProcessableOperations(now: _now());
    for (final row in rows) {
      if (_disposed) return;

      final SyncOperation operation;
      try {
        operation = SyncOperationMapper.toDomain(row);
      } catch (error) {
        await _markFailed(row, error);
        return;
      }

      try {
        final createdRemoteId = await _execute(operation);
        await _acknowledge(row, operation, createdRemoteId: createdRemoteId);
      } catch (error) {
        await _markFailed(row, error);
        return;
      }
    }
  }

  Future<int?> _execute(SyncOperation operation) async {
    final payload = operation.payload;
    if (payload == null) {
      throw const _SyncExecutionException('Sync payload is missing.');
    }

    switch (operation.operationType) {
      case SyncOperationType.create:
        return _remoteDataSource.createContact(payload);
      case SyncOperationType.update:
        final remoteId = _requireRemoteId(payload);
        await _remoteDataSource.updateContact(remoteId, payload);
        return null;
      case SyncOperationType.delete:
        final remoteId = _requireRemoteId(payload);
        await _remoteDataSource.deleteContact(remoteId);
        return null;
    }
  }

  Future<void> _acknowledge(
    SyncQueueRow row,
    SyncOperation operation, {
    int? createdRemoteId,
  }) async {
    if (operation.operationType == SyncOperationType.create) {
      await _database.transaction(() async {
        if (createdRemoteId != null) {
          await _contactsDao.assignRemoteIdIfAbsent(
            operation.contactId,
            createdRemoteId,
          );
        }
        final acknowledged = await _deleteIfUnchanged(row);
        if (!acknowledged && createdRemoteId != null) {
          await _promoteChangedCreate(operation.id, createdRemoteId);
        }
      });
      return;
    }

    await _deleteIfUnchanged(row);
  }

  Future<bool> _deleteIfUnchanged(SyncQueueRow row) {
    return _syncQueueDao.deleteOperationIfUnchanged(
      id: row.id,
      operationType: row.operationType,
      payload: row.payload,
      updatedAt: row.updatedAt,
    );
  }

  Future<void> _promoteChangedCreate(String operationId, int remoteId) async {
    final currentRow = await _syncQueueDao.getOperationById(operationId);
    if (currentRow == null ||
        currentRow.operationType != SyncOperationType.create.name) {
      return;
    }

    final current = SyncOperationMapper.toDomain(currentRow);
    final payload = <String, dynamic>{...?current.payload, 'id': remoteId};
    final encodedPayload = SyncOperationMapper.encodePayload(payload);
    if (encodedPayload == null) return;

    await _syncQueueDao.convertCreateOperationToUpdate(
      operationId,
      payload: encodedPayload,
      updatedAt: _now(),
    );
  }

  Future<void> _markFailed(SyncQueueRow row, Object error) {
    final failedAt = _now();
    final attempts = row.attempts + 1;
    final nextRetryAt = failedAt.add(_retryPolicy.delayForAttempt(attempts));
    return _syncQueueDao.updateOperationRetryMetadata(
      row.id,
      status: SyncOperationStatus.failed,
      attempts: attempts,
      nextRetryAt: nextRetryAt,
      lastError: _describeError(error),
      updatedAt: failedAt,
    );
  }

  int _requireRemoteId(Map<String, dynamic> payload) {
    final value = payload['id'];
    if (value is int && value > 0) return value;
    throw const _SyncExecutionException(
      'Sync payload is missing a valid remote id.',
    );
  }

  String _describeError(Object error) {
    if (error is ApiException) return error.message;
    if (error is SyncOperationMappingException) return error.message;
    if (error is _SyncExecutionException) return error.message;
    return error.toString();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    final activePass = _activePass;
    if (activePass != null) {
      try {
        await activePass;
      } catch (_) {}
    }
  }
}
