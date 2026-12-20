import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:contact_manager/core/errors/failures.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_page.dart';
import 'package:contact_manager/features/contacts/domain/entities/contact_sync_status.dart';
import 'package:contact_manager/features/contacts/domain/repositories/contacts_repository.dart';
import 'package:contact_manager/features/contacts/presentation/bloc/contacts_event.dart';
import 'package:contact_manager/features/contacts/presentation/bloc/contacts_state.dart';
import 'package:contact_manager/features/contacts/presentation/models/contact_sync_retry_feedback.dart';
import 'package:contact_manager/features/sync/domain/services/sync_retry_handler.dart';

class ContactsBloc extends Bloc<ContactsEvent, ContactsState> {
  ContactsBloc(
    this._repository, {
    this.searchDebounceDuration = defaultSearchDebounceDuration,
  }) : super(const ContactsInitial()) {
    on<ContactsLoadRequested>(_onLoadRequested);
    on<ContactsRefreshRequested>(_onRefreshRequested);
    on<ContactsLoadNextPageRequested>(_onLoadNextPageRequested);
    on<ContactsRetryRequested>(_onRetryRequested);
    on<ContactsSearchQueryChanged>(_onSearchQueryChanged);
    on<ContactsSearchDebounced>(_onSearchDebounced);
    on<ContactsSearchCleared>(_onSearchCleared);
    on<ContactsSyncRetryRequested>(_onSyncRetryRequested);
    on<ContactsSyncStatusesChanged>(_onSyncStatusesChanged);
  }

  static const int pageSize = 20;
  static const Duration defaultSearchDebounceDuration = Duration(
    milliseconds: 350,
  );

  final ContactsRepository _repository;
  final Duration searchDebounceDuration;

  List<Contact> _contacts = const [];
  bool _loadStarted = false;
  bool _fetchInFlight = false;
  bool _initialRequestInFlight = false;
  bool _refreshInFlight = false;
  bool _loadMoreInProgress = false;
  bool _hasLoadedInitial = false;
  bool _hasMore = false;
  int _nextSkip = 0;
  Failure? _firstPageFailure;
  Failure? _loadMoreFailure;
  Failure? _watchFailure;
  bool _watchActive = false;
  int _watchGeneration = 0;

  Timer? _searchDebounceTimer;
  StreamSubscription<Map<String, ContactSyncStatus>>? _syncStatusSubscription;
  int _syncStatusGeneration = 0;
  Map<String, ContactSyncStatus> _syncStatuses = const {};
  Set<String> _retryingContactIds = const {};
  ContactSyncRetryFeedback? _syncRetryFeedback;
  int _syncRetryRevision = 0;
  String _searchQuery = '';
  int _searchGeneration = 0;
  int _searchRequestId = 0;
  List<Contact> _searchResults = const [];
  bool _hasSearchResults = false;
  bool _isSearching = false;
  bool _searchHasMore = false;
  int _searchOffset = 0;
  bool _searchLoadMoreInProgress = false;
  Failure? _searchFailure;
  Failure? _searchLoadMoreFailure;

  bool get _isSearchActive => _searchQuery.isNotEmpty;

  Future<void> _onLoadRequested(
    ContactsLoadRequested event,
    Emitter<ContactsState> emit,
  ) async {
    if (_loadStarted) return;

    _loadStarted = true;
    _fetchInFlight = true;
    _initialRequestInFlight = true;
    _refreshInFlight = false;
    _loadMoreInProgress = false;
    _hasLoadedInitial = false;
    _hasMore = false;
    _nextSkip = 0;
    _firstPageFailure = null;
    _loadMoreFailure = null;
    _watchFailure = null;
    _subscribeToSyncStatuses();
    _emit(emit);

    final watchFuture = _subscribeToWatch(emit);
    final firstPageFuture = _fetchFirstPage(emit);
    await firstPageFuture;
    await watchFuture;
  }

  Future<void> _onRefreshRequested(
    ContactsRefreshRequested event,
    Emitter<ContactsState> emit,
  ) async {
    if (!_loadStarted || _fetchInFlight) return;

    final isInitial = !_hasLoadedInitial && _contacts.isEmpty;
    await _startFirstPage(emit, isInitial: isInitial);
  }

