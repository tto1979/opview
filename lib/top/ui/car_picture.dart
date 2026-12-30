// the car on the first page: a photo of the driver's own from this phone, or its illustration (assets/cars)

import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:opview/top/ui/car_pictures.dart';

/// [model]'s illustration, null when it has none
String? carPictureOf(String model) {
  final picture = carPictures[model.toUpperCase().replaceAll(RegExp(r'[\s-]+'), '_')];
  return picture == null ? null : 'assets/cars/$picture.webp';
}

/// [model] as it's illustrated. Null: the device hasn't said yet, and there's only the room for it
class CarIllustration extends StatelessWidget {
  final String? model;

  const CarIllustration({super.key, required this.model});

  static const _none = ColoredBox(
    color: Color(0xFF14171B), // as the illustrations'
    child: Center(child: Icon(Icons.directions_car_outlined, size: 72, color: Colors.white24)),
  );

  Widget _picture(String model) {
    final picture = carPictureOf(model);
    if (picture == null) return _none;
    return Image.asset(picture, fit: BoxFit.cover, gaplessPlayback: true, excludeFromSemantics: true, errorBuilder: (_, __, ___) => _none);
  }

  @override
  Widget build(BuildContext context) {
    final model = this.model;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: AspectRatio(aspectRatio: 16 / 10, child: model == null ? null : _picture(model)),
    );
  }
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
