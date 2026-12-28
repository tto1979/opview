// the live view's connection: found again after the retries, the pairing code when the device asks for it, and the car off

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
import 'package:opview/top/api/device_identity.dart' show resolver;
import 'package:opview/top/onroad/top_live.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'fake_connection.dart';
import 'fake_device.dart';

const _host = 'comma.local'; // a name: not looked for among the phone's networks
const _at = '192.168.43.1'; // where that is
const _wakeLock = MethodChannel('com.ct921.topview/wake_lock');

/// a moment's driving data
const _drive = '{"type": "carState", "data": {"vEgo": 20.0}}{"type": "selfdriveState", "data": {"enabled": true}}'
    '{"type": "modelV2", "data": {}}';

void main() {
  setUp(() {
    PairingStore.close();
    resolver = (host) async => host == _host ? const [_at] : const [];
  });
  late UIState state;
  late FakeTransport transport;
  late FakeDiscovery discovery;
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
    transport = FakeTransport();
    discovery = FakeDiscovery();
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

  testWidgets('paused while it looks for a device: not looked for with nobody there', (tester) async {
    start(tester, prefs: {});
    await tester.pump();
    await tester.pump();
    expect(discovery.looking, isTrue);
    manager.pause();
    expect(discovery.looking, isFalse);
    await pass(tester, 40);
    expect(discovery.looking, isFalse);
    manager.reconnect();
    await tester.pump();
    await tester.pump();
    expect(discovery.looking, isTrue);
    await over(tester);
  });

  testWidgets('one that is not a TOP device: told of, it has no pairing', (tester) async {
    for (final (top, told) in [(null, [_host]), ({'api': 1, 'dongle_id': 'abc123', 'hud': <String, Object>{}}, <String>[])]) {
      final hosts = <String>[];
      start(tester, top: () => top);
      manager.onNoPairing = hosts.add;
      await tester.pump();
      await tester.pump();
      expect(state.isConnected, isTrue);
      expect(hosts, told);
      await over(tester);
    }
  });

  group('pairing code', () {
    Map<String, Object> top({bool? needed}) =>
        {'api': 1, 'dongle_id': 'abc123', 'hud': <String, Object>{}, if (needed != null) 'stream_pairing': needed};
    const paired = {'last_known_host': _host, 'opview_pairing_abc123': '123456', 'opview_keyless_abc123': _at};

    testWidgets('not needed (off, or a TOP version before it): sent if there is one, not asked for', (tester) async {
      for (final needed in [false, null]) {
        for (final (prefs, code) in [(paired, '123456'), (const {'last_known_host': _host}, null)]) {
          start(tester, top: () => top(needed: needed), prefs: prefs);
          await tester.pump();
          await tester.pump();
          expect(transport.connects, [(_at, code)], reason: '$needed');
          expect(asked, isEmpty);
          await over(tester);
        }
      }
    });

    testWidgets('another device than TOP: never sent', (tester) async {
      start(tester, prefs: {...paired, 'opview_pairing_$_host': '123456'});
      await tester.pump();
      await tester.pump();
      expect(transport.connects, [(_at, null)]);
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
      expect(transport.connects, [(_at, '123456')]);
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
      await PairingStore.save('abc123', '654321', address: _at, keyless: true);
      manager.paired();
      await tester.pump();
      await tester.pump();
      expect(transport.connects, [(_at, '654321')]);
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
      expect(transport.connects, [(_at, null)]);
      expect(state.isConnected, isTrue);
      await over(tester);
    });

    testWidgets('the device has another one now: asked for', (tester) async {
      start(tester, top: () => top(needed: true), prefs: paired);
      transport.failure = const StreamRefused(unpairedCode);
      await tester.pump();
      await tester.pump();
      expect(transport.connects, [(_at, '123456')]);
      expect(asked, [_host]);
      // and it's no good any more: not sent to the device every 15 s
      expect(await PairingStore.load('abc123'), isNull);
      await pass(tester, 60);
      expect(transport.connects.length, 1);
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

  group('the device it was paired with', () {
    final key = 'ab' * 32, otherKey = 'cd' * 32;
    const mine = '192.168.43.1', other = '192.168.43.66';
    final paired = {'opview_pairing_abc123': '123456', 'opview_device_key_abc123': key};

    /// what's found on a network with [devices], the first one first
    Future<void> look(WidgetTester tester, List<FakeDevice> devices, {Map<String, Object>? prefs, List<String> named = const [], String? found}) async {
      SharedPreferences.setMockInitialValues(prefs ?? paired);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_wakeLock, (call) async => null);
      state = UIState();
      transport = FakeTransport();
      discovery = FakeDiscovery();
      asked = [];
      manager = ConnectionManager(state,
          discovery: discovery,
          transport: transport,
          topLive: TopLive(state, client: MockClient(network(devices)), lookup: (_) async => named),
          connectivity: const Stream.empty())
        ..onPairingNeeded = asked.add
        ..start();
      await pass(tester, 1);
      for (final d in devices) {
        if (!discovery.looking) break;
        discovery.found.add(DiscoveredDevice(host: found ?? d.address, displayName: 'comma-x'));
        await tester.pump();
      }
      await pass(tester, 1);
    }

    /// as the scan does, every 15 s
    Future<void> scan(WidgetTester tester, List<FakeDevice> devices, {int times = 1}) async {
      for (var i = 0; i < times; i++) {
        for (final d in devices) {
          if (discovery.looking) discovery.found.add(DiscoveredDevice(host: d.address, displayName: d.address));
        }
        await pass(tester, 15);
      }
    }

    testWidgets('gets the code', (tester) async {
      final device = FakeDevice(mine, key: key);
      await look(tester, [device]);
      expect(transport.connects, [(mine, '123456')]);
      expect(asked, isEmpty);
      expect(device.timesAsked('/api/device_key'), 0);
      await over(tester);
    });

    testWidgets('another one that says it is it: not the code, and the real one is found', (tester) async {
      for (final fake in [
        FakeDevice(other), // of an older TOP, it says
        FakeDevice(other, key: otherKey),
        FakeDevice(other, key: key, provesAt: mine), // it asked the real one
        FakeDevice(other, key: otherKey, streamPairing: false), // no code needed, it says
      ]) {
        final devices = [fake, FakeDevice(mine, key: key)];
        await look(tester, devices);
        await scan(tester, devices);
        expect(transport.connects, [(mine, '123456')]);
        expect(state.isConnected, isTrue);
        expect(asked, isEmpty); // nothing had to be asked
        expect(fake.codes, isEmpty);
        expect(discovery.looking, isFalse);
        await over(tester);
      }
    });

    testWidgets('only the other one there: asked for after a while, with a button at once. Never the code by itself', (tester) async {
      final fake = FakeDevice(other, key: otherKey);
      await look(tester, [fake]);
      expect(manager.pairingNeeded, isTrue);
      expect(asked, isEmpty);
      await scan(tester, [fake]);
      expect(asked, [other]);
      await scan(tester, [fake], times: 8);
      expect(asked, [other]); // once
      expect(transport.connects, isEmpty);
      expect(fake.codes, isEmpty);
      expect(await PairingStore.load('abc123'), '123456');
      expect((await SharedPreferences.getInstance()).getString('last_known_host'), isNull); // it isn't where the device is
      await over(tester);
    });

    testWidgets('its code reset: asked for, then as before', (tester) async {
      final device = FakeDevice(mine, code: '654321', key: otherKey);
      await look(tester, [device]);
      await scan(tester, [device]);
      expect(asked, [mine]);
      expect(device.codes, isEmpty); // the old one isn't tried
      await PairingStore.save('abc123', '654321', address: mine, key: otherKey); // entered (pairing.dart)
      manager.paired();
      await pass(tester, 1);
      expect(transport.connects, [(mine, '654321')]);
      expect(manager.pairingNeeded, isFalse);
      await over(tester);
    });

    testWidgets('one without a code here answers first: the paired one goes before it', (tester) async {
      final guest = FakeDevice(other, dongleId: 'def456', key: otherKey);
      final devices = [guest, FakeDevice(mine, key: key)];
      await look(tester, devices);
      expect(asked, [other]);
      await scan(tester, devices);
      expect(transport.connects, [(mine, '123456')]);
      expect(manager.knownHost, mine);
      await over(tester);
      // but not another one without
      final guests = [guest, FakeDevice(mine, dongleId: 'fed789', key: key)];
      await look(tester, guests);
      await scan(tester, guests, times: 3);
      expect(transport.connects, isEmpty);
      expect(manager.knownHost, other);
      expect(asked, [other]);
      await over(tester);
    });

    testWidgets('paired before this app kept its key: not the code by itself, confirmed first', (tester) async {
      // whatever answers: one that says it has an older TOP may be another one too
      for (final (key, keyless) in [(key, null), (null, null), (key, mine), (null, other), (null, '$other 10.0.0.5')]) {
        PairingStore.close();
        final device = FakeDevice(mine, key: key);
        await look(tester, [device], prefs: {'opview_pairing_abc123': '123456', if (keyless != null) 'opview_keyless_abc123': keyless});
        expect(transport.connects, isEmpty, reason: '$keyless');
        expect(asked, [mine]);
        expect(device.codes, isEmpty);
        // confirmed (pairing.dart), and nothing to know it by: that's so there, until topview is closed
        await PairingStore.save('abc123', '123456', address: mine);
        manager.paired();
        await pass(tester, 1);
        expect(transport.connects, [(mine, '123456')]);
        await over(tester);
      }
      PairingStore.close();
      // an older TOP, where the driver confirmed it
      for (final keyless in [mine, '$other $mine']) {
        await look(tester, [FakeDevice(mine)], prefs: {'opview_pairing_abc123': '123456', 'opview_keyless_abc123': keyless});
        expect(transport.connects, [(mine, '123456')], reason: keyless);
        expect(asked, isEmpty);
        await over(tester);
      }
      // no code needed: none sent, and nothing asked
      await look(tester, [FakeDevice(mine, key: key, streamPairing: false)], prefs: {'opview_pairing_abc123': '123456'});
      expect(transport.connects, [(mine, null)]);
      expect(asked, isEmpty);
      await over(tester);
    });

    testWidgets('found by its name: asked, and watched, at its address', (tester) async {
      const name = 'comma-abc.local';
      final device = FakeDevice(mine, key: key);
      for (final named in [[mine], [other, mine]]) { // nobody answers at the first
        await look(tester, [device], named: named, found: name);
        expect(transport.connects, [(mine, '123456')], reason: '$named');
        expect(manager.knownHost, name);
        await over(tester);
      }
    });

    testWidgets('a name of an address elsewhere, or that nobody knows: not asked for anything', (tester) async {
      const name = 'comma-abc.local';
      for (final named in [['8.8.8.8'], [mine, '8.8.8.8'], ['2001:db8::1'], <String>[]]) {
        final there = [FakeDevice(mine, key: key), FakeDevice('8.8.8.8', key: key), FakeDevice(name, key: key)];
        await look(tester, there, named: named, found: name);
        expect(there.expand((d) => d.asked), isEmpty, reason: '$named');
        expect(transport.connects, isEmpty);
        await over(tester);
      }
    });

    testWidgets('an address on the internet: not looked at', (tester) async {
      for (final host in ['8.8.8.8', 'c3x.example.com']) {
        final far = FakeDevice(host, key: key);
        await look(tester, [far], prefs: {...paired, 'last_known_host': host}); // typed in with an older topview
        await scan(tester, [far], times: 2);
        expect(far.asked, isEmpty);
        expect(transport.connects, isEmpty);
        await over(tester);
      }
    });
  });

  testWidgets('another phone takes the live view: left to it, until it is asked for here', (tester) async {
    start(tester);
    await tester.pump();
    await tester.pump();
    expect(state.isConnected, isTrue);
    transport.data.add('{"type": "disconnect", "data": "Another device has connected, closing this session."}');
    await tester.pump();
    transport.states.add(TransportState.failed); // its connection is closed right after
    await tester.pump();
    expect(state.isConnected, isFalse);
    expect(state.watchedElsewhere, isTrue);
    discovery.found.add(DiscoveredDevice(host: '10.0.0.7', displayName: 'comma-x')); // found just before
    await pass(tester, 60);
    expect(transport.connects.length, 1);
    manager.reconnect();
    await tester.pump();
    await tester.pump();
    expect(transport.connects.length, 2);
    expect(state.isConnected, isTrue);
    expect(state.watchedElsewhere, isFalse);
    // any other end is a lost connection, as before: tried again
    transport.data.add('{"type": "disconnect", "data": "device streaming has been stopped."}');
    transport.states.add(TransportState.failed);
    await pass(tester, 3);
    expect(state.watchedElsewhere, isFalse);
    expect(transport.connects.length, 3);
    await over(tester);
  });

  testWidgets('interrupted: it may come back by itself for 5 s, then a new one', (tester) async {
    start(tester);
    await tester.pump();
    await tester.pump();
    transport.states.add(TransportState.disconnected);
    await pass(tester, 4);
    transport.states.add(TransportState.connected);
    await pass(tester, 30);
    expect(transport.connects.length, 1);
    expect(state.isConnected, isTrue);
    transport.states.add(TransportState.disconnected);
    await pass(tester, 3);
    transport.states.add(TransportState.disconnected); // not 5 s again
    await pass(tester, 1);
    expect(state.isConnected, isTrue);
    await pass(tester, 1);
    expect(state.isConnected, isFalse);
    await pass(tester, 2);
    expect(transport.connects.length, 2);
    expect(state.isConnected, isTrue);
    // gone for good: at once
    transport.states.add(TransportState.failed);
    await tester.pump();
    expect(state.isConnected, isFalse);
    await pass(tester, 20);
    expect(transport.connects.length, 3);
    // the app left meanwhile: nothing more
    transport.states.add(TransportState.disconnected);
    await tester.pump();
    manager.pause();
    await pass(tester, 20);
    expect(transport.connects.length, 3);
    await over(tester);
  });

  group('camera', () {
    Map<String, Object> top({bool camera = true}) =>
        {'api': 1, 'dongle_id': 'abc123', 'hud': <String, Object>{}, if (camera) 'camera_switch': true};

    // experimental mode shows the wide camera below 10 m/s, the road one again above 15
    Future<void> drive(WidgetTester tester, double speed) async {
      transport.data.add(jsonEncode({'type': 'selfdriveState', 'data': {'experimentalMode': true}}));
      transport.data.add(jsonEncode({'type': 'carState', 'data': {'vEgo': speed}}));
      await tester.pump();
    }

    String ask(String camera) => jsonEncode({'type': 'livestreamCameraSwitch', 'data': {'camera': camera}});
    // as the device sends it (opview_api/stream.py's CAMERA_SWITCHED)
    void answer(String camera) => transport.data.add('{"type": "livestreamCamera", "data": {"camera": "$camera"}}');

    testWidgets('changed on the same connection, drawn for it from its first picture on', (tester) async {
      start(tester, top: top);
      await tester.pump();
      await tester.pump();
      await drive(tester, 12); // between the two: as it is, also before the speed came with the first message
      expect(transport.sent, isEmpty);
      await drive(tester, 3);
      await drive(tester, 3);
      expect(transport.sent, [ask('wideRoad')]); // once
      expect(state.streamType, 'road');
      answer('road'); // not what's asked for
      await tester.pump();
      expect(state.streamType, 'road');
      await drive(tester, 3);
      expect(transport.sent.length, 1); // still waited for
      answer('wideRoad');
      await tester.pump();
      expect(state.streamType, 'wideRoad');
      await drive(tester, 12);
      await drive(tester, 20);
      expect(transport.sent, [ask('wideRoad'), ask('road')]);
      answer('road');
      await tester.pump();
      expect(state.streamType, 'road');
      await pass(tester, 10);
      expect(transport.connects.length, 1);
      expect(state.isConnected, isTrue);
      await over(tester);
    });

    testWidgets('no answer: a new connection with that camera', (tester) async {
      start(tester, top: top);
      await tester.pump();
      await tester.pump();
      await drive(tester, 3);
      await pass(tester, 2);
      expect(transport.connects.length, 1);
      await pass(tester, 2);
      expect(transport.cameras, ['road', 'wideRoad']);
      expect(state.streamType, 'wideRoad');
      expect(state.isConnected, isTrue);
      await over(tester);
    });

    testWidgets('the connection lost while waiting for it: one new connection, asked again there', (tester) async {
      start(tester, top: top);
      await tester.pump();
      await tester.pump();
      await drive(tester, 3);
      transport.states.add(TransportState.failed);
      await pass(tester, 10);
      expect(transport.cameras, ['road', 'road']);
      await drive(tester, 3);
      expect(transport.sent, [ask('wideRoad'), ask('wideRoad')]);
      await over(tester);
    });

    testWidgets('a device that does not say it can, or a closed channel: a new connection as before', (tester) async {
      for (final (can, open) in [(false, true), (true, false)]) {
        start(tester, top: () => top(camera: can));
        transport.open = open;
        await tester.pump();
        await tester.pump();
        await drive(tester, 3);
        await tester.pump();
        expect(transport.sent, isEmpty);
        expect(transport.cameras, ['road', 'wideRoad']);
        expect(state.streamType, 'wideRoad');
        await over(tester);
      }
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

  group('behind another app, for the reminders', () {
    late int ended;

    /// connected to a car that drives, then left
    Future<void> leave(WidgetTester tester, {Map<String, Object>? Function()? top, Future<void> Function()? before}) async {
      start(tester, top: top);
      ended = 0;
      manager.onBackgroundIdle = () => ended++;
      await tester.pump();
      await tester.pump();
      state.applyDeviceState({'started': true});
      transport.data.add(_drive);
      await tester.pump();
      expect(state.feed, Feed.live);
      await before?.call();
      screen.clear();
      manager.setBackground(true);
    }

    testWidgets('stays connected without the picture, and is there with it at once', (tester) async {
      await leave(tester);
      expect(transport.video, isFalse);
      for (var i = 0; i < 400; i++) {
        transport.data.add(_drive);
        await tester.pump(const Duration(seconds: 1));
      }
      expect(ended, 0);
      expect(transport.connects.length, 1);
      expect(screen, isEmpty); // not its screen
      manager.setBackground(false);
      expect(transport.video, isTrue);
      expect(screen, [true]);
      expect(state.isConnected, isTrue);
      expect(transport.connects.length, 1);
      await over(tester);
    });

    testWidgets('lost: connected again, still without the picture', (tester) async {
      await leave(tester);
      transport.states.add(TransportState.failed);
      await tester.pump();
      expect(state.isConnected, isFalse);
      await pass(tester, 3);
      expect(transport.connects.length, 2);
      expect(state.isConnected, isTrue);
      expect(transport.video, isFalse);
      expect(ended, 0);
      await over(tester);
    });

    Map<String, Object> top({bool picture = true}) =>
        {'api': 1, 'dongle_id': 'abc123', 'hud': <String, Object>{}, 'camera_switch': true, if (picture) 'live_picture': true};
    // as the device reads it (webrtcd.py's livestreamPicture)
    String picture(bool on) => '{"type":"livestreamPicture","data":{"enabled":$on}}';
    String camera(String camera) => jsonEncode({'type': 'livestreamCameraSwitch', 'data': {'camera': camera}});
    // experimental mode shows the wide camera below 10 m/s
    Future<void> drive(WidgetTester tester, double speed) async {
      transport.data.add(jsonEncode({'type': 'selfdriveState', 'data': {'experimentalMode': true}}));
      transport.data.add(jsonEncode({'type': 'carState', 'data': {'vEgo': speed}}));
      await tester.pump();
    }

    testWidgets('the device does not send its pictures meanwhile, on a new connection either', (tester) async {
      await leave(tester, top: top);
      expect(transport.sent, [picture(false)]);
      transport.data.add(_drive);
      await pass(tester, 3);
      expect(transport.sent, [picture(false)]); // once
      transport.states.add(TransportState.failed);
      await pass(tester, 5);
      expect(transport.connects.length, 2);
      transport.open = false; // the data channel isn't yet
      transport.data.add(_drive);
      await tester.pump();
      expect(transport.sent, [picture(false)]);
      transport.open = true;
      transport.data.add(_drive);
      await tester.pump();
      expect(transport.sent, [picture(false), picture(false)]);
      manager.setBackground(false);
      expect(transport.sent, [picture(false), picture(false), picture(true)]);
      transport.data.add(_drive);
      await pass(tester, 2);
      expect(transport.sent.length, 3);
      // left for good: the connection's over, nothing to ask
      manager.pause();
      expect(transport.sent.length, 3);
      await over(tester);
    });

    testWidgets('a device that does not say it can: as before', (tester) async {
      await leave(tester, top: () => top(picture: false));
      await drive(tester, 3);
      expect(transport.sent, [camera('wideRoad')]);
      manager.setBackground(false);
      expect(transport.sent, [camera('wideRoad')]);
      await over(tester);
    });

    testWidgets('no camera asked for without pictures: it comes with one, and was connected for anew', (tester) async {
      await leave(tester, top: top);
      await drive(tester, 3);
      await pass(tester, 10);
      expect(transport.sent, [picture(false)]);
      expect(transport.cameras, ['road']);
      manager.setBackground(false);
      await drive(tester, 3);
      expect(transport.sent, [picture(false), picture(true), camera('wideRoad')]);
      await over(tester);
    });

    testWidgets('left with a camera asked for: waited for when it is back', (tester) async {
      await leave(tester, top: top, before: () => drive(tester, 3));
      expect(transport.sent, [camera('wideRoad'), picture(false)]);
      await pass(tester, 10);
      expect(transport.cameras, ['road']);
      manager.setBackground(false);
      await pass(tester, 2);
      transport.data.add('{"type": "livestreamCamera", "data": {"camera": "wideRoad"}}');
      await pass(tester, 5);
      expect(state.streamType, 'wideRoad');
      expect(transport.cameras, ['road']);
      await over(tester);
      // no answer then either: a new connection, as ever
      await leave(tester, top: top, before: () => drive(tester, 3));
      manager.setBackground(false);
      await pass(tester, 5);
      expect(transport.cameras, ['road', 'wideRoad']);
      await over(tester);
    });

    testWidgets('lost for longer than the retries: at its own address again, and no other looked for', (tester) async {
      await leave(tester);
      transport.failure = Exception('unreachable');
      transport.states.add(TransportState.failed);
      for (var i = 0; i < 60; i++) {
        await pass(tester, 1);
        expect(discovery.looking, isFalse, reason: '$i s');
      }
      discovery.found.add(DiscoveredDevice(host: '10.0.0.7', displayName: 'comma-x')); // on its way when the app was left
      await pass(tester, 1);
      expect(transport.connects.length, greaterThan(5));
      transport.failure = null;
      await pass(tester, 20);
      expect(state.isConnected, isTrue);
      expect({for (final (host, _) in transport.connects) host}, {_at});
      expect(manager.knownHost, _host);
      await over(tester);
    });

    testWidgets('left while it is looked for, and back: looked for again', (tester) async {
      start(tester, prefs: {});
      await tester.pump();
      await tester.pump();
      expect(discovery.looking, isTrue);
      manager.setBackground(true);
      expect(discovery.looking, isFalse);
      await pass(tester, 40);
      expect(discovery.looking, isFalse);
      manager.reconnect();
      await tester.pump();
      await tester.pump();
      expect(discovery.looking, isTrue);
      await over(tester);
    });

    testWidgets('the phone taken along: over after 3 minutes, not before', (tester) async {
      await leave(tester);
      transport.failure = Exception('unreachable');
      transport.states.add(TransportState.failed);
      await pass(tester, 175);
      expect(ended, 0);
      await pass(tester, 10);
      expect(ended, greaterThan(0));
      manager.pause();
      expect(transport.video, isTrue); // for the next connection
      final before = (ended, transport.connects.length);
      await pass(tester, 60);
      expect((ended, transport.connects.length), before);
      await over(tester);
    });

    testWidgets('the car off: over after 3 minutes as well, the screen left alone', (tester) async {
      await leave(tester);
      state
        ..startFeed()
        ..applyDeviceState({'started': false});
      await pass(tester, 175);
      expect(state.feed, Feed.parked);
      expect(ended, 0);
      expect(screen, isEmpty);
      await pass(tester, 10);
      expect(ended, greaterThan(0));
      await over(tester);
    });

    testWidgets('another phone takes the live view: over at once', (tester) async {
      await leave(tester);
      transport.data.add('{"type": "disconnect", "data": "Another device has connected, closing this session."}');
      await pass(tester, 2);
      expect(ended, greaterThan(0));
      await over(tester);
    });

    testWidgets('the view asked for again: with the picture', (tester) async {
      await leave(tester);
      manager.reconnect();
      await tester.pump();
      await tester.pump();
      expect(transport.video, isTrue);
      expect(transport.connects.length, 2);
      await over(tester);
    });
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
