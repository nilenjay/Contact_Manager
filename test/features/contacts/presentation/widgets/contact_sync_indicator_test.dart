import 'package:flutter_test/flutter_test.dart';

import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/contacts/presentation/widgets/contact_sync_indicator.dart';
import 'package:contact_manager/features/sync/domain/entities/sync_operation.dart';

void main() {
  group('contactSyncStatusMessage', () {
    test('returns friendly synced and pending messages', () {
      expect(
        contactSyncStatusMessage(const ContactSyncStatus.synced()),
        'This contact is up to date.',
      );
      expect(
        contactSyncStatusMessage(
          const ContactSyncStatus(
            state: ContactSyncState.pending,
            operationType: SyncOperationType.update,
          ),
        ),
        'Changes are saved on this device and waiting to sync.',
      );
    });

    test('never exposes raw failed error details', () {
      const rawError =
          'DatabaseException: SQLITE_BUSY - database is locked at #0 stack';
      const status = ContactSyncStatus(
        state: ContactSyncState.failed,
        operationType: SyncOperationType.update,
        lastError: rawError,
      );

      final message = contactSyncStatusMessage(status);

      expect(message, 'Sync failed — tap to retry');
      expect(message, isNot(contains('DatabaseException')));
      expect(message, isNot(contains('SQLITE_BUSY')));
      expect(status.lastError, rawError);
    });
  });
}
