// UI state — the single source of truth
// ported from openpilot selfdrive/ui/ui_state.py
//
// one ChangeNotifier, fed by telemetry parser.
// data-driven refresh: notifyListeners on modelV2 arrival.

import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:opview/top/api/answers.dart' show listOf, numberOf;
import 'package:opview/top/onroad/freeway_notices.dart';
import 'package:opview/top/onroad/stop_go.dart';
import 'package:opview/top/onroad/top_state.dart';
import 'package:opview/top/services/reminders.dart';

// -- constants --

const uiBorderSize = 30;
const setSpeedNA = 255;
const kmToMile = 0.621371;
const msToKph = 3.6;
const msToMph = 2.23694;

// -- engagement status (matches ui_state.py UIStatus) --

enum UIStatus { disengaged, engaged, override_ }

// -- what there is to show while connected --

enum Feed {
  live,
  waiting, // connected, and no driving data (openpilot starting, or stopped)
  parked, // the car is off: the device stays reachable, the last speed and picture would stay on the screen for good
}

/// s without any one of the driving data (modelV2, carState, selfdriveState: 20 Hz and more) until what's on the screen
/// isn't taken for now any more: with one of them stopped, the last speed, or engaged, stayed as if it were now's
const feedTimeout = 3.0;

// -- state --

// a message that isn't as it should be: what's wrong in it is as if it weren't there, and the rest of it counts
String _text(Object? v) => v is String ? v : '';
Map<String, dynamic>? _map(Object? v) => v is Map<String, dynamic> ? v : null;

class UIState extends ChangeNotifier {
  // engagement
  UIStatus status = UIStatus.disengaged;
  bool started = false;

  // carState
  double vEgo = 0.0;
  double vEgoCluster = 0.0;
  double vCruiseCluster = 0.0;
  bool vEgoClusterSeen = false;
  bool standstill = false;
  bool gasPressed = false;
  String gearShifter = '';

  // selfdriveState
  bool enabled = false;
  bool experimentalMode = false;
  String alertText1 = '';
  String alertText2 = '';
  int alertSize = 0;     // 0=none, 1=small, 2=mid, 3=full
  int alertStatus = 0;   // 0=normal, 1=userPrompt, 2=critical
  String openpilotState = '';

  // controlsState
  double vCruiseDEPRECATED = 0.0;

  // modelV2 — raw lists from cereal
  List<double> pathX = [];
  List<double> pathY = [];
  List<double> pathZ = [];
  List<List<double>> laneLineX = [[], [], [], []];
  List<List<double>> laneLineY = [[], [], [], []];
  List<List<double>> laneLineZ = [[], [], [], []];
  List<double> laneLineProbs = [0, 0, 0, 0];
  List<List<double>> roadEdgeX = [[], []];
  List<List<double>> roadEdgeY = [[], []];
  List<List<double>> roadEdgeZ = [[], []];
  List<double> roadEdgeStds = [0, 0];
  List<double> accelerationX = [];

  // liveCalibration
  List<double> rpyCalib = [];
  List<double> wideFromDeviceEuler = [];
  String calStatus = '';
  List<double> calibHeight = [];

  // radarState
  Map<String, dynamic>? leadOne;
  Map<String, dynamic>? leadTwo;

  // longitudinalPlan
  bool allowThrottle = true;

  // throttle blend — smooth fade between throttle/no-throttle path colors
  // first-order filter: tau=0.25s, updated at modelV2 rate (~20Hz)
  double throttleBlend = 1.0; // 1.0 = full throttle colors, 0.0 = no-throttle

  // deviceState / roadCameraState — for camera intrinsics lookup
  String deviceType = '';
  String sensor = '';

  // is_metric (default true, like stock)
  bool isMetric = true;

  // active camera: 'road' or 'wideRoad' (switches on experimental mode)
  String streamType = 'road';

  // TOP device: TOP's HUD state (lib/top/onroad)
  final TopState top = TopState();

  // TOP: standing at a light or in a jam, and when to go. onReminder: once for each
  StopGo stopGo = StopGo();
  void Function(Reminder reminder)? onReminder;

  // TOP: what's ahead on the freeway, told. onFreewayNotice: once for each
  FreewayNotices freewayNotices = FreewayNotices();
  void Function(FreewayNotice notice)? onFreewayNotice;

  // connection state — drives "Connecting..." overlay + screen wake lock
  bool isConnected = false;

  Feed feed = Feed.live;
  double? _connectedAt;
  double? _modelAt;
  double? _carAt;
  double? _selfdriveAt;
  bool? _deviceStarted; // deviceState's, not `started` (selfdriveState sets that too)

  /// connected: a moment for the first data to come
  void startFeed([double? now]) {
    feed = Feed.live;
    _connectedAt = now ?? topNow();
    _modelAt = _carAt = _selfdriveAt = null;
    _deviceStarted = null;
  }

