// live view on a TOP device: asks /api/init (port 5001, no pairing) whether to draw TOP's HUD,
// with the device's display settings, and adds the TOP messages to the stream request

import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/top/api/answers.dart';
import 'package:opview/top/api/device_api.dart' show KeptPairing, PairingStore, pairingKey, proofOf, tokenHeader;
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

  /// from the last check: whether /stream needs the device's pairing code (its OpviewStreamPairing, not in TOP versions
  /// before it), and the dongle id the code is kept under
  bool streamPairing = false;
  String dongleId = '';

  /// from the last check: what's kept of this device here, for it to have if it's the same one
  KeptPairing kept = const KeptPairing();

  /// from the last check: the device changes the camera on the same connection, and says when it did (not in TOP versions
  /// before it, and other devices)
  bool cameraSwitch = false;

  /// a TOP device answered with the car off, and its TOP's version: with every look at it
  void Function(String host, String version)? onParked;

  TopLive(this.uiState, {http.Client? client, Lookup lookup = lookUp})
      : _client = client ?? http.Client(),
        _lookup = lookup;

  /// before connecting: TOP or not, which messages to ask for
  Future<void> check(String host) async {
    final nonce = newNonce();
    final top = await _fetchTop(host, nonce: nonce);
    kept = top == null ? const KeptPairing() : await _keptOf(host, top, nonce);
    applyTopHud(uiState, top == null ? null : _hud(top));
    extraBridgeServices = top != null ? topBridgeServices : const [];
    streamPairing = top?['stream_pairing'] == true;
    dongleId = '${top?['dongle_id'] ?? ''}';
    cameraSwitch = top?['camera_switch'] == true;
  }

  Future<KeptPairing> _keptOf(String host, Map<String, dynamic> top, String nonce) => PairingStore.forDevice(
      pairingKey('${top['dongle_id'] ?? ''}', host), Answerer(host: host, nonce: nonce, proof: proofOf(top)),
      lookup: _lookup);

  /// whether the device there is one this phone was paired with. Nothing of the last check changes
  Future<bool> isPaired(String host) async {
    final nonce = newNonce();
    final top = await _fetchTop(host, nonce: nonce, parked: false);
    return top != null && (await _keptOf(host, top, nonce)).code != null;
  }

  /// the live view goes with the code kept for the device, from before it had a key: asks for it, to know the device by from now on
  Future<void> keepKey(String host, String device, String code) async {
    final nonce = newNonce();
    final top = await _fetchTop(host, nonce: nonce, parked: false);
    if (top == null || proofOf(top) == null) return; // an older TOP
    try {
      final r = await _client
          .getUpTo(_longestInit, Uri(scheme: 'http', host: host, port: 5001, path: '/api/device_key'), headers: {tokenHeader: code})
          .timeout(_initTimeout);
      final data = r.statusCode == 200 ? jsonDecode(utf8.decode(r.bodyBytes)) : null;
      final key = data is Map ? '${data['key']}' : '';
      if (await Answerer(host: host, nonce: nonce, proof: proofOf(top)).provenWith(key, lookup: _lookup) == null) return;
      if (await PairingStore.load(device) == code) await PairingStore.saveKey(device, key); // not paired anew meanwhile
    } catch (_) {
      // with the next connection
    }
  }

  /// while connected: display settings changed on the device show up within a few seconds
  void start(String host) {
    stop();
    if (!uiState.top.isTop) return;
    _timer = Timer.periodic(_refreshInterval, (_) async {
      final hud = await fetchHud(host);
      if (hud != null) applyTopHud(uiState, hud);
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// top.hud of a TOP device ({} from TOP versions before it), null otherwise
  Future<Map<String, dynamic>?> fetchHud(String host) async {
    final top = await _fetchTop(host);
    return top == null ? null : _hud(top);
  }

  static Map<String, dynamic> _hud(Map<String, dynamic> top) {
    final hud = top['hud'];
    return hud is Map ? hud.cast<String, dynamic>() : <String, dynamic>{};
  }

  /// top of a TOP device's /api/init, null otherwise. [parked]: with the car off, onParked is told
  Future<Map<String, dynamic>?> _fetchTop(String host, {String? nonce, bool parked = true}) async {
    try {
      final url = Uri(scheme: 'http', host: host, port: 5001, path: '/api/init', queryParameters: nonce == null ? null : {'nonce': nonce});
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
