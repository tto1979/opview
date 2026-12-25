// The stop-and-go reminders on the live view (stop_go.dart): how long it's standing, under the speed's unit, and for a few
// seconds that the car ahead moved off or that the light likely turned green. In the same place, driving: that the speed drops
// ahead on the freeway (freeway_notices.dart)
//
// 1080 px tall reference, scaled to the screen like the rest of the HUD

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/top/l10n.dart';
import 'package:opview/top/onroad/stop_go.dart';
import 'package:opview/top/onroad/top_state.dart';
import 'package:opview/top/services/reminders.dart';

const _green = Color(0xFF4CD97B);
const _red = Color(0xFFFF5C52);
const _timerBox = (top: 297.0, height: 46.0); // between the speed's unit and TOP's turn signal
const _toldHeight = 150.0;
const _toldTop = 346.0; // over the turn signal, all of it: waiting to turn it's on (and on the border)
const _toldTopNarrow = 530.0; // on a screen as narrow as 4:3 under the navigation card, there's no room left of it
const _besides = 512.0; // the speed limit sign on one side, the navigation card on the other
const _narrow = 1720.0;

class StopGoView extends StatelessWidget {
  final UIState uiState;
  final double scale;

  const StopGoView({super.key, required this.uiState, required this.scale});

  @override
  Widget build(BuildContext context) {
    final settings = Reminders.instance;
    final now = topNow();
    final standing = settings.timer ? uiState.stopGo.standing(now) : null;
    final told = settings.shown ? uiState.stopGo.showing(now) : null;
    final drop = settings.drops && told == null ? uiState.freewayNotices.showing(now) : null;
    if (standing == null && told == null && drop == null) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth / scale;
      final narrow = width < _narrow;
      return Stack(children: [
        if (standing != null)
          _box(_timerBox.top, _timerBox.height, 0, _text('${T.standing} ${standingText(standing)}', 40, const Color(0xE6FFFFFF))),
        if (told != null)
          _box(
            narrow ? _toldTopNarrow : _toldTop,
            _toldHeight,
            narrow ? 60 : _besides,
            Row(mainAxisSize: MainAxisSize.min, children: [
              CustomPaint(size: Size(96 * scale, 104 * scale), painter: ReminderIcon(told)),
              SizedBox(width: 28 * scale),
              _text(told == Reminder.leadMoved ? T.leadMoved : T.greenLight, 72, Colors.white),
            ]),
            border: _green,
          ),
        if (drop != null)
          _box(
            narrow ? _toldTopNarrow : _toldTop,
            _toldHeight,
            narrow ? 60 : _besides,
            Row(mainAxisSize: MainAxisSize.min, children: [
              CustomPaint(size: Size(104 * scale, 96 * scale), painter: const SpeedDropIcon()),
              SizedBox(width: 28 * scale),
              Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                _text(drop.title, 60, Colors.white),
                SizedBox(height: 12 * scale),
                _text(drop.detail(uiState.top.distanceText), 44, const Color(0xFFFFD2CE)),
              ]),
            ]),
            border: _red,
          ),
      ]);
    });
  }

  Widget _text(String text, double size, Color color) => Text(text,
      maxLines: 1, softWrap: false, style: TextStyle(fontSize: size * scale, color: color, fontWeight: FontWeight.w600, height: 1.0));

  /// in the middle, as wide as what's in it. Smaller if that's more than what [besides] leaves on both sides
  Widget _box(double top, double height, double besides, Widget child, {Color? border}) => Positioned(
        top: top * scale,
        height: height * scale,
        left: besides * scale,
        right: besides * scale,
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Container(
              height: height * scale,
              padding: EdgeInsets.symmetric(horizontal: (border == null ? 22 : 44) * scale),
              decoration: BoxDecoration(
                color: border == null ? const Color(0x8C000000) : const Color(0xF5101512),
                borderRadius: BorderRadius.circular(height * 0.3 * scale),
                border: border == null ? null : Border.all(color: border, width: 6 * scale),
              ),
              child: Center(widthFactor: 1, child: child),
            ),
          ),
        ),
      );
}

/// a traffic light with the green one on; the back of a car, and the way it goes
class ReminderIcon extends CustomPainter {
  final Reminder reminder;

  const ReminderIcon(this.reminder);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 96, size.height / 104);
    if (reminder == Reminder.greenLight) {
      _light(canvas);
    } else {
      _car(canvas);
    }
    canvas.restore();
  }

  void _light(Canvas canvas) {
    final paint = Paint()..color = const Color(0xFF3A403C);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(26, 0, 44, 104), const Radius.circular(14)), paint);
    for (final (y, color) in [(19.0, const Color(0xFF6B2A2A)), (52.0, const Color(0xFF6B5A2A)), (85.0, _green)]) {
      canvas.drawCircle(Offset(48, y), 13, paint..color = color);
    }
    // it shines
    final ray = Paint()
      ..color = _green
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    for (final side in [-1.0, 1.0]) {
      for (final (from, to) in [(const Offset(28, -10), const Offset(40, -16)), (const Offset(29, 1), const Offset(43, 1))]) {
        canvas.drawLine(Offset(48 + side * from.dx, 85 + from.dy), Offset(48 + side * to.dx, 85 + to.dy), ray);
      }
    }
  }

  void _car(Canvas canvas) {
    final paint = Paint()..color = Colors.white;
    // the roof and the rear window, the body, the wheels
    canvas.drawPath(
        Path()
          ..moveTo(28, 48)
          ..lineTo(68, 48)
          ..lineTo(78, 70)
          ..lineTo(18, 70)
          ..close(),
        paint);
    canvas.drawPath(
        Path()
          ..moveTo(33, 54)
          ..lineTo(63, 54)
          ..lineTo(69, 68)
          ..lineTo(27, 68)
          ..close(),
        paint..color = const Color(0xFF3A403C));
    paint.color = Colors.white;
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(10, 68, 76, 25), const Radius.circular(7)), paint);
    for (final x in [16.0, 66.0]) {
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, 88, 14, 16), const Radius.circular(4)), paint);
      canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x, 74, 14, 8), const Radius.circular(3)), paint..color = const Color(0xFFE5484D));
      paint.color = Colors.white;
    }
    // ahead
    final arrow = Paint()
      ..color = _green
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final y in [6.0, 24.0]) {
      canvas.drawPath(
          Path()
            ..moveTo(30, y + 14)
            ..lineTo(48, y)
            ..lineTo(66, y + 14),
          arrow);
    }
  }

  @override
  bool shouldRepaint(ReminderIcon oldDelegate) => oldDelegate.reminder != reminder;
}

/// a warning triangle
class SpeedDropIcon extends CustomPainter {
  const SpeedDropIcon();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 104, size.height / 96);
    final triangle = Path()
      ..moveTo(52, 8)
      ..lineTo(96, 86)
      ..lineTo(8, 86)
      ..close();
    canvas.drawPath(triangle, Paint()..color = _red);
    canvas.drawPath(
        triangle,
        Paint()
          ..color = _red
          ..style = PaintingStyle.stroke
          ..strokeWidth = 12
          ..strokeJoin = StrokeJoin.round);
    final white = Paint()..color = Colors.white;
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(46.5, 32, 11, 30), const Radius.circular(5.5)), white);
    canvas.drawCircle(const Offset(52, 75), 6.5, white);
    canvas.restore();
  }

  @override
  bool shouldRepaint(SpeedDropIcon oldDelegate) => false;
}
