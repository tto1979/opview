// looking for the device: by mDNS, and by its address where that finds nothing (the phone's hotspot)

import 'dart:async';
import 'dart:io';
import 'package:bonsoir/bonsoir.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opview/services/discovery.dart';
import 'package:opview/services/impl/combined_discovery.dart';
import 'package:opview/services/impl/mdns_discovery.dart';
import 'package:opview/services/impl/subnet_scan_discovery.dart';
import 'fake_connection.dart';

/// Android's: it begins some time after start(), and stop() does nothing before that
class _Bonsoir extends Fake implements BonsoirDiscovery {
  final events = StreamController<BonsoirDiscoveryEvent>.broadcast();
  final initialized = Completer<void>();
  final calls = <String>[];
  bool running = false;

  @override
  Stream<BonsoirDiscoveryEvent>? get eventStream => events.stream;

  @override
  Future<void> initialize() => initialized.future;

  @override
  Future<void> start() async => calls.add('start');

  @override
  Future<void> stop() async {
    calls.add('stop');
    running = false;
  }

  void begins() {
    running = true;
    events.add(const BonsoirDiscoveryStartedEvent());
  }

  void finds(String host, {String name = 'comma SSH - tizi - [comma-abc]'}) => events
      .add(BonsoirDiscoveryServiceResolvedEvent(service: BonsoirService.ignoreNorms(name: name, type: '_ssh._tcp', host: host, port: 22)));
}

