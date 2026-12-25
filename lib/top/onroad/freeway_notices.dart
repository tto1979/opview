// The traffic ahead on the freeway, told once for each thing (freeway.dart has it on the screen all along):
// - the speed drops ahead: the car drives a lot faster than it goes there. On the live view and to be heard
// - what's ahead, spoken, with the voice on
//
// Both are ideas of herizon1054's opview (2.0.17, from TDX's detectors, on the phone); worked out anew here from TOP's
// freewayTrafficTOP. Its speeds are a section's average, from one interchange to the next, so a queue may begin only further on
// in it: told again on entering it, still as fast

import 'dart:math';

import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/freeway.dart';

enum FreewayNoticeKind {
  ahead,
  drop, // the speed drops there
  entered, // in it now, and still a lot faster
}

class FreewayNotice {
  final FreewayNoticeKind kind;
  final FreewayItem item;
  final bool metric;

  const FreewayNotice(this.kind, this.item, {this.metric = true});

  /// to be heard also without the voice, by a sound
  bool get isDrop => kind != FreewayNoticeKind.ahead;

  int get _speed => (metric ? item.speed : item.speed * kphToMph).round();

  /// on the screen
  String get title => kind == FreewayNoticeKind.entered ? T.freewayEntered(item.kind) : T.freewayDrop;

  String detail(String Function(double) distanceText) {
    final speed = '$_speed${metric ? 'km/h' : 'mph'}';
    return kind == FreewayNoticeKind.entered ? T.freewayAverage(speed) : T.freewayDropTo(distanceText(item.distance), speed);
  }

  String get spoken {
    final distance = T.spokenDistance(item.distance, metric: metric);
    return switch (kind) {
      FreewayNoticeKind.drop => T.spokenDrop(distance, T.spokenSpeed(_speed, metric: metric)),
      FreewayNoticeKind.entered => T.spokenEntered(item.kind, T.spokenSpeed(_speed, metric: metric)),
      FreewayNoticeKind.ahead => T.spokenAhead(
          item.kind,
          distance,
          speed: item.speed > 0 ? T.spokenSpeed(_speed, metric: metric) : '',
          length: item.kind == 'jam' && item.length >= 1000 ? T.spokenDistance(item.length, metric: metric) : '',
          lanes: freewayLanes(item.lanes)),
    };
  }
}

/// one queue or accident... on the way, and what was told of it
class _Known {
  final bool queue;
  final String kind;
  double at; // m on the road: where it begins, or the car in it
  double seen;
  int told = 0; // of _from's distances
  double? dropAt; // when
  double dropSpeed = double.infinity; // km/h there
  double? enteredAt; // m on the road
  bool enteredTold = false;

  _Known(this.kind, this.queue, this.at, this.seen);
}

class FreewayNotices {
  static const dropBy = 30.0; // km/h faster than it goes there
  static const dropWithin = 2000.0; // m: a good minute at 100 km/h
  static const _worse = 10.0; // km/h slower than what was told: told again
  static const _entering = 500.0; // m into it. Later on it goes that fast because it's free there
  static const shownFor = 6.0; // s
  static const _gap = 10.0; // s from one to the next: a sentence takes about 5
  static const _dropGap = 5.0;
  static const _sameDrop = 90.0; // s: the next stretch about as slow isn't another drop
  static const _again = 20.0; // s from the drop ahead to having entered it
  static const _waits = 6.0; // s for openpilot's alert to go, no longer: some stay
  static const _forget = 1200.0; // s
  static const _nearest = 100.0; // m: nothing to do about it any more

  /// what's spoken, from how far (m): once at each. Not what's no danger to come upon, or not known what it is
  static const from = {
    'closed': [10000.0, 2000.0],
    'accident': [3000.0, 800.0],
    'disaster': [3000.0, 800.0],
    'obstacle': [3000.0, 800.0],
    'jam': [5000.0],
    'breakdown': [2000.0],
    'roadwork': [2000.0],
    'control': [2000.0],
    'weather': [2000.0],
  };

  final _known = <_Known>[];
  String _road = '';
  double _lastAt = -100;
  double _lastDrop = -1000; // s, when one ahead was told, and how fast it goes there
  double _lastDropSpeed = 0;
  double? _busySince;
  FreewayNotice? _shown;
  double _shownAt = -100;

