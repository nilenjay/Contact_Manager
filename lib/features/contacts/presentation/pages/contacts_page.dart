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
import 'package:contact_manager/features/contacts/presentation/bloc/contacts_bloc.dart';
import 'package:contact_manager/features/contacts/presentation/bloc/contacts_event.dart';
import 'package:contact_manager/features/contacts/presentation/bloc/contacts_state.dart';
import 'package:contact_manager/features/contacts/presentation/widgets/contact_avatar.dart';
import 'package:contact_manager/features/contacts/presentation/widgets/contact_sync_indicator.dart';

class ContactsPage extends StatelessWidget {
  const ContactsPage({super.key, required this.repository});

  final ContactsRepository repository;

  static const double _maxContentWidth = 860;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) =>
          ContactsBloc(repository)..add(const ContactsLoadRequested()),
      child: const _ContactsView(),
    );
  }
}

class _ContactsView extends StatefulWidget {
  const _ContactsView();

  @override
  State<_ContactsView> createState() => _ContactsViewState();
}

class _ContactsViewState extends State<_ContactsView> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchController.clear();
    context.read<ContactsBloc>().add(const ContactsSearchCleared());
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return BlocConsumer<ContactsBloc, ContactsState>(
      listenWhen: (previous, current) =>
          previous.searchQuery != current.searchQuery ||
          previous.syncRetryFeedback?.revision !=
              current.syncRetryFeedback?.revision,
      listener: (context, state) {
        if (state.searchQuery.isEmpty &&
            _searchController.text.trim().isNotEmpty) {
          _searchController.clear();
        }
        final feedback = state.syncRetryFeedback;
        if (feedback != null) {
          final messenger = ScaffoldMessenger.of(context);
          messenger
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(syncRetryOutcomeMessage(feedback.outcome)),
              ),
            );
        }
      },
      builder: (context, state) {
        final canRefresh = !_isBusy(state);

        return Scaffold(
          appBar: AppBar(
            title: const Text('Contacts'),
            actions: [
              IconButton(
                onPressed: canRefresh
                    ? () => context.read<ContactsBloc>().add(
                        const ContactsRefreshRequested(),
                      )
                    : null,
                tooltip: 'Refresh contacts',
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton(
            onPressed: () => context.push(AppRoutes.contactCreateLocation),
            tooltip: 'Add contact',
            child: const Icon(Icons.add_rounded),
          ),
          body: SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 600;
                final horizontalPadding = isWide
                    ? AppSpacing.xxl
                    : AppSpacing.lg;

                return NotificationListener<ScrollNotification>(
                  onNotification: (notification) {
                    if (state is ContactsLoaded &&
                        state.hasMore &&
                        !state.isLoadingMore &&
                        !state.isRefreshing &&
                        notification.metrics.extentAfter <= 240) {
                      context.read<ContactsBloc>().add(
                        const ContactsLoadNextPageRequested(),
                      );
                    }
                    return false;
                  },
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          horizontalPadding,
                          AppSpacing.xxl,
                          horizontalPadding,
                          0,
                        ),
                        sliver: SliverToBoxAdapter(
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                maxWidth: ContactsPage._maxContentWidth,
                              ),
                              child: _buildHeader(context, state, textTheme),
                            ),
                          ),
                        ),
                      ),
                      ..._buildContentSlivers(
                        context,
                        state,
                        horizontalPadding: horizontalPadding,
                        isWide: isWide,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  bool _isBusy(ContactsState state) {
    return switch (state) {
      ContactsInitialLoading() => true,
      ContactsEmpty(:final isRefreshing, :final isSearching) =>
        isRefreshing || isSearching,
      ContactsLoaded(
        :final isRefreshing,
        :final isLoadingMore,
        :final isSearching,
      ) =>
        isRefreshing || isLoadingMore || isSearching,
      ContactsInitial() => false,
      ContactsInitialError() => false,
    };
  }

  bool _isRefreshing(ContactsState state) {
    return switch (state) {
      ContactsEmpty(:final isRefreshing) => isRefreshing,
      ContactsLoaded(:final isRefreshing) => isRefreshing,
      ContactsInitial() => false,
      ContactsInitialLoading() => false,
      ContactsInitialError() => false,
    };
  }

  bool _isSearching(ContactsState state) {
    return switch (state) {
      ContactsEmpty(:final isSearching) => isSearching,
      ContactsLoaded(:final isSearching) => isSearching,
      ContactsInitial() => false,
      ContactsInitialLoading() => false,
      ContactsInitialError() => false,
    };
  }

  Widget _buildHeader(
    BuildContext context,
    ContactsState state,
    TextTheme textTheme,
  ) {
    final bannerFailure = state is ContactsLoaded
        ? (state.searchFailure ?? state.refreshFailure)
        : null;
    final hasBanner = bannerFailure != null;
    final hasProgress = _isRefreshing(state) || _isSearching(state);
    final bottomSpacing = hasBanner || hasProgress
        ? AppSpacing.lg
        : AppSpacing.xxl;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Your contacts', style: textTheme.headlineMedium),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Keep your network organized in one place.',
          style: textTheme.bodyLarge?.copyWith(color: AppColors.textSecondary),
        ),
        const SizedBox(height: AppSpacing.lg),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _searchController,
          builder: (context, value, _) {
            return TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              onChanged: (query) => context.read<ContactsBloc>().add(
                ContactsSearchQueryChanged(query),
              ),
              decoration: InputDecoration(
                hintText: 'Search contacts',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: value.text.isNotEmpty
                    ? IconButton(
                        onPressed: _clearSearch,
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.clear_rounded),
                      )
                    : null,
              ),
            );
          },
        ),
        if (hasBanner) ...[
          const SizedBox(height: AppSpacing.lg),
          _ErrorBanner(
            message: bannerFailure.message,
            onRetry: () => context.read<ContactsBloc>().add(
              const ContactsRetryRequested(),
            ),
          ),
        ],
        if (hasProgress) ...[
          SizedBox(height: AppSpacing.lg),
          const LinearProgressIndicator(minHeight: 2),
        ],
        SizedBox(height: bottomSpacing),
      ],
    );
  }

  List<Widget> _buildContentSlivers(
    BuildContext context,
    ContactsState state, {
    required double horizontalPadding,
    required bool isWide,
  }) {
    final cardPadding = EdgeInsets.symmetric(
      horizontal: horizontalPadding,
      vertical: isWide ? AppSpacing.huge * 1.5 : AppSpacing.huge,
    );

    switch (state) {
      case ContactsInitial() || ContactsInitialLoading():
        return [
          _cardSliver(
            _LoadingCard(padding: cardPadding),
            horizontalPadding: horizontalPadding,
          ),
        ];
      case ContactsInitialError(:final failure):
        return [
          _cardSliver(
            _InitialErrorCard(failure: failure, padding: cardPadding),
            horizontalPadding: horizontalPadding,
          ),
        ];
      case ContactsEmpty(
        :final searchQuery,
        :final isSearching,
        :final searchFailure,
      ):
        if (searchFailure != null) {
          return [
            _cardSliver(
              _SearchErrorCard(failure: searchFailure, padding: cardPadding),
              horizontalPadding: horizontalPadding,
            ),
          ];
        }
        if (searchQuery.isNotEmpty && isSearching) {
          return [
            _cardSliver(
              _LoadingCard(
                padding: cardPadding,
                message: 'Searching contacts...',
              ),
              horizontalPadding: horizontalPadding,
            ),
          ];
        }
        if (searchQuery.isNotEmpty) {
          return [
            _cardSliver(
              _SearchEmptyCard(
                query: searchQuery,
                padding: cardPadding,
                onClear: _clearSearch,
              ),
              horizontalPadding: horizontalPadding,
            ),
          ];
        }
        return [
          _cardSliver(
            _EmptyCard(padding: cardPadding),
            horizontalPadding: horizontalPadding,
          ),
        ];
      case ContactsLoaded(
        :final contacts,
        :final hasMore,
        :final isLoadingMore,
        :final loadMoreFailure,
        :final syncStatuses,
        :final retryingContactIds,
      ):
        final footerTopSpacing = isLoadingMore
            ? AppSpacing.xl
            : (loadMoreFailure != null || hasMore)
            ? AppSpacing.lg
            : 0.0;

        return [
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
            sliver: SliverList.builder(
              itemCount: contacts.length,
              itemBuilder: (context, index) {
                final contact = contacts[index];
                return _ContactListItem(
                  contact: contact,
                  hasBottomSpacing: index < contacts.length - 1,
                  syncStatus:
                      syncStatuses[contact.id] ??
                      const ContactSyncStatus.synced(),
                  isRetryingSync: retryingContactIds.contains(contact.id),
                  onRetrySync: () => context.read<ContactsBloc>().add(
                    ContactsSyncRetryRequested(contact.id),
                  ),
                );
              },
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              footerTopSpacing,
              horizontalPadding,
              AppSpacing.xxxl,
            ),
            sliver: SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: ContactsPage._maxContentWidth,
                  ),
                  child: _PaginationFooter(
                    hasMore: hasMore,
                    isLoadingMore: isLoadingMore,
                    loadMoreFailure: loadMoreFailure,
                  ),
                ),
              ),
            ),
          ),
        ];
    }
  }

  Widget _cardSliver(Widget child, {required double horizontalPadding}) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        0,
        horizontalPadding,
        AppSpacing.xxxl,
      ),
      sliver: SliverToBoxAdapter(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: ContactsPage._maxContentWidth,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard({
    required this.padding,
    this.message = 'Loading contacts...',
  });

  final EdgeInsets padding;
  final String message;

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
              message,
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

class _SearchEmptyCard extends StatelessWidget {
  const _SearchEmptyCard({
    required this.query,
    required this.padding,
    required this.onClear,
  });

  final String query;
  final EdgeInsets padding;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppEmptyState(
              icon: Icons.search_off_rounded,
              title: 'No contacts found',
              message:
                  'No contacts matched "$query". Try changing your search '
                  'or clear it to see all contacts.',
            ),
            const SizedBox(height: AppSpacing.xl),
            OutlinedButton.icon(
              onPressed: onClear,
              icon: const Icon(Icons.clear_rounded),
              label: const Text('Clear search'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchErrorCard extends StatelessWidget {
  const _SearchErrorCard({required this.failure, required this.padding});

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
              title: "Couldn't search contacts",
              message: failure.message,
            ),
            const SizedBox(height: AppSpacing.xl),
            FilledButton.icon(
              onPressed: () => context.read<ContactsBloc>().add(
                const ContactsRetryRequested(),
              ),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.padding});

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: padding,
        child: const AppEmptyState(
          icon: Icons.people_outline_rounded,
          title: 'No contacts yet',
          message:
              'Your saved contacts will appear here once '
              'you start adding them.',
        ),
      ),
    );
  }
}

