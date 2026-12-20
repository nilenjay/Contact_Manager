import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/core/router/app_routes.dart';
import 'package:contact_manager/core/theme/app_colors.dart';
import 'package:contact_manager/core/theme/app_spacing.dart';
import 'package:contact_manager/core/widgets/app_empty_state.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/contacts/presentation/cubit/contact_detail_cubit.dart';
import 'package:contact_manager/features/contacts/presentation/cubit/contact_detail_state.dart';
import 'package:contact_manager/features/contacts/presentation/widgets/contact_avatar.dart';
import 'package:contact_manager/features/contacts/presentation/widgets/contact_sync_indicator.dart';

class ContactDetailPage extends StatelessWidget {
  const ContactDetailPage({
    super.key,
    required this.contactId,
    required this.repository,
  });

  final String contactId;
  final ContactsRepository repository;

  static const double _maxContentWidth = 860;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) =>
          ContactDetailCubit(repository, contactId: contactId)..loadContact(),
      child: const _ContactDetailView(),
    );
  }
}

class _ContactDetailView extends StatefulWidget {
  const _ContactDetailView();

  @override
  State<_ContactDetailView> createState() => _ContactDetailViewState();
}

class _ContactDetailViewState extends State<_ContactDetailView> {
  bool _isDeleteDialogOpen = false;
  int _lastSyncFeedbackRevision = 0;

  Future<void> _openEdit(BuildContext context, Contact contact) async {
    final saved = await context.push<bool>(
      AppRoutes.contactEditLocation(contact.id),
    );
    if (saved == true && context.mounted) {
      await context.read<ContactDetailCubit>().loadContact();
    }
  }