  /// the drop on the screen now
  FreewayNotice? showing(double now) => now - _shownAt < shownFor ? _shown : null;

  /// each freewayTrafficTOP (once a second; no items without valid ones). [speed]: the car's, km/h. [voice], [drops]: what's turned
  /// on. [busy]: openpilot has an alert of its own. What's to be told now
  FreewayNotice? update(double now, FreewayPlace place, List<FreewayItem> items,
      {required double speed, required bool voice, required bool drops, bool busy = false, bool metric = true}) {
    if (items.isEmpty) return null;
    final road = '${place.road} ${place.up}';
    if (road != _road) {
      _known.clear(); // another road, or the way back
      _lastDrop = -1000;
    }
    _road = road;
    _known.removeWhere((k) => now - k.seen > _forget);
    final known = _match(now, place, items);

    _busySince = busy ? _busySince ?? now : null;
    if (_busySince != null && now - _busySince! < _waits) return null;

    FreewayNotice tell(FreewayNoticeKind kind, FreewayItem item) {
      _lastAt = now;
      final notice = FreewayNotice(kind, item, metric: metric);
      if (notice.isDrop) {
        _shown = notice;
        _shownAt = now;
      }
      return notice;
    }

    if (drops && now - _lastAt >= _dropGap) {
      for (final (item, k) in known.where((e) => e.$2.queue).toList()..sort((a, b) => a.$1.distance.compareTo(b.$1.distance))) {
        if (item.speed <= 0 || speed - item.speed < dropBy || item.distance > dropWithin) continue;
        final worse = item.speed <= k.dropSpeed - _worse;
        if (item.distance >= 1) {
          final said = now - _lastDrop < _sameDrop && item.speed > _lastDropSpeed - _worse;
          if (k.dropAt != null ? !worse : said) continue;
          k.dropAt = _lastDrop = now;
          _lastDropSpeed = item.speed;
        } else {
          final since = k.dropAt;
          if (k.enteredTold && !worse || since != null && now - since < _again) continue;
          if ((place.at - k.enteredAt!).abs() > _entering) continue;
          k.enteredTold = true;
        }
        k.dropSpeed = item.speed;
        k.told = max(k.told, 1); // the jam, said with it
        return tell(item.distance >= 1 ? FreewayNoticeKind.drop : FreewayNoticeKind.entered, item);
      }
    }
    if (voice && now - _lastAt >= _gap) {
      for (final (item, k) in known) {
        final distances = from[item.kind];
        if (distances == null || item.distance < _nearest || item.kind == 'jam' && item.length < 1000) continue;
        final reached = distances.where((d) => item.distance <= d).length;
        if (reached <= k.told) continue;
        k.told = reached;
        return tell(FreewayNoticeKind.ahead, item);
      }
    }
    return null;
  }

  /// each item with what's known of it, by where it is: the speeds change with every message, and a queue's end moves
  List<(FreewayItem, _Known)> _match(double now, FreewayPlace place, List<FreewayItem> items) {
    final pairs = <(double, FreewayItem, _Known)>[];
    for (final item in items) {
      final at = place.ahead(item.distance);
      for (final k in _known) {
        // a queue's 41 km/h now and 39 the next time: another kind
        if (k.queue != _isQueue(item) || !k.queue && k.kind != item.kind) continue;
        final off = (k.at - at).abs();
        if (off <= (k.queue ? 1500 : 300)) pairs.add((off, item, k));
      }
    }
    pairs.sort((a, b) => a.$1.compareTo(b.$1));
    final found = <FreewayItem, _Known>{};
    for (final (_, item, k) in pairs) {
      if (!found.containsKey(item) && !found.containsValue(k)) found[item] = k;
    }
    return [
      for (final item in items)
        () {
          final at = place.ahead(item.distance);
          var k = found[item];
          if (k == null) _known.add(k = _Known(item.kind, _isQueue(item), at, now));
          k.at = at;
          k.seen = now;
          if (item.distance >= 1) {
            k.enteredAt = null;
          } else {
            k.enteredAt ??= place.at;
          }
          return (item, k);
        }()
    ];
  }

  static bool _isQueue(FreewayItem item) => item.kind == 'jam' || item.kind == 'slow';
}