class _InitialErrorCard extends StatelessWidget {
  const _InitialErrorCard({required this.failure, required this.padding});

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
              icon: Icons.cloud_off_rounded,
              title: "Couldn't load contacts",
              message: failure.message,
            ),
            const SizedBox(height: AppSpacing.xl),
            FilledButton.icon(
              onPressed: () => context.read<ContactsBloc>().add(
                const ContactsRetryRequested(),
              ),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onRetry});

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

class _ContactListItem extends StatelessWidget {
  const _ContactListItem({
    required this.contact,
    required this.hasBottomSpacing,
    required this.syncStatus,
    required this.isRetryingSync,
    required this.onRetrySync,
  });

  final Contact contact;
  final bool hasBottomSpacing;
  final ContactSyncStatus syncStatus;
  final bool isRetryingSync;
  final VoidCallback onRetrySync;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: hasBottomSpacing ? AppSpacing.md : 0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: ContactsPage._maxContentWidth,
          ),
          child: _ContactCard(
            contact: contact,
            syncStatus: syncStatus,
            isRetryingSync: isRetryingSync,
            onRetrySync: onRetrySync,
          ),
        ),
      ),
    );
  }
}

class _PaginationFooter extends StatelessWidget {
  const _PaginationFooter({
    required this.hasMore,
    required this.isLoadingMore,
    required this.loadMoreFailure,
  });

