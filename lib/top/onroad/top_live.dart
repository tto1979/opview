// live view on a TOP device: asks /api/init (port 5001, no pairing) whether to draw TOP's HUD,
// with the device's display settings, and adds the TOP messages to the stream request

import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/top/api/answers.dart';
import 'package:opview/top/api/device_api.dart' show KeptPairing, PairingStore, dongleIdOf, pairingKey, proofOf;
import 'package:opview/top/api/device_identity.dart';

/// the TOP messages the HUD draws from: asked from TOP devices only, dragonpilot's webrtcd has none of them.
/// navInstruction: the navigation card (navd, on TOP devices with navigation on). freewayTrafficTOP: the traffic ahead on Taiwan's
/// freeways, with its setting on; a TOP version before it leaves it out
const topBridgeServices = [
  'longitudinalPlanTOP',
  'liveMapDataTOP',
  'topControlsState',
  'carControl',
  'navInstruction',
  'freewayTrafficTOP',
];

/// added to the next /stream request (webrtcd_api.dart)
List<String> extraBridgeServices = const [];

const _initTimeout = Duration(seconds: 2);
const _refreshInterval = Duration(seconds: 10);
const _longestInit = 256 * 1024;

/// [hud]: the device's top.hud, null for a device that isn't TOP (stock HUD)
void applyTopHud(UIState state, Map<String, dynamic>? hud) {
  final top = state.top;
  top.isTop = hud != null;
  if (hud == null) return;
  bool on(String key, bool or) {
    final value = hud[key];
    return value is bool ? value : or;
  }

  state.isMetric = on('is_metric', state.isMetric);
  top.isMetric = state.isMetric;
  top.speedLimitMode = intOf(hud['speed_limit_mode']) ?? top.speedLimitMode;
  top.speedLimitSignAlways = hud['speed_limit_sign'] != 'cameras';
  top.timSignals = on('tim_signals', top.timSignals);
  top.personalityWheel = on('personality_wheel', top.personalityWheel);
  top.longControl = on('long_control', true);
}

class TopLive {
  final UIState uiState;
  final http.Client _client;
  final Lookup _lookup;
  Timer? _timer;
  int _run = 0;

  /// from the last check: whether /stream needs the device's pairing code (its OpviewStreamPairing, not in TOP versions
  /// before it), and the dongle id the code is kept under
  bool streamPairing = false;
  String dongleId = '';

  /// from the last check: what's kept of this device here, for it to have if it's the same one
  KeptPairing kept = const KeptPairing();

  /// from the last check: the device changes the camera on the same connection, and says when it did (not in TOP versions
  /// before it, and other devices)
  bool cameraSwitch = false;

  /// from the last check: the device stops sending its pictures and starts again on the same connection (not in TOP
  /// versions before it, and other devices)
  bool livePicture = false;

  /// a TOP device answered with the car off, and its TOP's version: with every look at it
  void Function(String host, String version)? onParked;

  TopLive(this.uiState, {http.Client? client, Lookup lookup = lookUp})
      : _client = client ?? http.Client(),
        _lookup = lookup;

  /// from the last check: where the device is, for all that goes to it from then on (addressesOf)
  String address = '';

  /// before connecting: TOP or not, which messages to ask for
  Future<void> check(String host) async {
    final run = ++_run;
    void newest() {
      if (run != _run) throw Exception('$host: asked again meanwhile'); // that one's answer counts
    }

    final addresses = await addressesOf(host, _lookup);
    if (addresses == null || addresses.isEmpty) throw Exception('$host is not on this network');
    final nonce = newNonce();
    var at = addresses.first;
    Map<String, dynamic>? top;
    for (final a in addresses) {
      top = await _fetchTop(host, a, nonce: nonce);
      if (top == null) continue;
      at = a;
      break;
    }
    final paired = top == null ? const KeptPairing() : await _keptOf(host, at, top, nonce);
    newest();
    address = at;
    kept = paired;
    applyTopHud(uiState, top == null ? null : _hud(top));
    extraBridgeServices = top != null ? topBridgeServices : const [];
    streamPairing = top?['stream_pairing'] == true;
    dongleId = dongleIdOf(top?['dongle_id']);
    cameraSwitch = top?['camera_switch'] == true;
    livePicture = top?['live_picture'] == true;
  }

  Future<KeptPairing> _keptOf(String host, String address, Map<String, dynamic> top, String nonce) => PairingStore.forDevice(
      pairingKey(dongleIdOf(top['dongle_id']), host), Answerer(address: address, nonce: nonce, proof: proofOf(top)));

  /// whether the device there is one this phone was paired with. Nothing of the last check changes
  Future<bool> isPaired(String host) async {
    final nonce = newNonce();
    for (final a in await addressesOf(host, _lookup) ?? const <String>[]) {
      final top = await _fetchTop(host, a, nonce: nonce, parked: false);
      if (top != null) return (await _keptOf(host, a, top, nonce)).code != null;
    }
    return false;
  }

  /// while connected: display settings changed on the device show up within a few seconds
  void start(String host) {
    stop();
    if (!uiState.top.isTop) return;
    final at = address;
    _timer = Timer.periodic(_refreshInterval, (timer) async {
      final hud = await fetchHud(host, at);
      if (hud != null && timer == _timer) applyTopHud(uiState, hud); // else: of the last connection
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// top.hud of a TOP device ({} from TOP versions before it), null otherwise
  Future<Map<String, dynamic>?> fetchHud(String host, String address) async {
    final top = await _fetchTop(host, address);
    return top == null ? null : _hud(top);
  }

  static Map<String, dynamic> _hud(Map<String, dynamic> top) {
    final hud = top['hud'];
    return hud is Map ? hud.cast<String, dynamic>() : <String, dynamic>{};
  }

  /// top of a TOP device's /api/init, null otherwise: of [host]'s, at its [address]. [parked]: with the car off, onParked is told
  Future<Map<String, dynamic>?> _fetchTop(String host, String address, {String? nonce, bool parked = true}) async {
    try {
      final url = Uri(scheme: 'http', host: address, port: 5001, path: '/api/init', queryParameters: nonce == null ? null : {'nonce': nonce});
      final r = await _client.getUpTo(_longestInit, url).timeout(_initTimeout);
      if (r.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(r.bodyBytes));
      final top = data is Map ? data['top'] : null;
      if (top is! Map) return null;
      if (parked && data['isOffroad'] == true) onParked?.call(host, '${top['version'] ?? ''}');
      return top.cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  void dispose() {
    stop();
    _client.close();
  }
}
