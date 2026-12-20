# Contacts Manager

An offline-first Flutter Contacts Manager. Contacts are cached and edited in
local SQLite storage first, while creates, updates, and deletes are queued and
synchronized with the DummyJSON contacts API in the background. Failed writes
are persisted with retry metadata, retried with exponential backoff, and
exposed as sync status and manual retry controls in the UI.

## Features

- Contact list with local cache, pull-to-refresh, pagination, and debounced
  search.
- Create, edit, and delete contacts with optimistic local persistence.
- Persistent sync queue for offline creates, updates, and deletes.
- Queue coalescing per contact: pending creates absorb later edits, updates
  replace pending updates, and local-only contacts deleted before creation never
  reach the remote API.
- Sequential, FIFO sync worker with one active processing pass at a time and
  per-contact ordering guarantees.
- Durable failure state (`attempts`, `lastError`, `nextRetryAt`) and due-aware
  retry processing; detailed errors stay in local storage and are never shown
  raw in the UI.
- Exponential retry backoff, configurable through `RetryBackoffPolicy`.
- Connectivity coordinator that syncs on startup and reconnect, schedules a
  single timer for the earliest failed operation, and cancels retry timers while
  offline.
- Remote refreshes protect locally changed contacts while they have pending or
  failed queue operations.
- Sync status in the contact list and contact detail page:
  - `Synced`
  - `Pending sync`
  - `Sync failed`, with a friendly message and next retry time when known
- Manual **Retry sync** / **Retry now** actions with in-flight guards, accessible
  progress state, and SnackBar feedback for retried, offline, nothing-to-retry,
  and unavailable outcomes.
- Sync status is derived from queue rows, so it remains correct after app
  restarts without adding status fields to contacts.

## Architecture

The app follows a feature-first layered structure with dependency inversion:

- **Presentation** (`bloc`, `cubit`, pages, widgets) handles UI state and
  renders sync status. Retry and backoff decisions live outside widgets.
- **Domain** contains entities, repository interfaces, and sync services such as
  `SyncCoordinator`, `SyncWorker`, `SyncRetryQueue`, `SyncRetryHandler`, and
  `RetryBackoffPolicy`.
- **Data** contains Drift DAOs/tables, local and remote data sources, mappers,
  and repository implementations.
- **Core** contains database setup, DI (`get_it`), Dio configuration, routing
  (`go_router`), errors, theme, and constants.

Dependencies are wired lazily in `lib/core/di/service_locator.dart`.
`ContactsRepositoryImpl` owns local-first CRUD and status mapping;
`SyncCoordinator` owns connectivity and retry scheduling; `SyncWorkerImpl`
executes remote operations.

### Offline write and sync flow

1. A local contact mutation updates SQLite and the sync queue atomically in a
   local transaction.
2. The queue stores operation type (`create`, `update`, `delete`), JSON payload,
   status, attempts, last error, and next retry time.
3. When connectivity is available, the coordinator triggers a worker pass.
4. The worker selects processable operations in creation order (created time,
   then id):
   - `pending` rows are eligible unless an earlier operation for the same
     contact is blocked;
   - `failed` rows are eligible when `nextRetryAt` is null or at/before the
     current time;
   - a not-yet-due failed row blocks later operations for that same contact
     until its retry succeeds or its deadline arrives. Operations for unrelated
     contacts may continue in FIFO order.
5. Successful operations are removed from the queue only if their exact
   operation version (operation type, payload, and update time) is unchanged.
   If a contact was edited while its request was in flight, the newer queue
   entry is retained and processed in the next pass. A failed operation is kept
   with incremented `attempts`, `lastError`, and a new `nextRetryAt`; later
   operations wait for the next pass.
6. A create acknowledgement stores the remote id on the locally created contact
   while preserving its local id, local fields, and `isLocallyCreated` flag. If
   the queued create payload changed while the create request was in flight, the
   retained entry is promoted to an update with that remote id so the newer
   local fields sync without creating a duplicate remote contact.

### Ordering and local-change protection

- Ordering is enforced per contact while preserving global FIFO order among
  eligible operations. A later update or delete never bypasses an earlier
  failed operation for the same contact, including after an app restart.
- Retry deadlines are preserved: failed operations are never sent before their
  scheduled time. Unrelated contacts can still progress while one contact is
  waiting for its retry deadline.
- Remote page refreshes skip overwriting any existing contact that has a pending
  or failed sync operation. New remote contacts are inserted, unchanged remote
  contacts are updated, and queue operations are never modified by a refresh.
- Queue acknowledgement is conditional so an in-flight response cannot delete a
  newer local edit with the same queue operation id.

## Retry, backoff, and scheduling

### Backoff formula

`RetryBackoffPolicy` defaults:

| Setting | Default |
| --- | --- |
| Base delay | 30 seconds |
| Multiplier | 2 |
| Maximum delay | 30 minutes |

For attempt `n >= 1`:

```text
delay(n) = min(maxDelay, baseDelay * multiplier^(n - 1))
```

The first failure waits 30 seconds, the second 60 seconds, then 2, 4, 8, and 16
minutes, capped at 30 minutes. Values are configurable when constructing the
policy and are wired through DI into `SyncWorkerImpl`.

### Scheduler behavior

- `SyncCoordinator` receives `SyncQueueDao` as its `SyncRetryQueue`.
- After each sync pass it queries the earliest failed `nextRetryAt`.
- Any failed operation with a null deadline is treated as due now; overdue rows
  are scheduled with zero delay. Only one timer is kept.
- A future retry is not executed early just because connectivity returns.
  Connectivity restoration runs a worker pass that skips not-yet-due rows and
  reschedules the remaining delay.