  Future<void> _onLoadNextPageRequested(
    ContactsLoadNextPageRequested event,
    Emitter<ContactsState> emit,
  ) async {
    if (_isSearchActive) {
      if (_isSearching || !_searchHasMore || _searchLoadMoreInProgress) return;
      await _startSearchNextPage(emit);
      return;
    }

    if (!_hasLoadedInitial || !_hasMore || _fetchInFlight) return;
    await _startNextPage(emit);
  }

  Future<void> _onRetryRequested(
    ContactsRetryRequested event,
    Emitter<ContactsState> emit,
  ) async {
    if (_isSearchActive) {
      if (_searchFailure != null) {
        await _executeSearch(
          emit,
          query: _searchQuery,
          generation: _searchGeneration,
        );
        return;
      }

      if (_searchLoadMoreFailure != null && _searchHasMore) {
        await _startSearchNextPage(emit);
        return;
      }
    }

    if (!_loadStarted || _fetchInFlight) return;

    final resubscribeWatch = _watchFailure != null;
    Future<void>? watchFuture;
    if (resubscribeWatch) {
      _watchFailure = null;
      watchFuture = _subscribeToWatch(emit, force: true);
    }

    if (!_isSearchActive &&
        _loadMoreFailure != null &&
        _hasLoadedInitial &&
        _hasMore) {
      await _startNextPage(emit);
      if (watchFuture != null) await watchFuture;
      return;
    }

    final isInitial =
        _contacts.isEmpty && (!_hasLoadedInitial || resubscribeWatch);
    await _startFirstPage(emit, isInitial: isInitial);
    if (watchFuture != null) await watchFuture;
  }

  Future<void> _onSearchQueryChanged(
    ContactsSearchQueryChanged event,
    Emitter<ContactsState> emit,
  ) async {
    _searchDebounceTimer?.cancel();
    _searchDebounceTimer = null;

    final normalized = event.query.trim();
    if (normalized.isEmpty) {
      _clearSearchState();
      _emit(emit);
      return;
    }

    if (normalized == _searchQuery && (_hasSearchResults || _isSearching)) {
      return;
    }

    _searchQuery = normalized;
    final generation = ++_searchGeneration;
    _searchRequestId++;
    _isSearching = true;
    _searchOffset = 0;
    _searchHasMore = false;
    _searchLoadMoreInProgress = false;
    _searchFailure = null;
    _searchLoadMoreFailure = null;
    _emit(emit);

    _searchDebounceTimer = Timer(searchDebounceDuration, () {
      if (!isClosed && generation == _searchGeneration) {
        add(ContactsSearchDebounced(query: normalized, generation: generation));
      }
    });
  }

  Future<void> _onSearchDebounced(
    ContactsSearchDebounced event,
    Emitter<ContactsState> emit,
  ) async {
    if (event.generation != _searchGeneration || !_isSearchActive) return;
    await _executeSearch(
      emit,
      query: event.query,
      generation: event.generation,
    );
  }

  Future<void> _onSearchCleared(
    ContactsSearchCleared event,
    Emitter<ContactsState> emit,
  ) async {
    _searchDebounceTimer?.cancel();
    _searchDebounceTimer = null;
    _clearSearchState();
    _emit(emit);
  }

  void _onSyncStatusesChanged(
    ContactsSyncStatusesChanged event,
    Emitter<ContactsState> emit,
  ) {
    _emit(emit);
  }

  Future<void> _onSyncRetryRequested(
    ContactsSyncRetryRequested event,
    Emitter<ContactsState> emit,
  ) async {
    final contactId = event.contactId.trim();
    if (contactId.isEmpty || _retryingContactIds.contains(contactId)) return;

    _retryingContactIds = Set<String>.unmodifiable({
      ..._retryingContactIds,
      contactId,
    });
    _emit(emit);

    SyncRetryOutcome outcome;
    try {
      outcome = await _repository.retrySyncForContact(contactId);
    } on Failure {
      outcome = SyncRetryOutcome.unavailable;
    } on Exception {
      outcome = SyncRetryOutcome.unavailable;
    }
    if (isClosed) return;

    _retryingContactIds = Set<String>.unmodifiable(
      _retryingContactIds.where((id) => id != contactId),
    );
    _syncRetryFeedback = ContactSyncRetryFeedback(
      contactId: contactId,
      outcome: outcome,
      revision: ++_syncRetryRevision,
    );
    _emit(emit);
  }

