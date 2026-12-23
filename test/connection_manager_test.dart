// the live view's connection: found again after the retries, the pairing code when the device asks for it, and the car off

import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/connection_manager.dart';
import 'package:opview/services/discovery.dart';
import 'package:opview/services/transport.dart';
import 'package:opview/system/webrtc/webrtcd_api.dart';
import 'package:opview/top/api/device_api.dart';
import 'package:opview/top/onroad/top_live.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _host = 'comma.local'; // a name: not looked for among the phone's networks
const _wakeLock = MethodChannel('com.ct921.topview/wake_lock');

class _Discovery implements Discovery {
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

class _Transport implements Transport {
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

void main() {
  late UIState state;
  late _Transport transport;
  late _Discovery discovery;
  late ConnectionManager manager;
  late List<String> asked; // for the pairing code
  late List<bool> screen; // kept on

  /// [top]: the device's /api/init, null: it doesn't answer
  void start(WidgetTester tester, {Map<String, Object>? Function()? top, Map<String, Object> prefs = const {'last_known_host': _host}}) {
    SharedPreferences.setMockInitialValues(prefs);
    screen = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_wakeLock, (call) async {
      screen.add(call.arguments as bool);
      return null;
    });
    state = UIState();
    transport = _Transport();
    discovery = _Discovery();
    asked = [];
    manager = ConnectionManager(
      state,
      discovery: discovery,
      transport: transport,
      topLive: TopLive(state, client: MockClient((req) async {
        final answer = top?.call();
        if (answer == null) throw http.ClientException('refused');
        return http.Response(jsonEncode({'isOffroad': false, 'top': answer}), 200);
      })),
      connectivity: const Stream.empty(),
    )..onPairingNeeded = asked.add;
    manager.start();
  }

  Future<void> over(WidgetTester tester) async {
    await manager.dispose();
    await tester.pump();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_wakeLock, null);
    state.dispose();
  }

