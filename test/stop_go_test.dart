// when to go (stop_go.dart): the car ahead moved off, or the light likely turned. The distances and path lengths are what
// TOP's logs had at stops in traffic

import 'package:flutter_test/flutter_test.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/top/onroad/stop_go.dart';

/// a car, 20 messages a second
class _Drive {
  final stopGo = StopGo();
  double now = 100;
  bool standstill = false;
  String gear = 'drive';
  bool gas = false;
  bool enabled = false;
  double? lead;
  double path = 60;
  double? speedAhead; // null: what goes with such a path, in the logs
  final told = <Reminder>[];

  _Drive() {
    pass(3);
  }

  void pass(double seconds, [void Function(double t)? each]) {
    for (var i = 1; i <= (seconds * 20).round(); i++) {
      now += 0.05;
      each?.call(i / 20);
      final reminder = stopGo.update(now,
          standstill: standstill, gear: gear, gas: gas, enabled: enabled, lead: lead, pathEnd: path, speedAhead: speedAhead ?? path / 7);
      if (reminder != null) told.add(reminder);
    }
  }

  void stop({double? behind, double seconds = 10}) {
    standstill = true;
    lead = behind;
    path = 0.4;
    pass(seconds);
  }

  /// the lead from where it is to [distance]
  void leadTo(double distance, double seconds) {
    final from = lead!;
    pass(seconds, (t) => lead = from + (distance - from) * t / seconds);
  }
}

