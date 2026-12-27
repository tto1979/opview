// TOP onroad state: speed limit, smart cruise control, blinkers / blind spot, brake lights,
// driving personality and ALKA, from the TOP messages the live view asks TOP devices for; the model's leads
// port of TOP's selfdrive/ui/onroad/top_state.py (+ the border indicators of augmented_road_view.py)

import 'package:opview/top/api/answers.dart' show numberOf;
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/freeway.dart';

const _msToKph = 3.6;
const _msToMph = 2.23694;
const _meterToFoot = 3.28084;
const _meterToMile = 0.000621371;
const _speedLimitAheadValidFrameThreshold = 5;
const _navStaleSeconds = 3.0; // navInstruction comes at 1 Hz
const _mapStaleSeconds = 3.0; // liveMapDataTOP at 5 Hz
const _planStaleSeconds = 3.0; // longitudinalPlanTOP at 20 Hz
const _freewayStaleSeconds = 5.0; // freewayTrafficTOP at 1 Hz

/// liveMapDataTOP.roadLevel: which of two roads one over the other the map has the car on. either: not known
const roadLevelNone = 'none';
const roadLevelSurface = 'surface';
const roadLevelElevated = 'elevated';
const roadLevelEither = 'either';

/// the acceleration personalities, in the order of the AccelPersonality setting's values (LongitudinalPlanTOP's enum). The
/// value after them, stock, isn't one: it's them off
const accelPersonalities = ['sport', 'normal', 'eco'];

/// speed limit modes (SpeedLimitMode param)
const speedLimitModeOff = 0;
const speedLimitModeWarning = 2;

final _clock = Stopwatch()..start();

/// monotonic seconds, for the blinking and the animations
double topNow() => topClock();

double Function() topClock = () => _clock.elapsedMicroseconds / 1e6; // set by the screenshots: the same moment each time

/// std::nearbyint / python's round(): halves to even, so 49.5 doesn't flicker between 49 and 50
int roundHalfEven(double v) {
  final f = v.floorToDouble();
  final diff = v - f;
  final fi = f.toInt();
  if (diff > 0.5) return fi + 1;
  if (diff < 0.5) return fi;
  return fi.isEven ? fi : fi + 1;
}

/// a radarState lead is there: 'present' since 0.11.2, 'status' before
bool leadPresent(Map<String, dynamic>? lead) => lead != null && (lead['present'] == true || lead['status'] == true);

/// blink at 1 Hz, on 60% of the time (top_state.py _pulse)
bool topPulse(double? since) => since != null && (topNow() - since) % 1.0 >= 0.4;

/// blinker / blind spot indicator on one side of the border (from dragonpilot)
class SideIndicator {
  static const blinkStd = 0.4; // s
  static const blinkFast = 0.2; // s, blinker towards a car in the blind spot

  bool show = false;
  bool blindSpotColor = false; // yellow, else green
  double _start = 0;

  void update(bool blinker, bool blindSpot, [double? now]) {
    final t = now ?? topNow();
    if (!blinker && !blindSpot) {
      show = false;
      _start = t;
      return;
    }
    if (blinker) {
      blindSpotColor = blindSpot;
      final period = blindSpot ? blinkFast : blinkStd;
      show = ((t - _start) / period).floor() % 2 == 1;
    } else {
      blindSpotColor = true;
      show = true;
    }
  }
}

/// a model lead (modelV2.leadsV3) now: probability, distance and lateral position (device frame, m), acceleration
class ModelLead {
  final double prob;
  final double x;
  final double y;
  final double a;
  final bool hasPosition;

  const ModelLead(this.prob, this.x, this.y, this.a, {this.hasPosition = true});
}

/// one lock-on box, smoothed between frames (top_model.dart)
class Lockon {
  double x = 0, y = 0, d = 0, a = 0;
  double lxt = 0, lxf = 0; // where the line to the top edge starts on the box and ends at the edge
  double lockOk = 0;
  double lastDrawn = -1;
}

/// the lead drawing's state between frames
class LeadDrawState {
  final lockon = [Lockon(), Lockon()];
  double aRel = 0; // the lead's acceleration, colors the lead speed
  double aRelColor = 0; // hysteresis
}

/// what was tapped on the live view (top_controls.dart), shown until the device says so too, or for [hold] when it doesn't
class Tapped<V> {
  static const hold = 2.0; // s, as the device's own experimental mode button