  final bool hasMore;
  final bool isLoadingMore;
  final Failure? loadMoreFailure;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    if (isLoadingMore) {
      return const Center(
        child: SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(strokeWidth: 3),
        ),
      );
    }

    if (loadMoreFailure != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            loadMoreFailure!.message,
            style: textTheme.bodyMedium?.copyWith(color: AppColors.error),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpacing.sm),
          Center(
            child: TextButton.icon(
              onPressed: () => context.read<ContactsBloc>().add(
                const ContactsRetryRequested(),
              ),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ),
        ],
      );
    }

    if (hasMore) {
      return Center(
        child: TextButton(
          onPressed: () => context.read<ContactsBloc>().add(
            const ContactsLoadNextPageRequested(),
          ),
          child: const Text('Load more'),
        ),
      );
    }

    return const SizedBox.shrink();
  }
}

class _ContactCard extends StatelessWidget {
  const _ContactCard({
    required this.contact,
    required this.syncStatus,
    required this.isRetryingSync,
    required this.onRetrySync,
  });

  final Contact contact;
  final ContactSyncStatus syncStatus;
  final bool isRetryingSync;
  final VoidCallback onRetrySync;

  @override
  Widget build(BuildContext context) {
    final name = contact.fullName.isEmpty
        ? 'Unnamed contact'
        : contact.fullName;
    final email = contact.email?.trim();
    final phone = contact.phone?.trim();
    final details = [
      if (email != null && email.isNotEmpty) email,
      if (phone != null && phone.isNotEmpty) phone,
    ].join(' • ');

    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.sm,
        ),
        onTap: () => context.push(AppRoutes.contactDetailLocation(contact.id)),
        leading: ContactAvatar(contact: contact),
        title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (details.isNotEmpty) ...[
              Text(details, maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: AppSpacing.xs),
            ],
            ContactSyncBadge(
              status: syncStatus,
              isRetrying: isRetryingSync,
              onRetry: onRetrySync,
            ),
          ],
        ),
        trailing: const Icon(
          Icons.chevron_right_rounded,
          color: AppColors.textSecondary,
        ),
      ),
    );
  }
}
