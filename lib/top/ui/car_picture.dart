// the car on the first page: a photo of the driver's own from this phone, or its illustration (assets/cars). For a car without one a drawing of
// its kind of car, topview's own and of no make

import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:opview/top/api/home_status.dart';
import 'package:opview/top/ui/car_pictures.dart';

/// a drawing on a 400 x 150 canvas, the car's front to the right. Paths as SVG writes them: M, L, C and Z, absolute
class _Drawing {
  final String body;
  final List<String> glass;
  final List<String> doors;
  final String belt;
  final String light;
  final String tail;
  final double rear; // the wheels' middle
  final double front;
  final double wheel; // their radius

  const _Drawing(
      {required this.body,
      required this.glass,
      required this.doors,
      required this.belt,
      required this.light,
      required this.tail,
      required this.rear,
      required this.front,
      required this.wheel});
}

const _drawings = <CarBody, _Drawing>{
  CarBody.sedan: _Drawing(
    body: 'M18 92 C16 80 19 71 27 67 C46 62 66 60 82 57 C104 38 130 25 172 24 C214 23 240 35 266 55 C306 58 344 63 366 74 C379 81 384 90 383 101 C382 107 379 109 372 109 L30 109 C22 109 19 102 18 92 Z',
    glass: [
      'M101 57 C117 43 138 33 171 32 L171 57 Z',
      'M179 32 C211 32 231 42 250 56 L179 57 Z',
    ],
    doors: [
      'M175 57 L175 102',
      'M101 58 C102 76 112 90 118 102',
      'M252 57 C258 74 254 92 250 102',
    ],
    belt: 'M30 72 C120 64 230 63 352 74',
    light: 'M352 76 C364 78 374 84 379 92 C366 92 354 86 352 76 Z',
    tail: 'M19 78 C26 76 38 76 46 79 C40 86 28 88 18 88 Z',
    rear: 92,
    front: 306,
    wheel: 27,
  ),
  CarBody.hatchback: _Drawing(
    body: 'M24 94 C21 78 26 66 36 58 C58 38 100 24 156 23 C206 22 238 36 266 56 C304 60 340 65 360 76 C372 82 377 91 376 101 C375 107 372 109 365 109 L36 109 C28 109 25 103 24 94 Z',
    glass: [
      'M62 56 C84 41 116 32 158 31 L158 57 Z',
      'M166 31 C206 31 230 42 250 56 L166 57 Z',
    ],
    doors: [
      'M162 57 L162 102',
      'M80 57 C90 72 112 88 118 102',
      'M252 57 C256 74 250 92 246 102',
    ],
    belt: 'M36 72 C120 64 230 63 346 75',
    light: 'M346 77 C358 79 367 85 372 93 C360 93 348 87 346 77 Z',
    tail: 'M30 66 C38 64 46 66 50 70 C46 80 36 84 26 84 Z',
    rear: 92,
    front: 300,
    wheel: 27,
  ),
  CarBody.wagon: _Drawing(
    body: 'M20 94 C17 76 20 58 30 46 C40 30 84 20 150 19 C206 18 240 33 270 55 C306 59 344 64 366 75 C378 81 383 90 382 101 C381 107 378 109 371 109 L32 109 C24 109 21 103 20 94 Z',
    glass: [
      'M44 54 C50 40 66 31 100 29 L100 56 Z',
      'M107 28 C124 27 140 27 166 27 L166 56 L107 56 Z',
      'M174 27 C212 28 234 40 254 55 L174 56 Z',
    ],
    doors: [
      'M170 56 L170 102',
      'M104 56 C106 74 116 90 121 102',
      'M256 56 C261 74 256 92 252 102',
    ],
    belt: 'M30 70 C120 62 230 62 352 74',
    light: 'M352 76 C364 78 374 84 378 92 C366 92 354 86 352 76 Z',
    tail: 'M23 60 C30 58 38 59 42 62 C40 76 32 82 20 82 Z',
    rear: 92,
    front: 306,
    wheel: 27,
  ),
  CarBody.suv: _Drawing(
    body: 'M22 92 C19 74 22 52 32 38 C42 22 88 14 150 13 C202 12 232 26 258 48 C300 51 340 55 362 66 C376 73 381 84 380 98 C379 105 376 107 369 107 L34 107 C26 107 23 101 22 92 Z',
    glass: [
      'M48 47 C54 33 70 24 100 22 L100 49 Z',
      'M107 21 C126 20 142 20 160 20 L160 49 L107 49 Z',
      'M168 20 C202 21 222 33 242 48 L168 49 Z',
    ],
    doors: [
      'M164 49 L164 98',
      'M104 49 C108 68 122 84 128 98',
      'M244 49 C250 68 250 84 248 98',
    ],
    belt: 'M32 64 C120 57 230 57 348 66',
    light: 'M344 66 C358 68 370 73 375 82 C362 83 348 78 344 66 Z',
    tail: 'M24 54 C31 52 38 53 42 56 C41 70 33 76 21 77 Z',
    rear: 94,
    front: 304,
    wheel: 31,
  ),
  CarBody.pickup: _Drawing(
    body: 'M14 90 C13 78 14 66 16 56 L142 54 C144 40 148 24 158 18 C172 12 222 11 240 18 C252 24 262 38 270 50 C310 52 350 55 370 63 C382 69 387 82 386 96 C385 104 382 106 375 106 L26 106 C18 106 15 100 14 90 Z',
    glass: [
      'M152 50 C154 38 157 27 164 23 C174 20 184 19 200 19 L200 50 Z',
      'M207 19 C226 19 234 22 240 28 C246 35 251 43 256 50 L207 50 Z',
    ],
    doors: [
      'M203 50 L203 98',
      'M148 54 L148 98',
      'M260 51 C265 66 264 84 262 98',
    ],
    belt: 'M18 68 C120 65 240 62 356 66',
    light: 'M356 62 C370 64 381 70 384 79 C370 80 358 75 356 62 Z',
    tail: 'M15 60 L26 60 L25 78 L13 79 Z',
    rear: 86,
    front: 316,
    wheel: 30,
  ),
  CarBody.van: _Drawing(
    body: 'M20 92 C17 70 19 42 27 28 C33 17 60 12 130 11 C200 10 238 20 266 46 C280 52 330 56 356 68 C372 76 379 88 378 100 C377 107 374 109 367 109 L32 109 C24 109 21 102 20 92 Z',
    glass: [
      'M38 48 C40 32 46 23 60 21 C74 19 84 19 98 19 L98 50 Z',
      'M105 19 C130 18 148 18 172 18 L172 50 L105 50 Z',
      'M180 18 C214 20 232 30 250 46 L180 50 Z',
    ],
    doors: [
      'M176 50 L176 102',
      'M102 50 L102 78 C108 90 114 96 118 102',
      'M254 48 C260 70 252 92 250 102',
    ],
    belt: 'M28 68 C120 62 230 62 344 72',
    light: 'M338 66 C352 69 366 76 372 87 C358 87 342 81 338 66 Z',
    tail: 'M22 50 L32 49 L33 74 L20 76 Z',
    rear: 88,
    front: 302,
    wheel: 28,
  ),
};

