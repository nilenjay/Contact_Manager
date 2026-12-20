import 'package:flutter/foundation.dart';

import 'package:contact_manager/features/sync/domain/services/sync_retry_handler.dart';

@immutable
class ContactSyncRetryFeedback {
  const ContactSyncRetryFeedback({
    required this.contactId,
    required this.outcome,
    required this.revision,
  });

  final String contactId;
  final SyncRetryOutcome outcome;
  final int revision;
}
