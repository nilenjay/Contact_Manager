import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:contact_manager/features/sync/data/services/connectivity_plus_monitor.dart';

class MockConnectivity extends Mock implements Connectivity {}

void main() {
  late MockConnectivity connectivity;
  late ConnectivityPlusMonitor monitor;

  setUp(() {
    connectivity = MockConnectivity();
    monitor = ConnectivityPlusMonitor(connectivity: connectivity);
  });

  test(
    'reports connected when at least one usable connection is present',
    () async {
      when(connectivity.checkConnectivity).thenAnswer(
        (_) async => [ConnectivityResult.wifi, ConnectivityResult.mobile],
      );

      expect(await monitor.checkConnectivity(), isTrue);
      verify(connectivity.checkConnectivity).called(1);
    },
  );

  test('reports disconnected when only none is returned', () async {
    when(
      connectivity.checkConnectivity,
    ).thenAnswer((_) async => [ConnectivityResult.none]);

    expect(await monitor.checkConnectivity(), isFalse);
  });

  test('maps connectivity changes and emits restoration events', () async {
    final controller = StreamController<List<ConnectivityResult>>();
    addTearDown(controller.close);
    when(
      () => connectivity.onConnectivityChanged,
    ).thenAnswer((_) => controller.stream);

    final events = <bool>[];
    final subscription = monitor.onConnectivityChanged.listen(events.add);
    addTearDown(subscription.cancel);

    controller.add([ConnectivityResult.none]);
    controller.add([ConnectivityResult.wifi, ConnectivityResult.mobile]);
    controller.add([ConnectivityResult.mobile]);
    await pumpEventQueue();

    expect(events, [false, true]);
    verify(() => connectivity.onConnectivityChanged).called(1);
  });

  test('cancelling the listener stops receiving connectivity events', () async {
    final controller = StreamController<List<ConnectivityResult>>();
    addTearDown(controller.close);
    when(
      () => connectivity.onConnectivityChanged,
    ).thenAnswer((_) => controller.stream);

    final events = <bool>[];
    final subscription = monitor.onConnectivityChanged.listen(events.add);
    controller.add([ConnectivityResult.wifi]);
    await pumpEventQueue();

    await subscription.cancel();
    expect(controller.hasListener, isFalse);
    controller.add([ConnectivityResult.none]);
    await pumpEventQueue();

    expect(events, [true]);
  });
}