  /// true when it changed
  bool updateFeed([double? now]) {
    final connected = _connectedAt;
    if (connected == null) return false; // never was
    final since = [_modelAt, _carAt, _selfdriveAt].map((at) => at ?? connected).reduce(min); // the oldest one's
    final off = _deviceStarted == false;
    final Feed next;
    if (off && _modelAt == null) {
      next = Feed.parked; // since it connected
    } else if ((now ?? topNow()) - since < feedTimeout) {
      next = Feed.live;
    } else {
      next = off ? Feed.parked : Feed.waiting;
    }
    if (next == feed) return false;
    feed = next;
    return true;
  }

  // rolling status log shown on the connecting overlay (newest last)
  final List<String> connectionLog = [];
  static const _maxLogLines = 8;

  /// the car's speed and openpilot's state came since it connected: until then they are the last connection's, or 0
  bool get stateReceived => _carAt != null && _selfdriveAt != null;

  /// another phone has the live view now: not connecting, until it's asked for here
  bool watchedElsewhere = false;

  void addConnectionStatus(String msg) {
    connectionLog.add(msg);
    if (connectionLog.length > _maxLogLines) connectionLog.removeAt(0);
  }

  /// monotonic version counter — incremented on each notify.
  /// used by painters to detect state changes in shouldRepaint.
  int version = 0;

  /// notify listeners and bump version
  void _notify() {
    version++;
    notifyListeners();
  }

  /// force immediate notify (for connection state changes)
  void notifyNow() {
    _notify();
  }

  // -- apply methods: one per cereal service --

  void applyCarState(Map<String, dynamic> data) {
    vEgo = numberOf(data['vEgo'])?.toDouble() ?? 0.0;
    vEgoCluster = numberOf(data['vEgoCluster'])?.toDouble() ?? 0.0;
    vCruiseCluster = numberOf(data['vCruiseCluster'])?.toDouble() ?? 0.0;
    if (!vEgoClusterSeen && vEgoCluster != 0.0) vEgoClusterSeen = true;
    standstill = data['standstill'] == true;
    gasPressed = data['gasPressed'] == true;
    gearShifter = '${data['gearShifter'] ?? ''}';
    _carAt = topNow();
    // no notify — picked up on next modelV2
  }

  void applySelfdriveState(Map<String, dynamic> data) {
    enabled = data['enabled'] == true;
    experimentalMode = data['experimentalMode'] == true;
    alertText1 = _text(data['alertText1']);
    alertText2 = _text(data['alertText2']);
    alertSize = _alertSizeFromString(data['alertSize']);
    alertStatus = _alertStatusFromString(data['alertStatus']);
    openpilotState = _text(data['state']);
    _selfdriveAt = topNow();

    // update engagement status
    started = true;
    if (openpilotState == 'preEnabled' || openpilotState == 'overriding') {
      status = UIStatus.override_;
    } else {
      status = enabled ? UIStatus.engaged : UIStatus.disengaged;
    }
    // no notify — picked up on next modelV2
  }

  void applyControlsState(Map<String, dynamic> data) {
    vCruiseDEPRECATED = numberOf(data['vCruiseDEPRECATED'])?.toDouble() ?? 0.0;
    // no notify — picked up on next modelV2
  }

  void applyModelV2(Map<String, dynamic> data) {
    _modelAt = topNow();
    updateFeed();
    _fillDoubles(pathX, _map(data['position'])?['x']);
    _fillDoubles(pathY, _map(data['position'])?['y']);
    _fillDoubles(pathZ, _map(data['position'])?['z']);

    final lanes = listOf(data['laneLines']);
    for (int i = 0; i < 4 && i < lanes.length; i++) {
      _fillDoubles(laneLineX[i], _map(lanes[i])?['x']);
      _fillDoubles(laneLineY[i], _map(lanes[i])?['y']);
      _fillDoubles(laneLineZ[i], _map(lanes[i])?['z']);
    }
    _fillDoublesFixed(laneLineProbs, data['laneLineProbs'], 4);

    final edges = listOf(data['roadEdges']);
    for (int i = 0; i < 2 && i < edges.length; i++) {
      _fillDoubles(roadEdgeX[i], _map(edges[i])?['x']);
      _fillDoubles(roadEdgeY[i], _map(edges[i])?['y']);
      _fillDoubles(roadEdgeZ[i], _map(edges[i])?['z']);
    }
    _fillDoublesFixed(roadEdgeStds, data['roadEdgeStds'], 2);
    _fillDoubles(accelerationX, _map(data['acceleration'])?['x']);

    // smooth throttle blend: first-order filter (tau=0.25s at ~20Hz → k≈0.167)
    const k = 0.167; // dt / (tau + dt) = 0.05 / (0.25 + 0.05)
    final target = allowThrottle ? 1.0 : 0.0;
    throttleBlend = throttleBlend + k * (target - throttleBlend);

    _updateStopGo();
    top.expire();
    _notify();  // data-driven: render on modelV2 arrival
  }