  V? _value;
  double _until = 0;
  int _count = 0;

  /// which one it is, for [isLast]
  int set(V value, [double? now]) {
    _value = value;
    _until = (now ?? topNow()) + hold;
    return ++_count;
  }

  /// nothing tapped after it
  bool isLast(int which) => which == _count;

  void clear() => _value = null;

  V show(V actual, [double? now]) {
    final value = _value;
    if (value == null) return actual;
    if (value == actual || (now ?? topNow()) >= _until) {
      _value = null;
      return actual;
    }
    return value;
  }

  bool get pending => _value != null;
}

double _d(dynamic v) => numberOf(v)?.toDouble() ?? 0.0;
bool _b(dynamic v) => v == true;
Map<String, dynamic> _m(dynamic v) => v is Map ? v.cast<String, dynamic>() : const {};

class TopState {
  /// a TOP device (its /api/init said so): draw TOP's HUD
  bool isTop = false;

  // the device's display settings (/api/init top.hud)
  bool isMetric = true;
  int speedLimitMode = 1;
  bool speedLimitSignAlways = true; // else only before a speed camera, where the cameras are known; TOP versions before it: always
  bool timSignals = true;
  bool personalityWheel = true;
  bool longControl = true; // openpilot has the gas and brake; taken as so from TOP versions that don't say

  // carState
  bool brakeLights = false;
  bool leftBlinker = false;
  bool rightBlinker = false;
  bool leftBlindspot = false;
  bool rightBlindspot = false;

  // selfdriveState
  bool engageable = true; // the experimental mode button is dimmed when not
  int personality = 1; // aggressive, standard, relaxed
  int? _lastPersonality;
  double personalityChangedAt = -100;

  // carControl
  bool longOverride = false;

  // topControlsState
  bool alkaActive = false;

  // longitudinalPlanTOP, speeds in m/s
  int? accelPersonality; // of accelPersonalities: the one it drives with (the setting, or the car's drive mode button), null: off
  double speedLimit = 0;
  double speedLimitLast = 0;
  double speedLimitOffset = 0;
  double speedLimitFinalLast = 0;
  bool speedLimitValid = false;
  bool speedLimitLastValid = false;
  String speedLimitSource = 'none'; // none, car, map
  String assistState = 'disabled'; // disabled, inactive, preActive, pending, adapting, active
  bool assistActive = false;
  double? preActiveSince;
  double planReceivedAt = -1; // not since it was last taken back
  bool sccVisionEnabled = false;
  bool sccVisionActive = false;
  double? sccVisionSince;
  bool sccMapEnabled = false;
  bool sccMapActive = false;
  double? sccMapSince;
  bool sccNavEnabled = false; // N-TSC, from the TOP versions with navigation
  bool sccNavActive = false;
  double? sccNavSince;

  // liveMapDataTOP
  String roadName = '';
  bool speedLimitAheadValid = false;
  double speedLimitAhead = 0; // m/s
  double speedLimitAheadDistance = 0; // m
  String roadLevel = roadLevelNone;
  bool roadLevelChosen = false; // by the driver, on the device or here
  double mapReceivedAt = -100;

  // liveMapDataTOP.speedCamera: the fixed speed camera ahead (Taiwan), until it's passed. None of it from TOP versions before it
  bool camerasKnown = false; // the device knows this place's: none ahead is none
  bool _cameraAhead = false;
  bool cameraAverage = false; // the start of 區間測速
  bool cameraMobile = false; // only a place where the police often put a mobile one: its limit may be 0, not known
  double cameraLimit = 0; // m/s
  double cameraDistance = 0; // m
  static const _stretchEnd = 100.0; // m: a camera at the end of a stretch isn't before it
  bool _stretch = false; // in 區間測速, from its start
  double stretchLimit = 0; // m/s
  double stretchAverage = 0; // m/s, 0 not known yet
  double stretchLeft = 0; // m

  // liveMapDataTOP.enforcement: the place ahead where cameras fine for something else than the speed (闖紅燈, 車距...)
  bool _ticketAhead = false;
  List<String> ticketKinds = const [];
  double ticketDistance = 0; // m
  static const _ticketTurn = 1.5; // s each of several is there

  double _aheadDistancePrev = 0;
  int _aheadValidFrame = 0;