/// an SVG path of M, L, C and Z, all absolute
Path drawnPath(String path) {
  final parsed = Path();
  for (final step in RegExp(r'([MLCZ])([^MLCZ]*)').allMatches(path)) {
    final n = [for (final m in RegExp(r'-?\d+(\.\d+)?').allMatches(step[2]!)) double.parse(m[0]!)];
    switch (step[1]) {
      case 'M':
        parsed.moveTo(n[0], n[1]);
      case 'L':
        parsed.lineTo(n[0], n[1]);
      case 'C':
        for (var i = 0; i + 5 < n.length; i += 6) {
          parsed.cubicTo(n[i], n[i + 1], n[i + 2], n[i + 3], n[i + 4], n[i + 5]);
        }
      default:
        parsed.close();
    }
  }
  return parsed;
}

/// [model]'s illustration, null when it has none
String? carPictureOf(String model) {
  final picture = carPictures[model.toUpperCase().replaceAll(RegExp(r'[\s-]+'), '_')];
  return picture == null ? null : 'assets/cars/$picture.webp';
}

/// the car as it's illustrated, else as its kind is drawn
class CarIllustration extends StatelessWidget {
  final String model;

  const CarIllustration({super.key, required this.model});

  Widget _drawing() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
        child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: CarDrawing(body: bodyOf(model)))),
      );

  @override
  Widget build(BuildContext context) {
    final picture = carPictureOf(model);
    if (picture == null) return _drawing();
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: AspectRatio(
        aspectRatio: 16 / 10,
        child: Image.asset(picture, fit: BoxFit.cover, gaplessPlayback: true, excludeFromSemantics: true, errorBuilder: (_, __, ___) => _drawing()),
      ),
    );
  }
}

class CarDrawing extends StatelessWidget {
  final CarBody body;

  const CarDrawing({super.key, required this.body});

  @override
  Widget build(BuildContext context) =>
      AspectRatio(aspectRatio: 400 / 150, child: CustomPaint(painter: _CarPainter(body), child: const SizedBox.expand()));
}

