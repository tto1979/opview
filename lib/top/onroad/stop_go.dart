// Standing at a light or in a jam with the driver at the pedals: how long, and that the car ahead has moved off or the way
// ahead has opened up (a green light, most likely)
//
// The idea and most limits are sunnypilot's (sunnypilot/selfdrive/controls/lib/e2e_alerts_helper.py, circular_alerts.py),
// by way of herizon1054's opview (lib/services/stop_go_alerts.dart: worked out on the phone from the live view's messages,
// the light also with a lead past 8 m, a way that's open for 0.7 s). Different here, after stops in TOP's own logs:
// - the car ahead is followed from where it stands: from its closest, a car creeping up in a jam was one that moved off
//   (1.1 m in three goes, 6 s before it did), and one that stood at 7 to 8 m was past 8 m before it had moved 1 m
// - the way ahead has to have been blocked first at this stop: standing on an open road isn't a light turning green

import 'dart:math';

enum Reminder { leadMoved, greenLight }

class StopGo {
  static const pathOpen = 30.0; // m: the model's path, as far as it would drive now
  static const pathBlocked = 15.0; // m: at red it ends at the stop line or the car ahead (0.2 to 4 m in the logs)
  static const _openTime = 0.7; // s: not a gap in the crossing traffic
  static const _blockedTime = 1.0; // s
  static const leadNear = 8.0; // m: right behind it. A scooter further on doesn't keep the light from being told
  static const _leadStill = 0.4; // m: the radar's distance moves about that much with nobody moving
  static const _leadStillTime = 1.0; // s: it stands. Also not one that crosses
  static const leadMoved = 1.0; // m
  static const _leadMovedTime = 0.3; // s
  static const _leadJump = 5.0; // m from one message to the next: another car
  static const shownFor = 3.0; // s
  static const timerFrom = 3.0; // s: not at every short stop in a jam
  static const _gap = 2.0; // s without data: another stop, for all that's known

  double? _at; // the last message
  double? _stoppedAt;
  double _blockedFor = 0;
  double _openFor = 0;
  bool _leaving = false; // in park a moment ago: pulling out isn't a light either
  bool _lightDone = false; // told at this stop, or the car ahead was: it goes with the light

  double? _lead; // its distance, message by message
  double? _anchor; // about where it is
  double _anchorFor = 0;
  double? _leadStands; // where it stood
  double _awayFor = 0;

  Reminder? _shown;
  double _shownAt = 0;

  /// what's on the screen now
  Reminder? showing(double now) => _shown != null && now - _shownAt < shownFor ? _shown : null;

  /// s standing here, null before [timerFrom] and when it doesn't
  double? standing(double now) {
    final since = _stoppedAt;
    return since == null || now - since < timerFrom ? null : now - since;
  }

  void reset() {
    _at = null;
    _leaving = false;
    _moving();
  }

  void _moving() {
    _stoppedAt = null;
    _shown = null;
    _lightDone = false;
    _watchAnew();
  }

  void _watchAnew() {
    _blockedFor = _openFor = 0;
    _leadGone();
  }

  void _leadGone() {
    _lead = _anchor = _leadStands = null;
    _anchorFor = _awayFor = 0;
  }

  /// each modelV2, with the other messages' latest. [lead]: the distance (m) to the car ahead, null without one.
  /// [pathEnd]: how far the model's path goes. What's to be told now, once
  Reminder? update(double now,
      {required bool standstill, required String gear, required bool gas, required bool enabled, required double? lead, required double pathEnd}) {
    final last = _at;
    if (last != null && now - last > _gap) reset();
    final dt = _at == null ? 0.0 : min(now - _at!, 0.2); // a pause in the messages isn't time it was seen to last
    _at = now;

    if (gear == 'park') {
      _moving();
      _leaving = true;
      return null;
    }
    if (!standstill) {
      _moving();
      _leaving = false;
      return null;
    }
    _stoppedAt ??= now;
    // openpilot drives off itself, and a foot on the gas knows
    if (enabled || gas || gear == 'reverse') {
      _watchAnew();
      return null;
    }

    final moved = _leadMovedOff(lead, dt);
    final light = _lightTurned(lead, pathEnd, dt);
    final told = moved ? Reminder.leadMoved : (light ? Reminder.greenLight : null);
    if (told == null) return null;
    _lightDone = true;
    _shown = told;
    _shownAt = now;
    return told;
  }

  bool _leadMovedOff(double? lead, double dt) {
    final previous = _lead;
    if (lead == null || (previous != null && (lead - previous).abs() > _leadJump)) _leadGone();
    if (lead == null) return false;
    _lead = lead;

    final anchor = _anchor;
    if (anchor == null || (lead - anchor).abs() > _leadStill) {
      _anchor = lead;
      _anchorFor = 0;
    } else {
      _anchorFor += dt;
    }
    final stands = _leadStands;
    if (_anchorFor >= _leadStillTime) {
      // here now: also when it crept on, for the rest of the way it goes
      _leadStands = _anchor! < leadNear ? _anchor : null;
      _awayFor = 0;
      return false;
    }
    if (stands == null || lead - stands <= leadMoved) {
      _awayFor = 0;
      return false;
    }
    _awayFor += dt;
    if (_awayFor < _leadMovedTime) return false;
    _leadStands = null; // told; again only once it stood again
    return true;
  }

  bool _lightTurned(double? lead, double pathEnd, double dt) {
    if (_lightDone || _leaving) return false;
    if (pathEnd < pathBlocked) {
      _blockedFor += dt;
    } else if (_blockedFor < _blockedTime) {
      _blockedFor = 0;
    }
    // behind a car it's the car that's told. One seen for long enough to be standing there, not crossing
    final behind = _leadStands != null || (lead != null && lead < leadNear && _anchorFor >= _leadStillTime / 2);
    _openFor = pathEnd > pathOpen && _blockedFor >= _blockedTime && !behind ? _openFor + dt : 0;
    return _openFor >= _openTime;
  }
}

/// 0:07, 12:30
String standingText(double seconds) {
  final s = seconds.floor();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}
