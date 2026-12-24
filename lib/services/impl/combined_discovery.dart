// several ways to look for the device at once: whichever finds it first

import 'dart:async';
import 'package:opview/services/discovery.dart';

class CombinedDiscovery implements Discovery {
  final List<Discovery> _all;
  final _devicesController = StreamController<DiscoveredDevice>.broadcast();
  final _subs = <StreamSubscription<DiscoveredDevice>>[];

  CombinedDiscovery(this._all) {
    for (final d in _all) {
      _subs.add(d.devices.listen(_devicesController.add));
    }
  }

  @override
  Stream<DiscoveredDevice> get devices => _devicesController.stream;

  @override
  Future<void> start() => Future.wait([for (final d in _all) d.start()]);

  @override
  Future<void> stop() => Future.wait([for (final d in _all) d.stop()]);

  @override
  void dispose() {
    for (final sub in _subs) {
      sub.cancel();
    }
    for (final d in _all) {
      d.dispose();
    }
    _devicesController.close();
  }
}
