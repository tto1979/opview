// what's ahead on the freeway (freeway.dart): two lines at the bottom left of the live view, as on the device's screen

import 'package:flutter/material.dart';
import 'package:opview/top/onroad/freeway.dart';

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
