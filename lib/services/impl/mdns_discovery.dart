// mDNS discovery implementation
// Finds comma devices via _ssh._tcp service

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:bonsoir/bonsoir.dart';
import 'package:opview/services/discovery.dart';

// bonsoir expects NO trailing dot
const _serviceType = '_ssh._tcp';
const _servicePrefix = 'comma SSH';
final _bracketRegex = RegExp(r'\[(.*?)\]');

/// one search. Android begins it in its own time, and stopping it before that does nothing there: it's stopped again once it has begun
class _Search {
  final BonsoirDiscovery discovery;
  StreamSubscription? _events;
  bool _begun = false;
  bool stopped = false;

  _Search(this.discovery);

  Future<void> start(void Function(BonsoirDiscoveryEvent event) onEvent) async {
    try {
      await discovery.initialize();
      if (stopped) return await stop(); // it was too early for that
      _events = discovery.eventStream?.listen((event) {
        if (event is BonsoirDiscoveryStartedEvent) {
          _begun = true;
          if (stopped) stop();
        } else if (!stopped) {
          onEvent(event);
        }
      }, onError: (Object e) => debugPrint('[opview] discovery error: $e'));
      await discovery.start();
      debugPrint('[opview] discovery started (type: $_serviceType)');
    } catch (e) {
      debugPrint('[opview] discovery failed to start: $e');
    }
  }

  Future<void> stop() async {
    stopped = true;
    if (_begun) _events?.cancel();
    try {
      await discovery.stop();
    } catch (e) {
      debugPrint('[opview] discovery stop error: $e');
    }
  }
}

class MdnsDiscovery implements Discovery {
  final BonsoirDiscovery Function() _make;

  /// the parameter: tests
  MdnsDiscovery({BonsoirDiscovery Function()? make}) : _make = make ?? (() => BonsoirDiscovery(type: _serviceType));

  _Search? _search;
  final _devicesController = StreamController<DiscoveredDevice>.broadcast();

  @override
  Stream<DiscoveredDevice> get devices => _devicesController.stream;

  @override
  Future<void> start() async {
    unawaited(stop()); // clean up any previous discovery
    final search = _search = _Search(_make());
    await search.start((event) => _onEvent(event, search.discovery));
  }

  void _onEvent(BonsoirDiscoveryEvent event, BonsoirDiscovery discovery) {
    if (event is BonsoirDiscoveryServiceFoundEvent) {
      final service = event.service;
      if (!service.name.startsWith(_servicePrefix)) return;
      debugPrint('[opview] found service: ${service.name}, resolving...');
      service.resolve(discovery.serviceResolver);
    } else if (event is BonsoirDiscoveryServiceResolvedEvent) {
      final service = event.service;
      if (!service.name.startsWith(_servicePrefix)) return;

      final host = service.host;
      if (host == null || host.isEmpty) return;

      debugPrint('[opview] resolved: ${service.name} → $host:${service.port}');
      _devicesController.add(DiscoveredDevice(
        displayName: _extractDisplayName(service.name, host),
        host: host,
        deviceId: _extractDeviceId(service.name),
      ));
    }
  }

  @override
  Future<void> stop() async {
    final search = _search;
    _search = null;
    await search?.stop();
  }

  @override
  void dispose() {
    stop();
    _devicesController.close();
  }
}

/// Extract name from brackets: "comma SSH - tici - [comma-xxx]" → "comma-xxx"
String _extractDisplayName(String serviceName, String fallback) {
  final match = _bracketRegex.firstMatch(serviceName);
  return match?.group(1) ?? fallback;
}

/// Extract device ID from service name
String? _extractDeviceId(String serviceName) {
  final match = _bracketRegex.firstMatch(serviceName);
  return match?.group(1);
}
