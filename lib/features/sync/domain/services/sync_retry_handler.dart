enum SyncRetryOutcome { retried, offline, nothingToRetry, unavailable }

abstract interface class SyncRetryHandler {
  Future<SyncRetryOutcome> retryContact(String contactId);
}