  void _updateStopGo() {
    if (!stateReceived || feed != Feed.live) return; // else some of it is the last connection's, or old
    final reminder = stopGo.update(
      topNow(),
      standstill: standstill,
      gear: gearShifter,
      gas: gasPressed,
      enabled: enabled,
      lead: leadPresent(leadOne) ? numberOf(leadOne!['dRel'])?.toDouble() : null,
      pathEnd: pathX.isEmpty ? 0 : pathX.last,
      speedAhead: speedIn6s(pathX),
    );
    if (reminder != null) onReminder?.call(reminder);
  }

  void applyFreewayTraffic(Map<String, dynamic> data, {bool valid = true, double? now}) {
    final at = now ?? topNow();
    top.applyFreewayTrafficTOP(data, valid: valid, now: at);
    if (!stateReceived || feed != Feed.live) return; // its speed may be the last connection's
    final notice = freewayNotices.update(at, top.freewayPlace, top.freewayItems,
        speed: vEgo * 3.6,
        voice: Reminders.instance.speaks,
        drops: Reminders.instance.drops,
        busy: alertSize != 0,
        metric: isMetric);
    if (notice != null) onFreewayNotice?.call(notice);
  }

  void applyLiveCalibration(Map<String, dynamic> data) {
    _fillDoubles(rpyCalib, data['rpyCalib']);
    _fillDoubles(wideFromDeviceEuler, data['wideFromDeviceEuler']);
    calStatus = _text(data['calStatus']);
    _fillDoubles(calibHeight, data['height']);
    // no notify — picked up on next modelV2
  }

  void applyRadarState(Map<String, dynamic> data) {
    leadOne = _map(data['leadOne']);
    leadTwo = _map(data['leadTwo']);
    // no notify — picked up on next modelV2
  }

  void applyLongitudinalPlan(Map<String, dynamic> data) {
    allowThrottle = data['allowThrottle'] != false;
    // no notify — picked up on next modelV2
  }

  void applyDeviceState(Map<String, dynamic> data) {
    deviceType = _text(data['deviceType']);
    final on = data['started'];
    _deviceStarted = on is bool ? on : null;
    started = _deviceStarted ?? started;
    // no notify — picked up on next modelV2
  }

  void applyRoadCameraState(Map<String, dynamic> data) {
    sensor = _text(data['sensor']);
    // no notify — picked up on next modelV2
  }

  // -- derived values --

  /// display speed in current unit (km/h or mph)
  double get displaySpeed {
    final v = vEgoClusterSeen ? vEgoCluster : vEgo;
    final conv = isMetric ? msToKph : msToMph;
    final s = v * conv;
    return s > 0 ? s : 0;
  }

  /// raw cruise speed in kph (before unit conversion)
  double get _rawSetSpeed => vCruiseCluster != 0.0 ? vCruiseCluster : vCruiseDEPRECATED;

  /// is cruise actively set
  bool get isCruiseSet => _rawSetSpeed > 0 && _rawSetSpeed < setSpeedNA;

  /// cruise set speed in current unit
  double get setSpeed {
    final s = _rawSetSpeed;
    if (!isCruiseSet) return s;
    return isMetric ? s : s * kmToMile;
  }

  /// is cruise available (not -1)
  bool get isCruiseAvailable => _rawSetSpeed != -1;

  // -- helpers --

  /// Clear [target] and refill from [source] — reuses the existing list.
  void _fillDoubles(List<double> target, dynamic source) {
    target.clear();
    if (source is List) {
      for (final e in source) {
        target.add(numberOf(e)?.toDouble() ?? 0.0);
      }
    }
  }

  /// Clear [target] and refill from [source], ensuring exactly [n] elements.
  void _fillDoublesFixed(List<double> target, dynamic source, int n) {
    target.clear();
    if (source is List) {
      for (int i = 0; i < n && i < source.length; i++) {
        target.add(numberOf(source[i])?.toDouble() ?? 0.0);
      }
    }
    while (target.length < n) {
      target.add(0.0);
    }
  }

  int _alertSizeFromString(dynamic v) {
    if (v is int) return v;
    if (v is String) {
      switch (v) {
        case 'none': return 0;
        case 'small': return 1;
        case 'mid': return 2;
        case 'full': return 3;
      }
    }
    return 0;
  }

  int _alertStatusFromString(dynamic v) {
    if (v is int) return v;
    if (v is String) {
      switch (v) {
        case 'normal': return 0;
        case 'userPrompt': return 1;
        case 'critical': return 2;
      }
    }
    return 0;
  }

}
