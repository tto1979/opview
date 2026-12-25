// what's told of the traffic ahead on the freeway, and when (freeway_notices.dart)

import 'package:flutter_test/flutter_test.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/freeway.dart';
import 'package:opview/top/onroad/freeway_notices.dart';

/// something on the road, from [at] on (m)
class Thing {
  final String kind;
  final double at;
  final double length;
  double speed;
  final String lanes;

  Thing(this.kind, this.at, {this.length = 0, this.speed = 0, this.lanes = ''});
}

class Told {
  final double at; // m the car was at
  final double t;
  final FreewayNotice notice;

  Told(this.at, this.t, this.notice);

  @override
  String toString() => '${notice.kind.name} ${notice.item.kind} ${notice.item.distance.round()}';
}

/// a drive past them, a message a second as the device sends it. [speed]: km/h at a place
class Drive {
  final notices = FreewayNotices();
  final told = <Told>[];
  double t = 0;
  double at;
  final bool up;
  final String road;

  Drive({this.at = 40000, this.up = true, this.road = '1'});

  void to(double end, List<Thing> things,
      {double Function(double at)? speed, bool voice = true, bool drops = true, bool Function(double at)? busy, void Function(double at)? each}) {
    final sign = up ? 1 : -1;
    while ((end - at) * sign > 0) {
      each?.call(at);
      final v = speed?.call(at) ?? 100.0;
      final items = <FreewayItem>[];
      for (final x in things) {
        final near = (x.at - at) * sign, far = near + x.length;
        if (far < 0 || near > 15000) continue;
        items.add(FreewayItem(x.kind,
            distance: near < 0 ? 0 : near, length: x.length == 0 ? 0 : far - (near < 0 ? 0 : near), speed: x.speed, lanes: x.lanes));
      }
      final notice = notices.update(t, FreewayPlace(road, up, at), items, speed: v, voice: voice, drops: drops, busy: busy?.call(at) ?? false);
      if (notice != null) told.add(Told(at, t, notice));
      at += sign * v / 3.6;
      t++;
    }
  }
}