- While offline, the coordinator cancels the timer and does not poll the queue.
- A timer firing during an active pass does not start a second pass.
- New passes, disconnects, and disposal cancel or replace the previous timer.
- Because `nextRetryAt`, `attempts`, and `lastError` are stored in SQLite, the
  retry schedule survives app restarts; a new coordinator reads the persisted
  deadline and schedules the remaining delay.

### Manual retry semantics

- If the device is offline, manual retry returns `offline` without mutating the
  queue or resetting backoff.
- If online and failed operations exist for the contact, their `nextRetryAt` is
  cleared so they become due immediately. Their `failed` status, `attempts`, and
  `lastError` are preserved; no duplicate operations are inserted.
- The coordinator waits for any active pass, runs a fresh pass, and returns the
  outcome. If the retry fails again, `attempts` increments from its existing
  value and backoff grows from the new attempt count.
- Outcomes: `retried`, `offline`, `nothingToRetry`, and `unavailable`.
  Repository errors are mapped to `unavailable`.

## Sync status UI

`ContactSyncStatus` is derived from `sync_queue` rows:

- Failed rows take precedence over pending rows; no row means `Synced`.
- The list subscribes to one global queue stream; contact detail subscribes to
  one per-contact queue stream. Status is not stored on contact rows.
- Failed status cards show a friendly failure message, next retry time when
  present, and a retry button. Contact list cards show compact status badges
  with a retry icon for failed contacts. Raw exception details are retained in
  persistent queue metadata but are never rendered in the UI.
- Manual retry disables duplicate actions while in flight and announces the
  result through a SnackBar.

## Tech stack

Versions below are resolved from `pubspec.lock`.

| Package | Version | Use |
| --- | --- | --- |
| Dart SDK constraint | `^3.12.2` | Language/runtime |
| `flutter_bloc` | `9.1.2` | BLoC/Cubit presentation state |
| `get_it` | `9.3.0` | Dependency injection |
| `go_router` | `18.2.1` | Navigation |
| `dio` | `5.11.1` | HTTP client |
| `drift` | `2.36.0` | Typed SQLite access |
| `drift_flutter` | `0.3.1` | Drift database connection helper |
| `connectivity_plus` | `7.3.2` | Connectivity events |
| `uuid` | `4.7.0` | Local contact ids |
| `freezed_annotation` | `3.1.0` | Immutable model annotations |
| `json_annotation` | `4.12.0` | JSON serialization annotations |
| `cupertino_icons` | `1.0.9` | Cupertino icon assets |
| `build_runner` | `2.15.1` | Code generation |
| `drift_dev` | `2.36.0` | Drift code generation |
| `freezed` | `4.0.0-dev.3` | Freezed code generation |
| `json_serializable` | `6.15.2` | JSON code generation |
| `mocktail` | `1.0.5` | Test mocks |
| `flutter_lints` | `6.0.0` | Lint rules |

## Project layout

```text
lib/
  app.dart, main.dart
  core/
    constants/, database/, di/, errors/, network/, router/, theme/, widgets/
  features/
    contacts/
      data/
        datasources/local/, datasources/remote/, mappers/, models/, repositories/
      domain/
        entities/, repositories/
      presentation/
        bloc/, cubit/, models/, pages/, widgets/
    sync/
      data/
        datasources/local/, datasources/remote/, mappers/, services/
      domain/
        entities/, services/
test/
  core/, features/, helpers/
```

## Persistence and schema

Drift manages the `contacts_manager` SQLite database. Current schema version is
3:

- `contacts` stores the local contact cache.
- `sync_queue` stores pending/failed operations and retry metadata:
  `status`, `attempts`, `next_retry_at`, `last_error`, timestamps, and payload.
- Indexes cover queue processing order (`status`, `created_at`, `id`) and
  per-contact lookups (`contact_id`).
- `next_retry_at` already exists in schema version 3, so retry scheduling needs
  no schema migration. Existing migrations remain for upgrades from versions 1
  and 2.

## Getting started

Prerequisites: a Flutter SDK compatible with Dart `^3.12.2` and platform tooling
for your target device.

```powershell
flutter pub get
flutter run
```

Generated Drift/Freezed/JSON files are checked in. Regenerate them after model
or table changes:

```powershell
dart run build_runner build --delete-conflicting-outputs
```

## Testing and quality

```powershell
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
```

The test suite covers repositories, local Drift queue behavior, coalescing,
file-backed persistence across reopen, remote-refresh protection for local
edits, in-flight queue acknowledgement safety, worker ordering and failure
handling, per-contact FIFO blocking across restarts, exponential backoff/caps,
due-aware processing, coordinator scheduling and manual retry, friendly sync UI
messages, BLoC/Cubit state, and contact list/detail widget behavior.

## DummyJSON limitations

- Remote data comes from the public DummyJSON API. Its create, update, and
  delete endpoints are demo endpoints: mutations are simulated/acknowledged but
  are not durably persisted by the API. Local SQLite remains the source of truth
  for local edits.
- Remote responses refresh cached contact fields only for contacts without
  outstanding local sync operations, while a successful create acknowledgement
  does not replace local identity or locally stored contact fields.
- Connectivity events indicate a network interface, not guaranteed API
  reachability; request failures are still handled by the queue and backoff.
- Retry scheduling runs while the app process is alive. There is no OS-level
  background scheduler or isolate; on the next app start the coordinator resumes
  from persisted retry metadata.
- There is no authentication, multi-user separation, or multi-device conflict
  resolution. Queue coalescing is single-device, local-first coordination.
