// looks for the device by its address: every one of the phone's own networks, for webrtcd's port
//
// mDNS (mdns_discovery.dart) often finds nothing on the phone's own hotspot, which is where the device is in the car: with
// another address than the last time it wasn't found at all, until its IP was typed in.

import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:opview/services/discovery.dart';
import 'package:opview/top/api/answers.dart';

const _delay = Duration(seconds: 3); // the last address and mDNS come first
const _interval = Duration(seconds: 15); // between two scans
const _connectTimeout = Duration(milliseconds: 500);
const _answerTimeout = Duration(seconds: 2);
const _atOnce = 64;
const _longestAnswer = 1024 * 1024; // the schema is some kB

// the cellular networks and VPNs: no device there, and their addresses are other people's
final _notLocal = RegExp(r'^(rmnet|ccmni|pdp_ip|v4-|clat|dummy|tun|utun|ppp|ipsec|wg|tap)');

/// the phone's own addresses on its local networks (WiFi, its hotspot, USB and Bluetooth tethering)
Future<List<String>> localAddresses() async {
  final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
  return [
    for (final i in interfaces)
      if (!_notLocal.hasMatch(i.name))
        for (final a in i.addresses) a.address,
  ];
}

/// the other addresses of the /24 networks the [own] ones are on, private ones only
List<String> neighbours(List<String> own) {
  final networks = <String>{};
  for (final address in own) {
    final bytes = InternetAddress.tryParse(address)?.rawAddress;
    if (bytes == null || bytes.length != 4) continue;
    final private = bytes[0] == 10 || bytes[0] == 172 && bytes[1] >= 16 && bytes[1] < 32 || bytes[0] == 192 && bytes[1] == 168;
    if (private) networks.add('${bytes[0]}.${bytes[1]}.${bytes[2]}');
  }
  return [
    for (final network in networks)
      for (var i = 1; i < 255; i++)
        if (!own.contains('$network.$i')) '$network.$i',
  ];
}

/// whether webrtcd is there: something listens on its port, and answers as it does. Nothing but this is asked
Future<bool> isDevice(String host, {int port = 5001}) async {
  try {
    final socket = await Socket.connect(host, port, timeout: _connectTimeout);
    socket.destroy();
  } catch (_) {
    return false;
  }
  final client = http.Client();
  try {
    final url = Uri(scheme: 'http', host: host, port: port, path: '/schema', queryParameters: {'services': 'carState'});
    final r = await client.getUpTo(_longestAnswer, url).timeout(_answerTimeout);
    return r.statusCode == 200 && r.body.contains('"carState"');
  } catch (_) {
    return false;
  } finally {
    client.close();
  }
}

class SubnetScanDiscovery implements Discovery {
  final Future<List<String>> Function() _addresses;
  final Future<bool> Function(String host) _probe;

  /// the parameters: tests
  SubnetScanDiscovery({Future<List<String>> Function()? addresses, Future<bool> Function(String host)? probe})
      : _addresses = addresses ?? localAddresses,
        _probe = probe ?? isDevice;

  final _devicesController = StreamController<DiscoveredDevice>.broadcast();
  Timer? _timer;
  int _run = 0; // one that was stopped goes no further

  @override
  Stream<DiscoveredDevice> get devices => _devicesController.stream;

  @override
  Future<void> start() async {
    _timer?.cancel();
    _scanIn(_delay, ++_run);
  }

  void _scanIn(Duration wait, int run) {
    _timer = Timer(wait, () async {
      try {
        await _scan(run);
      } catch (e) {
        debugPrint('[opview] scan failed: $e');
      }
      if (run == _run) _scanIn(_interval, run);
    });
  }

  Future<void> _scan(int run) async {
    final hosts = neighbours(await _addresses()).iterator;
    Future<void> next() async {
      while (run == _run && hosts.moveNext()) {
        final host = hosts.current;
        if (!await _probe(host) || run != _run) continue;
        debugPrint('[opview] found webrtcd at $host');
        _devicesController.add(DiscoveredDevice(host: host, displayName: host));
      }
    }

    await Future.wait([for (var i = 0; i < _atOnce; i++) next()]);
  }

  @override
  Future<void> stop() async {
    _run++;
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    stop();
    _devicesController.close();
  }
}