void main() {
  setUp(() => T.zh = true);

  void check(Drive d, List<(FreewayNoticeKind, String, double)> expected, {double off = 60}) {
    expect([for (final x in d.told) (x.notice.kind, x.notice.item.kind)], [for (final (kind, item, _) in expected) (kind, item)], reason: '${d.told}');
    for (var i = 0; i < expected.length; i++) {
      expect(d.told[i].notice.item.distance, closeTo(expected[i].$3, off), reason: '${d.told[i]}');
    }
  }

  const ahead = FreewayNoticeKind.ahead, drop = FreewayNoticeKind.drop, entered = FreewayNoticeKind.entered;

  group('a queue', () {
    test('from 5 km, the drop from 2, and in it if still as fast', () {
      final d = Drive()..to(60000, [Thing('jam', 50000, length: 6000, speed: 25)]);
      check(d, [(ahead, 'jam', 5000), (drop, 'jam', 2000), (entered, 'jam', 0)]);
    });

    test('driving north the same', () {
      final d = Drive(at: 60000, up: false)..to(40000, [Thing('jam', 50000, length: 6000, speed: 25)]);
      check(d, [(ahead, 'jam', 5000), (drop, 'jam', 2000), (entered, 'jam', 0)]);
    });

    test('slowed down for it: nothing more in it, nor when it goes faster there for a while', () {
      final d = Drive()..to(56000, [Thing('jam', 50000, length: 6000, speed: 25)], speed: (at) => at < 49500 ? 100 : (at < 52000 ? 40 : 90));
      check(d, [(ahead, 'jam', 5000), (drop, 'jam', 2000)]);
    });

    test('no drop with the traffic already as slow, nor with a fast one', () {
      final d = Drive()..to(56000, [Thing('jam', 50000, length: 6000, speed: 35)], speed: (_) => 64.9);
      check(d, [(ahead, 'jam', 5000)]);
      final slow = Drive()..to(56000, [Thing('slow', 50000, length: 6000, speed: 55)], speed: (_) => 80);
      expect(slow.told, isEmpty);
      final fast = Drive()..to(56000, [Thing('slow', 50000, length: 6000, speed: 55)], speed: (_) => 90);
      check(fast, [(drop, 'slow', 2000), (entered, 'slow', 0)]);
    });

    test('not again as its speed goes up and down around the limit of its kind, or its end moves', () {
      final jam = Thing('jam', 50000, length: 6000, speed: 39);
      final slow = Thing('slow', 50400, length: 5600, speed: 41);
      final d = Drive();
      for (var end = 40500.0; end <= 49900; end += 100) {
        d.to(end, [(end ~/ 100).isEven ? jam : slow]);
      }
      expect([for (final x in d.told) x.notice.kind], [ahead, drop], reason: '${d.told}');
    });

    test('grown by a kilometre: the same one', () {
      final d = Drive()..to(46000, [Thing('jam', 50000, length: 6000, speed: 25)]);
      d.to(47500, [Thing('jam', 49000, length: 7000, speed: 25)]);
      check(d, [(ahead, 'jam', 5000), (drop, 'jam', 2000)]);
    });

    test('another one behind it, known later: that one is told', () {
      final near = Thing('jam', 50000, length: 1000, speed: 38), next = Thing('jam', 51000, length: 5000, speed: 38);
      final d = Drive()..to(46000, [near], drops: false);
      d.to(46500, [next, near], drops: false);
      check(d, [(ahead, 'jam', 5000), (ahead, 'jam', 5000)]);
    });

    test('another one once the first is past', () {
      final d = Drive()..to(51000, [Thing('jam', 50000, length: 500, speed: 25)], voice: false);
      d.to(54500, [Thing('jam', 56000, length: 2000, speed: 25)], voice: false);
      check(d, [(drop, 'jam', 2000), (entered, 'jam', 0), (drop, 'jam', 2000)]);
    });

    test('faster further on in a slow stretch: that it is in it isn\'t news, also with the next one ahead', () {
      final d = Drive()..to(51500, [Thing('jam', 51600, length: 5000, speed: 38), Thing('slow', 50500, length: 1100, speed: 45)],
          speed: (at) => at < 51100 ? 60 : 90, voice: false);
      expect([for (final x in d.told) x.notice.kind], [drop], reason: '${d.told}'); // the jam's
    });

    test('again when it got a lot worse', () {
      final x = Thing('slow', 50000, length: 6000, speed: 55);
      final d = Drive()..to(49900, [x], each: (at) => x.speed = at > 49000 ? 25 : 55);
      check(d, [(drop, 'slow', 2000), (drop, 'slow', 1000)]);
    });

    test('a slow stretch and the jam after it', () {
      final d = Drive()..to(51500, [Thing('jam', 52000, length: 5000, speed: 20), Thing('slow', 50000, length: 2000, speed: 55)]);
      check(d, [(ahead, 'jam', 5000), (drop, 'slow', 2000), (entered, 'slow', 0), (drop, 'jam', 1860)], off: 150);
    });

    test('one that begins where the car is', () {
      final d = Drive()..to(41000, []);
      d.to(45000, [Thing('jam', 40500, length: 6000, speed: 25)]);
      check(d, [(entered, 'jam', 0)]);
    });

    test('first known close by: the drop alone, not the jam too', () {
      final d = Drive()..to(48800, []);
      d.to(49500, [Thing('jam', 50000, length: 6000, speed: 25)]);
      check(d, [(drop, 'jam', 1200)]);
    });

    test('first known right in front: not that it is in it at once', () {
      final d = Drive()..to(49700, []);
      d.to(52000, [Thing('jam', 50000, length: 6000, speed: 25)]);
      expect([for (final x in d.told) x.notice.kind], [drop, entered], reason: '${d.told}');
      expect(d.told[1].t - d.told[0].t, closeTo(20, 1));
    });

    test('its end further on by the time: entered there', () {
      double slowly(double at) => at < 50700 ? 50 : 100;
      final d = Drive(at: 49500)..to(50100, [Thing('jam', 50000, length: 6000, speed: 25)], speed: slowly, voice: false);
      d.to(52000, [Thing('jam', 51000, length: 5000, speed: 25)], speed: slowly, voice: false);
      expect([for (final x in d.told) (x.notice.kind, x.at > 51000)], [(drop, false), (entered, true)], reason: '${d.told}');
    });

    test('no word of its speed: no drop to 0', () {
      final d = Drive()..to(52000, [Thing('jam', 50000, length: 6000)], voice: false);
      expect(d.told, isEmpty);
    });

    test('two of them, some way from each other', () {
      final d = Drive()..to(56500, [Thing('jam', 50000, length: 500, speed: 25), Thing('jam', 56000, length: 2000, speed: 25)], voice: false);
      check(d, [(drop, 'jam', 2000), (entered, 'jam', 0), (drop, 'jam', 2000), (entered, 'jam', 0)]);
    });

    test('one stretch after the other, about as slow: one drop', () {
      final slow = Thing('slow', 50000, length: 1000, speed: 45), jam = Thing('jam', 51000, length: 5000, speed: 38);
      final d = Drive()..to(48500, [slow], voice: false);
      d.to(49950, [jam, slow], voice: false); // the jam known later, and first in the message
      check(d, [(drop, 'slow', 2000)]);
    });

    test('a while without data, driving north: the same one', () {
      final things = [Thing('jam', 50000, length: 6000, speed: 25)];
      final d = Drive(at: 56000, up: false)..to(54000, things);
      d.to(52500, []);
      d.to(51000, things, speed: (_) => 50);
      check(d, [(ahead, 'jam', 5000)]);
    });

    test('a short one isn\'t spoken of, but its drop is', () {
      final d = Drive()..to(49500, [Thing('jam', 50000, length: 900, speed: 25)]);
      check(d, [(drop, 'jam', 2000)]);
    });

    test('the next one is another', () {
      final d = Drive()..to(59000, [Thing('jam', 50000, length: 2000, speed: 25)], speed: (at) => at > 49000 && at < 52000 ? 40 : 100);
      d.to(69000, [Thing('jam', 70000, length: 2000, speed: 25)]);
      check(d, [(ahead, 'jam', 5000), (drop, 'jam', 2000), (ahead, 'jam', 5000), (drop, 'jam', 2000)]);
    });
  });

  group('the rest', () {
    test('what, and from how far', () {
      for (final (kind, distances) in [('accident', [3000.0, 800.0]), ('obstacle', [3000.0, 800.0]), ('disaster', [3000.0, 800.0]),
          ('closed', [10000.0, 2000.0]), ('breakdown', [2000.0]), ('roadwork', [2000.0]), ('control', [2000.0]), ('weather', [2000.0]),
          ('exitJam', <double>[]), ('other', <double>[]), ('something new', <double>[])]) {
        final d = Drive()..to(56000, [Thing(kind, 55000)]);
        check(d, [for (final x in distances) (ahead, kind, x)]);
      }
    });

    test('something else where a queue or something else was', () {
      for (final before in ['jam', 'obstacle']) {
        final d = Drive()..to(47100, [Thing(before, 50000, length: 2000, speed: 25)], drops: false);
        d.to(47900, []);
        d.to(49900, [Thing('accident', 50000)]);
        expect([for (final x in d.told) x.notice.item.kind], [before, 'accident', 'accident'], reason: '${d.told}');
      }
    });

    test('another accident past the first', () {
      final d = Drive()..to(50300, [Thing('accident', 50000)]);
      d.to(51900, [Thing('accident', 52000)]);
      check(d, [(ahead, 'accident', 3000), (ahead, 'accident', 800), (ahead, 'accident', 1690), (ahead, 'accident', 800)]);
    });

    test('first known close by: once, and not right in front', () {
      final d = Drive()..to(49400, []);
      d.to(51000, [Thing('accident', 50000)]);
      check(d, [(ahead, 'accident', 600)]);
      final late = Drive()..to(49920, []);
      late.to(51000, [Thing('accident', 50000)]);
      expect(late.told, isEmpty);
    });

    test('the more important first, the next once that is said', () {
      final d = Drive()..to(48000, []);
      d.to(49900, [Thing('accident', 50000), Thing('roadwork', 49900)]);
      expect([for (final x in d.told) x.notice.item.kind], ['accident', 'roadwork', 'accident']);
      for (var i = 1; i < d.told.length; i++) {
        expect(d.told[i].t - d.told[i - 1].t, greaterThanOrEqualTo(10));
      }
    });

    test('the drop doesn\'t wait as long', () {
      final d = Drive()..to(50500, [Thing('accident', 51000), Thing('jam', 50050, length: 5000, speed: 20)]);
      final i = d.told.indexWhere((x) => x.notice.isDrop);
      expect(d.told[i - 1].notice.item.kind, 'accident');
      expect(d.told[i].t - d.told[i - 1].t, inInclusiveRange(5, 9)); // but for the sentence before it to be heard
    });
  });

  group('when', () {
    final things = [Thing('jam', 50000, length: 6000, speed: 25), Thing('accident', 52000)];

    test('only what is turned on', () {
      final silent = Drive()..to(49900, things, voice: false);
      check(silent, [(drop, 'jam', 2000)]);
      final noDrops = Drive()..to(49900, things, drops: false);
      check(noDrops, [(ahead, 'jam', 5000), (ahead, 'accident', 3000)]);
      expect(noDrops.notices.showing(noDrops.t), isNull);
      final neither = Drive()..to(49900, things, voice: false, drops: false);
      expect(neither.told, isEmpty);
    });

    test('after openpilot\'s alert, but one that stays is not waited for', () {
      final jam = [Thing('jam', 50000, length: 6000, speed: 25)];
      final short = Drive()..to(49900, jam, voice: false, busy: (at) => at > 47990 && at < 48100);
      check(short, [(drop, 'jam', 1890)]);
      final stays = Drive()..to(49900, jam, voice: false, busy: (at) => at > 47990);
      check(stays, [(drop, 'jam', 1830)]);
      final another = Drive()..to(46000, jam, voice: false, busy: (at) => at > 45000);
      another.to(47900, [], voice: false); // that one gone meanwhile
      another.to(49900, jam, voice: false, busy: (at) => at < 48050);
      check(another, [(drop, 'jam', 1935)], off: 20);
    });

    test('forgotten on the way back and after a while', () {
      final d = Drive()..to(49000, [Thing('accident', 50000)]);
      expect(d.told, hasLength(1));
      d.t += 1300;
      d.at = 48000;
      d.to(49100, [Thing('accident', 50000)]);
      expect(d.told, hasLength(2));
    });

    test('the elevated road runs back into 國道1號: the same queue', () {
      final d = FreewayNotices();
      FreewayNotice? at(double t, String road, double km, double distance) =>
          d.update(t, FreewayPlace.fromJson({'road': road, 'kilometresUp': true, 'kilometre': km}),
              [FreewayItem('jam', distance: distance, length: 5000, speed: 20)], speed: 100, voice: true, drops: true);
      expect(at(0, '1H', 69.0, 4000)?.kind, ahead);
      expect(at(20, '1', 70.5, 2500), isNull);
      expect(at(40, '1', 71.1, 1900)?.kind, drop);
      expect(at(60, '3', 71.1, 1900)?.kind, drop); // another road
    });

    test('shown for a few seconds, the drop alone', () {
      final d = Drive()..to(45100, things);
      expect(d.told.last.notice.kind, ahead);
      expect(d.t - d.told.last.t, inInclusiveRange(0, 5));
      expect(d.notices.showing(d.t), isNull);
      d.to(48100, things);
      final last = d.told.last;
      expect(last.notice.kind, drop);
      expect(d.notices.showing(last.t + 5.9), same(last.notice));
      expect(d.notices.showing(last.t + 6.1), isNull);
    });
  });

  group('the words', () {
    FreewayNotice of(FreewayNoticeKind kind, FreewayItem item, {bool metric = true}) => FreewayNotice(kind, item, metric: metric);
    const jam = FreewayItem('jam', distance: 4980, length: 6120, speed: 24.6);

    test('spoken', () {
      for (final (notice, zh, en) in [
        (of(ahead, jam), '前方5公里開始壅塞，長約6.1公里，平均時速25公里',
            'In 5 kilometers, there is a traffic jam, about 6.1 kilometers long, 25 kilometers per hour on average'),
        (of(drop, const FreewayItem('jam', distance: 1240, speed: 25)), '注意，前方1.2公里車速驟降到時速25公里，請提早減速',
            'Caution: in 1.2 kilometers, traffic slows to 25 kilometers per hour. Slow down early.'),
        (of(entered, const FreewayItem('jam', length: 5000, speed: 25)), '已進入壅塞路段，平均時速25公里，請注意前車',
            'You are in a traffic jam, 25 kilometers per hour on average. Watch the car ahead.'),
        (of(entered, const FreewayItem('slow', length: 5000, speed: 52)), '已進入車多路段，平均時速52公里，請注意前車',
            'You are in slow traffic, 52 kilometers per hour on average. Watch the car ahead.'),
        (of(ahead, const FreewayItem('accident', distance: 790, lanes: '1,2')), '前方800公尺有事故，占用內側2車道',
            'In 800 meters, there is an accident, inside 2 lanes blocked'),
        (of(ahead, const FreewayItem('roadwork', distance: 2000, length: 900, lanes: '2,3,RS')), '前方2公里施工，占用第2、3車道',
            'In 2 kilometers, there are roadworks, lanes 2 and 3 blocked'),
        (of(ahead, const FreewayItem('closed', distance: 9990, lanes: 'all')), '前方10公里封閉，請留意改道',
            'In 10 kilometers, the road is closed. Look out for a detour'),
        (of(ahead, const FreewayItem('obstacle', distance: 980)), '前方1公里有散落物', 'In 1 kilometer, there is debris on the road'),
      ]) {
        T.zh = true;
        expect(notice.spoken, zh);
        T.zh = false;
        expect(notice.spoken, en);
      }
      expect(of(drop, const FreewayItem('jam', distance: 1609, speed: 25), metric: false).spoken,
          'Caution: in 1 mile, traffic slows to 16 miles per hour. Slow down early.');
    });

    test('on the screen', () {
      String text(double d) => '${d.round()}m';
      expect(of(drop, jam).title, '前方車速驟降');
      expect(of(drop, jam).detail(text), '4980m　25km/h');
      expect(of(entered, jam).title, '已進入壅塞路段');
      expect(of(entered, jam).detail(text), '平均 25km/h');
      expect(of(drop, jam, metric: false).detail(text), '4980m　15mph');
      expect([of(ahead, jam).isDrop, of(drop, jam).isDrop, of(entered, jam).isDrop], [false, true, true]);
    });
  });
}
