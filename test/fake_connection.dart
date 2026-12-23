// a device's connection without a device: found and lost, connected and refused, as a test says

import 'dart:async';
import 'package:opview/services/discovery.dart';
import 'package:opview/services/transport.dart';

class FakeDiscovery implements Discovery {
  final found = StreamController<DiscoveredDevice>.broadcast();

  @override
  Stream<DiscoveredDevice> get devices => found.stream;

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  void dispose() => found.close();
}

class FakeTransport implements Transport {
  final data = StreamController<String>.broadcast();
  final states = StreamController<TransportState>.broadcast();
  final connects = <(String, String?)>[]; // host, pairing code
  Object? failure; // what connect() throws

  @override
  Stream<String> get dataStream => data.stream;

  @override
  Stream<TransportState> get stateStream => states.stream;

  @override
  dynamic get videoRenderer => null;

  @override
  Future<void> connect(String host, {String camera = 'road', String? token}) async {
    connects.add((host, token));
    final f = failure;
    if (f != null) throw f;
  }

  @override
  Future<void> close() async {}

  @override
  Future<void> dispose() async {
    await data.close();
    await states.close();
  }
}
