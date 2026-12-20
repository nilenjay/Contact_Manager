abstract interface class ConnectivityMonitor {
  Future<bool> checkConnectivity();

  Stream<bool> get onConnectivityChanged;
}