  // navInstruction (navd: TOP devices with navigation on)
  bool navValid = false; // false without a route
  String navPrimary = '';
  String navSecondary = '';
  String navModifier = ''; // left, slight right, straight, ...
  double navManeuverDistance = 0; // m
  double navDistanceRemaining = 0; // m
  double navTimeRemaining = 0; // s
  double navReceivedAt = -100;

  // freewayTrafficTOP (TOP devices with the freeway traffic on, while driving)
  List<FreewayItem> _freeway = const [];
  FreewayPlace freewayPlace = const FreewayPlace('', false, 0);
  double freewayReceivedAt = -100;

  // tapped on the live view
  final tappedExperimental = Tapped<bool>();
  final tappedPersonality = Tapped<int>();
  final tappedAccel = Tapped<int>();
  final tappedLevel = Tapped<String>();

  // border indicators
  final leftIndicator = SideIndicator();
  final rightIndicator = SideIndicator();

  // modelV2 leads, for the lock-on boxes
  final modelLeads = <ModelLead>[];
  final leadDraw = LeadDrawState();

  // -- apply, one per message --

  void applyCarState(Map<String, dynamic> data) {
    brakeLights = _b(data['brakeLights']);
    leftBlinker = _b(data['leftBlinker']);
    rightBlinker = _b(data['rightBlinker']);
    leftBlindspot = _b(data['leftBlindspot']);
    rightBlindspot = _b(data['rightBlindspot']);
  }

  void applySelfdriveState(Map<String, dynamic> data) {
    engageable = _b(data['engageable']) || _b(data['enabled']);
    const names = {'aggressive': 0, 'standard': 1, 'relaxed': 2};
    final p = data['personality'];
    personality = (p is num ? p.toInt() : names[p]) ?? 1;
    if (personality < 0 || personality > 2) personality = 1;
    // the name shows for a few seconds after a change, and when going onroad
    if (_lastPersonality != personality) {
      _lastPersonality = personality;
      personalityChangedAt = topNow();
    }
  }

  void applyModelV2(Map<String, dynamic> data) {
    modelLeads.clear();
    final leads = data['leadsV3'];
    if (leads is! List) return;
    double first(dynamic v) => v is List && v.isNotEmpty ? _d(v[0]) : 0.0;
    for (final lead in leads) {
      final m = _m(lead);
      final x = m['x'], y = m['y'];
      final hasPosition = x is List && x.isNotEmpty && y is List && y.isNotEmpty;
      modelLeads.add(ModelLead(_d(m['prob']), first(x), first(y), first(m['a']), hasPosition: hasPosition));
    }
  }

  void applyCarControl(Map<String, dynamic> data) {
    longOverride = _b(_m(data['cruiseControl'])['override']);
  }

  void applyTopControlsState(Map<String, dynamic> data) {
    alkaActive = _b(data['alkaActive']);
  }

  void applyLongitudinalPlanTOP(Map<String, dynamic> data, {double? now}) {
    planReceivedAt = now ?? topNow();
    final accel = data['accelPersonality'];
    final index = accel is num ? accel.toInt() : accelPersonalities.indexOf('$accel');
    accelPersonality = index >= 0 && index < accelPersonalities.length ? index : null;

    final limit = _m(data['speedLimit']);
    final resolver = _m(limit['resolver']);
    final assist = _m(limit['assist']);
    speedLimit = _d(resolver['speedLimit']);
    speedLimitLast = _d(resolver['speedLimitLast']);
    speedLimitOffset = _d(resolver['speedLimitOffset']);
    speedLimitFinalLast = _d(resolver['speedLimitFinalLast']);
    speedLimitValid = _b(resolver['speedLimitValid']);
    speedLimitLastValid = _b(resolver['speedLimitLastValid']);
    speedLimitSource = '${resolver['source'] ?? 'none'}';
    assistState = '${assist['state'] ?? 'disabled'}';
    assistActive = _b(assist['active']);
    preActiveSince = assistState == 'preActive' ? (preActiveSince ?? topNow()) : null;

    final scc = _m(data['smartCruiseControl']);
    final vision = _m(scc['vision']);
    final map = _m(scc['map']);
    final nav = _m(scc['nav']);
    sccVisionEnabled = _b(vision['enabled']);
    sccVisionActive = _b(vision['active']);
    sccVisionSince = sccVisionActive ? (sccVisionSince ?? topNow()) : null;
    sccMapEnabled = _b(map['enabled']);
    sccMapActive = _b(map['active']);
    sccMapSince = sccMapActive ? (sccMapSince ?? topNow()) : null;
    sccNavEnabled = _b(nav['enabled']);
    sccNavActive = _b(nav['active']);
    sccNavSince = sccNavActive ? (sccNavSince ?? topNow()) : null;
  }

