import 'package:flutter/material.dart';

import 'package:contact_manager/core/theme/app_colors.dart';
import 'package:contact_manager/core/theme/app_spacing.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_handler.dart';

String contactSyncLabel(ContactSyncStatus status) {
  return switch (status.state) {
    ContactSyncState.synced => 'Synced',
    ContactSyncState.pending => 'Pending sync',
    ContactSyncState.failed => 'Sync failed',
  };
}

String contactSyncStatusMessage(ContactSyncStatus status) {
  return switch (status.state) {
    ContactSyncState.synced => 'This contact is up to date.',
    ContactSyncState.pending =>
      'Changes are saved on this device and waiting to sync.',
    ContactSyncState.failed => 'Sync failed — tap to retry',
  };
}

IconData contactSyncIcon(ContactSyncStatus status) {
  return switch (status.state) {
    ContactSyncState.synced => Icons.cloud_done_rounded,
    ContactSyncState.pending => Icons.cloud_upload_outlined,
    ContactSyncState.failed => Icons.cloud_off_rounded,
  };
}

Color contactSyncColor(ContactSyncStatus status) {
  return switch (status.state) {
    ContactSyncState.synced => AppColors.success,
    ContactSyncState.pending => AppColors.primary,
    ContactSyncState.failed => AppColors.error,
  };
}

String syncRetryOutcomeMessage(SyncRetryOutcome outcome) {
  return switch (outcome) {
    SyncRetryOutcome.retried => 'Sync retry attempted.',
    SyncRetryOutcome.offline => "You're offline. Connect to retry syncing.",
    SyncRetryOutcome.nothingToRetry => 'Nothing is waiting to sync.',
    SyncRetryOutcome.unavailable => 'Sync retry is unavailable right now.',
  };
}

class ContactSyncBadge extends StatelessWidget {
  const ContactSyncBadge({
    super.key,
    required this.status,
    this.isRetrying = false,
    this.onRetry,
  });

  final ContactSyncStatus status;
  final bool isRetrying;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final color = contactSyncColor(status);
    final label = isRetrying ? 'Retrying sync...' : contactSyncLabel(status);

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isRetrying)
              SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2, color: color),
              )
            else
              Icon(contactSyncIcon(status), size: 14, color: color),
            const SizedBox(width: AppSpacing.xs),
            Text(
              label,
              style: textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        if (status.isFailed && onRetry != null && !isRetrying)
          IconButton(
            onPressed: onRetry,
            tooltip: 'Retry sync',
            icon: const Icon(Icons.refresh_rounded, size: 16),
            color: color,
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          ),
      ],
    );
  }
}