  void _subscribeToSyncStatuses() {
    _syncStatusSubscription?.cancel();
    _syncStatusSubscription = null;
    final generation = ++_syncStatusGeneration;
    try {
      _syncStatusSubscription = _repository.watchSyncStatuses().listen(
        (statuses) {
          if (isClosed || generation != _syncStatusGeneration) return;
          _applySyncStatuses(statuses);
        },
        onError: (Object _, StackTrace _) {
          if (isClosed || generation != _syncStatusGeneration) return;
          _applySyncStatuses(const {});
        },
      );
    } on Object {
      if (generation == _syncStatusGeneration) {
        _applySyncStatuses(const {});
      }
    }
  }

  void _applySyncStatuses(Map<String, ContactSyncStatus> statuses) {
    final next = Map<String, ContactSyncStatus>.unmodifiable(statuses);
    if (mapEquals(_syncStatuses, next)) return;
    _syncStatuses = next;
    add(const ContactsSyncStatusesChanged());
  }

  void _clearSearchState() {
    _searchGeneration++;
    _searchRequestId++;
    _searchQuery = '';
    _searchResults = const [];
    _hasSearchResults = false;
    _isSearching = false;
    _searchHasMore = false;
    _searchOffset = 0;
    _searchLoadMoreInProgress = false;
    _searchFailure = null;
    _searchLoadMoreFailure = null;
  }

  Future<void> _executeSearch(
    Emitter<ContactsState> emit, {
    required String query,
    required int generation,
  }) async {
    final requestId = ++_searchRequestId;
    _isSearching = true;
    _searchFailure = null;
    _searchLoadMoreFailure = null;
    _emit(emit);

    try {
      final results = await _repository.searchContacts(
        query,
        limit: pageSize,
        offset: 0,
      );
      if (isClosed ||
          generation != _searchGeneration ||
          requestId != _searchRequestId) {
        return;
      }

      _searchResults = List<Contact>.unmodifiable(results);
      _hasSearchResults = true;
      _searchOffset = results.length;
      _searchHasMore = results.length == pageSize;
      _isSearching = false;
      _searchFailure = null;
      _emit(emit);
    } on Failure catch (failure) {
      if (isClosed ||
          generation != _searchGeneration ||
          requestId != _searchRequestId) {
        return;
      }
      _isSearching = false;
      _searchFailure = failure;
      _emit(emit);
    } on Exception catch (error, stackTrace) {
      if (isClosed ||
          generation != _searchGeneration ||
          requestId != _searchRequestId) {
        return;
      }
      _isSearching = false;
      _searchFailure = _toCacheFailure(error, stackTrace);
      _emit(emit);
    }
  }

  Future<void> _startSearchNextPage(Emitter<ContactsState> emit) async {
    final generation = _searchGeneration;
    final query = _searchQuery;
    final requestedOffset = _searchOffset;

    _searchLoadMoreInProgress = true;
    _searchLoadMoreFailure = null;
    _emit(emit);

    try {
      final page = await _repository.searchContacts(
        query,
        limit: pageSize,
        offset: requestedOffset,
      );
      if (isClosed || generation != _searchGeneration) return;

      final existingIds = _searchResults.map((contact) => contact.id).toSet();
      final merged = [
        ..._searchResults,
        ...page.where((contact) => !existingIds.contains(contact.id)),
      ];
      _searchResults = List<Contact>.unmodifiable(merged);
      _searchOffset = requestedOffset + page.length;
      _searchHasMore = page.length == pageSize;
      _searchLoadMoreInProgress = false;
      _searchLoadMoreFailure = null;
      _emit(emit);
    } on Failure catch (failure) {
      if (isClosed || generation != _searchGeneration) return;
      _searchLoadMoreInProgress = false;
      _searchLoadMoreFailure = failure;
      _emit(emit);
    } on Exception catch (error, stackTrace) {
      if (isClosed || generation != _searchGeneration) return;
      _searchLoadMoreInProgress = false;
      _searchLoadMoreFailure = _toCacheFailure(error, stackTrace);
      _emit(emit);
    }
  }

  Future<void> _startFirstPage(
    Emitter<ContactsState> emit, {
    required bool isInitial,
  }) async {
    if (_fetchInFlight) return;

    _fetchInFlight = true;
    _initialRequestInFlight = isInitial;
    _refreshInFlight = !isInitial;
    _loadMoreInProgress = false;
    _firstPageFailure = null;
    _loadMoreFailure = null;
    _emit(emit);

    await _fetchFirstPage(emit);
  }