  void _navigateBackToContacts(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.contacts);
    }
  }

  Future<void> _showDeleteConfirmationDialog(BuildContext context) async {
    final cubit = context.read<ContactDetailCubit>();
    _isDeleteDialogOpen = true;
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => BlocProvider.value(
          value: cubit,
          child: const _DeleteConfirmationDialog(),
        ),
      );
    } finally {
      _isDeleteDialogOpen = false;
    }

    if (!context.mounted) return;
    if (cubit.state is ContactDetailDeleted) {
      _navigateBackToContacts(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<ContactDetailCubit, ContactDetailState>(
      listener: (context, state) {
        if (state is ContactDetailDeleted) {
          if (!_isDeleteDialogOpen) {
            _navigateBackToContacts(context);
          }
          return;
        }
        if (state is ContactDetailLoaded) {
          final feedback = state.syncRetryFeedback;
          if (feedback != null &&
              feedback.revision != _lastSyncFeedbackRevision) {
            _lastSyncFeedbackRevision = feedback.revision;
            final messenger = ScaffoldMessenger.of(context);
            messenger
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(syncRetryOutcomeMessage(feedback.outcome)),
                ),
              );
          }
        }
      },
      builder: (context, state) {
        final loadedState = state is ContactDetailLoaded ? state : null;
        final loadedContact = loadedState?.contact;
        final isDeleting = loadedState?.isDeleting ?? false;

        return Scaffold(
          appBar: AppBar(
            title: const Text('Contact details'),
            actions: [
              if (loadedContact != null) ...[
                IconButton(
                  onPressed: isDeleting
                      ? null
                      : () => _openEdit(context, loadedContact),
                  tooltip: 'Edit contact',
                  icon: const Icon(Icons.edit_outlined),
                ),
                IconButton(
                  onPressed: isDeleting
                      ? null
                      : () => _showDeleteConfirmationDialog(context),
                  tooltip: 'Delete contact',
                  color: AppColors.error,
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ],
            ],
          ),
          body: SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 600;
                final horizontalPadding = isWide
                    ? AppSpacing.xxl
                    : AppSpacing.lg;
                final cardPadding = EdgeInsets.symmetric(
                  horizontal: horizontalPadding,
                  vertical: isWide ? AppSpacing.huge * 1.5 : AppSpacing.huge,
                );

                return SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    AppSpacing.xxl,
                    horizontalPadding,
                    AppSpacing.xxxl,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: ContactDetailPage._maxContentWidth,
                      ),
                      child: switch (state) {
                        ContactDetailInitial() ||
                        ContactDetailLoading() ||
                        ContactDetailDeleted() => _DetailLoadingCard(
                          padding: cardPadding,
                        ),
                        ContactDetailNotFound() => _DetailNotFoundCard(
                          padding: cardPadding,
                        ),
                        ContactDetailError(:final failure) => _DetailErrorCard(
                          failure: failure,
                          padding: cardPadding,
                        ),
                        ContactDetailLoaded(
                          :final contact,
                          :final deleteFailure,
                          :final syncStatus,
                          :final isRetryingSync,
                        ) =>
                          _DetailLoadedContent(
                            contact: contact,
                            isWide: isWide,
                            deleteFailure: deleteFailure,
                            syncStatus: syncStatus,
                            isRetryingSync: isRetryingSync,
                          ),
                      },
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _DetailLoadedContent extends StatelessWidget {
  const _DetailLoadedContent({
    required this.contact,
    required this.isWide,
    required this.syncStatus,
    required this.isRetryingSync,
    this.deleteFailure,
  });

  final Contact contact;
  final bool isWide;
  final Failure? deleteFailure;
  final ContactSyncStatus syncStatus;
  final bool isRetryingSync;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final name = contact.fullName.isEmpty
        ? 'Unnamed contact'
        : contact.fullName;
    final email = contact.email?.trim();
    final phone = contact.phone?.trim();
    final hasEmail = email != null && email.isNotEmpty;
    final hasPhone = phone != null && phone.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (deleteFailure != null) ...[
          _DeleteErrorBanner(
            message: deleteFailure!.message,
            onRetry: () => context.read<ContactDetailCubit>().deleteContact(),
          ),
          const SizedBox(height: AppSpacing.lg),
        ],
        Card(
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: isWide ? AppSpacing.xxxl : AppSpacing.xl,
              vertical: isWide ? AppSpacing.xxxl : AppSpacing.xxl,
            ),
            child: Column(
              children: [
                ContactAvatar(
                  contact: contact,
                  diameter: 80,
                  textStyle: textTheme.headlineSmall,
                ),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  name,
                  style: textTheme.headlineMedium,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        _ContactSyncStatusCard(status: syncStatus, isRetrying: isRetryingSync),
        const SizedBox(height: AppSpacing.lg),
        Card(
          child: Column(
            children: [
              _DetailInfoTile(
                icon: Icons.email_outlined,
                label: 'Email',
                value: hasEmail ? email : 'Email not available',
                isPlaceholder: !hasEmail,
              ),
              const Divider(),
              _DetailInfoTile(
                icon: Icons.phone_outlined,
                label: 'Phone',
                value: hasPhone ? phone : 'Phone not available',
                isPlaceholder: !hasPhone,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ContactSyncStatusCard extends StatelessWidget {
  const _ContactSyncStatusCard({
    required this.status,
    required this.isRetrying,
  });

  final ContactSyncStatus status;
  final bool isRetrying;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final color = contactSyncColor(status);
    final nextRetryAt = status.nextRetryAt;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: color.withAlpha(26),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(contactSyncIcon(status), size: 20, color: color),
                ),
                const SizedBox(width: AppSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        contactSyncLabel(status),
                        style: textTheme.titleMedium?.copyWith(color: color),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        contactSyncStatusMessage(status),
                        style: textTheme.bodyMedium?.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                      if (status.isFailed && nextRetryAt != null) ...[
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'Next retry at ${_formatRetryTime(nextRetryAt)}.',
                          style: textTheme.bodySmall?.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (status.isFailed) ...[
              const SizedBox(height: AppSpacing.md),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: isRetrying
                      ? null
                      : () => context.read<ContactDetailCubit>().retrySync(),
                  icon: isRetrying
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                  label: Text(isRetrying ? 'Retrying...' : 'Retry now'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _formatRetryTime(DateTime value) {
    final local = value.toLocal();
    String twoDigits(int number) => number.toString().padLeft(2, '0');
    return '${twoDigits(local.hour)}:${twoDigits(local.minute)}:'
        '${twoDigits(local.second)}';
  }
}

class _DetailInfoTile extends StatelessWidget {
  const _DetailInfoTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.isPlaceholder,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool isPlaceholder;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.lg,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              color: AppColors.primarySoft,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 20, color: AppColors.primary),
          ),
          const SizedBox(width: AppSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: textTheme.labelMedium?.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  value,
                  style: textTheme.bodyLarge?.copyWith(
                    color: isPlaceholder
                        ? AppColors.textSecondary
                        : AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailLoadingCard extends StatelessWidget {
  const _DetailLoadingCard({required this.padding});

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 32,
              height: 32,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Loading contact...',
              style: textTheme.bodyMedium?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailNotFoundCard extends StatelessWidget {
  const _DetailNotFoundCard({required this.padding});

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AppEmptyState(
              icon: Icons.person_off_rounded,
              title: 'Contact not found',
              message:
                  'This contact could not be found in your saved contacts.',
            ),
            const SizedBox(height: AppSpacing.xl),
            OutlinedButton.icon(
              onPressed: () {
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go(AppRoutes.contacts);
                }
              },
              icon: const Icon(Icons.arrow_back_rounded),
              label: const Text('Back to contacts'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailErrorCard extends StatelessWidget {
  const _DetailErrorCard({required this.failure, required this.padding});

  final Failure failure;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppEmptyState(
              icon: Icons.error_outline_rounded,
              title: "Couldn't load contact",
              message: failure.message,
            ),
            const SizedBox(height: AppSpacing.xl),
            FilledButton.icon(
              onPressed: () => context.read<ContactDetailCubit>().retry(),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DeleteConfirmationDialog extends StatelessWidget {
  const _DeleteConfirmationDialog();

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<ContactDetailCubit, ContactDetailState>(
      listener: (dialogContext, state) {
        final shouldClose = switch (state) {
          ContactDetailDeleted() || ContactDetailNotFound() => true,
          ContactDetailLoaded(:final isDeleting, :final deleteFailure) =>
            !isDeleting && deleteFailure != null,
          _ => false,
        };
        if (shouldClose && Navigator.of(dialogContext).canPop()) {
          Navigator.of(dialogContext).pop();
        }
      },
      builder: (dialogContext, state) {
        final isDeleting = state is ContactDetailLoaded && state.isDeleting;

        return PopScope(
          canPop: !isDeleting,
          child: AlertDialog(
            title: const Text('Delete contact?'),
            content: const Text(
              'Are you sure you want to delete this contact? '
              'This action cannot be undone.',
            ),
            actions: [
              TextButton(
                onPressed: isDeleting
                    ? null
                    : () => Navigator.of(dialogContext).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.error,
                  foregroundColor: Colors.white,
                ),
                onPressed: isDeleting
                    ? null
                    : () => dialogContext
                          .read<ContactDetailCubit>()
                          .deleteContact(),
                child: isDeleting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Delete'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DeleteErrorBanner extends StatelessWidget {
  const _DeleteErrorBanner({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: colorScheme.errorContainer,
      borderRadius: const BorderRadius.all(Radius.circular(AppRadius.md)),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        child: Row(
          children: [
            Icon(
              Icons.error_outline_rounded,
              color: colorScheme.onErrorContainer,
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                message,
                style: textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onErrorContainer,
                ),
              ),
            ),
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: colorScheme.onErrorContainer,
              ),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
