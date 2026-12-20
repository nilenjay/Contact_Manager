abstract interface class SyncWorker {
  Future<void> processQueue();

  Future<void> dispose();
}