class _CarPainter extends CustomPainter {
  final CarBody body;

  const _CarPainter(this.body);

  static const _ground = 128.0;
  static const _dark = Color(0xFF23272B);

  static Paint _shade(Rect of, Alignment from, Alignment to, List<Color> colors, List<double> stops) =>
      Paint()..shader = LinearGradient(begin: from, end: to, colors: colors, stops: stops).createShader(of);

  static Paint _line(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width;

  @override
  void paint(Canvas canvas, Size size) {
    final car = _drawings[body]!;
    canvas.save();
    canvas.scale(size.width / 400, size.height / 150);
    canvas.drawOval(
        Rect.fromCenter(center: const Offset(200, _ground + 1), width: 372, height: 14), Paint()..color = const Color(0x73000000));

    final shape = drawnPath(car.body), bounds = shape.getBounds();
    canvas.drawPath(
        shape,
        _shade(bounds, Alignment.topCenter, Alignment.bottomCenter,
            const [Color(0xFFDFE5EA), Color(0xFFB4BEC7), Color(0xFF6D7883)], const [0, 0.55, 1]));
    canvas.drawPath(
        shape, _shade(bounds, Alignment.centerLeft, Alignment.centerRight, const [Color(0x40000000), Color(0x00000000)], const [0, 0.3]));
    for (final pane in car.glass) {
      final glass = drawnPath(pane);
      canvas.drawPath(
          glass, _shade(glass.getBounds(), Alignment.topCenter, Alignment.bottomCenter, const [Color(0xFF1C2733), Color(0xFF41566B)], const [0, 1]));
    }
    canvas.drawPath(drawnPath(car.belt), _line(const Color(0x40FFFFFF), 1.5));
    for (final door in car.doors) {
      canvas.drawPath(drawnPath(door), _line(const Color(0x47000000), 1.4));
    }
    canvas.drawPath(drawnPath(car.light), Paint()..color = const Color(0xFFEEF6FF));
    canvas.drawPath(drawnPath(car.tail), Paint()..color = const Color(0xFFE5484D));
    for (final x in [car.rear, car.front]) {
      _wheel(canvas, Offset(x, _ground - car.wheel), car.wheel);
    }
    canvas.restore();
  }

  void _wheel(Canvas canvas, Offset at, double r) {
    canvas.drawCircle(at, r + 4, Paint()..color = const Color(0xFF101214)); // the arch
    canvas.drawCircle(at, r, Paint()..color = _dark);
    canvas.drawCircle(at, r * 0.66, Paint()..color = const Color(0xFFAAB2BA));
    // the holes between five spokes
    for (var i = 0; i < 5; i++) {
      final middle = (i * 72 - 54) * pi / 180;
      Offset point(double angle, double far) => at + Offset(cos(middle + angle), sin(middle + angle)) * (r * far);
      final hole = Path()
        ..moveTo(point(-0.42, 0.27).dx, point(-0.42, 0.27).dy)
        ..lineTo(point(-0.34, 0.57).dx, point(-0.34, 0.57).dy)
        ..arcToPoint(point(0.34, 0.57), radius: Radius.circular(r * 0.57))
        ..lineTo(point(0.42, 0.27).dx, point(0.42, 0.27).dy)
        ..close();
      canvas.drawPath(hole, Paint()..color = _dark);
    }
    canvas.drawCircle(at, r * 0.13, Paint()..color = const Color(0xFF5B636B));
  }

  @override
  bool shouldRepaint(_CarPainter old) => old.body != body;
}

/// bytes of a photo that's taken, and its pixels: a phone's biggest is some 40 MB and 108 megapixels. One made to be huge once it's unpacked
/// would close the app
const largestPhoto = 48 * 1024 * 1024;
const _mostPixels = 110 * 1000 * 1000;

/// [photo], not longer than [longest] on a side, as a PNG: upright, and without what a camera writes with it (where it was taken). Null for
/// something that isn't a picture this phone can show, or is too big
Future<Uint8List?> smallPhoto(Uint8List photo, {int longest = 1280, int mostPixels = _mostPixels}) async {
  if (photo.length > largestPhoto) return null;
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(photo);
    final codec = await ui.instantiateImageCodecWithSize(buffer, getTargetSize: (width, height) {
      if (width * height > mostPixels) throw const FormatException('too many pixels');
      final scale = min(1.0, longest / max(width, height));
      return ui.TargetImageSize(width: max(1, (width * scale).round()), height: max(1, (height * scale).round()));
    });
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return png?.buffer.asUint8List();
  } catch (_) {
    return null;
  }
}