  Future<void> _fetchFirstPage(Emitter<ContactsState> emit) async {
    try {
      final ContactPage page = await _repository.fetchContacts(
        limit: pageSize,
        skip: 0,
      );

      _applyPageMetadata(page, requestedSkip: 0);
      _hasLoadedInitial = true;
      _firstPageFailure = null;
      _loadMoreFailure = null;

      if (_isSearchActive) {
        final activeQuery = _searchQuery;
        final activeGeneration = _searchGeneration;
        final requestId = ++_searchRequestId;
        _isSearching = true;
        _searchFailure = null;
        _searchLoadMoreFailure = null;
        _emit(emit);
        try {
          final results = await _repository.searchContacts(
            activeQuery,
            limit: pageSize,
            offset: 0,
          );
          if (!isClosed &&
              activeGeneration == _searchGeneration &&
              requestId == _searchRequestId) {
            _searchResults = List<Contact>.unmodifiable(results);
            _hasSearchResults = true;
            _searchOffset = results.length;
            _searchHasMore = results.length == pageSize;
            _isSearching = false;
            _searchFailure = null;
            _searchLoadMoreFailure = null;
          }
        } on Failure catch (failure) {
          if (!isClosed &&
              activeGeneration == _searchGeneration &&
              requestId == _searchRequestId) {
            _isSearching = false;
            _searchFailure = failure;
          }
        } on Exception catch (error, stackTrace) {
          if (!isClosed &&
              activeGeneration == _searchGeneration &&
              requestId == _searchRequestId) {
            _isSearching = false;
            _searchFailure = _toCacheFailure(error, stackTrace);
          }
        }
      }

      _fetchInFlight = false;
      _initialRequestInFlight = false;
      _refreshInFlight = false;
      _emit(emit);
    } on Failure catch (failure) {
      _applyFirstPageFailure(failure, emit);
    } on Exception catch (error, stackTrace) {
      _applyFirstPageFailure(_toCacheFailure(error, stackTrace), emit);
    }
  }

  void _applyFirstPageFailure(Failure failure, Emitter<ContactsState> emit) {
    _firstPageFailure = failure;
    _fetchInFlight = false;
    _initialRequestInFlight = false;
    _refreshInFlight = false;
    _emit(emit);
  }

  Future<void> _startNextPage(Emitter<ContactsState> emit) async {
    _fetchInFlight = true;
    _loadMoreInProgress = true;
    _loadMoreFailure = null;
    _emit(emit);

    final requestedSkip = _nextSkip;

    try {
      final ContactPage page = await _repository.fetchContacts(
        limit: pageSize,
        skip: requestedSkip,
      );

      _applyPageMetadata(page, requestedSkip: requestedSkip);
      _loadMoreFailure = null;
      _loadMoreInProgress = false;
      _fetchInFlight = false;
      _emit(emit);
    } on Failure catch (failure) {
      _applyLoadMoreFailure(failure, emit);
    } on Exception catch (error, stackTrace) {
      _applyLoadMoreFailure(_toCacheFailure(error, stackTrace), emit);
    }
  }

  void _applyLoadMoreFailure(Failure failure, Emitter<ContactsState> emit) {
    _loadMoreFailure = failure;
    _loadMoreInProgress = false;
    _fetchInFlight = false;
    _emit(emit);
  }