void main() {
  test("the other addresses of the phone's local networks", () {
    final one = neighbours(['192.168.43.1']);
    expect(one.length, 253);
    expect(one.first, '192.168.43.2');
    expect(one.last, '192.168.43.254');
    // WiFi and the hotspot at once; two addresses on one network
    final two = neighbours(['192.168.43.1', '10.1.2.30', '192.168.43.9']);
    expect(two.length, 252 + 253);
    expect(two, isNot(contains('192.168.43.9')));
    expect(neighbours(['172.20.10.1']).length, 253); // an iPhone's hotspot
    // not the internet's, a carrier's, link-local or IPv6
    expect(neighbours(['8.8.8.8', '100.64.1.2', '172.32.0.1', '169.254.1.1', '192.169.1.1', 'fe80::1', '']), isEmpty);
  });

  testWidgets('after a while, and again until it is stopped', (tester) async {
    final probed = <String>[];
    final found = <String>[];
    var there = <String>{};
    final discovery = SubnetScanDiscovery(
      addresses: () async => ['192.168.43.1'],
      probe: (host) async {
        probed.add(host);
        return there.contains(host);
      },
    );
    discovery.devices.listen((d) => found.add(d.host));
    await discovery.start();
    await tester.pump(const Duration(seconds: 2)); // the last address and mDNS first
    expect(probed, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(probed.toSet().length, 253);
    expect(probed.length, 253);
    expect(found, isEmpty);
    there = {'192.168.43.77'}; // started by now
    await tester.pump(const Duration(seconds: 14));
    expect(probed.length, 253);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(found, ['192.168.43.77']);
    await discovery.stop();
    await tester.pump(const Duration(seconds: 60));
    expect(probed.length, 2 * 253);
    // and again
    await discovery.start();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(found.length, 2);
    discovery.dispose();
  });

  group('mDNS', () {
    late List<_Bonsoir> made;
    late List<String> found;
    late MdnsDiscovery discovery;

    setUp(() {
      made = [];
      found = [];
      discovery = MdnsDiscovery(make: () {
        made.add(_Bonsoir());
        return made.last;
      });
      discovery.devices.listen((d) => found.add('${d.displayName} ${d.host}'));
    });

    test('finds the devices, until it is stopped', () async {
      final starting = discovery.start();
      made.single.initialized.complete();
      await starting;
      made.single
        ..begins()
        ..finds('192.168.43.9', name: 'a printer')
        ..finds('192.168.43.1');
      await pumpEventQueue();
      expect(found, ['comma-abc 192.168.43.1']);
      await discovery.stop();
      made.single.finds('192.168.43.2');
      await pumpEventQueue();
      expect((made.single.running, found.length, made.single.events.hasListener), (false, 1, false));
      discovery.dispose();
    });

    test('stopped before it started: it does not', () async {
      final starting = discovery.start();
      await discovery.stop(); // the app was left just then
      made.single.initialized.complete();
      await starting;
      expect(made.single.calls, isNot(contains('start')));
      expect(made.single.events.hasListener, isFalse);
      discovery.dispose();
    });

    test('stopped before it began: stopped when it has', () async {
      final starting = discovery.start();
      made.single.initialized.complete();
      await starting;
      await discovery.stop();
      made.single.finds('192.168.43.1');
      made.single.begins();
      await pumpEventQueue();
      expect(found, isEmpty);
      expect((made.single.running, made.single.events.hasListener), (false, false));
      discovery.dispose();
    });

    test('started again meanwhile: the newer one alone', () async {
      final first = discovery.start(), second = discovery.start();
      for (final m in made) {
        m.initialized.complete();
      }
      await Future.wait([first, second]);
      expect([for (final m in made) m.calls.contains('start')], [false, true]);
      made.last
        ..begins()
        ..finds('192.168.43.1');
      await pumpEventQueue();
      expect(found, ['comma-abc 192.168.43.1']);
      discovery.dispose();
      await pumpEventQueue();
      expect(made.last.running, isFalse);
    });
  });

  testWidgets('stopped during a scan: it goes no further', (tester) async {
    final waiting = <Completer<bool>>[];
    final found = <String>[];
    final discovery = SubnetScanDiscovery(
      addresses: () async => ['192.168.43.1'],
      probe: (host) {
        waiting.add(Completer<bool>());
        return waiting.last.future;
      },
    );
    discovery.devices.listen((d) => found.add(d.host));
    await discovery.start();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(waiting.length, 64); // at once
    await discovery.stop();
    for (final w in [...waiting]) {
      w.complete(true);
    }
    await tester.pump();
    expect(waiting.length, 64);
    expect(found, isEmpty);
    await tester.pump(const Duration(seconds: 60));
    expect(waiting.length, 64);
    discovery.dispose();
  });

  testWidgets('no networks, or they cannot be read: tried again', (tester) async {
    var asked = 0;
    final discovery = SubnetScanDiscovery(addresses: () async {
      if (++asked == 1) throw const OSError('no');
      return [];
    });
    await discovery.start();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(asked, 2);
    discovery.dispose();
  });

  test('a device is what answers as webrtcd', () async {
    final fake = HttpOverrides.current; // flutter_test's, that answers 400 to everything
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = fake);
    Future<bool> served(String? body, {int status = 200}) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        expect(request.uri.toString(), '/schema?services=carState');
        request.response
          ..statusCode = status
          ..write(body)
          ..close();
      });
      try {
        return await isDevice('127.0.0.1', port: server.port);
      } finally {
        await server.close(force: true);
      }
    }

    expect(await served('{"carState": {"vEgo": "float32"}}'), isTrue);
    expect(await served('<html>a router</html>'), isFalse);
    expect(await served('{"error": "opview is off"}', status: 403), isFalse);
    expect(await served('no "carState" here', status: 404), isFalse);
    final gone = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = gone.port;
    await gone.close();
    expect(await isDevice('127.0.0.1', port: port), isFalse);
  });

  testWidgets('both ways at once: whichever finds it', (tester) async {
    final a = FakeDiscovery(), b = FakeDiscovery();
    final both = CombinedDiscovery([a, b]);
    final found = <String>[];
    both.devices.listen((d) => found.add(d.host));
    await both.start();
    expect([a.looking, b.looking], [true, true]);
    b.found.add(DiscoveredDevice(host: 'b', displayName: 'b'));
    a.found.add(DiscoveredDevice(host: 'a', displayName: 'a'));
    await tester.pump();
    expect(found, ['b', 'a']);
    await both.stop();
    expect([a.looking, b.looking], [false, false]);
    both.dispose();
  });
}
