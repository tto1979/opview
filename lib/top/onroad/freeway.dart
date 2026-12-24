// what's ahead on the freeway the car is on (freewayTrafficTOP: top/mapd/freeway_traffic in ct921/openpilot): how far, what, and how
// fast it goes there or which lanes are blocked. Two lines at the bottom left of the live view, the same as on the device's screen

import 'package:flutter/material.dart';
import 'package:opview/top/l10n.dart';

const _kphToMph = 0.621371;
const freewayLinesShown = 2;

/// kinds in red: the road's closed, or it stands still there
const _red = {'closed', 'accident', 'disaster', 'jam'};

double _d(dynamic v) => (v as num?)?.toDouble() ?? 0.0;

class FreewayItem {
  final String kind;
  final double distance; // m, 0 in it
  final double length; // m from there (or the car) on, 0 for a place
  final double speed; // km/h, 0 not known
  final String lanes; // blocked: 1,2,RS from the inside, all
  final String place; // the interchange's name, for an exit's queue

  const FreewayItem(this.kind, {this.distance = 0, this.length = 0, this.speed = 0, this.lanes = '', this.place = ''});

  factory FreewayItem.fromJson(Map<String, dynamic> j) => FreewayItem('${j['kind'] ?? ''}',
      distance: _d(j['distance']), length: _d(j['length']), speed: _d(j['speed']), lanes: '${j['lanes'] ?? ''}', place: '${j['place'] ?? ''}');
}

class FreewayLine {
  final String distance; // '' in it
  final String kind;
  final String detail;
  final String more; // left out first where there's no room
  final bool red;

  const FreewayLine(this.distance, this.kind, this.detail, this.more, {this.red = false});

  List<String> get words => [distance, kind, detail, more];
}

/// "1,2,RS": which lanes are blocked, counted from the inside
String freewayLanes(String lanes) {
  final parts = lanes.split(',').where((p) => p.isNotEmpty).toList();
  final numbers = [for (final p in parts) if (int.tryParse(p) != null) int.parse(p)];
  if (numbers.isNotEmpty) {
    final fromInside = [for (var i = 0; i < numbers.length; i++) numbers[i] == i + 1].every((x) => x);
    return fromInside ? T.freewayInsideLanes(numbers.length) : T.freewayLanes(numbers);
  }
  return parts.any((p) => p == 'LS' || p == 'RS') ? T.freewayShoulder : '';
}

/// the first [freewayLinesShown] (the message has the most important first), the nearest on top. [distanceText]: TopState's
List<FreewayLine> freewayLines(List<FreewayItem> items, {required bool metric, required String Function(double) distanceText}) {
  final shown = items.where((i) => T.freewayKind(i.kind) != null).take(freewayLinesShown).toList()
    ..sort((a, b) => a.distance.compareTo(b.distance));
  return [
    for (final i in shown)
      () {
        final lanes = freewayLanes(i.lanes);
        final kind = (i.kind == 'exitJam' && T.zh ? i.place : '') + T.freewayKind(i.kind)!;
        final red = _red.contains(i.kind);
        if (i.distance < 1 && i.length > 0) {
          // in it: how fast it goes is on the speedometer
          return FreewayLine('', kind, T.freewayMore(distanceText(i.length)), lanes, red: red);
        }
        final speed = i.speed > 0 ? '${(metric ? i.speed : i.speed * _kphToMph).round()}${metric ? 'km/h' : 'mph'}' : '';
        final length = speed.isNotEmpty && i.length >= 1000 ? T.freewayLong(distanceText(i.length)) : '';
        return FreewayLine(distanceText(i.distance), kind, speed.isNotEmpty ? speed : lanes, length, red: red);
      }()
  ];
}

class FreewayBox extends StatelessWidget {
  final List<FreewayLine> lines;
  final double scale;
  final double maxWidth; // in the HUD's pixels, as the sizes here

  const FreewayBox({super.key, required this.lines, required this.scale, required this.maxWidth});

  static const size = 54.0;
  static const height = 72.0; // a line's
  static const _besides = 24.0;
  static const _between = 20.0;
  static const _colors = [Colors.white, Color(0xFFFFBE3D), Colors.white, Color(0xFFCDD4DA)];
  static const _redColor = Color(0xFFFF5C52);

  TextStyle _style(int word, FreewayLine line) => TextStyle(
      fontSize: size * scale,
      height: 1.0,
      fontWeight: word < 2 ? FontWeight.w700 : FontWeight.w600,
      color: word == 1 && line.red ? _redColor : _colors[word]);

  /// the line's words there's room for: how far and what, always
  List<int> _fitting(BuildContext context, FreewayLine line) {
    final words = [for (var i = 0; i < 4; i++) if (line.words[i].isNotEmpty) i];
    double width(List<int> words) {
      var sum = 2 * _besides + (words.length - 1) * _between;
      for (final i in words) {
        final painter = TextPainter(
            text: TextSpan(text: line.words[i], style: DefaultTextStyle.of(context).style.merge(_style(i, line))),
            textDirection: TextDirection.ltr,
            textScaler: MediaQuery.textScalerOf(context))
          ..layout();
        sum += painter.width / scale;
        painter.dispose();
      }
      return sum;
    }

    while (words.length > 2 && width(words) > maxWidth) {
      words.removeLast();
    }
    return words;
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth * scale),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.bottomLeft,
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: _besides * scale, vertical: 6 * scale),
            decoration: BoxDecoration(color: const Color(0xA5000000), borderRadius: BorderRadius.circular(16 * scale)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in lines)
                  SizedBox(
                    height: height * scale,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      for (final (n, i) in _fitting(context, line).indexed) ...[
                        if (n > 0) SizedBox(width: _between * scale),
                        Text(line.words[i], maxLines: 1, softWrap: false, style: _style(i, line)),
                      ],
                    ]),
                  ),
              ],
            ),
          ),
        ),
      );
}