  Future<void> _subscribeToWatch(
    Emitter<ContactsState> emit, {
    bool force = false,
  }) async {
    if (_watchActive && !force) return;

    final generation = ++_watchGeneration;
    _watchActive = true;

    final Stream<List<Contact>> stream;
    try {
      stream = _repository.watchContacts();
    } on Failure catch (failure) {
      _watchFailure = failure;
      if (_watchGeneration == generation) _watchActive = false;
      _emit(emit);
      return;
    } on Exception catch (error, stackTrace) {
      _watchFailure = _toCacheFailure(error, stackTrace);
      if (_watchGeneration == generation) _watchActive = false;
      _emit(emit);
      return;
    }

    try {
      await emit.forEach<_WatchEvent>(
        stream.transform(
          StreamTransformer<List<Contact>, _WatchEvent>.fromHandlers(
            handleData: (contacts, sink) => sink.add(_WatchData(contacts)),
            handleError: (error, stackTrace, sink) {
              sink.add(_WatchError(error, stackTrace));
              sink.close();
            },
          ),
        ),
        onData: (event) {
          if (_watchGeneration != generation) return _buildState();
          switch (event) {
            case _WatchData(:final contacts):
              _contacts = List<Contact>.unmodifiable(contacts);
              _watchFailure = null;
              if (_isSearchActive && !_fetchInFlight && !_isSearching) {
                add(
                  ContactsSearchDebounced(
                    query: _searchQuery,
                    generation: _searchGeneration,
                  ),
                );
              }
            case _WatchError(:final error, :final stackTrace):
              _watchFailure = _toCacheFailure(error, stackTrace);
              _watchActive = false;
          }
          return _buildState();
        },
      );
    } finally {
      if (_watchGeneration == generation) _watchActive = false;
    }
  }

  Failure _toCacheFailure(Object error, StackTrace stackTrace) {
    if (error is Failure) return error;
    if (error is Exception) {
      return CacheFailure('Local data could not be accessed.', error);
    }
    Error.throwWithStackTrace(error, stackTrace);
  }

  void _applyPageMetadata(ContactPage page, {required int requestedSkip}) {
    final nextSkip = page.skip + page.contacts.length;
    final madeProgress = page.contacts.isNotEmpty && nextSkip > requestedSkip;

    _nextSkip = nextSkip;
    _hasMore = madeProgress && page.hasMore;
  }

  void _emit(Emitter<ContactsState> emit) {
    if (isClosed) return;
    emit(_buildState());
  }

  ContactsState _buildState() {
    if (_isSearchActive) {
      final displayedContacts = _hasSearchResults ? _searchResults : _contacts;
      if (displayedContacts.isEmpty) {
        return ContactsEmpty(
          isRefreshing: _refreshInFlight,
          searchQuery: _searchQuery,
          isSearching: _isSearching,
          searchFailure: _searchFailure,
        );
      }

      return ContactsLoaded(
        contacts: displayedContacts,
        hasMore: _hasSearchResults ? _searchHasMore : false,
        isRefreshing: _initialRequestInFlight || _refreshInFlight,
        isLoadingMore: _searchLoadMoreInProgress,
        refreshFailure: _firstPageFailure ?? _watchFailure,
        loadMoreFailure: _searchLoadMoreFailure,
        searchQuery: _searchQuery,
        isSearching: _isSearching,
        searchFailure: _searchFailure,
        syncStatuses: _syncStatuses,
        retryingContactIds: _retryingContactIds,
        syncRetryFeedback: _syncRetryFeedback,
      );
    }

    if (!_loadStarted) return const ContactsInitial();

    if (_contacts.isEmpty) {
      if (_initialRequestInFlight) return const ContactsInitialLoading();
      if (_firstPageFailure != null) {
        return ContactsInitialError(_firstPageFailure!);
      }
      if (_watchFailure != null) {
        return ContactsInitialError(_watchFailure!);
      }
      if (_refreshInFlight) return const ContactsEmpty(isRefreshing: true);
      return const ContactsEmpty();
    }

    return ContactsLoaded(
      contacts: _contacts,
      hasMore: _hasMore,
      isRefreshing: _initialRequestInFlight || _refreshInFlight,
      isLoadingMore: _loadMoreInProgress,
      refreshFailure: _firstPageFailure ?? _watchFailure,
      loadMoreFailure: _loadMoreFailure,
      syncStatuses: _syncStatuses,
      retryingContactIds: _retryingContactIds,
      syncRetryFeedback: _syncRetryFeedback,
    );
  }

  @override
  Future<void> close() async {
    _searchDebounceTimer?.cancel();
    _searchDebounceTimer = null;
    _syncStatusGeneration++;
    await _syncStatusSubscription?.cancel();
    _syncStatusSubscription = null;
    await super.close();
  }
}

sealed class _WatchEvent {
  const _WatchEvent();
}

final class _WatchData extends _WatchEvent {
  const _WatchData(this.contacts);

  final List<Contact> contacts;
}

final class _WatchError extends _WatchEvent {
  const _WatchError(this.error, this.stackTrace);

  final Object error;
  final StackTrace stackTrace;
}