  /// what the device stopped sending isn't so any more, as on its own screens: before each drawing
  void expire([double? now]) {
    final t = now ?? topNow();
    if (!_mapComes(t)) {
      roadName = '';
      speedLimitAheadValid = false;
    }
    if (planReceivedAt >= 0 && t - planReceivedAt >= _planStaleSeconds) {
      applyLongitudinalPlanTOP(const {});
      planReceivedAt = -1;
    }
  }

  void applyLiveMapDataTOP(Map<String, dynamic> data, {double? now}) {
    mapReceivedAt = now ?? topNow();
    roadLevel = '${data['roadLevel'] ?? roadLevelNone}'; // none from TOP versions before it
    roadLevelChosen = _b(data['roadLevelChosen']);
    roadName = '${data['roadName'] ?? ''}';
    speedLimitAheadValid = _b(data['speedLimitAheadValid']);
    speedLimitAhead = _d(data['speedLimitAhead']);
    speedLimitAheadDistance = _d(data['speedLimitAheadDistance']);
    final camera = _m(data['speedCamera']);
    camerasKnown = _b(camera['known']);
    _cameraAhead = _b(camera['ahead']);
    cameraAverage = _b(camera['average']);
    cameraMobile = _b(camera['mobile']);
    cameraLimit = _d(camera['limit']);
    cameraDistance = _d(camera['distance']);
    _stretch = _b(camera['inStretch']);
    stretchLimit = _d(camera['stretchLimit']);
    stretchAverage = _d(camera['stretchAverage']);
    stretchLeft = _d(camera['stretchLeft']);
    final enforcement = _m(data['enforcement']); // none from TOP versions before it
    _ticketAhead = _b(enforcement['ahead']);
    final kinds = enforcement['kinds'];
    ticketKinds = kinds is List ? [for (final kind in kinds) '$kind'] : const [];
    ticketDistance = _d(enforcement['distance']);
    // only show the upcoming limit while getting closer to it
    if (speedLimitAheadDistance < _aheadDistancePrev && _aheadValidFrame < _speedLimitAheadValidFrameThreshold) {
      _aheadValidFrame++;
    } else if (speedLimitAheadDistance > _aheadDistancePrev && _aheadValidFrame > 0) {
      _aheadValidFrame--;
    }
    _aheadDistancePrev = speedLimitAheadDistance;
  }

  void applyNavInstruction(Map<String, dynamic> data, {bool valid = true, double? now}) {
    navValid = valid;
    navReceivedAt = now ?? topNow();
    navPrimary = '${data['maneuverPrimaryText'] ?? ''}';
    navSecondary = '${data['maneuverSecondaryText'] ?? ''}';
    navModifier = '${data['maneuverModifier'] ?? ''}';
    navManeuverDistance = _d(data['maneuverDistance']);
    navDistanceRemaining = _d(data['distanceRemaining']);
    navTimeRemaining = _d(data['timeRemaining']);
  }

  void applyFreewayTrafficTOP(Map<String, dynamic> data, {bool valid = true, double? now}) {
    freewayReceivedAt = now ?? topNow();
    final items = data['items'];
    freewayPlace = FreewayPlace.fromJson(data);
    _freeway = valid && items is List ? [for (final i in items) if (i is Map) FreewayItem.fromJson(i.cast<String, dynamic>())] : const [];
  }

  // -- for drawing (speeds in km/h or mph) --

  /// the device has the freeway traffic turned on, and is driving
  bool freewayComes([double? now]) => (now ?? topNow()) - freewayReceivedAt < _freewayStaleSeconds;

  List<FreewayItem> get freewayItems => _freeway;

  /// what's ahead on the freeway, none once it stops coming (the setting turned off)
  List<FreewayLine> shownFreeway([double? now]) => _freeway.isEmpty || !freewayComes(now)
      ? const []
      : freewayLines(_freeway, metric: isMetric, distanceText: distanceText);

  /// the acceleration personality to show: what was just tapped, else the device's; null as on the device: they're off
  /// (stock), no plan from it, or the car's own cruise control has the gas and brake
  int? shownAccelPersonality([double? now]) {
    final actual = accelPersonality;
    return longControl && actual != null ? tappedAccel.show(actual, now) : null;
  }