  Future<void> pass(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  testWidgets('a device that takes longer to start than the retries: tried again at its last address', (tester) async {
    start(tester);
    transport.failure = Exception('refused');
    await tester.pump();
    await pass(tester, 8);
    expect(transport.connects.length, 4); // and its three retries
    transport.failure = null; // started by now
    await pass(tester, 20); // mDNS finds nothing
    expect(transport.connects.length, 5);
    expect(state.isConnected, isTrue);
    await over(tester);
  });

  testWidgets('one found by mDNS: connected to at once, and kept', (tester) async {
    start(tester, prefs: {});
    await tester.pump();
    expect(transport.connects, isEmpty);
    discovery.found.add(DiscoveredDevice(host: '10.0.0.7', displayName: 'comma-x'));
    await tester.pump();
    await tester.pump();
    expect(transport.connects, [('10.0.0.7', null)]);
    expect((await SharedPreferences.getInstance()).getString('last_known_host'), '10.0.0.7');
    await pass(tester, 40); // nothing looked for any more
    expect(transport.connects.length, 1);
    await over(tester);
  });

  group('pairing code', () {
    Map<String, Object> top({bool? needed}) =>
        {'api': 1, 'dongle_id': 'abc123', 'hud': <String, Object>{}, if (needed != null) 'stream_pairing': needed};
    const paired = {'last_known_host': _host, 'opview_pairing_abc123': '123456'};

    testWidgets('not needed (off, or a TOP version before it): sent if there is one, not asked for', (tester) async {
      for (final needed in [false, null]) {
        for (final (prefs, code) in [(paired, '123456'), (const {'last_known_host': _host}, null)]) {
          start(tester, top: () => top(needed: needed), prefs: prefs);
          await tester.pump();
          await tester.pump();
          expect(transport.connects, [(_host, code)], reason: '$needed');
          expect(asked, isEmpty);
          await over(tester);
        }
      }
    });

    testWidgets('another device than TOP: never sent', (tester) async {
      start(tester, prefs: {...paired, 'opview_pairing_$_host': '123456'});
      await tester.pump();
      await tester.pump();
      expect(transport.connects, [(_host, null)]);
      await over(tester);
    });

    testWidgets('turned on while watching without one: asked for right after', (tester) async {
      var needed = false;
      start(tester, top: () => top(needed: needed));
      await tester.pump();
      await tester.pump();
      expect(state.isConnected, isTrue);
      needed = true;
      transport.data.add('{"type": "disconnect", "data": "pairing code required"}');
      await tester.pump();
      expect(state.isConnected, isFalse);
      await tester.pump(const Duration(milliseconds: 900)); // a device that keeps ending them isn't asked in a loop
      expect(asked, isEmpty);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(asked, [_host]);
      expect(transport.connects.length, 1);
      await over(tester);
    });

    testWidgets('needed: the one kept goes with the request', (tester) async {
      start(tester, top: () => top(needed: true), prefs: paired);
      await tester.pump();
      await tester.pump();
      expect(transport.connects, [(_host, '123456')]);
      expect(state.isConnected, isTrue);
      expect(asked, isEmpty);
      await over(tester);
    });

    testWidgets('none kept: asked for once, connected when it is entered', (tester) async {
      start(tester, top: () => top(needed: true));
      var drawnWithButton = false; // the view is drawn when it's told
      state.addListener(() => drawnWithButton = manager.pairingNeeded);
      await tester.pump();
      await tester.pump();
      expect(asked, [_host]);
      expect(manager.pairingNeeded, isTrue);
      expect(drawnWithButton, isTrue);
      await pass(tester, 40); // tried again now and then, without another dialog
      expect(asked, [_host]);
      expect(transport.connects, isEmpty);
      await PairingStore.save('abc123', '654321');
      manager.paired();
      await tester.pump();
      await tester.pump();
      expect(transport.connects, [(_host, '654321')]);
      expect(state.isConnected, isTrue);
      expect(manager.pairingNeeded, isFalse);
      await over(tester);
    });

    testWidgets('turned off on the device meanwhile: connected without one', (tester) async {
      var needed = true;
      start(tester, top: () => top(needed: needed));
      await tester.pump();
      await tester.pump();
      expect(asked, [_host]);
      needed = false;
      await pass(tester, 16);
      expect(transport.connects, [(_host, null)]);
      expect(state.isConnected, isTrue);
      await over(tester);
    });

    testWidgets('the device has another one now: asked for', (tester) async {
      start(tester, top: () => top(needed: true), prefs: paired);
      transport.failure = const StreamRefused(unpairedCode);
      await tester.pump();
      await tester.pump();
      expect(transport.connects, [(_host, '123456')]);
      expect(asked, [_host]);
      await over(tester);
    });

    testWidgets('too many wrong ones: waited for, the one kept stays', (tester) async {
      start(tester, top: () => top(needed: true), prefs: paired);
      transport.failure = const StreamRefused(tooManyAttemptsCode, retryAfter: 60);
      await tester.pump();
      await tester.pump();
      expect(transport.connects.length, 1);
      await pass(tester, 58);
      expect(transport.connects.length, 1);
      transport.failure = null;
      await pass(tester, 4);
      expect(transport.connects.length, 2);
      expect(state.isConnected, isTrue);
      expect(asked, isEmpty);
      expect(await PairingStore.load('abc123'), '123456');
      await over(tester);
    });
  });

  testWidgets('the car off: said so, and the screen may turn off', (tester) async {
    start(tester);
    await tester.pump();
    await tester.pump();
    expect(state.isConnected, isTrue);
    expect(screen, [true]);
    transport.data.add(jsonEncode({'type': 'deviceState', 'data': {'started': false}}));
    await pass(tester, 2);
    expect(state.feed, Feed.parked);
    expect(screen, [true]); // not at once
    await pass(tester, 40);
    expect(screen, [true, false]);
    // started again
    transport.data.add(jsonEncode({'type': 'deviceState', 'data': {'started': true}}));
    for (final service in ['carState', 'selfdriveState', 'modelV2']) {
      transport.data.add(jsonEncode({'type': service, 'data': <String, Object>{}}));
    }
    await pass(tester, 1);
    expect(state.feed, Feed.live);
    expect(screen, [true, false, true]);
    await over(tester);
  });

  testWidgets('paused: what was on the screen is not taken for now when it is back', (tester) async {
    start(tester);
    await tester.pump();
    await tester.pump();
    expect(state.isConnected, isTrue);
    manager.pause();
    expect(state.isConnected, isFalse);
    await pass(tester, 30);
    expect(transport.connects.length, 1);
    manager.reconnect();
    await tester.pump();
    await tester.pump();
    expect(state.isConnected, isTrue);
    expect(transport.connects.length, 2);
    await over(tester);
  });
}