void main() {
  group('the car ahead', () {
    test('moved off: told once, for 3 s', () {
      final d = _Drive()..stop(behind: 3.7);
      expect(d.told, isEmpty);
      d.leadTo(4.6, 1);
      expect(d.told, isEmpty); // not a metre
      d.leadTo(6, 1);
      expect(d.told, [Reminder.leadMoved]);
      expect(d.stopGo.showing(d.now), Reminder.leadMoved);
      d.leadTo(20, 5);
      d.path = 45; // with the light, that's not told as well
      d.lead = null;
      d.pass(5);
      expect(d.told, [Reminder.leadMoved]);
      expect(d.stopGo.showing(d.now), isNull);
    });

    test('one at 7.1 m: past 8 m by the time it has moved one', () {
      final d = _Drive()..stop(behind: 7.1);
      d.leadTo(9, 1.5);
      expect(d.told, [Reminder.leadMoved]);
    });

    test('creeping up in a jam: told when it goes, from where it stood last', () {
      final d = _Drive()..stop(behind: 4.1, seconds: 5);
      for (final next in [4.8, 4.65, 5.15]) {
        d.leadTo(next, 1.4);
        d.pass(3);
      }
      expect(d.told, isEmpty); // 1.05 m in all
      d.leadTo(6.9, 1.6);
      expect(d.told, [Reminder.leadMoved]);
    });

    test('one that goes in steps of more than a metre: each', () {
      final d = _Drive()..stop(behind: 3);
      d.leadTo(5, 1);
      d.pass(4);
      d.leadTo(8, 1.5);
      expect(d.told, [Reminder.leadMoved, Reminder.leadMoved]);
    });

    test('still rolling up to the light when the car stops: not moving off', () {
      final d = _Drive()
        ..standstill = true
        ..lead = 5.3
        ..path = 2;
      d.leadTo(7.5, 2.7);
      d.pass(5);
      expect(d.told, isEmpty);
    });

    test('the radar\'s distance moving about, or a moment of it far off: nobody moved', () {
      final d = _Drive()..stop(behind: 7.2, seconds: 0.5);
      void about(double distance, double seconds) => d.pass(seconds, (t) => d.lead = distance + ((t * 20).round() % 3) * 0.2);
      about(7.2, 10);
      d.pass(0.2, (_) => d.lead = 8.6);
      about(7.2, 5);
      expect(d.told, isEmpty);
      about(9, 1);
      expect(d.told, [Reminder.leadMoved]);
    });

    test('another car in its place, or none any more: it was not seen to move off', () {
      final d = _Drive()..stop(behind: 4);
      d.lead = 40; // it turned, and there's the next one
      d.pass(3);
      d.lead = 4;
      d.pass(3);
      d.lead = null;
      d.pass(3);
      expect(d.told, isEmpty);
    });

    test('one further than 8 m, or crossing: not followed', () {
      final d = _Drive()..stop(behind: 11.6);
      d.leadTo(14, 2);
      d.lead = null;
      d.pass(2);
      d.lead = 4;
      d.leadTo(8.5, 0.8);
      d.lead = null;
      d.pass(2);
      expect(d.told, isEmpty);
    });
  });

  group('the light', () {
    test('the way ahead opens up, the model would go in earnest: told after 0.35 s, once at this stop', () {
      final d = _Drive()..stop();
      expect(d.told, isEmpty);
      d.path = 43;
      d.pass(0.3);
      expect(d.told, isEmpty);
      d.pass(0.1);
      expect(d.told, [Reminder.greenLight]);
      expect(d.stopGo.showing(d.now), Reminder.greenLight);
      d.path = 1;
      d.pass(5);
      d.path = 43;
      d.pass(5);
      expect(d.told.length, 1);
    });

    test('it would go, only not as fast: after 0.7 s', () {
      final d = _Drive()..stop();
      d.path = 33;
      d.pass(0.6);
      expect(d.told, isEmpty);
      d.pass(0.2);
      expect(d.told, [Reminder.greenLight]);
    });

    test('either is enough: a short path that is driven fast, a long one with nothing to say how fast', () {
      final fast = _Drive()..stop();
      fast
        ..path = 28
        ..speedAhead = 5
        ..pass(0.4);
      expect(fast.told, [Reminder.greenLight]);

      final long = _Drive()..stop();
      long
        ..path = 43
        ..speedAhead = 0
        ..pass(0.6);
      expect(long.told, isEmpty);
      long.pass(0.2);
      expect(long.told, [Reminder.greenLight]);
    });

    test('as it turned in the log: open, shut for a moment, open for 1.2 s and then shut again', () {
      final d = _Drive()..stop();
      const seen = [39.8, 39.8, 39.8, 23.5, 40.4, 40.4, 40.2, 40.2, 40.2, 38.2, 38.2, 38.2, 45.1, 45.1, 43.6, 43.6];
      for (final (i, path) in seen.indexed) {
        d.path = path;
        d.pass(0.05);
        if (i != 10) expect(d.told.length, i < 10 ? 0 : 1, reason: 'message $i'); // 0.35 s, to the last digit
      }
    });

    test('at the next one again', () {
      final d = _Drive()..stop();
      d.path = 43;
      d.pass(1);
      d.standstill = false;
      d.pass(0.05);
      expect(d.stopGo.showing(d.now), isNull); // it goes already
      d.pass(10);
      d.stop();
      d.path = 43;
      d.pass(1);
      expect(d.told, [Reminder.greenLight, Reminder.greenLight]);
    });

    test('gaps in the crossing traffic, and a path that is only longer: not told', () {
      final d = _Drive()..stop();
      for (var i = 0; i < 5; i++) {
        d.path = 40;
        d.pass(0.3);
        d.path = 5;
        d.pass(1);
        d.path = 33;
        d.pass(0.6);
        d.path = 5;
        d.pass(1);
      }
      d.path = 28;
      d.pass(10);
      expect(d.told, isEmpty);
    });

    test('standing on an open road: there was no light', () {
      final d = _Drive()
        ..standstill = true
        ..path = 60;
      d.pass(20);
      for (var i = 0; i < 5; i++) {
        d.path = 10; // not blocked either, for a moment each
        d.pass(0.4);
        d.path = 60;
        d.pass(2);
      }
      expect(d.told, isEmpty);
    });

    test('behind a car, not. A scooter at 9 m is not in the way, and a car crossing neither', () {
      final behind = _Drive()..stop(behind: 5);
      behind.path = 43;
      behind.pass(5);
      expect(behind.told, isEmpty);
      behind.leadTo(5.95, 0.9); // it goes with the light: told as the car, once
      expect(behind.told, isEmpty);
      behind.leadTo(9, 1);
      behind.pass(2);
      expect(behind.told, [Reminder.leadMoved]);

      final scooter = _Drive()..stop(behind: 9);
      scooter.path = 43;
      scooter.pass(1);
      expect(scooter.told, [Reminder.greenLight]);

      final crossing = _Drive()..stop();
      crossing.path = 33;
      crossing.pass(0.4);
      crossing.lead = 5;
      crossing.pass(0.2);
      crossing.lead = null;
      crossing.pass(0.2);
      expect(crossing.told, [Reminder.greenLight]);
    });

    test('topview opened at the red light: told as well', () {
      final d = _Drive();
      d.stopGo.reset();
      d.stop(seconds: 2);
      d.path = 43;
      d.pass(1);
      expect(d.told, [Reminder.greenLight]);
    });

    test('out of a parking space: no light either, at the next stop it is', () {
      final d = _Drive()
        ..standstill = true
        ..gear = 'park'
        ..path = 4;
      d.pass(10);
      expect(d.stopGo.standing(d.now), isNull);
      d.gear = 'drive';
      d.pass(3);
      d.path = 43;
      d.pass(3);
      expect(d.told, isEmpty);
      d.standstill = false;
      d.pass(5);
      d.stop();
      d.path = 43;
      d.pass(1);
      expect(d.told, [Reminder.greenLight]);
    });
  });

  test('openpilot drives, or a foot on the gas, or reverse: nothing to tell, the light turned meanwhile neither', () {
    for (final set in <void Function(_Drive, bool)>[
      (d, on) => d.enabled = on,
      (d, on) => d.gas = on,
      (d, on) => d.gear = on ? 'reverse' : 'drive',
    ]) {
      final light = _Drive();
      set(light, true);
      light.stop();
      light.path = 43;
      light.pass(3);
      set(light, false);
      light.pass(3);
      expect(light.told, isEmpty);
      expect(light.stopGo.standing(light.now), isNotNull);

      final lead = _Drive();
      set(lead, true);
      lead.stop(behind: 4);
      lead.leadTo(7, 1);
      expect(lead.told, isEmpty);

      final during = _Drive()..stop(behind: 4);
      set(during, true);
      during.leadTo(7, 1);
      set(during, false);
      during.pass(3);
      expect(during.told, isEmpty);
    }
  });

  test('how fast it would go in 6 s, from where its path is when', () {
    List<double> path(double Function(double t) at) => [for (var i = 0; i <= 32; i++) at(10 * i * i / 1024)];
    expect(speedIn6s(path((t) => 0)), 0);
    expect(speedIn6s(path((t) => 7 * t)), closeTo(7, 1e-9));
    expect(speedIn6s(path((t) => 0.9 * t * t / 2)), closeTo(5.4, 0.05)); // pulling away
    expect(speedIn6s(path((t) => t < 5 ? 0 : 3 * (t - 5))), closeTo(3, 1e-9)); // then, not on average or at the end
    expect(speedIn6s(path((t) => t < 7 ? 0 : 9 * (t - 7))), closeTo(0, 0.05));
    expect(speedIn6s(const []), 0);
    expect(speedIn6s(const [0, 50]), 0); // not such a path
  });

  test('how long it stands: from 3 s on, not in park, anew at each stop', () {
    final d = _Drive()..stop(seconds: 2.9);
    expect(d.stopGo.standing(d.now), isNull);
    d.pass(4.2);
    expect(d.stopGo.standing(d.now), closeTo(7.05, 0.02));
    d.standstill = false;
    d.pass(0.05);
    expect(d.stopGo.standing(d.now), isNull);
    d.stop(seconds: 4);
    expect(d.stopGo.standing(d.now), closeTo(3.95, 0.02));
    d.gear = 'park';
    d.pass(0.05);
    expect(d.stopGo.standing(d.now), isNull);
    expect([for (final s in [3.0, 59.99, 60.0, 754.2]) standingText(s)], ['0:03', '0:59', '1:00', '12:34']);
  });

  test('no messages for 2 s: what was before is over', () {
    final d = _Drive()..stop(behind: 4);
    d.now += 2.5; // it moved meanwhile, and maybe this car as well
    d.lead = 6;
    d.pass(0.5);
    expect(d.told, isEmpty);
    expect(d.stopGo.standing(d.now), isNull);

    final short = _Drive()..stop();
    short.path = 33;
    short.pass(0.4);
    short.now += 1.5; // not seen: at most 0.2 s of it count
    short.pass(0.05);
    expect(short.told, isEmpty);
    short.pass(0.2);
    expect(short.told, [Reminder.greenLight]);
  });

  group('from the live view\'s messages', () {
    late UIState s;
    late _Recorder recorder;
    late List<Reminder> told;
    setUp(() {
      s = UIState()..startFeed();
      s.stopGo = recorder = _Recorder();
      told = [];
      s.onReminder = told.add;
    });

    void apply({Map<String, dynamic> car = const {}, bool enabled = false, Map<String, dynamic>? lead, List<double> path = const []}) {
      s.applyCarState({'vEgo': 0.0, ...car});
      s.applySelfdriveState({'enabled': enabled});
      s.applyRadarState({'leadOne': lead});
      s.applyModelV2({'position': {'x': path}});
    }

    test('what it goes by', () {
      apply(car: {'standstill': true, 'gearShifter': 'drive'}, lead: {'present': true, 'dRel': 4}, path: [0.0, 12.5]);
      expect(recorder.seen, [(true, 'drive', false, false, 4.0, 12.5, 0.0)]);
      apply(car: {'standstill': false, 'gasPressed': true}, enabled: true, lead: {'status': true, 'dRel': 7.5});
      expect(recorder.seen.last, (false, '', true, true, 7.5, 0.0, 0.0)); // 0.11.1's lead, no path
      apply(path: [for (var i = 0; i <= 32; i++) 6.0 * 10 * i * i / 1024]);
      expect(recorder.seen.last.$6, 60);
      expect(recorder.seen.last.$7, closeTo(6, 1e-9));
      apply(lead: {'present': false, 'dRel': 0.0});
      expect(recorder.seen.last.$5, isNull);
      expect(told, isEmpty);
      recorder.answer = Reminder.leadMoved;
      apply();
      expect(told, [Reminder.leadMoved]);
    });

    test('not before the car\'s state is there, on this connection', () {
      s.applyModelV2({});
      expect(recorder.seen, isEmpty);
      apply();
      expect(recorder.seen.length, 1);
      s.startFeed(); // again
      s.applyModelV2({});
      expect(recorder.seen.length, 1);
    });
  });
}

class _Recorder extends StopGo {
  final seen = <(bool, String, bool, bool, double?, double, double)>[];
  Reminder? answer;

  @override
  Reminder? update(double now,
      {required bool standstill,
      required String gear,
      required bool gas,
      required bool enabled,
      required double? lead,
      required double pathEnd,
      required double speedAhead}) {
    seen.add((standstill, gear, gas, enabled, lead, pathEnd, speedAhead));
    return answer;
  }
}