  /// on a route: a valid navInstruction, still coming (it stops with navigation turned off)
  bool navRouting([double? now]) => navValid && (now ?? topNow()) - navReceivedAt < _navStaleSeconds;

  /// the road level to show: what was just tapped, else the device's; none without two roads, or once it stops coming
  String shownRoadLevel([double? now]) {
    final t = now ?? topNow();
    if (roadLevel == roadLevelNone || t - mapReceivedAt >= _mapStaleSeconds) {
      tappedLevel.clear();
      return roadLevelNone;
    }
    return tappedLevel.show(roadLevel, t);
  }

  bool shownRoadLevelChosen() => tappedLevel.pending || roadLevelChosen;

  /// the road of the next maneuver
  String get navRoad => navPrimary.isNotEmpty ? navPrimary : navSecondary;

  /// m / ft under 1000 m / 300 m, km / mi beyond (the device's format_distance)
  String navDistanceText(double meters) {
    final m = meters < 0 ? 0.0 : meters;
    if (isMetric) return m < 1000 ? '${(m / 10).round() * 10}${T.meter}' : '${(m / 1000).toStringAsFixed(1)}${T.km}';
    final ft = m * _meterToFoot;
    return m < 300 ? '${(ft / 50).round() * 50}${T.foot}' : '${(m * _meterToMile).toStringAsFixed(1)}${T.mile}';
  }

  /// time and distance left, at least a minute
  String get navRemainingText {
    final minutes = (navTimeRemaining / 60).round();
    return T.navRemaining(minutes < 1 ? 1 : minutes, navDistanceText(navDistanceRemaining));
  }

  double get _conv => isMetric ? _msToKph : _msToMph;

  bool get hasSpeedLimit => speedLimitValid || speedLimitLastValid;

  /// over the limit (+ offset) at [speed] (km/h or mph)
  bool overspeed(double speed) => hasSpeedLimit && roundHalfEven(speedLimitFinalLast * _conv) < roundHalfEven(speed);

  String get speedLimitText => hasSpeedLimit ? '${roundHalfEven(speedLimitLast * _conv)}' : '---';

  /// the offset bubble, '' without one
  String get speedLimitOffsetText {
    final offset = roundHalfEven(speedLimitOffset * _conv);
    if (offset == 0 || !hasSpeedLimit) return '';
    return '${speedLimitOffset > 0 ? '' : '-'}${offset.abs()}';
  }

  /// showing the last known limit, the current one isn't valid
  bool get speedLimitStale => !speedLimitValid && speedLimitLastValid;

  /// the road's limit on the sign: always, or not where the speed cameras are known: the sign comes with one ahead and goes when
  /// it's passed. A device that stopped sending doesn't tell of the next one: the road's again
  bool roadSignShown([double? now]) =>
      speedLimitMode != speedLimitModeOff && (speedLimitSignAlways || !camerasKnown || !_mapComes(now));

  /// the limit of the camera ahead, in the sign's place; not one from a device that stopped sending. In 區間測速 only of one before
  /// its end: its own stays till then
  bool cameraSignShown([double? now]) => speedLimitMode != speedLimitModeOff && _cameraFirst && _mapComes(now);

  /// in 區間測速, to its end: its limit, the average so far, and what's left of it counted down
  bool stretchShown([double? now]) => speedLimitMode != speedLimitModeOff && _stretch && !_cameraFirst && _mapComes(now);

  bool get _cameraFirst => _cameraAhead && !(_stretch && cameraDistance >= stretchLeft - _stretchEnd);

  bool _mapComes(double? now) => (now ?? topNow()) - mapReceivedAt < _mapStaleSeconds;

  /// the speed the assist drives at while the sign doesn't show it, for the set speed's box
  int? assistLimit([double? now]) =>
      assistActive && hasSpeedLimit && !(roadSignShown(now) && !cameraSignShown(now)) ? speedLimitFinalLastDisplay : null;

  /// a camera's. One that isn't known (a mobile one's place): the road's, for as long as it's ahead, up to a minute
  double _orRoadLimit(double limit) => limit > 0 || !hasSpeedLimit ? limit : speedLimitLast;

  double get _ownLimit => _stretch && !_cameraFirst ? stretchLimit : cameraLimit;

  double get _signLimit => _orRoadLimit(_ownLimit);

