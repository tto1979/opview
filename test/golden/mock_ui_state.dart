// A TOP device for the golden tests: the messages webrtcd sends the live view, applied as the app does
// (applyTopHud, CerealAdapter). A message the app doesn't know yet is ignored, as from a newer device

import 'dart:convert';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/impl/cereal_adapter.dart';
import 'package:opview/top/onroad/freeway_notices.dart';
import 'package:opview/top/onroad/stop_go.dart';
import 'package:opview/top/onroad/top_live.dart';
import '../fixed_reminders.dart';

// the road, as test/golden/assets/road.jpg shows it (measured: the lane lines meet at 942, 562; 3.66 m between them)
const _cameraHeight = 1.204; // m
const _rpyCalib = [0.0, 0.0159, -0.0083]; // rad
const _laneLines = [-5.92, -2.26, 1.40, 4.74]; // m, right of the camera
const _laneLineProbs = [0.05, 0.95, 0.9, 0.7];
const _roadEdges = [-3.5, 8.3];
const _leadX = 27.0; // m from the camera
const _leadY = -0.25;
const _radarToCamera = 1.52;

class MockDevice {
  final state = UIState();
  final _adapter = CerealAdapter();

  final double speed; // km/h
  final bool engaged;
  final bool calibrating;
  final String alertText1;
  final String alertText2;
  final String alertSize;
  final String alertStatus;
  final bool parked; // the car off a moment ago
  final Reminder? told; // standing at a light, about to go
  final bool turning;
  final bool freeway; // the traffic ahead on it
  final FreewayNotice? notice; // just told of it

  MockDevice({
    this.speed = 98,
    this.engaged = true,
    this.calibrating = false,
    this.alertText1 = '',
    this.alertText2 = '',
    this.alertSize = 'none',
    this.alertStatus = 'normal',
    this.parked = false,
    this.told,
    this.turning = false,
    this.freeway = false,
    this.notice,
  }) {
    // /api/init's top.hud
    applyTopHud(state, {'is_metric': true, 'speed_limit_mode': 1, 'tim_signals': true, 'personality_wheel': true});
    state.isConnected = true;
    if (freeway) state.freewayNotices = FixedFreewayNotices(notice);
    if (speed == 0) state.stopGo = FixedStopGo(told: told, seconds: 47);
    _liveMapData(900); // getting closer to the next limit: it shows
    _liveMapData(800);
    frame();
    state.top.personalityChangedAt = -100; // the icon, not the name it shows for the first seconds
  }

  /// one model frame's messages
  void frame() {
    _send('deviceState', {'deviceType': 'tici', 'started': true});
    _send('narrowRoadCameraState', {'sensor': 'ar0231'});
    _send('extrinsicsCalibration', {
      'rpyCalib': calibrating ? <double>[] : _rpyCalib,
      'wideFromDeviceEuler': calibrating ? <double>[] : [0.0, 0.0, 0.0],
      'calStatus': calibrating ? 'uncalibrated' : 'calibrated',
      'height': calibrating ? <double>[] : [_cameraHeight],
    });
    _send('carState', {
      'vEgo': speed / 3.6,
      'vEgoCluster': speed / 3.6,
      'vCruiseCluster': engaged ? 105.0 : 255.0,
      'standstill': speed == 0,
      'leftBlinker': turning,
    });
    _send('selfdriveState', {
      'enabled': engaged,
      'engageable': true,
      'state': engaged ? 'enabled' : 'disabled',
      'personality': 'standard',
      'alertText1': alertText1,
      'alertText2': alertText2,
      'alertSize': alertSize,
      'alertStatus': alertStatus,
    });
    _send('longitudinalPlan', {'allowThrottle': true});
    _send('longitudinalPlanTOP', {
      'accelPersonality': 'normal',
      'speedLimit': {
        'resolver': {
          'speedLimit': 100 / 3.6,
          'speedLimitLast': 100 / 3.6,
          'speedLimitOffset': 5 / 3.6,
          'speedLimitFinalLast': 105 / 3.6,
          'speedLimitValid': true,
          'speedLimitLastValid': true,
          'source': 'map',
        },
        'assist': {'state': 'inactive', 'active': false},
      },
      'smartCruiseControl': {
        'vision': {'enabled': true, 'active': false},
        'map': {'enabled': true, 'active': false},
        'nav': {'enabled': true, 'active': false},
      },
    });
    _liveMapData(800);
    if (freeway) {
      _send('freewayTrafficTOP', {
        'road': '1H',
        'items': [
          {'kind': 'jam', 'distance': 3200.0, 'length': 6100.0, 'speed': 25.0, 'lanes': '', 'place': '桃園–中壢服務區'},
          {'kind': 'accident', 'distance': 7500.0, 'length': 0.0, 'speed': 0.0, 'lanes': '1', 'place': ''},
        ],
      });
    }
    _send('navInstruction', {
      'maneuverPrimaryText': '中山高速公路',
      'maneuverSecondaryText': '',
      'maneuverModifier': 'slight right',
      'maneuverDistance': 1200.0,
      'distanceRemaining': 24300.0,
      'timeRemaining': 1140.0,
    });
    const lead = {'status': true, 'present': true, 'dRel': _leadX - _radarToCamera, 'yRel': -_leadY, 'vRel': 0.6};
    _send('radarState', {'leadOne': lead, 'leadTwo': lead});
    _send('modelV2', _modelV2());
    if (parked) state.feed = Feed.parked;
  }

  void _liveMapData(double distance) => _send('liveMapDataTOP', {
        'roadName': '國道一號',
        'roadLevel': engaged ? 'elevated' : 'either', // 高架, 平面 under it: on the upper one, or not known which
        'roadLevelChosen': false,
        'speedLimitAheadValid': true,
        'speedLimitAhead': 90 / 3.6,
        'speedLimitAheadDistance': distance,
      });

  Map<String, dynamic> _modelV2() {
    final x = List.generate(33, (i) => i * 3.0);
    Map<String, dynamic> line(double y, double z) =>
        {'x': x, 'y': List.filled(33, y), 'z': List.filled(33, z)}; // the road is straight and flat
    Map<String, dynamic> modelLead(double prob) => {
          'prob': prob,
          'x': [_leadX],
          'y': [_leadY],
          'a': [0.3],
        };
    // from where the car is to the middle of its lane
    const middle = (-2.26 + 1.40) / 2;
    return {
      'position': {
        'x': x,
        'y': [for (final d in x) middle * (d < 40 ? d / 40 : 1.0)],
        'z': List.filled(33, 0.0),
      },
      'laneLines': [for (final y in _laneLines) line(y, _cameraHeight)],
      'laneLineProbs': _laneLineProbs,
      'roadEdges': [for (final y in _roadEdges) line(y, _cameraHeight)],
      'roadEdgeStds': [0.3, 0.3],
      'acceleration': {'x': List.generate(33, (i) => 0.5 - i * 0.02)},
      'leadsV3': [modelLead(0.95), modelLead(0.9)],
    };
  }

  void _send(String type, Map<String, dynamic> data) =>
      _adapter.apply(state, jsonEncode({'type': type, 'valid': true, 'data': data}));
}
