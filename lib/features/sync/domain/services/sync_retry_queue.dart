abstract interface class SyncRetryQueue {
  Future<DateTime?> getNextRetryAt(DateTime now);

  Future<bool> makeFailedOperationsDueForContact(
    String contactId, {
    required DateTime updatedAt,
  });
}