  /// the road's limit in its place, and only the last one known: as the road's sign, grey
  bool get cameraLimitStale => speedLimitStale && _ownLimit <= 0;

  /// on the sign: the limit of the camera ahead, or the stretch's
  String get cameraLimitText => _signLimit > 0 ? '${roundHalfEven(_signLimit * _conv)}' : '---';

  /// what's ahead
  String get cameraText => cameraMobile ? T.mobileCamera : (cameraAverage ? T.averageCamera : T.speedCamera);

  /// the same below the road's sign, that asks to confirm the assist: with its limit when that's another
  String get cameraTextAndLimit {
    final limit = roundHalfEven(cameraLimit * _conv);
    return limit > 0 && '$limit' != speedLimitText ? '$cameraText $limit' : cameraText;
  }

  bool ticketShown([double? now]) => _ticketAhead && _mapComes(now);

  /// what's fined for at the place ahead, each of it in turn
  String ticketText([double? now]) {
    final names = [for (final kind in ticketKinds) if (T.ticket(kind) case final String name) name];
    if (names.isEmpty) return T.ticket('other')!;
    return names[(now ?? topNow()) ~/ _ticketTurn % names.length];
  }

  /// faster than that, with the offset set for limits
  bool cameraOverspeed(double speed) =>
      _signLimit > 0 &&
      roundHalfEven((_signLimit + (speedLimitOffset > 0 ? speedLimitOffset : 0)) * _conv) < roundHalfEven(speed);

  /// [ownSign]: the sign above it has the stretch's limit. The road's otherwise: with its limit when that's another, 66/70
  String stretchAverageText({bool ownSign = true}) {
    final average = stretchAverage > 0 ? '${roundHalfEven(stretchAverage * _conv)}' : '--';
    final limit = roundHalfEven(stretchLimit * _conv);
    return ownSign || limit <= 0 || '$limit' == speedLimitText ? average : '$average/$limit';
  }

  /// on average, with the offset set for limits, as cameraOverspeed and the device's voice
  bool get stretchOverspeed {
    final limit = _orRoadLimit(stretchLimit);
    return limit > 0 &&
        roundHalfEven(stretchAverage * _conv) > roundHalfEven((limit + (speedLimitOffset > 0 ? speedLimitOffset : 0)) * _conv);
  }

  int get speedLimitFinalLastDisplay => roundHalfEven(speedLimitFinalLast * _conv);

  int get speedLimitAheadDisplay => roundHalfEven(speedLimitAhead * _conv);

  bool get showSpeedLimitAhead =>
      speedLimitAheadValid &&
      speedLimitAhead > 0 &&
      speedLimitAhead * _conv != speedLimit * _conv &&
      _aheadValidFrame > 0 &&
      speedLimitSource == 'map';

  String get aheadDistanceText => distanceText(speedLimitAheadDistance);

  /// how far a speed camera ahead is: counted down to it, in steps small enough to see it come closer
  String countdownText(double d) {
    if (isMetric) return d >= 1000 ? '${((d / 100).floor() / 10).toStringAsFixed(1)}${T.km}' : '${(d / 10).floor() * 10}${T.meter}';
    final ft = d * _meterToFoot;
    if (ft >= 1056) return '${((d * _meterToMile * 10).floor() / 10).toStringAsFixed(1)}${T.mile}';
    return '${(ft / 50).floor() * 50}${T.foot}';
  }

  /// how far ahead, as on the device's HUD
  String distanceText(double d) {
    int roundTo(double distance, int interval, int threshold) {
      final base = (distance / interval).floor() * interval;
      return distance - base >= threshold ? base + interval : base;
    }

    if (isMetric) {
      if (d < 50) return T.near;
      if (d >= 1000) return '${(d / 1000).toStringAsFixed(1)}${T.km}';
      final rounded = d < 200 ? (roundTo(d, 10, 5) < 10 ? 10 : roundTo(d, 10, 5)) : roundTo(d, 100, 50);
      return '$rounded${T.meter}';
    }
    final ft = d * _meterToFoot;
    if (ft < 100) return T.near;
    if (ft >= 900) return '${(d * _meterToMile).toStringAsFixed(1)}${T.mile}';
    final rounded = ft < 500 ? (roundTo(ft, 50, 25) < 50 ? 50 : roundTo(ft, 50, 25)) : roundTo(ft, 100, 50);
    return '$rounded${T.foot}';
  }
}
